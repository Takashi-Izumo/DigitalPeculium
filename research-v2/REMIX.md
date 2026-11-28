# Manual reproduction in Remix VM

## Setup

1. Open [Remix IDE](https://remix.ethereum.org/). Copy `src/DPManagerV2.sol` into a new Solidity file and select that file.
2. In **Solidity Compiler**, select `0.8.24+commit.e11b9ed9`. In compiler settings, set the EVM target to **Shanghai**, turn on optimization and set it to **200** runs. Compile the file and select `DPManagerV2`.
3. In **Deploy & Run Transactions**, select a **Remix VM** environment with Shanghai or a later hard fork. Use its prefunded test accounts. Assign its first four addresses to the principal `A0`, agent `A1`, beneficiary `A2` and arbiter `A3`. Write down each address from the account selector. Use those full addresses wherever the aliases appear below. Keep **Value** at zero except for funding. All funding and payment amounts below are in **wei**.
4. Deploy once from `A0` with constructor arguments `4,0` for M3. For the comparator deploy a second instance from `A0` with `2,100` for M1b. Configure and fund each instance before following the comparison. Use fresh instances for the variants.

Inputs below are listed in ABI order. Use the expanded input fields for structs and multi-argument functions, or paste the tuple as an array in a single tuple field if the interface presents one. Substitute the addresses before submitting. The fixed test timestamps are Unix seconds and are designed for VM runs before the end of 2099. At a later date choose future values in the same order, with the approval expiry equal to the admission deadline.

| Label | Exact input |
|---|---|
| `PURPOSE` | `0x00000000000000000000000000000000000000000000000000000000000000a1` |
| `TERMS` | `0x00000000000000000000000000000000000000000000000000000000000000a2` |
| `PERFORMED` | `0x00000000000000000000000000000000000000000000000000000000000000a3` |
| `DISPUTE` | `0x00000000000000000000000000000000000000000000000000000000000000a4` |
| `REQ` | `0x0000000000000000000000000000000000000000000000000000000000000001` |
| `FUND` | `0x0000000000000000000000000000000000000000000000000000000000000101` |
| `ADMIT` | `0x0000000000000000000000000000000000000000000000000000000000000102` |
| `WITHDRAW` | `0x0000000000000000000000000000000000000000000000000000000000000103` |
| `REPORT` | `0x0000000000000000000000000000000000000000000000000000000000000104` |
| `PAY` | `0x0000000000000000000000000000000000000000000000000000000000000105` |
| `CLAIM` | `0x0000000000000000000000000000000000000000000000000000000000000106` |
| `RAISE` | `0x0000000000000000000000000000000000000000000000000000000000000107` |
| `RESOLVE1` | `0x0000000000000000000000000000000000000000000000000000000000000108` |
| `RESOLVE2` | `0x0000000000000000000000000000000000000000000000000000000000000109` |

## Configure and admit a deferred order for 80

Do this on each instance. On each row select the specified account before invoking the function.

| Step | Account | Call and exact arguments |
|---:|---|---|
| 1 | `A0` | `configureMandate(A1, 0, 4102444800, 1, 10, false)` |
| 2 | `A0` | `setMerchant(A2, true)` |
| 3 | `A0` | `setPurpose(PURPOSE, true)`. Verify that `mandate()` returns `(A1,3,0,4102444800,1,10,false,false)` |
| 4 | `A0` | Set Value to 100 **wei**, call `fund(FUND)`, then reset Value to 0 |
| 5 | `A2` | `accept(PROPOSAL)`, with the tuple below |
| 6 | `A1` | Try `admit(PROPOSAL, ADMIT)`. Expect `ConfirmationRequired`. Verify `operationUsed(ADMIT)` returns false |
| 7 | `A0` | `approve(PROPOSAL, 4102444700)` |
| 8 | `A1` | `admit(PROPOSAL, ADMIT)`. Verify `order(REQ)` has beneficiary `A2`, remaining 80, approval expiry `4102444700`, release version 1 and status `Reserved=1` |

`PROPOSAL` exact ABI order, expressed with the values above:

```text
[REQ, 3, A1, A2, 80, PURPOSE, 4102444700, 4102444750, TERMS, A3, 1, false]
```

`digest(PROPOSAL)` returns a different digest for each deployment. On each one the `Admitted` event should carry its own digest, along with `REQ` and `ADMIT`.

## Compare withdrawal, allocation and delivery

Use each instance from the preceding steps. For a reverted transaction, inspect the terminal revert data and verify the unchanged accounting and an unconsumed operation ID. The rows are full `accounting()` tuples in order `(B,C,R,F,I,W,S,P,D,cash,surplus)`.

| Account and call | M3 combined | M1b strengthened policy |
|---|---|---|
| After funding, before admission | `(100,0,0,100,100,0,0,0,0,100,0)` | `(100,0,0,100,100,0,0,0,0,100,0)` |
| After admission | `(100,80,80,20,100,0,0,0,0,100,0)` | `(100,80,0,100,100,0,0,0,0,100,0)` |
| `A0` calls `withdraw(WITHDRAW,60)` | `InsufficientAvailable`. Admission state persists | `(40,80,0,40,100,60,0,0,0,40,0)` |
| `A2` calls `reportPerformance(REQ,REPORT,PERFORMED)` | No cash or counter movement. Status 2 | No cash or counter movement. Status 2 |
| `A0` calls `settle(REQ,PAY,80)` | `(20,0,0,20,100,0,80,80,0,100,0)`. Status 4 | `InsufficientAvailable`. Remains at `(40,80,0,40,100,60,0,0,0,40,0)` and status 2 |
| `A2` calls `claim(CLAIM,80)` | `(20,0,0,20,100,0,80,0,80,20,0)` | `InvalidAmount`. Credit is zero |

Check `credit(A2)` before and after the claim on M3. The `Claimed` event and `D=80` record the 80 wei transfer. The sender's net account balance also reflects transaction gas paid to the VM. To repeat with confirmation disabled, use fresh instances, change step 1 to `configureMandate(A1,0,4102444800,0,0,false)`, and omit steps 6 and 7. The financial outcomes are predicted to match.

## Dispute and resolve in a fresh M3 instance

Repeat configuration and admission, then call `reportPerformance(REQ,REPORT,PERFORMED)` from `A2`. Carry out the following steps in order.

| Account and call | Expected result |
|---|---|
| `A0` calls `raiseDispute(REQ,RAISE,DISPUTE)` | Status 3, accounting `(100,80,80,20,100,0,0,0,0,100,0)` |
| `A0` attempts `settle(REQ,PAY,30)` | `InvalidOrderStatus` |
| `A0` attempts `resolveDispute(REQ,RESOLVE1,30,10)` | `Unauthorized` |
| `A3` calls `resolveDispute(REQ,RESOLVE1,30,10)` | `(70,40,40,30,100,0,30,30,0,100,0)`. Status remains 3 |
| `A3` calls `resolveDispute(REQ,RESOLVE2,20,20)` | `(50,0,0,50,100,0,50,50,0,100,0)`. Status 4 |
| `A2` calls `claim(CLAIM,50)` | `(50,0,0,50,100,0,50,0,50,50,0)` |

For an immediate payment variant, deploy a fresh M3 and run steps 1–4. Use `[REQ,3,A1,A2,40,PURPOSE,4102444700,0,TERMS,0x0000000000000000000000000000000000000000,0,false]` for steps 5–8. Successful admission closes the order and yields `(60,0,0,60,100,0,40,40,0,100,0)`. Call `claim(CLAIM,40)` from `A2` to get `(60,0,0,60,100,0,40,0,40,60,0)`. The Foundry tests reproduce these lifecycle rules and automate the longer multi-mode comparison.
