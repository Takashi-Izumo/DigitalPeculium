# Digital Peculium V2 design

## Roles and comparative modes

The deployment starts with zero accounted funds. The deployer is the immutable principal and administers one current agent. A principal may be a contract that can receive ETH. A beneficiary authenticates acceptance, reports performance, can dispute or voluntarily release its own commitment, and claims its own credit. An arbiter is an address designated in a deferred proposal and fixed at admission. It is distinct from the principal, agent and beneficiary of that proposal. Address separation is an administrative check. Selection, independence and legal authority depend on matters outside the account.

| ABI mode | Model | Individual confirmation | Fixed lifetime cap | Protected backing |
|---:|---|---|---|---|
| 0 | M0 ordinary account | None | None | No |
| 1 | M1a transaction policy | Configurable | None | No |
| 2 | M1b strengthened policy | Configurable | Positive `commitmentCap` | No |
| 3 | M2 Digital Peculium | None | None | Yes |
| 4 | M3 combined | Configurable | None | Yes |
| 5 | M4 conventional protected account | None | None | Yes |

The same roles, proposal format, gate authentication and deferred lifecycle apply in all modes. M2 and M4 have equivalent financial transitions for matched inputs. Deployment identity, mode getters and domain-bound digests distinguish their bookkeeping metadata. All modes check cash for an immediate allocation. M1b checks the fixed lifetime cap against `S + C + amount` before any admission. Settlement moves the same amount from `C` to `S`. Release of an unpaid amount restores capacity. Funding, withdrawal, delivery, day changes and mandate changes leave the cap and its consumption rule in force.

M1a, M1b and M3 support `None=0`, `AboveThreshold=1` (strictly greater), and `EveryOrder=2`. An enabled conflict flag adds a confirmation requirement when the proposal declares a conflict, even with `None`. The conflict input is supplied by the parties. Choose the policy and threshold independently of funding. For the other modes configure `None`, threshold 0 and `confirmConflicts=false`. A zero threshold in `AboveThreshold` requires confirmation for every positive amount.

## Accounting

| Symbol | Meaning |
|---|---|
| `B` | Accounted funded balance, including reserved funds and excluding allocated merchant credit |
| `C` | Sum of all outstanding deferred amounts |
| `R` | Protected portion of those amounts. `R=C` in M2/M3/M4 and `R=0` in M0/M1a/M1b |
| `F` | Available unreserved balance `B−R` |
| `I`, `W` | Cumulative deposits and principal withdrawals |
| `S`, `P`, `D` | Cumulative merchant allocations, total pending merchant credits, and cumulative ETH actually delivered |
| `cash`, `surplus` | Actual contract ETH balance and its excess over `B+P` |

The contract asserts `0≤R≤B`, `B=I−W−S`, `S=P+D`, `cash≥B+P`, and the cap where applicable. The remaining, allocated and released amounts of a touched order sum to its original amount. Only orders with zero remainder close. Aggregate changes apply the same deltas to the corresponding per-order records. The invariant handler enumerates orders and merchants to reconcile the aggregates. The principal's general assets `G` are outside this ledger. Funding is a principal-authorized native ETH transfer. Accidental or forced ETH shows up solely as surplus. The contract exposes no surplus recovery.

## Gates and replay

Mandate validity is inclusive at both endpoints. Configuration, effective changes to merchant or purpose permission and suspension toggles advance the version. Configuration preserves the current suspension status and the permission sets. A suspended mandate must be explicitly reactivated. Even reactivation issues a fresh version. Expiry, suspension and replacement apply to new admission. The order's version and recorded terms govern its later lifecycle.

The ABI fields of `Proposal`, in order, are:

```text
(bytes32 requestId, uint256 mandateVersion, address agent, address beneficiary,
 uint256 amount, bytes32 purpose, uint64 admissionDeadline, uint64 performanceDeadline,
 bytes32 liabilityTerms, address arbiter, uint8 payment, bool conflict)
```

`payment` is `Immediate=0` or `Deferred=1`. Immediate proposals use a zero performance deadline and the zero arbiter address. Deferred proposals specify a performance deadline at or after admission deadline and a distinct arbiter. IDs, amounts, purpose and liability terms must be nonzero. The agent and beneficiary must be distinct valid addresses for that proposal. The principal or contract itself cannot act in these roles.

The canonical key is `keccak256(abi.encode(keccak256("DigitalPeculium.Proposal.v1"), block.chainid, address(this), principal, RELEASE_RULE_VERSION, proposal))`. The contract checks the current agent, mandate version and validity, permissions, applicable principal approval, merchant acceptance, and cash or cap. Approval expires inclusively at its own timestamp, which cannot exceed the admission deadline. Merchant acceptance applies through the proposal's admission deadline unless withdrawn. The two credentials can be recorded independently of the current mandate. Admission evaluates both against the submitted terms and current mandate. The accepted digest, mandatory approval expiry if used, release version and beneficiary remain in the admitted record. The authenticated acceptance event and admitting transaction identify the supporting outer-gate record.

Only a successful admission consumes a request ID, permanently. A successful financial or order lifecycle operation consumes its own nonzero operation ID, globally for that deployment and across operation types. Gate edits set or clear evidence keyed by digest. Permission edits that do nothing keep the same version. A failed operation reverts accounting and ID consumption, including on a failing ETH transfer. Rejection selectors reflect the first failed check. Allocate unique IDs before sending transactions and observe a finalized outcome before issuing a fresh ID for the same intended action. Multiple versions of a pending estimate can hold separate evidence. Once admitted, a change to material terms requires a fresh request and authorized settlement or release of the original remainder.

## Release rule version 1

| Operation | Authorized actor and precondition | Effect |
|---|---|---|
| Immediate admission | Current agent with both applicable gates and sufficient `F) | Allocate the price to the beneficiary, decrease `B`, increase `S` and `P`, close the order |
| Deferred admission | Current agent with both gates and capacity under the mode | Start in `Reserved` with full positive remainder. Increase `C` and, if protected, `R` |
| Report performance | Recorded beneficiary, `Reserved` | Move to `PerformanceReported` with a nonzero evidence identifier. Emit `late=true` after the recorded deadline |
| Dispute | Principal or recorded beneficiary, `Reserved` or `PerformanceReported` | Move to `Disputed` with a nonzero evidence identifier |
| Settle | Principal, `PerformanceReported` | Allocate up to the remaining amount from `B`. Decrease `C` and any associated `R` by the same amount |
| Release | Recorded beneficiary, any order with a positive remainder | Forgo up to that amount. Decrease `C` and any associated `R`. The pool balance is unaffected |
| Resolve dispute | Recorded arbiter, `Disputed` | Atomically allocate and/or release a positive amount bounded by the remainder. A positive remainder stays disputed |
| Claim | Credited beneficiary | Deliver some or all of its credit to its calling address, decrease `P`, increase `D` |

All deferred debits and releases close at a zero remainder. An undisputed partial settlement leaves the order in `PerformanceReported`. A beneficiary's partial release leaves its existing status in force. Performance and dispute reports are single declarations through the lifecycle. Remaining evidence can be handled by parties outside the account. The performance deadline records lateness. Expiry alone neither releases funds nor pays a claim. The principal has no unilateral cancellation operation. In an unprotected mode an allocation larger than the funded pool reverts; the disputed or reported obligation remains recorded. A combined resolution with an unaffordable payment rolls back its release component as well.

Allocation is internal credit. ETH moves on `claim`. A beneficiary that rejects ETH retains its credit on failure and can retry with the same operation ID when it can receive ETH. A permanently unavailable beneficiary, recalcitrant principal or unavailable arbiter can leave credits or reservations locked. A principal that rejects ETH cannot complete a withdrawal. The code uses checks, effects, guarded external calls and checked integer arithmetic. Only claims and withdrawals call an external recipient. There is no administrative sweep, refund of delivered ETH, rollover, fee, insurance payment or bail-out mechanism.

## Public interface

All writes act on the current deployment. Addresses are authenticated by `msg.sender`. The generated ABI is available from `forge inspect DPManagerV2 abi`.

| Interface | Arguments and authority |
|---|---|
| `constructor(mode, commitmentCap)` | Deployer becomes principal. Provide a positive cap for M1b and zero elsewhere |
| `configureMandate(agent, startsAt, endsAt, confirmation, threshold, confirmConflicts)` | Principal. Timestamps are Unix seconds. Use threshold 0 unless `AboveThreshold` |
| `setMerchant(merchant, allowed)`, `setPurpose(purpose, allowed)` | Principal with a configured mandate |
| `suspend(suspended)` | Principal with a configured mandate |
| `approve(proposal, validUntil)`, `revokeApproval(proposalDigest)` | Principal records or clears a bound confirmation. Revocation can clear a consumed proposal's gate entry without altering its admitted order |
| `accept(proposal)`, `withdrawAcceptance(proposal)` | Proposal beneficiary records or clears its acceptance. The admitted order persists after a withdrawal of the gate record |
| `fund(operationId)` | Payable, principal only. `msg.value` is the positive deposit |
| `withdraw(operationId, amount)` | Principal only, up to `F`, to the principal address |
| `admit(proposal, operationId)` | Current agent after applicable gates and the relevant capacity checks |
| `reportPerformance(requestId, operationId, evidence)`, `raiseDispute(requestId, operationId, evidence)` | Roles and status in release table |
| `settle(requestId, operationId, amount)`, `release(requestId, operationId, amount)` | Principal and recorded beneficiary respectively, as described above |
| `resolveDispute(requestId, operationId, payment, releaseAmount)` | Designated arbiter for a disputed order |
| `claim(operationId, amount)` | Anyone with sufficient credit, to their own address |
| `digest(proposal)` | Returns the proposal key for the current chain and deployment |
| `order(requestId)` | Returns `proposalDigest, mandateVersion, beneficiary, arbiter, amount, remaining, allocated, released, performanceDeadline, requiredApprovalUntil, releaseRuleVersion, payment, status, performanceEvidence, disputeEvidence`. Status values are `None=0`, `Reserved=1`, `PerformanceReported=2`, `Disputed=3`, `Closed=4` |
| `accounting()`, `reserved()`, `available()` | Return `(B,C,R,F,I,W,S,P,D,cash,surplus)`, `R` and `F` respectively |
| `mandate()` | Returns `(agent,version,startsAt,endsAt,confirmation,threshold,confirmConflicts,suspended)` |
| `permittedMerchant(address)`, `permittedPurpose(bytes32)` | Current permission flags |
| `approvalUntil(bytes32)`, `accepted(bytes32)` | Gate entries keyed by digest. Zero expiry or false indicates absence. Check expiry, current mandate and request status separately |
| `operationUsed(bytes32)`, `credit(address)` | Whether an operation succeeded, and pending credit for an address |
| `principal()`, `mode()`, `commitmentCap()`, `protectedBacking()`, `policyMode()`, `RELEASE_RULE_VERSION()` | Deployment configuration and release version |

## Event fields

| Event | Fields in order |
|---|---|
| `MandateConfigured` | version, agent, startsAt, endsAt, confirmation, threshold, confirmConflicts |
| `MerchantPermission`, `PurposePermission` | version, merchant or purpose, allowed |
| `MandateSuspended` | version, suspended |
| `Approval`, `ApprovalRevoked` | Approval has proposalDigest, requestId, validUntil. Revocation has proposalDigest |
| `Acceptance` | proposalDigest, requestId, beneficiary, accepted |
| `Funded`, `Withdrawn` | operationId, amount |
| `Admitted` | requestId, operationId, beneficiary, proposalDigest, amount, payment, mandateVersion, requiredApprovalUntil |
| `PerformanceReported` | requestId, operationId, evidence, late |
| `Disputed` | requestId, operationId, raisedBy, evidence |
| `Allocation` | requestId, operationId, beneficiary, amount |
| `Released` | requestId, operationId, amount |
| `Resolved` | requestId, operationId, allocated, released |
| `Closed` | requestId, operationId |
| `Claimed` | operationId, beneficiary, amount actually delivered |

The indexed fields in Solidity support filtering by IDs, actors and versions. A lifecycle operation can emit multiple events with the same operation ID. In particular, `Allocation` is a credit event and `Claimed` records an ETH transfer. Failed transactions emit no persistent events. Test-only observation events capture accounting and revert selectors for both successful and unsuccessful operations.

## Mapping to the four propositions

| Proposition | Operational mapping and check |
|---|---|
| Preservation of backing | Admission and withdrawal spend at most `F`. Protected deferred admission moves available backing to `R`, and only authorized payment or release reduces it. Checked by competing orders, matched withdrawal and stateful aggregation |
| Cumulative settlement | The implementation starts at `B₀=0`. Deposits, withdrawals and allocations maintain `B=I−W−S` and hence `S≤I−W`. Claim bookkeeping adds `S=P+D`. Deposits can raise the cumulative amount available to spend |
| Conditional equivalence for immediate payment | With the same nonfinancial gates and confirmation, no refills, withdrawals or reservations, a liquid account with cap `K` and a protected account funded with `K` share remaining immediate capacity. The matched M1b/M3 test compares each decision and allocation and then delivers the credits. M2 and M4 share financial and lifecycle rules under matched conditions |
| Persistence under changes of mandate | The mandate's suspension, replacement, permission changes and evidence revocation leave previously recorded terms and credits in force. Settlement uses the admission record. Exact free-balance withdrawal and partial settlement exercise the rule |

## Relationship to the research

The earlier two-gate architecture, Nexus and Orion examples, coexistence with product liability and electronic personhood, and V1 Ethereum demonstrator are credited to Izumo's forthcoming chapter, *Rethinking Digital Peculium: Bridging the Gap between Product Liability and Electronic Personhood*, in *Social Robots and Ethical Design*. The final publication details are provisional. The verified V1 code has an owner sweep that moves ETH independently of the internal balances. Its reserve vault receives fees. V2 gives each protected deferred order its own backing and omits fees and the sweep. [Forthcoming chapter DOI](https://doi.org/10.1007/978-981-92-2516-3_8)

The taxi-repair proposal and Roman-law background draw on Izumo (2018) and Pagallo's digital peculium work. Izumo (2019) discussed valuation timing, stale balance observations and intervening withdrawals. The transaction-bound reservation here operationalizes that interval. Related questions about creditor protection, funding and institutional plurality remain open, including work by Weng et al., Mındız, Heine and Quintavalla, Biaggini and Fiocchi Malaspina, Shiho, and Niikawa. The historical analogy concerns allocation of resources and carries ethical limits on what can be inferred about status or responsibility. [Izumo 2018](https://doi.org/10.21552/delphi/2018/1/8) · [Izumo 2019](https://asahi-u.repo.nii.ac.jp/record/10878/files/joken28_116_2019.pdf) · [Pagallo](https://link.springer.com/book/10.1007/978-94-007-6564-1)

ELI's 2025 consumer-assistant model rules, UNCITRAL's 2024 Model Law on Automated Contracting, and the European Commission's Digital Fairness Act proposal provide context for automated contracting research. The policy mode models only confirmation and, in M1b, a lifetime commitment cap. The documentation makes no clause-level inference about applicability. [ELI model rules](https://www.europeanlawinstitute.eu/fileadmin/user_upload/p_eli/Projects/Algorithmic_Contracts/Guiding_Principles_and_Model_Rules_on_Digital_Assistants_for_Consumer_Contracts.pdf) · [UNCITRAL Model Law](https://uncitral.un.org/en/mlac) · [Commission proposal page](https://commission.europa.eu/law/law-topic/consumer-protection-law/digital-fairness-act_en)

## Refinements and scope limits

The v0.3 abstract transitions assume transfer on settlement and allow a nonzero opening balance. V2 starts empty, uses explicit funding for each experimental opening balance and introduces `P` and `D` for pull payments. The worked v0.3 immediate tables display five modes. V2 executes the conventional M4 comparator as a sixth mode. The paper allows framework acceptance, while this implementation authenticates acceptance individually for each digest. Bounded versioned framework consent, a deadline-related external release process, and beneficiary recovery when a receiving address becomes unusable are follow-up design decisions. An atomic, cross-request amendment would need separately specified protections.

Purpose identifiers, terms digests and evidence hashes refer to synthetic or externally disclosed material. A hash is an identifier and supplies no confidentiality guarantee for low-entropy text. Transaction calldata and events disclose the addresses, amounts and identifiers to observers. Keep personal or sensitive details out of on-chain inputs. Off-chain facts and legal assumptions (`J_t)) such as actual service delivery, attribution, contract validity, restitution, a manufacturer's liability, value-based liability caps, asset-limited recourse, insolvency priority and mandatory protection remain outside the model. Courts and other legally required release or freeze instructions are outside the prototype's transitions. The model's protection concerns how the account allocates particular funds.
