// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {
    DP23,
    DPProtocolV23,
    DPSettlementV23,
    DPPerformanceV23,
    DPVaultV23,
    DPGovernanceV23
} from "../src/DPProtocolV23.sol";
import {Vm23, ProtocolFixtureV23} from "./DPProtocolV23.t.sol";

contract ProtocolLedgerHandlerV23 {
    Vm23 private constant vm = Vm23(address(uint160(uint256(keccak256("hevm cheat code")))));
    address private constant AGENT = address(0xa001);
    address private constant BUYER = address(0xb001);
    address private constant MERCHANT = address(0xb002);
    address private constant VERIFIER = address(0xc001);
    address private constant ARBITER = address(0xc002);
    address private constant FALLBACK = address(0xc003);
    bytes32 private constant PURPOSE = keccak256("synthetic repair");
    bytes32 private constant EVIDENCE = keccak256("synthetic evidence");

    DPProtocolV23[2] private models;
    address private immutable controller;
    uint256 private sequence = 10000;
    bytes32[] private orderIds;

    constructor(DPProtocolV23 dp, DPProtocolV23 account, address controller_) {
        models = [dp, account];
        controller = controller_;
    }

    function ids() external view returns (bytes32[] memory) {
        return orderIds;
    }

    function offer(uint256 amountSeed, uint8 directionSeed, bool alternate) public {
        DPGovernanceV23 gov = models[0].governance();
        if (!gov.validVersion(gov.mandateVersion())) return;
        uint256 amount = amountSeed % 50 + 1;
        uint64 nowAt = uint64(block.timestamp);
        bool sell = directionSeed % 3 == 0;
        bytes32 id = bytes32(orderIds.length + 1);
        DP23.Terms memory t;
        t.counterparty = sell || alternate ? BUYER : MERCHANT;
        t.direction = sell ? DP23.Direction.Sell : DP23.Direction.Buy;
        t.revenue = sell ? DP23.RevenueRoute.PrincipalCredit : DP23.RevenueRoute.ReinvestDP;
        t.price = amount;
        t.security = sell ? amount / 3 : 0;
        t.payment = DP23.PaymentOrder.PerformFirst;
        t.purpose = PURPOSE;
        t.termsHash = EVIDENCE;
        t.dates = DP23.Deadlines(
            nowAt + 20, nowAt + 30, nowAt + 35, nowAt + 50, nowAt + 150, nowAt + 170, 0, 30, nowAt + 80, nowAt + 250
        );
        if ((sell ? t.security : amount) > models[0].vault().free() || orderIds.length >= 64) return;
        orderIds.push(id);
        bytes32 opPropose = _op();
        bytes32 opAccept = _op();
        bytes32 opFund = _op();
        bytes32 opPrepare = _op();
        for (uint256 i; i < 2; ++i) {
            DPProtocolV23 dp = models[i];
            vm.prank(AGENT);
            bytes32 digest = dp.propose(id, t, new DP23.StageTerms[](0), opPropose);
            vm.prank(t.counterparty);
            dp.acceptTerms(id, digest, opAccept);
            if (sell) {
                vm.prank(t.counterparty);
                dp.depositBuyerEscrow{value: amount}(id, digest, opFund);
            }
            dp.prepare(id, digest, opPrepare);
        }
    }

    function fund(uint256 seed) external {
        bytes32 op = _op();
        uint256 amount = seed % 80 + 1;
        for (uint256 i; i < 2; ++i) {
            DPVaultV23 vault = models[i].vault();
            vm.prank(controller);
            vault.fundManual{value: amount}(op);
        }
    }

    function withdraw(uint256 seed) external {
        uint256 free = models[0].vault().free();
        if (free == 0) return;
        uint256 amount = seed % free + 1;
        bytes32 op = _op();
        for (uint256 i; i < 2; ++i) {
            DPVaultV23 vault = models[i].vault();
            vm.prank(controller);
            vault.withdrawFree(amount, payable(controller), op);
        }
    }

    function advance(uint8 step) external {
        vm.warp(block.timestamp + step % 12 + 1);
    }

    function pause(bool stopped) external {
        if (models[0].governance().paused() == stopped) return;
        bytes32 op = _op();
        for (uint256 i; i < 2; ++i) {
            DPGovernanceV23 gov = models[i].governance();
            vm.prank(controller);
            gov.pauseNewBusiness(stopped, op);
        }
    }

    function activateOrExpire(uint256 seed) external {
        bytes32 id = _id(seed);
        DP23.Order memory o = models[0].getOrder(id);
        if (o.status != DP23.OrderStatus.PendingApproval) return;
        bool expired = block.timestamp >= o.explicitDeadline || !models[0].governance().validVersion(o.policyVersion);
        bytes32 op = _op();
        for (uint256 i; i < 2; ++i) {
            DPProtocolV23 dp = models[i];
            if (expired) {
                dp.processActivationTimeout(id, op);
            } else {
                bytes32 digest = dp.getOrder(id).digest;
                vm.prank(controller);
                dp.approveAndActivate(id, digest, op);
            }
        }
    }

    function reportAndInvoice(uint256 seed) external {
        bytes32 id = _id(seed);
        DP23.Order memory o = models[0].getOrder(id);
        if (
            !o.everActive || o.K == 0 || block.timestamp >= o.terms.dates.performBy
                || models[0].settlement().invoiceExists(invoiceId(id))
        ) return;
        address giver = o.terms.direction == DP23.Direction.Buy ? o.terms.counterparty : controller;
        bytes32 delivery = keccak256(abi.encode("test delivery", id));
        bytes32 start = _op();
        bytes32 report = _op();
        bytes32 verify = _op();
        bytes32 submit = _op();
        for (uint256 i; i < 2; ++i) {
            DPPerformanceV23 perf = models[i].performanceModule();
            DPSettlementV23 settlement = models[i].settlement();
            vm.prank(giver);
            perf.startPerformance(id, 0, start);
            vm.prank(giver);
            perf.reportPerformance(id, 0, delivery, o.K, EVIDENCE, report);
            vm.prank(VERIFIER);
            perf.confirmPerformance(delivery, EVIDENCE, verify);
            vm.prank(giver);
            settlement.submitInvoice(id, invoiceId(id), delivery, 0, o.K, EVIDENCE, true, submit);
        }
    }

    function allocate(uint256 seed, uint256 split) external {
        bytes32 id = invoiceId(_id(seed));
        DPSettlementV23.Invoice memory inv = models[0].settlement().getInvoice(id);
        if (inv.remaining == 0 || inv.state != DP23.InvoiceState.Open) return;
        uint256 amount = split % inv.remaining + 1;
        bytes32 op = _op();
        for (uint256 i; i < 2; ++i) {
            models[i].settlement().finalize(id, amount, op);
        }
    }

    function disputeOrResolve(uint256 seed, uint256 split) external {
        bytes32 id = invoiceId(_id(seed));
        DPSettlementV23.Invoice memory inv = models[0].settlement().getInvoice(id);
        if (inv.remaining == 0) return;
        bytes32 op = _op();
        for (uint256 i; i < 2; ++i) {
            DPSettlementV23 s = models[i].settlement();
            if (inv.state == DP23.InvoiceState.Open) {
                bytes32 digest = s.getInvoice(id).digest;
                vm.prank(controller);
                s.rejectSettlement(id, digest, EVIDENCE, op);
            } else {
                uint256 payment = split % (inv.remaining + 1);
                vm.prank(block.timestamp < uint256(inv.disputedAt) + 200 ? ARBITER : FALLBACK);
                s.resolveDispute(id, payment, inv.remaining - payment, EVIDENCE, op);
            }
        }
    }

    function claim(uint256 seed, uint256 split) external {
        uint256 count = models[0].vault().lotCount();
        if (count == 0) return;
        uint256 id = seed % count + 1;
        DP23.CreditLot memory lot = models[0].vault().getCreditLot(id);
        uint256 remaining = lot.allocated - lot.delivered;
        if (remaining == 0) return;
        uint256 amount = split % remaining + 1;
        address owner = lot.principalCredit ? controller : lot.beneficiary;
        bytes32 op = _op();
        uint256 before = owner.balance;
        for (uint256 i; i < 2; ++i) {
            DPVaultV23 vault = models[i].vault();
            vm.prank(owner);
            vault.claim(id, amount, payable(owner), op);
        }
        require(owner.balance - before == amount * 2, "beneficiary actually receives both transfers");
    }

    function invoiceId(bytes32 id) public pure returns (bytes32) {
        return keccak256(abi.encode("invoice", id));
    }

    function _op() private returns (bytes32) {
        return bytes32(++sequence);
    }

    function _id(uint256 seed) private view returns (bytes32) {
        return orderIds.length == 0 ? bytes32(0) : orderIds[seed % orderIds.length];
    }
}

contract PhaseDProtocolInvariantTest is ProtocolFixtureV23 {
    DPProtocolV23 private dp;
    DPProtocolV23 private account;
    ProtocolLedgerHandlerV23 private handler;

    function setUp() public override {
        super.setUp();
        DP23.Policy memory p = _policy(
            DP23.Mode.M2, DP23.ApprovalPolicy.Conditional, DP23.ApprovalPolicy.Conditional, DP23.ApprovalPolicy.None
        );
        dp = _deploy(DP23.Mode.M2, 100, p);
        account = _deploy(DP23.Mode.M4, 100, p);
        handler = new ProtocolLedgerHandlerV23(dp, account, address(this));
        handler.offer(6, 1, false);
        handler.offer(19, 0, true);
    }

    function targetContracts() external view returns (address[] memory targets) {
        targets = new address[](1);
        targets[0] = address(handler);
    }

    function invariantX24C06C12IndependentLedgersAndProtectedEquivalence() public view {
        DP23.Ledger memory left = _ledger(dp);
        require(keccak256(abi.encode(left)) == keccak256(abi.encode(_ledger(account))), "mode ledger differences");
        bytes32[] memory ids = handler.ids();
        uint256 rp;
        uint256 rc;
        uint256 cp;
        uint256 cc;
        uint256 escrow;
        for (uint256 i; i < ids.length; ++i) {
            bytes32 id = ids[i];
            DP23.Order memory o = dp.getOrder(id);
            DP23.Order memory other = account.getOrder(id);
            require(o.digest != other.digest, "deployment-specific terms");
            o.digest = 0;
            other.digest = 0;
            require(keccak256(abi.encode(o)) == keccak256(abi.encode(other)), "mode order differences");
            bool buy = o.terms.direction == DP23.Direction.Buy;
            escrow += o.escrow;
            if (o.everActive) {
                rc += buy ? o.K : o.security;
                if (buy) cc += o.K;
                else require(o.K == o.escrow, "active E equals K");
                require(o.authorizedPrice == o.K + o.priceAllocated + o.priceReleased, "order cap conservation");
            } else if (o.status == DP23.OrderStatus.PendingApproval) {
                rp += buy ? o.K : o.security;
                if (buy) cp += o.K;
            }
            uint256 q = dp.settlement().getInvoice(handler.invoiceId(id)).remaining;
            require(q <= o.K && q == dp.settlement().Q(id) && q == account.settlement().Q(id), "open invoice sum");
        }
        require(
            rp == left.Rp && rc == left.Rc && cp == left.Cp && cc == left.Cc && escrow == left.E,
            "independent order sum"
        );
        _lots(left);
    }

    function _lots(DP23.Ledger memory ledger) private view {
        DPVaultV23 a = dp.vault();
        DPVaultV23 b = account.vault();
        require(a.lotCount() == b.lotCount(), "lot count");
        uint256 pending;
        uint256 delivered;
        for (uint256 i = 1; i <= a.lotCount(); ++i) {
            DP23.CreditLot memory x = a.getCreditLot(i);
            require(keccak256(abi.encode(x)) == keccak256(abi.encode(b.getCreditLot(i))), "lot equivalence");
            pending += x.allocated - x.delivered;
            delivered += x.delivered;
        }
        require(pending == ledger.P && delivered == ledger.D, "lot sum");
    }
}

contract PhaseDProtocolFuzzTest is ProtocolFixtureV23 {
    DPProtocolV23 private dp;

    function setUp() public override {
        super.setUp();
        dp = _deploy(
            DP23.Mode.M2,
            1000,
            _policy(DP23.Mode.M2, DP23.ApprovalPolicy.None, DP23.ApprovalPolicy.None, DP23.ApprovalPolicy.None)
        );
    }

    function testFuzzPriceCapacityAndActualDelivery(uint256 quantitySeed, uint256 splitSeed) public {
        uint256 price = quantitySeed % 1000 + 1;
        uint256 split = splitSeed % price + 1;
        _open(dp, FIRST, _terms(price, DP23.PaymentOrder.PerformFirst));
        DPSettlementV23 s = dp.settlement();
        _report(s, FIRST, DELIVERY, 0, price);
        _invoice(s, FIRST, INVOICE, DELIVERY, 0, price, true, MERCHANT);
        s.finalize(INVOICE, split, _op());
        _claim(dp, 1, split, MERCHANT);
        DP23.Ledger memory a = _ledger(dp);
        require(
            a.B == 1000 - split && a.Rc == price - split && a.Cc == a.Rc && s.Q(FIRST) == a.Rc && a.P == 0
                && a.D == split,
            "partial order and credit deltas"
        );
    }
}
