#!/usr/bin/env python3
"""Deploy the V2.3 build to a private Anvil process and exercise a fixed-price Buy."""

import json
import socket
import subprocess
import time
import urllib.error
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
ARTIFACTS = ROOT / "out" / "DPProtocolV23.sol"
OPENER = urllib.request.build_opener(urllib.request.ProxyHandler({}))
GAS_LIMIT = 30_000_000


def launch_port():
    with socket.socket() as sock:
        sock.bind(("127.0.0.1", 0))
        return sock.getsockname()[1]


class LocalVM:
    def __init__(self, port):
        self.url = f"http://127.0.0.1:{port}"
        self.gas = {}
        self.transaction_init_bytes = {}

    def rpc(self, method, *params):
        body = json.dumps({"jsonrpc": "2.0", "id": 1, "method": method, "params": params}).encode()
        request = urllib.request.Request(self.url, data=body, headers={"Content-Type": "application/json"})
        with OPENER.open(request, timeout=15) as response:
            result = json.load(response)
        if "error" in result:
            raise RuntimeError(f"{method} failed with {result['error']}")
        return result["result"]

    def transaction(self, label, sender, data, to=None, value=0):
        tx = {"from": sender, "data": data, "value": hex(value), "gas": hex(GAS_LIMIT)}
        if to is not None:
            tx["to"] = to
        tx_hash = self.rpc("eth_sendTransaction", tx)
        for _ in range(40):
            receipt = self.rpc("eth_getTransactionReceipt", tx_hash)
            if receipt is not None:
                break
            time.sleep(0.05)
        if receipt is None or receipt["status"] != "0x1":
            raise RuntimeError(f"{label} failed with receipt {receipt}")
        self.gas[label] = int(receipt["gasUsed"], 16)
        return receipt

    def deploy(self, name, sender, args="0x"):
        artifact = json.loads((ARTIFACTS / f"{name}.json").read_text())
        data = artifact["bytecode"]["object"] + args[2:]
        self.transaction_init_bytes[name] = (len(data) - 2) // 2
        assert self.transaction_init_bytes[name] <= 49_152, (name, self.transaction_init_bytes[name])
        return self.transaction(name, sender, data)["contractAddress"]

    def call(self, sender, to, data):
        return self.rpc("eth_call", {"from": sender, "to": to, "data": data}, "latest")

    def address(self, sender, to, signature):
        return "0x" + self.call(sender, to, cast("calldata", signature))[-40:]

    def measure(self, address):
        return (len(self.rpc("eth_getCode", address, "latest")) - 2) // 2


def cast(*args):
    return subprocess.check_output(["cast", *args], text=True).strip()


def word(value):
    return f"0x{value:064x}"


def run(vm):
    for _ in range(40):
        try:
            accounts = vm.rpc("eth_accounts")
            break
        except urllib.error.URLError:
            time.sleep(0.15)
    else:
        raise RuntimeError("the private Anvil process did not become ready")

    controller, agent, merchant, verifier, arbiter, fallback, legal, clearance, recovery, *_ = accounts
    names = [
        "DPVaultFactoryV23", "DPSettlementFactoryV23", "DPPerformanceFactoryV23",
        "DPAmendmentFactoryV23", "DPGovernanceFactoryV23", "DPTimelineFactoryV23",
    ]
    factories = [
        vm.deploy(name, controller, word(0) if name == "DPTimelineFactoryV23" else "0x")
        for name in names
    ]
    authorities = f"[{legal},{clearance},{recovery}]"
    args = cast("abi-encode", "f(uint8,bytes32,address[3],uint64,uint64,uint64,address,address,address,address,address,address)",
                "4", word(251), authorities, "50", "0", "100", *factories)
    protocol = vm.deploy("DPProtocolV23", controller, args)
    addresses = dict(zip(names, factories))
    addresses["DPProtocolV23"] = protocol
    assert int(vm.call(controller, protocol, cast("calldata", "mode()")), 16) == 4
    for name, getter in {
        "DPVaultV23": "vault()", "DPGovernanceV23": "governance()", "DPSettlementV23": "settlement()",
        "DPPerformanceV23": "performanceModule()", "DPAmendmentV23": "amendments()", "DPTimelineV23": "timeline()",
    }.items():
        addresses[name] = vm.address(controller, protocol, getter)
    for name, factory, getter in (
        ("DPSettlementReviewV23", "DPSettlementFactoryV23", "actions()"),
        ("DPPerformanceSecurityV23", "DPPerformanceFactoryV23", "actions()"),
        ("DPPriceActionsV23", "DPAmendmentFactoryV23", "priceActions()"),
    ):
        addresses[name] = vm.address(controller, addresses[factory], getter)
    vault = addresses["DPVaultV23"]
    timeline = addresses["DPTimelineV23"]
    governance = addresses["DPGovernanceV23"]
    sizes = {name: vm.measure(address) for name, address in addresses.items()}
    assert all(0 < value <= 24_576 for value in sizes.values()), sizes

    start = int(vm.rpc("eth_getBlockByNumber", "latest", False)["timestamp"], 16)
    rule_type = "(uint8,uint8,uint8,bool,bool,bool,uint64,uint64,uint256,bytes32)"
    policy_type = f"(address,uint64,uint64,{rule_type}[3],(address,address,address,uint64)," \
                  "(uint16,uint256[12],uint256,uint32,uint32,uint64,uint64,uint16))"
    rule = f"(0,0,0,false,false,false,300,0,0,{word(0)})"
    limits = "(0,[0,0,0,0,0,0,0,0,0,0,0,0],1000,16,16,300,300,1023)"
    policy = f"({agent},{start},{start + 600},[{rule},{rule},{rule}],({verifier},{arbiter},{fallback},200),{limits})"
    vm.transaction("configureMandate", controller, cast("calldata", f"configureMandate({policy_type},bytes32)",
                   policy, word(1)), governance)
    vm.transaction("setMerchant", controller, cast("calldata", "setMerchant(address,bool,bytes32)",
                   merchant, "true", word(2)), governance)
    vm.transaction("setPurpose", controller, cast("calldata", "setPurpose(bytes32,bool,bytes32)",
                   word(81), "true", word(3)), governance)
    vm.transaction("fundManual", controller, cast("calldata", "fundManual(bytes32)", word(4)), vault, 100)

    terms_type = "(address,uint8,uint8,uint8,uint8,uint8,bool,bool,bool,uint256,uint256,bytes32,bytes32," \
                 "(uint64,uint64,uint64,uint64,uint64,uint64,uint64,uint64,uint64,uint64))"
    schedule_type = "(" + ",".join(["uint64"] * 18) + ")"
    schedule = (100, 100, 100, 0, 20, 0, 90, 30, 100, 0, 30, 0, 0, 0, 0, 0, 0, 0)
    register = cast("calldata", f"registerSchedule(bytes32,{schedule_type})",
                    word(82), "(" + ",".join(map(str, schedule)) + ")")
    terms_hash = vm.call(agent, timeline, register)
    vm.transaction("registerSchedule", agent, register, timeline)
    dates = "(0,0,0,0,0,0,0,0,0,0)"
    terms = f"({merchant},0,0,0,0,0,false,false,false,8,0,{word(81)},{terms_hash},{dates})"
    offer = cast("calldata", f"propose(bytes32,{terms_type},(uint256,uint64,uint64,bytes32)[],bytes32)",
                 word(100), terms, "[]", word(5))
    digest = vm.call(agent, protocol, offer)
    vm.transaction("propose", agent, offer, protocol)
    vm.transaction("acceptTerms", merchant, cast("calldata", "acceptTerms(bytes32,bytes32,bytes32)",
                   word(100), digest, word(6)), protocol)
    vm.transaction("executeImmediate", agent, cast("calldata", "executeImmediate(bytes32,bytes32,bytes32)",
                   word(100), digest, word(7)), protocol)

    pre_claim = int(vm.rpc("eth_getBalance", merchant, "latest"), 16)
    receipt = vm.transaction("claim", merchant, cast("calldata", "claim(uint256,uint256,address,bytes32)",
                             "1", "8", merchant, word(8)), vault)
    post_claim = int(vm.rpc("eth_getBalance", merchant, "latest"), 16)
    fee = int(receipt["gasUsed"], 16) * int(receipt["effectiveGasPrice"], 16)
    vault_cash = int(vm.rpc("eth_getBalance", vault, "latest"), 16)
    assert post_claim - pre_claim + fee == 8 and vault_cash == 92
    return {
        "evm": "Anvil Shanghai",
        "blockGasLimit": GAS_LIMIT,
        "runtimeBytes": sizes,
        "transactionInitBytes": vm.transaction_init_bytes,
        "gasUsed": vm.gas,
        "sample": {"mode": "M3", "openingWei": 100, "admittedWei": 8, "deliveredWei": 8, "vaultWei": vault_cash},
    }


if __name__ == "__main__":
    port = launch_port()
    with subprocess.Popen(["anvil", "--silent", "--host", "127.0.0.1", "--port", str(port),
                           "--hardfork", "shanghai", "--gas-limit", str(GAS_LIMIT)],
                          stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL) as child:
        try:
            print(json.dumps(run(LocalVM(port)), indent=2))
        finally:
            child.terminate()
