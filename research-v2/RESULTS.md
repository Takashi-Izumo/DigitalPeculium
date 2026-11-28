# Observed local results

Executed on 28 November 2026 (JST) on Linux x86-64, in Foundry's local EVM using only valueless wei. State tuples and amounts below were checked against the executable tests and decoded traces. See [EXPECTED_RESULTS.md](EXPECTED_RESULTS.md) for the analytical predictions.

| Provenance | Value |
|---|---|
| Verified GitHub main base | `8380ed25b4e50527b2b002a02dbfd2bfb57a92f2` |
| Local branch | `research/dp-v2` |
| Tested implementation and fixture commit | `2b9d51ea2a94a4378336f5ac5f1ed8f098ddd467` |
| Compiler | Solidity `0.8.24+commit.e11b9ed9.Linux.g++` |
| Foundry | `1.5.1-v1.5.1`, commit `b0a9dd9ceda36f63e2326ce530c10e6916f4b8a2` |
| EVM and optimization | Shanghai, optimizer on, 200 runs |
| Runtime and initcode | 14,053 and 14,728 bytes. Margins 10,523 and 34,424 bytes respectively |
| Repository scope check | `git diff --exit-code main HEAD -- DPManager.sol README.md LICENSE` succeeded. All changes are under `research-v2/` |

## Execution

Run these commands from `research-v2/` using the versions above. The recorded environment set `FOUNDRY_SOLC` to the verified native solc binary.

```sh
forge build --force
forge build --sizes
forge test -vvv
forge test --match-test '^testTrace' -vvvv
forge test --match-contract DPInvariantTest -vvv --fuzz-seed 0x42
forge fmt --check
forge inspect DPManagerV2 abi --json
solc --optimize --optimize-runs 200 --evm-version shanghai --bin src/DPManagerV2.sol
```

- The clean compiler run built all three Solidity files. The standalone compiler invocation built the import-free production source. The tests successfully deployed the production contract locally. The generated ABI was checked for the proposal, order and accounting field order used in the documentation.
- Full suite **28 passed, 0 failed, 0 skipped** across five test suites. This includes 26 deterministic tests, one bounded fuzz test with 256 cases (seed `0x42`), and one stateful invariant with 128 sequences of depth 64. The invariant completed 8,192 randomized handler calls and zero unexpected handler reverts. The explicitly seeded targeted rerun produced the same counts. Deliberate rejection paths are checked within the tests or handler.
- The six targeted trace tests passed. Their `Observation` records show mode, step, request ID on admission, requested amount, amount explicitly confirmed by the principal, amount admitted, refusal selector, and the full `(B,C,R,F,I,W,S,P,D,cash,surplus)` state. A zero selector denotes success. For other lifecycle steps the request and admission-specific fields are zero, and `requested` carries the attempted amount.
- Two initial fixture failures were corrected. Foundry reserves the `testFail*` prefix, so the rejecting-principal rollback test was renamed. The matched immediate sequence was revised to exercise both exact exhaustion and over-cap refusal, with independently calculated expected total 100. The original sequence had summed to 83 while its fixture expected 82. The production rules were unchanged. The remaining compiler warning is Solidity 5159 for the test-only force-transfer helper's intentional use of `selfdestruct`. The production source contains no such instruction.
- Remix steps are provided as a manual reproduction. Local verification used Foundry and the native compiler. The Remix interface itself was untested.

## Immediate comparison

Each row used fresh accounts. Opening balances were 200 in M0/M1a/M1b and 100 in M2/M3/M4. The configurable threshold was 10, M1b's cap was 100, and no exceptional confirmations were recorded. Each cell gives observed **admissions / allocated / delivered**. Credit before claim was equal to the allocated amount with zero delivery. After the claim, pending credit was zero. All these traces had `C=R=W=0` and `F=B=opening−allocated`.

| Requests | M0 | M1a | M1b | M2 | M3 | M4 |
|---|---:|---:|---:|---:|---:|---:|
| 20 × 8 (160 requested) | 20 / 160 / 160 | 20 / 160 / 160 | 12 / 96 / 96 | 12 / 96 / 96 | 12 / 96 / 96 | 12 / 96 / 96 |
| 1 × 40 (40 requested) | 1 / 40 / 40 | 0 / 0 / 0 | 0 / 0 / 0 | 1 / 40 / 40 | 0 / 0 / 0 | 1 / 40 / 40 |
| 15 × 10 (150 requested) | 15 / 150 / 150 | 15 / 150 / 150 | 10 / 100 / 100 | 10 / 100 / 100 | 10 / 100 / 100 | 10 / 100 / 100 |

M1b refused the thirteenth 8 and eleventh 10 with `CapExceeded`. M2/M3/M4 refused these with `InsufficientAvailable`. M1a/M1b/M3 refused 40 with `ConfirmationRequired`. With identical threshold rules and selected confirmations in a separate 12-request sequence, M1b (opening cash 200, cap 100) and M3 (opening cash 100) made the same admission decision on every request and each delivered 100. A confirmed request for 37 when capacity was 29 failed in both, and the confirmed 29 used exactly the remaining capacity. The repeated-purchase rows use deliberately different starting liquidity. The matched starting-balance experiment below tests the backing rule.

## Deferred comparisons and state transitions

With opening balance 100 in every mode, the legitimate deferred request for 80 was admitted in all six modes when confirmation was disabled. Requiring confirmation in M1a/M1b/M3 first returned `ConfirmationRequired` with zero admissions and unchanged accounting. After explicit confirmation of 80 all three admitted 80 and repeated the same respective backing outcomes.

| Step | M0/M1a/M1b, unprotected | M2/M3/M4, protected |
|---|---|---|
| Admit 80 with applicable gates satisfied | `(100,80,0,100,0,0,0)` | `(100,80,80,20,0,0,0)` |
| Attempt withdrawal of 60 | Succeeded, `(40,80,0,40,0,0,0)` | `InsufficientAvailable`, unchanged |
| Report, then attempt settlement of 80 | `InsufficientAvailable`, unchanged, the commitment of 80 and reported status persisted | Succeeded, `(20,0,0,20,80,80,0)` |
| Deliver credited ETH | Zero credit. Cash 40 and `W=60` | Claim of 80 succeeded, `(20,0,0,20,80,0,80)`. Cash 20 and `W=0` |

The shortened tuples above are `(B,C,R,F,S,P,D)`. In the M3 claim trace the beneficiary's ETH balance increased by the transferred amount and the contract balance decreased from 100 to 20. Equivalent transfer assertions held for M2 and M4. In M1b, neither an unsuccessful settlement nor the preceding withdrawal changed the recorded obligation.

| Competing deferred requests from 100 | M0/M1a | M1b (cap 100) | M2/M3/M4 |
|---|---|---|---|
| 70 then 50 | Both admitted. `C=120, R=0, F=100` | 70 admitted. 50 returned `CapExceeded`. `C=70, R=0, F=100` | 70 admitted. 50 returned `InsufficientAvailable`. `C=R=70, F=30` |
| 50 then 70 | Both admitted. `C=120, R=0, F=100` | 50 admitted. 70 returned `CapExceeded`. `C=50, R=0, F=100` | 50 admitted. 70 returned `InsufficientAvailable`. `C=R=50, F=50` |

In both orderings `B=I=100`, `S=P=D=W=0` immediately after the attempts. The recorded order reflects processing order. Legal priority requires separate analysis.

| Additional case | Observed outcome |
|---|---|
| Partial settlement, suspension and replacement | Withdrawal of exactly 20 succeeded and new admission failed. The recorded order survived suspension, replacement, whitelist removal and gate revocation. Settlement of 30 then 50 gave `(50,50,50,0,30,30,0)` and `(0,0,0,0,80,80,0)`; the claim delivered 80 |
| Dispute | The principal's settlement/release and unauthorized resolution failed. The deadline left backing in place. Arbiter allocations of 30 and 20 and releases of 10 and 20 gave `(70,40,40,30,30,30,0)` with status Disputed and `(50,0,0,50,50,50,0)` with status Closed |
| Orion | Reserve 100 against 500, with `F=400`. Withdrawal of 450 failed. Settlement and claim left `(400,0,0,400,100,0,100)`. Confirmed 1,000 failed with `InsufficientAvailable`. After authorized release of the original 100, the fresh 120 proposal passed both gates and reserved 120 |
| Merchant and cash protection | No cross-beneficiary claim or privileged drain succeeded. Failed recipient and principal transfers rolled back. A retry with the original claim ID succeeded. The test callback was refused with `ReentrantCall`. A forced 100 wei surplus stayed excluded from capacity and remained after the credited ETH was delivered |
| M2 and M4 equivalence | The invariant compared operation outcomes, order records apart from the expected deployment-bound digest difference, beneficiary credits, and full ledger state. It reconciled `C` and `S` against all admitted orders, verified each merchant's credit and delivered amount, and observed the same financial behavior in both modes |

## Already-performed service positions

These observations represent an assumed service priced at 80. Actual performance, legal attribution, restitution, liability ceilings and creditor recovery are separate assumptions in the [legal scenario table](EXPECTED_RESULTS.md#already-performed-service-scenario).

| Ledger position | Observed `(B,C,R,F,S,P,D)` |
|---|---|
| Credited, before claim | `(20,0,0,20,80,80,0)` |
| Claimed and delivered | `(20,0,0,20,80,0,80)` |
| Reported with protected backing and unpaid | `(100,80,80,20,0,0,0)` |
| Reported against an unsecured commitment and unpaid | `(100,80,0,100,0,0,0)` |
| External order for 150, followed by an attempted in-account payment | `InsufficientAvailable`. Accounting stayed at `(100,0,0,100,0,0,0)` |

## Exploratory gas

`AdmissionGas` measures `gasleft()` immediately before and after the low-level admission call in the targeted tests. These are the first successful immediate admissions for 8 on fresh deployments after funding and acceptance. The samples include call overhead in that warmed harness and exclude deployment, encoding before the probe, acceptance, any approval, claim and transaction intrinsic gas.

| Mode | M0 | M1a | M1b | M2 | M3 | M4 |
|---|---:|---:|---:|---:|---:|---:|
| Measured call gas | 264,338 | 264,367 | 265,034 | 264,429 | 264,458 | 264,429 |

The measured financial transitions matched the predicted V2 scenarios. The main refinement from the abstract model is split allocation and delivery. The numerical claims about funds refer to the stated local custody, authorization and test-asset conditions. Production security, legal effect and funding adequacy require their own evaluation.
