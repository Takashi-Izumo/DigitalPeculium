# V2.3 design

Digital Peculium models a principal's prefunded account and voluntary transaction controls. Its research questions concern admission, custody, reliance and settlement. The earlier V1/V2 experiments remain in the repository. The protocol uses synthetic purpose, terms and evidence hashes. Authority to change a record or move test ETH is a protocol fact. Legal attribution, recovery priority, asset partitioning, limitation of liability, external restitution and actual performance each require independent evidence.

## Components and trust

`DPProtocolV23` owns the order records and is the single registry for successful operation IDs. The constructor binds six fixed components. All production code is in one import-free Solidity file. Factories make routine Shanghai deployment possible under the EIP-170 and EIP-3860 limits.

| Component | Owns |
|---|---|
| `DPGovernanceV23` | Principal controller, versioned grants and role snapshots, allowlists, hold IDs and delayed recovery |
| `DPVaultV23` | All ETH, physical ledger, epoch counters, funding plans and individually claimable lots |
| `DPSettlementV23` | Invoices, Q, cumulative approval, rejection, regular allocation and partial dispute resolution |
| `DPPerformanceV23` | Verification and mock entitlements, performance timeouts, price and lifecycle closure, security disputes |
| `DPAmendmentV23` | One live price change per order, mutual acceptance and uncommitted additional seller escrow |
| `DPTimelineV23` | Immutable agreement schedule registry, order anchors and window calculations |

A valid instance uses the factories from this source. Counterparties inspecting another deployment must verify its bytecode and module addresses before relying on it. An instance created with different factory code can have different trust properties. The immutable addresses can be read after deployment. The settlement review, performance security and protocol price entry points delegate selected methods to implementations created by their respective factories. The targets are immutable. Each facade and its implementation inherit the same storage layout. Calls preserve the original sender and operate on the facade storage. Factories deploy these implementations once, keeping the per-order protocol constructor under the block gas limit. Only the vault pays out ETH. Its reentrancy flag also blocks writes from callbacks into the protocol and its other modules. Inter-component transfer methods authenticate the caller address. Events plus public getters reconstruct the ledger without including personal data. IDs and held records remain deployment scoped. A callback can inspect views during a payment, when the vault also reflects the CEI balance effects.

## Admission and expiry

A mandate snapshots the agent, the two direction-specific approval rules, the settlement rule, caps and independent actors. The controller controls policy and permissions. Each effective write to the permission list or pause state advances the grant version. The order digest binds chain, protocol address, principal ID, order ID, revision, normalized terms, fixed stage plan and policy version. The original counterparty authenticates the exact digest. For Sell, the buyer also deposits the complete price cap into escrow for that proposal. An allowed merchant or buyer still needs to accept the actual terms.

After acceptance, anyone can prepare the exact proposal. For Buy, every mode charges gross capacity and records a provisional commitment. Protected modes also earmark the full price. Sell reserves agreed security from B, with buyer escrow held separately. Immediate activation moves the provisional amount into the committed class within the same transaction. Explicit or OptOut preparation counts pending exposure and orders. The wait limit is finite. On activation, an already booked reservation changes class, even if F and all applicable caps are exhausted. Activation makes no second gross charge.

For Explicit, the controller can combine approval and activation. With a timed agreement it can also approve before the approval deadline and activate in a separate execution window. Required and triggered Conditional use that branch. OptOut is an independently authorized process with notice by a fixed verifier, a full elapsed objection period, and a finite activation interval `[objectionDeadline, latestActivationAt)`. The controller can refuse a prepared OptOut order before its final activation cutoff. The counterparty can withdraw while the proposal is unactivated. Time-based operations need a caller. Expiry or withdrawal of assent terminates a qualifying unactivated order and returns its escrow to a credit belonging to the original buyer. Explicit review can retain the reserve only until the prescribed review cutoff or for as long as an independent hold applies. An order in pre-activation review can expire after clearance. Its held records create no authority to perform, allocate or activate. A pre-activation assertion is an evidence event only.

## Agreed transaction clocks

| Window | Trigger in a timed agreement |
|---|---|
| Counterparty acceptance | Valid proposal |
| Preparation and presentation of approval request | Counterparty acceptance |
| Activation approval or latest valid OptOut notice | Preparation |
| Objection | Verifier's authenticated notice |
| Activation execution | Explicit approval or end of valid OptOut objection period |
| First performance | Activation, or full actual receipt for PayFirst |
| Later stage | Authenticated completion of the preceding stage |
| Invoice submission | Individual verification for partial deliveries or stage completion for a zero final invoice. Prepayment and conditional exchange submission start at activation and the stage trigger respectively. |
| Settlement approval | Valid invoice submission |
| Settlement and exchange execution | Last required authorization condition. This can include verified OptOut notice and objection expiry, explicit approval or buyer confirmation. |
| Warranty | Authenticated final stage completion |

A fixed ceiling is optional. A window is feasible only if the full agreed duration fits from the applicable trigger. A staged exchange must also fit under the current stage's performance deadline. Preparation and activation recheck available time, with later checks at notice, performance, invoicing and execution. Early expiry of a provisional order and expiry of committed rights use different state transitions. A timed approved invoice whose execution window expires enters review, preserving its outstanding backing. A fixed PayFirst deadline can also trigger review while receipt is still pending. An already issued credit remains claimable under its existing lot and hold rules. Historical deadline tuples can be enabled deliberately for the old comparison fixtures.

## Performance, invoice and closure

- PayFirst requires receipt of the agreed payable amount before performance starts. For Buy and PrincipalCredit this is the order's lot-specific ETH delivery. ReinvestDP counts the amount actually added to B as internal receipt. An excess allocated to principal credit must still be claimed. A delay in that claim leaves the amount funded and prevents performance from starting. In a timed order, full receipt starts the clock even after a long claim delay, subject to an agreed fixed ceiling.
- PerformFirst and Milestone use giver declarations and either a named verifier or both parties' confirmation. Milestone plans have up to 16 immutable stages. A partial verification provides invoice capacity. A later stage starts only after the prior stage receives a distinct completion attestation under the agreed verification method. Stage completion requires evidence of verified delivery but can occur below the monetary cap.
- AtomicExchange registers a claim on an exact mock entitlement before performance. The entitlement is unique and bound to an agreed stage cap and the fixed parties. The acquisition for a Buy is in the protocol's name, so a change of controller cannot substitute the recipient. An eligible exchange transfers only the mock entitlement and allocates price credit in the same transaction. Ordinary settlement, timeouts and a disputed-price award cannot allocate the exchange price alone. The dedicated exchange requires performance to remain open for both entitlement booking and transfer. A successful exchange records stage completion in the same transaction. Its execution must fit both the exchange window and the stage deadline. A valid OptOut authorization is available only after the notice cutoff. When performance terminates, the giver can cancel an open conditional invoice, or anyone can send it to review under the existing timeout rule. Earlier credits remain claimable under their lot rules.

`K = authorizedPrice − priceAllocated − priceReleased`. `Q` totals open, approved, review and disputed invoice remainders. A new invoice uses at most `K-Q`, and stage and verification amounts provide independent limits. Only 16 invoices may be live at once. The final flag constrains additional claims. A zero final invoice alone moves no assets. A correction cancels an unused invoice remainder, restores its Q and keeps K. Reuse of that source delivery needs verification bound to the replacement invoice and evidence. Existing allocations stay in force.

Conditional settlement checks the invoice amount and the sum of allocated and live invoices within the order. When a later invoice increases the requirement, any earlier live invoice that now requires approval is marked accordingly. A timely explicit approval survives by the same invoice digest. A later valid rejection of an unallocated remainder freezes its ordinary allocation while preserving the previous approval record and any credits. Failed attempts leave operation IDs available. In a timely invoice dispute, the original arbiter serves until the agreed fallback delay elapses. A qualified fallback reviewer acts after that delay. Ordinary timeouts retain an unresolved claim or execute an already authorized ordinary allocation. Time itself creates neither a payment nor a forfeiture.

A performance dispute freezes ordinary invoicing and price allocation for the whole order. This includes ordinary timeout allocation and atomic exchange. Independent orders and allocated credit lots remain available. The recorded arbiter or fallback reviewer can allocate or release an amount from a live invoice or the uninvoiced remainder. AtomicExchange permits only an authorized release of disputed price through these resolution paths. Termination preserves the freeze. A resolver can close the freeze after all outstanding price has been disposed of. A late invoice review permits authorized resolution of uninvoiced price and preserves the recorded balance until resolution.

Price closure, performance completion or termination, security release and order closure remain separate. Price release requires an unused remainder with no live invoice and evidence of the agreed price closure or both parties' assent. PayFirst can close its price before performance when payment was completed or the agreed unused prepayment is lawfully ended. Separate assent or review terminates a performance obligation. Sell security can be held during warranty after price closure. The buyer's express release, the designated verifier's warranty-end check, or a duly recorded dispute resolution can change G. Credits persist after overall closure.

## Custody and conservation

`B, V, E, P` are the exclusive accounted custodial subdivisions. Buy provisional and committed amounts are `Cp, Cc`. `Rp, Rc` contain the cash-backed Buy parts and the applicable Sell G. Protected Buy decrements B, Rc and Cc together on allocation. Unsecured deferred Buy decrements B and Cc together only when the free cash is sufficient. Sell reduces only that order's escrow on price allocation. It either credits the principal or adds the approved income to B. Excess revenue above policy limits receives its own principal lot. A G award debits B and Rc and credits the buyer. G release changes Rc and leaves B alone. Pending, active and additional amendment escrow are identifiable per order and revision.

```text
F = B - Rp - Rc
B = I + T + Y - W - SB
B + V + E + P = externalIn - externalOut
vaultETH = B + V + E + P + surplus
```

Here I is manual pool input, T is V-to-B transfer, Y is reinvested price, W is free-B withdrawal, SB includes Buy prices and G awards, SBuy counts only Buy prices, and D is actual delivery of lots. The external totals include all real ETH movements. T and Y are internal transfers. A forced transfer creates surplus and cannot increase F. Under M1b, the operative remaining lifetime capacity uses `SBuy+Cp+Cc`; the controller can explicitly apply the same cap in a protected experiment. A fixed epoch counts external contributions, introduction into B, revenue and gross admission separately. Authorized reductions of liability do not restore gross admission history. Replacing the funding plan cannot reset the clock or the one-execution marker. BalanceTriggered uses a strict F threshold and targets B. Scheduling can spend only V, with no bank reference and no catch-up for missed epochs.

## Holds and controller recovery

Every hold has a unique ID and target. Effective holds are the OR of all still active IDs at the scope. Order holds preserve unactivated or confirmed assets of one order. Invoice holds govern that invoice. CreditLot holds govern that lot alone. FreeDP holds stop withdrawals and new use of F, including an unsecured allocation. Settling a reserved order remains possible under a FreeDP hold alone. FundingVault and NewBusiness holds cover their named operations. Neither a claim on another lot nor changing a mandate clears a hold.

A pending recovery nomination excludes the candidate from agent, independent policy, counterparty and performer roles. This applies from nomination until cancellation or execution, including after withdrawal of acceptance. A prior merchant permission gives no authority to use the candidate as a counterparty during the nomination. The current controller retains ordinary clean-scope powers while recovery is pending. Independent holds can stop scoped writes. Once recovered, only the new controller has controller privileges; the protocol pauses new business and scheduled funding until explicitly restarted. Existing approvals, E, G, reservations and merchant lots remain. Principal lots stay tied to the same principal. Existing Sell reporting can be assigned again without changing order economics. Lack of the beneficiary, verifier, independent resolver or recovery key can still stall progress.

## Remaining differences and risks

- Active amendments cover the price on eligible nonstaged orders. Schedules cannot be replaced by a price amendment. Timed PayFirst and staged orders have fixed schedules and use review or termination if ordinary transitions become impossible. The initial milestone and mock exchange plans are fixed. Pending replacements use withdrawal or expiry followed by a new offer, with their own consent and escrow. A PayFirst flow uses the accepted payable price; a separate post-performance true-up schedule is outside this implementation.
- An undisputed invoice correction requires fresh evidence confirmation as described above. Disputed-invoice payment and release use an authorized invoice resolution. Separate bilateral closure is available for unused price and performance. Uninvoiced resolution is limited to a performance dispute or late invoice review. A separate bilateral signature path for disputed-invoice settlement is outside this implementation. No general pre-activation forced payout exists.
- Arbitration and recovery are bounded address-based roles. Their conduct and the truth of evidence are outside the EVM. Reviewing phase coverage is necessary before interpreting any unexecuted combination. This is a local research prototype.
- Individual approval applies per order. The intra-order cumulative invoice check can tighten an earlier approval decision. Repeating separate small orders can avoid an individual threshold if other configured caps allow. A hold or review policy can also delay valid claims.

## Four research propositions

| Proposition | V2.3 mapping |
|---|---|
| Preservation of backing | Physical custody covers Rp and Rc. Verified expiry cleans up the provisional commitment. Active amounts and individually allocated credit remain protected through a mandate update. |
| Cumulative settlement | Pool conservation includes T and Y in addition to manual I. Deposits, scheduled replenishment and reinvestment can raise lifetime available spend, subject to enabled caps. Delivery D is measured separately from allocation. |
| Conditional equivalence for immediate payment | The six-mode fixed-price comparison retains the original conditions. A matched liquid M1b and protected mode can have the same spending capacity under equal caps or backing without interleaved funding changes. M2/M4 share all operational rules for matched inputs. |
| Persistence after change of mandate | Active orders and approvals retain their admission policy. Unactivated orders under a stale grant cannot activate and have a cleanup route. A revised price increase needs current permission and atomic new coverage. |
