# V2.3 manual reproduction in Remix VM

## Compile and deploy

1. Open Remix IDE and import `src/DPProtocolV23.sol` into a local workspace. Select compiler `0.8.24+commit.e11b9ed9`. The file has no imports.
2. In **Advanced Configurations**, choose **Use configuration file**. Keep the generated config file's structure and set the Solidity settings below. Confirm the resulting settings in **Compilation Details**. [Remix compiler configuration](https://remix-ide.readthedocs.io/en/latest/compile.html#json-file-for-compiler-configuration)
3. Set **Environment** to a Shanghai or later Remix VM. Use its first nine funded test accounts as `A0` controller, `A1` agent, `A2` counterparty, `A3` verifier, `A4` arbiter, `A5` fallback, `A6` legal hold authority, `A7` hold clearance and `A8` recovery authority. Replace every alias with its full VM address. Use a transaction gas limit of 30,000,000 for the protocol constructor. Its measured local deployment gas is recorded in [RESULTS_V23.md](RESULTS_V23.md). Keep Value at zero except for explicit funding.
4. From `A0` deploy `DPVaultFactoryV23`, `DPSettlementFactoryV23`, `DPPerformanceFactoryV23`, `DPAmendmentFactoryV23`, `DPGovernanceFactoryV23` and `DPTimelineFactoryV23`, in that order. Pass `false` to the timeline factory. The other factories have no constructor arguments. Save their addresses as `FV, FS, FP, FA, FG, FT`. Deploy `DPProtocolV23` using the tuple below. Use the resulting instance to read its `vault()`, `governance()`, `settlement()`, `performanceModule()` and `timeline()` addresses.
5. Select the matching contract ABI in **Deploy & Run Transactions**, paste each child address into **At Address**, and attach it. The protocol created those instances in its constructor. Repeat with `amendments()` when testing an amendment.

```json
{
  "language": "Solidity",
  "settings": {
    "evmVersion": "shanghai",
    "viaIR": true,
    "optimizer": { "enabled": true, "runs": 1 }
  }
}
```

Tuple notation below represents ABI order. Use the expanded fields in the UI for multiple arguments and structs. For an array use the bracketed values. `H(n)` is the 32-byte hexadecimal representation of the decimal integer n, left-padded with zeros. For example, `H(1)` is `0x0000000000000000000000000000000000000000000000000000000000000001` and `H(81)` is `0x0000000000000000000000000000000000000000000000000000000000000051`. For all other values, generate the literal with `python3 -c 'print(f"0x{int(input()):064x}")'` and enter n. These values are test identifiers.

```text
DPProtocolV23 constructor
(4, H(251), [A6,A7,A8], 50, 0, 100, FV, FS, FP, FA, FG, FT)
```

Mode 4 is M3. The policy grant ends in 2100. The order uses relative durations in seconds.

## Explicit protected deferred Buy

Set governance from `A0`. The exact inputs are below. `N` and `R` denote whole Rule tuples and must be expanded wherever referenced. The final `Limits` tuple allows all options and disables optional amount caps. The proposal uses a fixed price and PerformFirst.

```text
N = (0,0,0,false,false,false,1800,0,0,H(0))
R = (2,0,0,false,false,false,1800,0,0,H(0))
roles = (A3,A4,A5,200)
limits = (0,[0,0,0,0,0,0,0,0,0,0,0,0],1000,16,16,3600,5000000000,1023)
policy = (A1,0,4102444800,[R,N,R],roles,limits)
schedule = (600,600,1200,0,600,600,1800,600,1200,0,600,0,0,0,0,0,0,0)
terms = (A2,0,0,1,0,0,false,false,false,80,0,H(81),SCHEDULE_HASH,
         (0,0,0,0,0,0,0,0,0,0))
```

| Step | Actor and instance | Call |
|---:|---|---|
| 1 | `A0`, governance | `configureMandate(policy,H(1))` |
| 2 | `A0`, governance | `setMerchant(A2,true,H(2))` |
| 3 | `A0`, governance | `setPurpose(H(81),true,H(3))` |
| 4 | `A0`, vault | Set Value to **100 wei** and call `fundManual(H(4))`. Reset Value to 0. |
| 4a | `A1`, timeline | `registerSchedule(H(82),schedule)`. Read `termsHash` from `ScheduleRegistered` and use it as `SCHEDULE_HASH`. |
| 5 | `A1`, protocol | `propose(H(100),terms,[],H(5))`. Read `getOrder(H(100)).digest`, called `ORDER_DIGEST`. |
| 6 | `A2`, protocol | `acceptTerms(H(100),ORDER_DIGEST,H(6))` |
| 7 | `A1`, protocol | `prepare(H(100),ORDER_DIGEST,H(7))`. Check status 3 and the stored timing fields. |
| 8 | `A0`, protocol | `approveAndActivate(H(100),ORDER_DIGEST,H(8))` before both stored cutoffs. Check status 5. |
| 9 | `A0`, vault | Attempt `withdrawFree(60,A0,H(9))`. Expect `Capacity`. |
| 10 | `A2`, performance | `startPerformance(H(100),0,H(10))` and `reportPerformance(H(100),0,H(200),80,H(82),H(11))` |
| 11 | `A3`, performance | `confirmPerformance(H(200),H(82),H(12))` |
| 12 | `A2`, settlement | `submitInvoice(H(100),H(300),H(200),0,80,H(82),true,H(13))`. Read `getInvoice(H(300)).digest`, called `INVOICE_DIGEST`. |
| 13 | `A0`, settlement | `approveAndSettle(H(300),INVOICE_DIGEST,80,H(14))` before the recorded invoice deadline. |
| 14 | `A2`, vault | `claim(1,80,A2,H(15))`. Check lot 1, the Claimed event and the actual value leaving the vault. |
| 15 | `A3`, performance | `completeStage(H(100),0,H(82),H(16))` before the performance cutoff. |
| 16 | Any VM account, performance | `closePrice(H(100),H(0),H(17))`, `completePerformance(H(100),H(18))`, `closeOrder(H(100),H(19))`. |

| Checkpoint | Expected `(B,Rp,Rc,F,E,P,Cp,Cc,SBuy,D)` |
|---|---|
| Deposit | `(100,0,0,100,0,0,0,0,0,0)` |
| Prepare | `(100,80,0,20,0,0,80,0,0,0)` |
| Activate | `(100,0,80,20,0,0,0,80,0,0)` |
| Allocate | `(20,0,0,20,0,80,0,0,80,0)` |
| Claim | `(20,0,0,20,0,0,0,0,80,80)` |

The `accounting()` output is the full ledger `(B,Rp,Rc,V,E,P,I,T,Y,W,SB,SBuy,D,Cp,Cc,externalIn,externalOut)` followed by F and surplus. Q and K should be 80 after invoice admission and zero after allocation. The account balance of the claiming sender includes transaction gas. The vault transfers exactly the 80 shown by its accounting and the Claimed event.

## Immediate comparison case

In a fresh protocol instance repeat steps 1–6 with `[N,N,N]` and replace the terms tuple with the one below. From `A1` use `executeImmediate(H(100),ORDER_DIGEST,H(7))` instead of `prepare`. Allocation is 8, B is 92 and P is 8. `A2` can call `claim(1,8,A2,H(8))`. D becomes 8, P becomes zero and the vault balance is 92.

```text
(A2,0,0,0,0,0,false,false,false,8,0,H(81),SCHEDULE_HASH,
 (0,0,0,0,0,0,0,0,0,0))
```

The native Anvil fixture automates this immediate case with real transaction receipts under Shanghai limits. Exact timestamp boundaries and the deferred state transitions are executed in Foundry. The Remix UI instructions are provided for manual reproduction.
