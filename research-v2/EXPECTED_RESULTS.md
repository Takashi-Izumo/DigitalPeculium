# Analytical predictions

All amounts are integer wei in a local EVM. The following tables specify expected results before execution. [RESULTS.md](RESULTS.md) records observed results. State shorthand throughout this file is `(B,C,R,F,S,P,D)`; the other counters are defined in [DESIGN.md](DESIGN.md).

## Immediate allocation

Each row starts from fresh deployments. Opening balances are 200 in M0/M1a/M1b and 100 in M2/M3/M4. Where applicable the threshold is 10 with no exceptional approval and the lifetime cap is 100. Each proposal has valid merchant acceptance and satisfies the other mandate checks. No refills, fees or withdrawals occur. Before a claim, `P=S, D=0`. A successful claim of the full total changes this to `P=0, D=S`.

| Requests | M0 | M1a | M1b | M2 | M3 | M4 |
|---|---:|---:|---:|---:|---:|---:|
| 20 × 8 | 160 | 160 | 96 | 96 | 96 | 96 |
| 1 × 40 | 40 | 0 | 0 | 40 | 0 | 40 |
| 15 × 10 | 150 | 150 | 100 | 100 | 100 | 100 |

For 8 and 10 the M1b refusal is `CapExceeded`, while the exhausted protected modes return `InsufficientAvailable`. A 40 request without exceptional approval returns `ConfirmationRequired` in M1a/M1b/M3. Under matched confirmation and cap/pool 100, a liquid M1b deployment and M3 are predicted to accept the same eligible sequence of immediate requests until capacity is exhausted.

## Deferred comparisons with a matched balance

At opening 100, admit 80 with all applicable gate records. Compare M0/M1a/M1b against M2/M3/M4, and run M1a/M1b/M3 both with confirmation disabled and with authentic confirmation for 80.

| Action | Unprotected M0/M1a/M1b | Protected M2/M3/M4 |
|---|---|---|
| Admit deferred 80 | `(100,80,0,100,0,0,0)` | `(100,80,80,20,0,0,0)` |
| Principal attempts to withdraw 60 | Success, `(40,80,0,40,0,0,0)` | Rejected, state as after admission |
| Beneficiary reports and principal attempts to settle 80 | Rejected, same remaining 80 and cash 40 | Success, `(20,0,0,20,80,80,0)` |
| Beneficiary claims all credit | No credit available | `(20,0,0,20,80,0,80)`, cash 20 |

For competing deferred orders of 70 and 50, opening 100, M2/M3/M4 admit whichever comes first. M1b with cap 100 has the same admission decisions and carries no reservations. M0/M1a with confirmation disabled admit both unsecured orders, which gives `C=120, R=0`. The ordering establishes which proposal enters this ledger first.

## Lifecycle cases

| Scenario | Predicted states and decisions |
|---|---|
| Suspension and instalments on 80, opening 100 | Withdrawal of 20 succeeds. New admission fails. After the existing order reports, settle 30 then 50 to reach `(50,50,50,0,30,30,0)` and `(0,0,0,0,80,80,0)`. Claim 80 to reach `(0,0,0,0,80,0,80)` |
| Disputed 80, opening 100 | Principal cannot pay or release unilaterally. Deadline expiry preserves the reservation. Authorized payment 30 and release 10 give `(70,40,40,30,30,30,0)`. Payment 20 and release 20 give `(50,0,0,50,50,50,0)` and close |
| Orion repair 100, opening 500 | Reserve to reach `B=500, R=100, F=400`. Reject withdrawal of 450. Settlement gives `B=400, R=0, F=400`. Reject 1,000 despite confirmation and require fresh approval and acceptance for the revised 120. Release of the original 100 remains an authorized order operation |
| External order 150, opening 100 | Sending an off-account instruction leaves the ledger empty apart from the deposit. A later guarded attempt to pay 150 is rejected, leaving `(100,0,0,100,0,0,0)` |

## Already-performed service scenario

Hold opening funds at 100, stated performance and price at 80, and vary the recorded financial position. Actual service delivery and legal consequences are off-account assumptions.

| Position | Predicted technical state `(B,C,R,F,S,P,D)` |
|---|---|
| Credited, awaiting delivery | `(20,0,0,20,80,80,0)` |
| Credited and delivered | `(20,0,0,20,80,0,80)` |
| Reserved, performance reported, unpaid | `(100,80,80,20,0,0,0)` |
| Unsecured, performance reported, unpaid | `(100,80,0,100,0,0,0)` |

| Assumed off-account facts | Legal question for independent analysis |
|---|---|
| The service was consumed and 80 was delivered | Whether restitution or valuation of consumed services affects recovery |
| The service was consumed, with 80 credited or reserved under an authenticated record | How challenges to attribution or authority affect release or recourse under applicable law |
| The service was consumed on unsecured credit | Whether an enforceable claim arises and which assets or other remedies may be reached |
| The off-account instruction was for 150 | If the law attributes an enforceable obligation of 150, what recourse remains available after refusal of the monitored payment |
