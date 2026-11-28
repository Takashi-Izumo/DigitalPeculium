# V2.3 public API

Addresses below refer to a single deployment. The protocol's `vault()`, `governance()`, `settlement()`, `performanceModule()`, `amendments()` and `timeline()` getters locate the respective components. All amounts are integer wei and all times are Unix seconds. The client supplies a unique nonzero `op` on each write. Success consumes it across all components. A revert preserves its availability.

## Constructor and ABI tuples

Deploy the six factories from the same compiled file. Pass `false` to the `DPTimelineFactoryV23` constructor to require agreed schedules. The other five factories have no arguments. The `DPProtocolV23` constructor takes the following values in order.

```text
(mode:uint8, principalId:bytes32, authorities:address[3], delay:uint64, origin:uint64,
 duration:uint64, vaultFactory:address, settlementFactory:address, performanceFactory:address,
 amendmentFactory:address, governanceFactory:address, timelineFactory:address)
```

The authorities array is legal hold setter, alternate clearance authority, then independent recovery authority. The deployer is the first controller. Use distinct authorized addresses and a positive recovery delay and epoch duration. The protocol creates all six bound components during construction.

| Tuple | Fields in exact Solidity ABI order |
|---|---|
| `Policy` | agent, validFrom, validUntil, rules[3], roles, limits |
| `Rule` | mode, timeout, explicitTimeout, optOutEnabled, triggerConflict, triggerVariance, maxWait, objectionWindow, threshold, triggerPurpose |
| `Roles` | verifier, arbiter, fallbackReviewer, fallbackDelay |
| `Limits` | enabledCaps, caps[12], maxPendingDPExposure, maxOpenProposals, maxPendingOrders, maxPendingWait, maxProposalWait, allowedOptions |
| `Terms` | counterparty, direction, priceType, payment, revenue, verification, declaredConflict, buyerConfirmationRequired, earlyTermination, price, security, purpose, termsHash, dates |
| `Deadlines` | acceptBy, approveBy, objectionBy, activateBy, performBy, invoiceBy, settleBy, relativeSettlement, reviewUntil, warrantyUntil |
| `Schedule` | acceptance, request, activationApproval, activationObjection, activationExecution, review, performance, invoice, settlementApproval, settlementObjection, settlementExecution, exchangeExecution, warranty, latestActivation, latestPerformance, latestInvoice, latestSettlement, latestExchange |
| `StageTerms` | cap, performBy, invoiceBy, exchangeId |
| `Plan` | mode, start, end, interval, perEpoch, totalLimit, thresholdFree, targetPool |
| `Submission` | orderId, invoiceId, deliverable, stage, amount, evidence, finalInvoice |

Rules are ordered Buy activation, Sell activation, settlement. The option mask uses bit 0/1 for direction, 2/3 for price, 4–7 for payment order and 8/9 for revenue. `1023` allows all supported options. Every enabled cap uses the value in its corresponding position, including zero. Disabled caps ignore their numerical value. Index order is Buy, SellPrice, SellSecurity, Lifetime, GrossEpoch, ExternalTotal, ExternalEpoch, IntoPoolTotal, IntoPoolEpoch, Balance, RevenueTotal, RevenueEpoch. M1b requires the Lifetime bit.

| Enum | Ordinal values starting from zero |
|---|---|
| Mode | M0, M1a, M1b, M2, M3, M4 |
| Direction | Buy, Sell |
| ApprovalPolicy | None, Conditional, Required |
| TimeoutPolicy | RejectOrExpire, AutoAuthorize, ReferToReviewer |
| PriceType | Fixed, CappedEstimate |
| PaymentOrder | PayFirst, PerformFirst, AtomicExchange, Milestone |
| OrderStatus | None, Proposed, Accepted, PendingApproval, PreActivationReview, Active, InProgress, AwaitingSettlement, Disputed, Closed, Expired, Rejected |
| AuthorizationKind | Immediate, Explicit, OptOut |
| PriceState | Open, Closed |
| PerformanceState | NotPermitted, Permitted, InProgress, Completed, Terminated |
| SecurityState | NotApplicable, Open, Closed |
| InvoiceState | Open, Approved, Review, Disputed, Allocated, Cancelled |
| HoldScope | NewBusiness, Order, Invoice, CreditLot, FreeDP, FundingVault |
| CreditKind | BuyPrice, SellerRevenue, BuyerRefund, SellerSecurityAward |
| RevenueRoute | ReinvestDP, PrincipalCredit |
| VerificationType | NamedVerifier, MutualConfirmation, AtomicTestDelivery |
| FundingMode | Manual, Periodic, BalanceTriggered |

After activation, use separate price, performance, security and invoice getters for live permissions; the core order status remains Active until overall closure. Other aggregate enum slots are retained for representation compatibility.

## Governance and custody

| Method | Caller and effect |
|---|---|
| `configureMandate(policy,op)` | Controller. Versioned normalized policy with bounded periods, role separation and positive pending caps. |
| `setMerchant(merchant,allowed,op)`, `setPurpose(purpose,allowed,op)` | Controller. Update permissions and advance the mandate. |
| `pauseNewBusiness(stop,op)` | Controller, or designated legal authority for stopping. Existing orders and lots remain. |
| `setLegalHold(id,scope,target,reason,op)` | Legal authority. Order and invoice targets are their IDs. CreditLot target is the lot number cast to bytes32. Global scopes use zero. |
| `clearLegalHold(id,reason,op)` | Original setter or alternate clearance authority. Clears only the named hold. |
| `proposeControllerRecovery(candidate,evidence,op)` | Recovery authority. Returns a nonce-bound digest for a distinct eligible candidate. The pending nomination reserves the candidate for recovery and excludes conflicting participant roles until cancellation or execution. |
| `acceptControllerRecovery(digest,accept,op)` | Candidate. Records or withdraws acceptance. Withdrawing acceptance leaves the nomination pending. |
| `cancelControllerRecovery(digest,op)`, `executeControllerRecovery(digest,op)` | Recovery authority cancels. Anyone may execute after valid acceptance and delay. |
| `assignExistingPerformer(id,actor,evidence,op)` | Current controller. Existing Sell performer assignment without changing terms. |
| `fundManual(op)`, `fundScheduleVault(op)` | Controller, payable. Increase B or V respectively. Caps apply to the appropriate gross counter. |
| `configureFundingPlan(plan,op)`, `pauseFunding(stop,op)` | Controller. Change plan or scheduled funding status without resetting any counters. |
| `executeFunding(op)` | Anyone at an eligible fixed epoch with valid funding authority and sufficient V. Returns amount introduced into B. |
| `withdrawFree(amount,to,op)`, `withdrawScheduleVault(amount,to,op)` | Controller. Free B or paused V, subject to scoped holds. |
| `claim(lotId,amount,to,op)` | Lot beneficiary, or the current controller for a principal lot. Sends positive ETH up to that lot's outstanding amount. A failed send reverts all effects. |

## Agreed schedule

On the timeline, call `registerSchedule(agreementHash,schedule)` and compute the returned `keccak256(abi.encode(agreementHash,schedule))` or read it from `ScheduleRegistered`. Put it in `Terms.termsHash` and set all ten `Terms.dates` fields to zero. The registration is content-addressed and anyone can publish the same agreement data. The order digest binds that hash and the complete stage plan. The named counterparty accepts that digest. Use `getSchedule(termsHash)` to display the agreement before acceptance.

Durations are seconds. `latestActivation`, `latestPerformance`, `latestInvoice`, `latestSettlement` and `latestExchange` are optional absolute ceilings. Zero disables a ceiling. A ceiling must leave the agreed duration available from the applicable trigger. A timed `StageTerms.performBy` or `invoiceBy` supplies a per-stage duration with zero inheriting the schedule. Use a positive value for applicable periods. Objection durations must meet the corresponding mandate minimum when OptOut applies. The mandate also bounds the time allowed to obtain approvals.

Read `activationTiming(id)` on the timeline. It also exposes `proposedAt`, `acceptedAt`, `activatedAt`, `performanceDeadline(id,stage)`, `invoiceDeadline(id,stage,delivery)` and `warrantyDeadline(id,termsHash)`. Use a zero delivery ID for the stage-completion or pre-delivery deadline. A computed deadline of 0 indicates a pending triggering event. A value of 1 indicates that the minimum period cannot fit under a ceiling. The upper endpoint of an ordinary time window is exclusive.

For historical fixtures, deploy the timeline factory with `true` to also admit legacy date tuples. In a legacy proposal set exactly one of `settleBy` and `relativeSettlement` to a positive value. This reproduces the historical calendar model and its cutoffs.

## Admission and revisions

| Method | Caller and effect |
|---|---|
| `propose(id,terms,plan,op)` | Current agent. Returns chain- and version-bound digest. Ordinary single-stage orders pass an empty plan. An AtomicExchange or Milestone uses 1–16 agreed stages. |
| `acceptTerms(id,digest,op)` | Named counterparty while terms are current and before the acceptance cutoff. |
| `depositBuyerEscrow(id,digest,op)` | Sell buyer, payable. Accepted and unprepared order only. May fund in instalments up to the agreed price. |
| `prepare(id,digest,op)` | Anyone with the exact accepted proposal before the agreed request cutoff and the relevant grant cutoffs. Books backing and enters pending state or immediately activates. |
| `approveAndActivate(id,digest,op)` | Controller. Timely approval and commitment conversion in one transaction. |
| `approveActivation(id,digest,op)`, `executeApprovedActivation(id,digest,op)` | Timed agreements. The controller approves before the approval cutoff. Anyone can activate the exact approved order during its execution window. |
| `attestActivationNotice(id,digest,evidence,op)` | Recorded verifier. Records timely notice for an OptOut proposal. |
| `processActivationTimeout(id,op)` | Anyone. Processes valid OptOut, ordinary expiry or pre-activation review under the fixed terms. |
| `cleanupPending(id,op)` | Anyone. Same eligible unactivated expiry/refund route without activating the order. This handles refund of partial Sell escrow. |
| `rejectActivation(id,digest,op)`, `withdrawPendingAcceptance(id,digest,op)` | Controller and named counterparty respectively. The former has a time cutoff. These govern unactivated orders. |
| `recordPreActivationClaim(id,evidence,op)` | Controller or counterparty. Records an unactivated evidence reference alone. |
| `executeImmediate(id,digest,op)` | Current agent. Fixed Buy PayFirst comparison with Immediate in both rules. Preparation and full allocation are atomic. |
| `proposeAmendment(id,baseRevision,baseDigest,newPrice,termsHash,deadline,op)` | Current agent or controller. One nonstaged Active price change. Returns amendment digest. |
| `acceptAmendment(id,digest,op)`, `depositAmendmentEscrow(id,digest,op)` | Counterparty. A Sell buyer can separately fund the additional amount for the accepted revision. |
| `approveAndApplyAmendment(id,digest,op)`, `applyAmendment(id,digest,op)` | Controller approval with application, or anyone for an otherwise Immediate increase. Checks current permissions, base version/digest, Q, caps and new funds in one transaction. |
| `withdrawAmendment(id,digest,op)`, `expireAmendment(id,digest,op)` | Named counterparty or controller can withdraw. Anyone can expire after the cutoff or grant/base invalidation. Refund affects the pending order revision alone. |

## Performance, invoice, closure

| Method | Caller and effect |
|---|---|
| `startPerformance(id,stage,op)`, `reportPerformance(id,stage,deliverable,amount,evidence,op)` | Buy seller or authorized Sell performer. Active, correct sequence and before performBy. Stage 0 for nonstaged orders. |
| `confirmPerformance(deliverable,evidence,op)` | Named verifier or both parties under recorded verification rule. Confirms this delivery and its invoicable amount. |
| `completeStage(id,stage,evidence,op)` | Named verifier or matching assent from both parties. Confirms an agreed stage after at least one verified delivery. The amount can be below the cap. A successful mock exchange completes its stage directly. |
| `confirmInvoiceCorrection(deliverable,replacement,evidence,op)` | Same verification authority. Records replacement-specific approval of evidence after invoice cancellation. |
| `submitInvoice(id,invoiceId,deliverable,stage,amount,evidence,finalInvoice,op)` | Giver, in scope and before invoice cutoff. A PayFirst or zero final invoice uses a zero delivery ID. Returns digest. |
| `registerMockEntitlement(id,op)` | Mock owner, optionally the controller for an asset attributed to the protocol. |
| `submitConditionalExchangeInvoice(submission,op)`, `executeAtomicExchange(id,digest,op)` | Giver submits the agreed stage and entitlement while performance remains open. Anyone may execute after the full gate checks, which include the same performance-state rule. Delivery and allocation occur in the same transaction. |
| `approveSettlement(id,digest,op)`, `approveAndSettle(id,digest,amount,op)` | Controller before the explicit deadline. The combined function is for ordinary invoices. |
| `attestSettlementNotice(id,digest,evidence,op)`, `confirmBuyerPayment(id,digest,op)` | Recorded verifier and named buyer respectively, within the allowed window. |
| `settle(id,amount,op)`, `finalize(id,amount,op)` | Controller and any eligible caller respectively. Pay from the authorized ordinary invoice remainder. |
| `processSettlementTimeout(id,op)`, `processInvoiceTimeout(id,op)`, `processPerformanceTimeout(id,op)` | Anyone. An expired timed execution enters review. The legacy timeout may allocate a duly authorized ordinary invoice when its independent conditions still permit it. |
| `processDeliveryInvoiceTimeout(delivery,op)` | Anyone. Sends the outstanding part of a timed verified delivery to invoice review after its submission period. |
| `recordLateEvidence(id,evidence,op)` | Giver after performBy. Records evidence without enabling ordinary allocation. |
| `rejectSettlement(id,digest,reason,op)`, `raiseDispute(id,reason,op)` | Controller or either party respectively. Mark the identified invoice remainder disputed, including after timely approval. |
| `resolveDispute(id,payment,released,evidence,op)` | Recorded arbiter until the fallback date, fallback reviewer thereafter. Bounded by the invoice remainder and available during invoice review or an order performance dispute. |
| `resolveUninvoicedPrice(id,payment,released,evidence,op)` | Applicable resolver during performance dispute or late invoice review. Can allocate or release from `K-Q`. A conditional exchange permits release only. |
| `cancelInvoice(id,digest,op)` | Giver. Cancels ordinary pending capacity once. Correction uses a new ID and, if reusing the delivery, fresh verification. |
| `raisePerformanceDispute(id,evidence,op)`, `raiseSecurityDispute(id,evidence,op)` | Party. A performance dispute suspends ordinary invoicing and allocation for that order. A security dispute applies to warranty security. |
| `clearResolvedPerformanceDispute(id,evidence,op)` | Applicable resolver after the remaining price reaches zero. Records explicit conclusion of the monetary freeze. |
| `attestSecurityRelease(id,amount,evidence,op)`, `releaseSellerSecurity(id,amount,evidence,op)` | Buyer assent or verifier after warranty, then permissionless release. |
| `resolveSellerSecurity(id,award,released,evidence,op)` | Applicable resolver. Decreases G. Awards become buyer lots; releases keep B. |
| `assentClosure(id,terminate,evidence,op)` | Party or recorded verifier. Binds closure to current state and evidence. |
| `closePrice(id,evidence,op)`, `completePerformance(id,op)`, `terminatePerformance(id,evidence,op)`, `closeOrder(id,op)` | Execute independently after respective conditions. Termination uses matching assent or the applicable resolver. Overall closure leaves payable lots in force. |

## Observation, common failures and event evidence

Read `accounting()` on the vault for the `Ledger` tuple followed by F and surplus. Other indexed reads include `getOrder`, `getStage`, `stageCount`, `getPolicy`, `ruleAt`, `rolesAt`, `getHold`, `recovery`, `getFundingPlan`, `fundingByEpoch`, `grossInEpoch`, `getCreditLot`, `getInvoice`, `getOpenInvoices`, `getDelivery`, `getAmendment`, `Q`, `stageBooked`, `performanceState`, `paymentDelivered` and `operationUsed`. Additional getters expose their named scalar or record. The exact signatures, field types, event field indices and restricted module methods are exported by Forge from the source.

```sh
forge inspect DPProtocolV23 abi --json
forge inspect DPGovernanceV23 abi --json
forge inspect DPVaultV23 abi --json
forge inspect DPSettlementV23 abi --json
forge inspect DPPerformanceV23 abi --json
forge inspect DPAmendmentV23 abi --json
forge inspect DPTimelineV23 abi --json
```

`Unauthorized` indicates a missing actor qualification. `InvalidInput` and `InvalidState` identify invalid terms and transition predicates. `Capacity` covers a cap, ledger or invoice limit. `StaleTerms`, `Deadline`, `Held`, `Replayed`, `TransferFailed` and `Reentrancy` are distinct checks. `InfeasibleWindow` identifies a schedule that cannot accommodate the applicable agreed duration. The first failed check determines which selector the client sees.

`TermsProposed`, `TermsAccepted`, `Reserved`, `ActivationApproved`, `Activated`, `Expired` and `BuyerEscrowDeposited` expose order ID, timing, version, amounts and relevant digest or operation. `FundingPlanChanged`, `FundingExecuted` and `StateCheckpoint` distinguish external contribution from internal transfer. `InvoiceSubmitted`, `InvoiceCapacityChanged`, `SettlementApproved`, `DisputeRaised`, `DisputeResolved` and `TimeoutProcessed` identify material invoice or scope transitions. `CreditIssued` records lot, order, invoice, revision, beneficiary, kind and credit amount. `Claimed` records lot, actual recipient, amount and operation. `LegalHoldChanged`, `ControllerChanged`, `RecoveryProposed`, `RecoveryAccepted`, `RecoveryCancelled` and `PerformerAssigned` trace the associated control changes. Read the generated ABI for event names emitted by each component, including distinct price, performance and security closure events.
