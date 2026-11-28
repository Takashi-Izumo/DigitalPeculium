# V2.3 observed results

Executed on 28 November 2026 (JST), Linux x86-64. The funded transactions and transfers used a loopback-only local EVM and valueless ETH. See [EXPECTED_RESULTS_V23.md](EXPECTED_RESULTS_V23.md) for the predictions.

| Provenance | Value |
|---|---|
| Verified GitHub main base | `5d130c5dd2ee2317043ed74f079306ea7739bd00` |
| Local branch | `research/dp-v2-protocol` |
| Tested source, fixture and reproduction commit | `a062ea30f1c2a072f64d8e0bc57865102ce4a1e6` |
| Phase A / B / C checkpoints | `d0ecf5d` / `c6f696c` / `0b04c49` |
| Compiler | `0.8.24+commit.e11b9ed9.Linux.g++` |
| Toolchain | Foundry 1.5.1, commit `b0a9dd9ceda36f63e2326ce530c10e6916f4b8a2`, including Anvil and Cast |
| Configuration | Shanghai, Solidity via IR and optimizer runs 1 for V2.3 |
| Seed and stateful depth | `0x42`; 128 sequences at depth 64 |

## Compilation, deployment and test execution

- `forge build` and `forge build --sizes --skip test` succeeded. `forge test -vvv` ran 68 tests across 13 suites with **68 passed, zero failed and zero skipped**. This includes 40 V2.3 tests and 28 preserved V2 tests. The V2.3 fuzz case ran 256 inputs. Its stateful M2/M4 suite executed 8,192 handler calls with zero unexpected handler reverts and separately reconciled the order and lot records. The legacy stateful suite ran independently.
- `forge test --match-contract 'PhaseD(ApprovalMatrix|MatrixValidator)' -vvvv` produced the measured approval and structural results below. The logged row IDs and results were checked against the supplied inputs row by row. Reproduce operational scenarios with the named test IDs in the linked coverage file.
- `python3 script/deploy_v23_local.py` deployed all contracts with Shanghai's normal runtime and initcode bounds and an Anvil block gas limit of 30,000,000. Five factories and the protocol were deployed in six transactions. Calls to the protocol getters identified five attached modules with nonempty code. The sample allocated and delivered 8 wei, leaving 92 wei in its vault. The receiver balance check accounts for the claimant's gas fee.
- Intermediate failures included over-limit monolithic components and a vault factory split, a matrix harness that exceeded the per-test gas allowance, and a cumulative invoice regression caused by misplaced early loop exits after formatting. The matrix now runs in three nine-configuration batches. The corrected invoice registry traverses all 16 slots as needed, and the aggregate threshold is reasserted by X19/Y13. The intentional force-transfer fixtures emit the Solidity selfdestruct deprecation warning. Solidity source size and deployment were verified in Foundry and Anvil. The Remix UI itself was untested.

| Deployment or operation | Gas used in Anvil |
|---|---:|
| Protocol constructor with all five children | 24,633,223 |
| Configure mandate | 537,260 |
| Manual deposit | 272,092 |
| Propose | 467,026 |
| Accept terms | 92,362 |
| Execute immediate allocation | 512,973 |
| Claim one credit lot | 198,310 |

Gas includes transaction and calldata overhead on this Shanghai deployment, with each step sent separately. Policy setup and sample funding preceded the transaction. These figures are one reproducible fixture, whose calldata and state can affect gas. The deployment report records the remaining factory and setup costs. [Local receipts and bytecode sizes](results/v23-local-deployment.json)

| Contract | Runtime bytes | Initcode bytes |
|---|---:|---:|
| DPVaultFactoryV23 | 16,275 | 16,302 |
| DPSettlementFactoryV23 | 23,967 | 23,994 |
| DPPerformanceFactoryV23 | 22,228 | 22,255 |
| DPAmendmentFactoryV23 | 12,528 | 12,555 |
| DPGovernanceFactoryV23 | 24,466 | 24,493 |
| DPProtocolV23 | 24,183 | 27,163 |
| DPVaultV23 | 15,569 | 16,030 |
| DPGovernanceV23 | 23,106 | 24,105 |
| DPSettlementV23 | 23,199 | 23,742 |
| DPPerformanceV23 | 21,467 | 22,003 |
| DPAmendmentV23 | 11,995 | 12,303 |

## Financial and protocol observations

For the paired tests, table cells are observed allocations in wei. All nonzero allocations in these instant tests were delivered and verified by the recipient balance change. Opening funds were 200 for ordinary modes and 100 for protected modes. The applicable approval threshold was 10 and the M1b cap was 100.

| Fixed immediate requests | M0 | M1a | M1b | M2 | M3 | M4 |
|---|---:|---:|---:|---:|---:|---:|
| 20 × 8 | 160 | 160 | 96 | 96 | 96 | 96 |
| 1 × 40 | 40 | 0 | 0 | 40 | 0 | 40 |
| 15 × 10 | 150 | 150 | 100 | 100 | 100 | 100 |

- With opening cash 100 and an approved deferred order for 80, M1b withdrew 60 and could still record and approve an invoice for 80. Allocation reverted, preserving the 80 commitment, invoice Q and approval at B=40. M2/M3/M4 rejected the 60 withdrawal, allocated 80, and delivered 80 through claim.
- At full backing and gross/lifetime capacity, timely activation changed the class of the reservation to committed with the same total. At the exact explicit cutoff, an unactivated proposal expired rather than becoming active. The tested OptOut cutoffs were 999, 1,000, 1,099 and 1,100 on the fixture clock. Late notice, scoped hold, stale grant and competing refusal each prevented activation in the respective scenarios.
- Two invoices of 120 and 80 used Q=200. Allocating 30 left K=Q=170. Cancelling a separate 80 remainder freed Q while leaving K and cash backing intact. Correcting an invoice with released verification capacity required a new digest, new verification and any applicable new approval. Late formal objection blocked normal payment and retained the prior approval record. In the reverse ordering, an existing 60 credit survived a dispute of the remaining 90.
- With B=500, E=100 and G=30, reinvesting 80 and closing unused E gave B=580, E=0, P=20, Rc=30. A 12 award from G gave B=568, P=32 and Rc=18. Releasing 18 kept B=568. With a 550 balance cap, the PayFirst Sell received 50 internally and required actual claim of its principal lot for the excess. Timeout while an unclaimed principal lot was outstanding preserved the asset and withheld performance authorization.
- For a recovery that had been proposed and remained in its wait period, the old controller could still use its free funds and exercise otherwise-valid powers. Independently imposed holds blocked the scoped withdrawals. Execution of recovery preserved recorded invoice approvals and credits. An approved old invoice still paid after recovery, and a recovered controller could claim the principal's own lot. External lot ownership remained stable.
- The two-stage critical-boundary tests covered expired unactivated escrow, exclusive current-base amendments, protected-vs-unsecured capacity, invoice-held scopes and separate mock entitlement delivery. The on-chain evidence marks synthetic assertions. Real service delivery and legal consequences remain outside the measurement.

## Actual coverage

- **Approval configurations.** AP01–AP27 ran in both directions. There were 216 positive order, settlement and delivery executions. Each directional configuration used 9, 10, 11 and 9 with declared conflict. 54 directional timeout fixtures ran, including 36 activation expiries and 36 settlement reviews with missing explicit approval. The Sell runs included independent buyer confirmation.
- **Factorial classification.** All 7,776 structural rows were executed against the baseline configuration validator and matched the input. 2,208 rows were classified eligible and 5,568 reverted with the expected structural error. This is a test of configuration classification. A compatible row is still contingent on the individual mandate, evidence and financial checks.
- **Direct factorial replay.** 18 unique eligible rows were explicitly mapped to full operational executions. These are M3 Fixed PerformFirst in both directions with the nine applicable activation/settlement policy pairs and RejectOrExpire at both stages. The remaining 2,190 eligible rows were not replayed as matrix rows. Separate focused tests exercised other payment orders, prices, timeouts and modes. Exact mapped row IDs are in the result JSON.
- **Acceptance checks.** All 110 named case IDs, including X01–X24 and Y01–Y13, have passing targeted assertions. 86 are labelled representative and 24 partial with the missing variants stated. This is grouped assertion coverage. It does not certify every acceptance variant or technical or legal production readiness. The JSON links actual test functions to all 28 audit IDs and identifies partial coverage. [Acceptance and audit coverage](results/v23-coverage.json)

Implementation limits are recorded in the design, notably fixed milestone plans, the allowed PayFirst path, and outstanding bilateral and noninvoiced resolution variants. The measurable safeguards are operational and apply under the stated assumptions. [Design and remaining differences](DESIGN_V23.md)
