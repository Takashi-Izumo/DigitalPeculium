// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {
    DP23,
    DPProtocolV23,
    DPGovernanceV23,
    DPAmendmentV23,
    DPPerformanceV23,
    DPSettlementV23,
    DPTimelineV23,
    DPTimelineFactoryV23,
    Deadline,
    InvalidState,
    InvalidInput,
    Held,
    Replayed,
    Unauthorized
} from "../src/DPProtocolV23.sol";
import {ProtocolFixtureV23} from "./DPProtocolV23.t.sol";

contract DPProtocolFinalV23Test is ProtocolFixtureV23 {
    bytes32 private constant NEXT_DELIVERY = bytes32(uint256(202));
    bytes32 private constant NEXT_INVOICE = bytes32(uint256(302));

    function testRB01DisputedPerformanceBlocksOrdinarySettlementAndInvoice() public {
        DPProtocolV23 dp = _standard();
        _open(dp, FIRST, _terms(100, DP23.PaymentOrder.PerformFirst));
        DPSettlementV23 s = dp.settlement();
        _report(s, FIRST, DELIVERY, 0, 100);
        _invoice(s, FIRST, INVOICE, DELIVERY, 0, 60, false, MERCHANT);
        dp.performanceModule().raisePerformanceDispute(FIRST, EVIDENCE, _op());

        vm.expectRevert(InvalidState.selector);
        s.finalize(INVOICE, 1, _op());
        vm.expectRevert(InvalidState.selector);
        s.settle(INVOICE, 1, _op());
        bytes32 op = _op();
        vm.expectRevert(InvalidState.selector);
        vm.prank(MERCHANT);
        s.submitInvoice(FIRST, NEXT_INVOICE, DELIVERY, 0, 40, EVIDENCE, true, op);

        vm.warp(1200);
        s.processSettlementTimeout(INVOICE, op);
        require(s.getInvoice(INVOICE).state == DP23.InvoiceState.Review, "timeout did not enter review");
        require(_ledger(dp).Rc == 100 && _ledger(dp).P == 0 && s.Q(FIRST) == 60, "dispute changed backing");
    }

    function testRB02RB04ResolverAllocatesWhileOriginalCreditRemainsClaimable() public {
        DPProtocolV23 dp = _standard();
        _open(dp, FIRST, _terms(100, DP23.PaymentOrder.PerformFirst));
        DPSettlementV23 s = dp.settlement();
        _report(s, FIRST, DELIVERY, 0, 100);
        _invoice(s, FIRST, INVOICE, DELIVERY, 0, 80, false, MERCHANT);
        s.finalize(INVOICE, 30, _op());
        bytes32 lotBefore = keccak256(abi.encode(dp.vault().getCreditLot(1)));
        dp.performanceModule().raisePerformanceDispute(FIRST, EVIDENCE, _op());

        require(keccak256(abi.encode(dp.vault().getCreditLot(1))) == lotBefore, "original credit changed");
        require(_ledger(dp).Rc == 70 && s.Q(FIRST) == 50, "remainder lost backing");
        vm.expectRevert(Unauthorized.selector);
        s.resolveDispute(INVOICE, 10, 0, EVIDENCE, _op());
        bytes32 op = _op();
        vm.prank(ARBITER);
        s.resolveDispute(INVOICE, 10, 0, EVIDENCE, op);
        op = _op();
        vm.prank(ARBITER);
        s.resolveUninvoicedPrice(FIRST, 5, 5, EVIDENCE, op);
        vm.expectRevert(InvalidState.selector);
        s.finalize(INVOICE, 1, _op());

        _claim(dp, 1, 30, MERCHANT);
        require(_ledger(dp).D == 30 && _ledger(dp).P == 15 && _ledger(dp).Rc == 50, "resolver touched unrelated credit");
    }

    function testRB03OtherOrderRemainsOperational() public {
        DPProtocolV23 dp = _standard();
        DPSettlementV23 s = dp.settlement();
        _open(dp, FIRST, _terms(100, DP23.PaymentOrder.PerformFirst));
        dp.performanceModule().raisePerformanceDispute(FIRST, EVIDENCE, _op());
        _open(dp, SECOND, _terms(25, DP23.PaymentOrder.PerformFirst));
        _report(s, SECOND, NEXT_DELIVERY, 0, 25);
        _invoice(s, SECOND, NEXT_INVOICE, NEXT_DELIVERY, 0, 25, true, MERCHANT);
        s.finalize(NEXT_INVOICE, 25, _op());
        require(_ledger(dp).P == 25 && _ledger(dp).Rc == 100 && dp.getOrder(FIRST).K == 100, "order isolation");
    }

    function testRB05TerminationDoesNotLiftTheFreeze() public {
        DPProtocolV23 dp = _standard();
        _open(dp, FIRST, _terms(100, DP23.PaymentOrder.PerformFirst));
        DPSettlementV23 s = dp.settlement();
        DPPerformanceV23 p = dp.performanceModule();
        _report(s, FIRST, DELIVERY, 0, 80);
        _invoice(s, FIRST, INVOICE, DELIVERY, 0, 80, false, MERCHANT);
        p.raisePerformanceDispute(FIRST, EVIDENCE, _op());
        bytes32 op = _op();
        vm.prank(ARBITER);
        p.terminatePerformance(FIRST, EVIDENCE, op);
        require(p.performanceDisputedAt(FIRST) == 900 && _ledger(dp).Rc == 100, "termination moved backing");
        vm.expectRevert(InvalidState.selector);
        s.finalize(INVOICE, 80, _op());
        vm.expectRevert(InvalidState.selector);
        p.clearResolvedPerformanceDispute(FIRST, EVIDENCE, _op());

        op = _op();
        vm.prank(ARBITER);
        s.resolveDispute(INVOICE, 50, 30, EVIDENCE, op);
        op = _op();
        vm.prank(ARBITER);
        s.resolveUninvoicedPrice(FIRST, 0, 20, EVIDENCE, op);
        op = _op();
        vm.prank(ARBITER);
        p.clearResolvedPerformanceDispute(FIRST, EVIDENCE, op);
        p.closePrice(FIRST, EVIDENCE, _op());
        p.closeOrder(FIRST, _op());
        require(_ledger(dp).Rc == 0 && _ledger(dp).P == 50, "explicit disposition");
    }

    function testRD01RD02RD03RD04MilestoneCompletionIndependentOfVerifiedPartialInvoice() public {
        DPProtocolV23 dp = _standard();
        DP23.Terms memory t = _scheduled(dp, _terms(200, DP23.PaymentOrder.Milestone), _schedule());
        t.priceType = DP23.PriceType.CappedEstimate;
        DP23.StageTerms[] memory plan = new DP23.StageTerms[](2);
        plan[0] = DP23.StageTerms(150, 50, 20, 0);
        plan[1] = DP23.StageTerms(50, 25, 20, 0);
        bytes32 digest = _proposePlan(dp, FIRST, t, plan);
        _accept(dp, FIRST, digest, MERCHANT);
        dp.prepare(FIRST, digest, _op());
        DPSettlementV23 s = dp.settlement();
        DPPerformanceV23 p = dp.performanceModule();
        _report(s, FIRST, DELIVERY, 0, 20);
        require(p.stageVerified(FIRST, 0) == 20 && p.stageCompletedAt(FIRST, 0) == 0, "partial implies completion");
        bytes32 op = _op();
        vm.expectRevert(InvalidState.selector);
        vm.prank(MERCHANT);
        p.startPerformance(FIRST, 1, op);
        _invoice(s, FIRST, INVOICE, DELIVERY, 0, 10, false, MERCHANT);
        s.finalize(INVOICE, 10, _op());
        vm.warp(945);
        vm.expectRevert(Unauthorized.selector);
        p.completeStage(FIRST, 0, EVIDENCE, _op());
        _completeStage(p, FIRST, 0);
        require(dp.timeline().performanceDeadline(FIRST, 1) == 970, "next stage not anchored at completion");
        vm.warp(965);
        _report(s, FIRST, NEXT_DELIVERY, 1, 15);
        _completeStage(p, FIRST, 1);
        p.completePerformance(FIRST, _op());
        require(_ledger(dp).P == 10 && _ledger(dp).Rc == 190, "completion changed balances");
    }

    function testRDCompletionRequiresBothConfirmationsForSameEvidence() public {
        DPProtocolV23 dp = _standard();
        DP23.Terms memory t = _scheduled(dp, _terms(100, DP23.PaymentOrder.PerformFirst), _schedule());
        t.verification = DP23.VerificationType.MutualConfirmation;
        _open(dp, FIRST, t);
        DPPerformanceV23 p = dp.performanceModule();
        bytes32 op = _op();
        vm.prank(MERCHANT);
        p.startPerformance(FIRST, 0, op);
        op = _op();
        vm.prank(MERCHANT);
        p.reportPerformance(FIRST, 0, DELIVERY, 20, EVIDENCE, op);
        op = _op();
        vm.prank(MERCHANT);
        p.confirmPerformance(DELIVERY, EVIDENCE, op);
        p.confirmPerformance(DELIVERY, EVIDENCE, _op());

        p.completeStage(FIRST, 0, EVIDENCE, _op());
        op = _op();
        vm.prank(MERCHANT);
        p.completeStage(FIRST, 0, NEXT_DELIVERY, op);
        require(p.stageCompletedAt(FIRST, 0) == 0, "accepted mismatched proofs");
        op = _op();
        vm.prank(MERCHANT);
        p.completeStage(FIRST, 0, EVIDENCE, op);
        require(p.stageCompletedAt(FIRST, 0) == 900, "matching confirmations did not complete");
    }

    function testRD05RE05ExchangeCompletesAfterFullOptOutObjectionWindow() public {
        DPProtocolV23 dp = _exchangeAccount();
        _openExchange(dp, _schedule());
        DPSettlementV23 s = dp.settlement();
        DPPerformanceV23 p = dp.performanceModule();
        bytes32 digest = _exchangeInvoice(s);
        vm.warp(910);
        bytes32 op = _op();
        vm.prank(VERIFIER);
        s.attestSettlementNotice(INVOICE, digest, EVIDENCE, op);
        vm.warp(959);
        vm.expectRevert(InvalidState.selector);
        s.executeAtomicExchange(INVOICE, digest, _op());
        vm.warp(969);
        s.executeAtomicExchange(INVOICE, digest, _op());
        require(p.stageCompletedAt(FIRST, 0) == 969 && p.mockOwner(DELIVERY) == address(dp), "stage not exchanged");
        require(_ledger(dp).P == 40 && _ledger(dp).Rc == 0, "exchange not atomic");
        p.completePerformance(FIRST, _op());
    }

    function testRBDisputedAtomicExchangeCannotMoveEitherLeg() public {
        DPProtocolV23 dp = _exchangeAccount();
        _openExchange(dp, _schedule());
        DPSettlementV23 s = dp.settlement();
        bytes32 digest = _exchangeInvoice(s);
        s.approveSettlement(INVOICE, digest, _op());
        dp.performanceModule().raisePerformanceDispute(FIRST, EVIDENCE, _op());
        vm.expectRevert(InvalidState.selector);
        s.executeAtomicExchange(INVOICE, digest, _op());
        require(dp.performanceModule().mockOwner(DELIVERY) == MERCHANT && _ledger(dp).Rc == 40, "either leg moved");
    }

    function testRECalendarCeilingsRequireAnAgreedScheduleByDefault() public {
        timelineFactory = DPTimelineFactoryV23(_create("DPTimelineFactoryV23", abi.encode(false)));
        DPProtocolV23 dp = _standard();
        DP23.Terms memory legacy = _terms(40, DP23.PaymentOrder.PerformFirst);
        bytes32 op = _op();
        vm.expectRevert(InvalidInput.selector);
        vm.prank(AGENT);
        dp.propose(FIRST, legacy, new DP23.StageTerms[](0), op);
        require(!dp.orderExists(FIRST), "unscheduled calendar terms admitted");
        _open(dp, FIRST, _scheduled(dp, legacy, _schedule()));
        require(dp.timeline().performanceDeadline(FIRST, 0) == 990, "scheduled terms could not activate");
    }

    function testRE01ApprovalAtTheEndLeavesSeparateExecutionAndPerformanceWindows() public {
        DPProtocolV23 dp = _required();
        bytes32 digest = _open(dp, FIRST, _scheduled(dp, _terms(40, DP23.PaymentOrder.PerformFirst), _schedule()));
        vm.warp(999);
        dp.approveActivation(FIRST, digest, _op());
        require(!dp.getOrder(FIRST).everActive, "approval unexpectedly activated");
        vm.warp(1018);
        dp.executeApprovedActivation(FIRST, digest, _op());
        require(dp.timeline().performanceDeadline(FIRST, 0) == 1108, "approval consumed performance time");
        vm.warp(1107);
        _report(dp.settlement(), FIRST, DELIVERY, 0, 40);
        _completeStage(dp.performanceModule(), FIRST, 0);
    }

    function testRE02RE10DelayedClaimStartsPayFirstClockOnlyOnFullReceipt() public {
        DPProtocolV23 dp = _standard();
        _open(dp, FIRST, _scheduled(dp, _terms(40, DP23.PaymentOrder.PayFirst), _schedule()));
        DPSettlementV23 s = dp.settlement();
        _invoice(s, FIRST, INVOICE, 0, 0, 40, true, MERCHANT);
        s.finalize(INVOICE, 40, _op());
        vm.warp(4000);
        _claim(dp, 1, 10, MERCHANT);
        require(dp.timeline().performanceDeadline(FIRST, 0) == 0, "partial claim started performance");
        vm.warp(5000);
        _claim(dp, 1, 30, MERCHANT);
        require(dp.timeline().performanceDeadline(FIRST, 0) == 5090, "receipt was not the contractual trigger");
        vm.warp(5089);
        _report(s, FIRST, DELIVERY, 0, 40);
        require(_ledger(dp).D == 40 && _ledger(dp).P == 0, "credit expired before claim");
    }

    function testREFixedPayFirstExpiryPreservesAllocatedCredit() public {
        DPProtocolV23 dp = _standard();
        DPTimelineV23.Schedule memory cfg = _schedule();
        cfg.latestPerformance = 1020;
        _open(dp, FIRST, _scheduled(dp, _terms(40, DP23.PaymentOrder.PayFirst), cfg));
        DPSettlementV23 s = dp.settlement();
        _invoice(s, FIRST, INVOICE, 0, 0, 40, true, MERCHANT);
        s.finalize(INVOICE, 40, _op());
        vm.warp(931);
        dp.performanceModule().processPerformanceTimeout(FIRST, _op());
        require(
            _ledger(dp).P == 40 && dp.timeline().performanceDeadline(FIRST, 0) == 1, "fixed deadline consumed credit"
        );
        vm.warp(5000);
        _claim(dp, 1, 40, MERCHANT);
        require(_ledger(dp).D == 40, "late credit unavailable");
    }

    function testRE03FixedDeadlineRejectsActivationIfMinimumNoLongerFits() public {
        DPProtocolV23 dp = _required();
        DPTimelineV23.Schedule memory cfg = _schedule();
        cfg.latestPerformance = 1000;
        bytes32 digest = _open(dp, FIRST, _scheduled(dp, _terms(40, DP23.PaymentOrder.PerformFirst), cfg));
        vm.warp(911);
        vm.expectRevert(DPTimelineV23.InfeasibleWindow.selector);
        dp.approveAndActivate(FIRST, digest, _op());
        require(
            !dp.getOrder(FIRST).everActive && _ledger(dp).Rp == 40 && _ledger(dp).Rc == 0, "activated with short window"
        );
    }

    function testRE04OptOutEndCannotCoincideWithFixedExchangeDeadline() public {
        DPProtocolV23 dp = _exchangeAccount();
        DPTimelineV23.Schedule memory cfg = _schedule();
        cfg.latestExchange = 950;
        DP23.Terms memory t = _scheduled(dp, _terms(40, DP23.PaymentOrder.AtomicExchange), cfg);
        t.verification = DP23.VerificationType.AtomicTestDelivery;
        DP23.StageTerms[] memory plan = new DP23.StageTerms[](1);
        plan[0] = DP23.StageTerms(40, 0, 0, DELIVERY);
        bytes32 digest = _proposePlan(dp, FIRST, t, plan);
        _accept(dp, FIRST, digest, MERCHANT);
        vm.expectRevert(DPTimelineV23.InfeasibleWindow.selector);
        dp.prepare(FIRST, digest, _op());
        require(
            _ledger(dp).Rc == 0 && _ledger(dp).Rp == 0 && !dp.getOrder(FIRST).everActive,
            "invalid preparation reserved funds"
        );
    }

    function testRE06LateVerifiedDeliveryEntersReviewWithoutRelease() public {
        DPProtocolV23 dp = _standard();
        _open(dp, FIRST, _scheduled(dp, _terms(40, DP23.PaymentOrder.PerformFirst), _schedule()));
        DPSettlementV23 s = dp.settlement();
        vm.warp(980);
        _report(s, FIRST, DELIVERY, 0, 40);
        vm.warp(1010);
        bytes32 op = _op();
        vm.expectRevert(Deadline.selector);
        vm.prank(MERCHANT);
        s.submitInvoice(FIRST, INVOICE, DELIVERY, 0, 40, EVIDENCE, true, op);
        s.processDeliveryInvoiceTimeout(DELIVERY, op);
        require(
            s.lateInvoiceReview(FIRST) && _ledger(dp).Rc == 40 && dp.getOrder(FIRST).K == 40, "backing not preserved"
        );
    }

    function testRE07RegisteredAndAcceptedScheduleCannotBeChangedUnilaterally() public {
        DPProtocolV23 dp = _standard();
        DPTimelineV23.Schedule memory cfg = _schedule();
        DP23.Terms memory t = _scheduled(dp, _terms(40, DP23.PaymentOrder.PerformFirst), cfg);
        bytes32 digest = _open(dp, FIRST, t);
        DPTimelineV23 clock = dp.timeline();
        vm.expectRevert(Replayed.selector);
        clock.registerSchedule(EVIDENCE, cfg);
        cfg.performance = 150;
        bytes32 alternative = clock.registerSchedule(EVIDENCE, cfg);
        require(alternative != t.termsHash, "different clocks share commitment");
        DPAmendmentV23 amendments = dp.amendments();
        bytes32 revision = amendments.proposeAmendment(FIRST, 1, digest, 30, alternative, 960, _op());
        vm.expectRevert(InvalidState.selector);
        amendments.approveAndApplyAmendment(FIRST, revision, _op());
        require(
            dp.getOrder(FIRST).digest == digest && dp.timeline().performanceDeadline(FIRST, 0) == 990, "terms changed"
        );
    }

    function testRE08PendingExpiryReleasesOnlyUnheldProvisionalReservations() public {
        DPProtocolV23 dp = _required();
        DP23.Terms memory t = _scheduled(dp, _terms(40, DP23.PaymentOrder.PerformFirst), _schedule());
        _open(dp, FIRST, t);
        _open(dp, SECOND, t);
        bytes32 hold = bytes32(uint256(44));
        DPGovernanceV23 governance = dp.governance();
        bytes32 op = _op();
        vm.prank(LEGAL);
        governance.setLegalHold(hold, DP23.HoldScope.Order, SECOND, EVIDENCE, op);
        vm.warp(1000);
        dp.cleanupPending(FIRST, _op());
        vm.expectRevert(Held.selector);
        dp.cleanupPending(SECOND, _op());
        require(dp.getOrder(FIRST).status == DP23.OrderStatus.Expired, "unheld order did not expire");
        require(
            dp.getOrder(SECOND).status == DP23.OrderStatus.PreActivationReview && _ledger(dp).Rp == 40,
            "held reservation released"
        );
        op = _op();
        vm.prank(CLEARANCE);
        governance.clearLegalHold(hold, EVIDENCE, op);
        dp.cleanupPending(SECOND, _op());
        require(_ledger(dp).Rp == 0 && _ledger(dp).Rc == 0, "cleared hold did not allow cleanup");
    }

    function testRE09ExpiredActivePerformancePreservesCommittedReservation() public {
        DPProtocolV23 dp = _standard();
        _open(dp, FIRST, _scheduled(dp, _terms(40, DP23.PaymentOrder.PerformFirst), _schedule()));
        vm.warp(990);
        dp.performanceModule().processPerformanceTimeout(FIRST, _op());
        require(dp.performanceModule().performanceDisputedAt(FIRST) == 990, "performance did not enter review");
        require(
            _ledger(dp).Rc == 40 && _ledger(dp).Rp == 0 && dp.getOrder(FIRST).K == 40,
            "expired performance released backing"
        );
    }

    function testRESettlementApprovalNearItsDeadlineHasIndependentExecution() public {
        DP23.Mode mode = DP23.Mode.M3;
        DPProtocolV23 dp = _deploy(
            mode, 500, _policy(mode, DP23.ApprovalPolicy.None, DP23.ApprovalPolicy.None, DP23.ApprovalPolicy.Required)
        );
        _open(dp, FIRST, _scheduled(dp, _terms(40, DP23.PaymentOrder.PerformFirst), _schedule()));
        DPSettlementV23 s = dp.settlement();
        _report(s, FIRST, DELIVERY, 0, 40);
        bytes32 digest = _invoice(s, FIRST, INVOICE, DELIVERY, 0, 40, true, MERCHANT);
        vm.warp(999);
        s.approveSettlement(INVOICE, digest, _op());
        vm.warp(1008);
        s.finalize(INVOICE, 20, _op());
        vm.warp(1009);
        vm.expectRevert(InvalidState.selector);
        s.finalize(INVOICE, 20, _op());
        s.processSettlementTimeout(INVOICE, _op());
        require(
            s.getInvoice(INVOICE).state == DP23.InvoiceState.Review && _ledger(dp).Rc == 20,
            "execution expiry allocated backing"
        );
    }

    function testREOptionalApprovalCannotRestartAnExpiredImmediateWindow() public {
        DPProtocolV23 dp = _standard();
        _open(dp, FIRST, _scheduled(dp, _terms(40, DP23.PaymentOrder.PerformFirst), _schedule()));
        DPSettlementV23 s = dp.settlement();
        _report(s, FIRST, DELIVERY, 0, 40);
        bytes32 digest = _invoice(s, FIRST, INVOICE, DELIVERY, 0, 40, true, MERCHANT);
        vm.warp(920);
        s.approveSettlement(INVOICE, digest, _op());
        vm.expectRevert(InvalidState.selector);
        s.finalize(INVOICE, 40, _op());
        s.processSettlementTimeout(INVOICE, _op());
        require(_ledger(dp).Rc == 40 && s.getInvoice(INVOICE).state == DP23.InvoiceState.Review, "clock restarted");
    }

    function testRESellWarrantyBeginsAtAuthenticatedStageCompletion() public {
        DPProtocolV23 dp = _standard();
        DP23.Terms memory t = _terms(40, DP23.PaymentOrder.PerformFirst);
        t.direction = DP23.Direction.Sell;
        t.counterparty = BUYER;
        t.security = 10;
        t = _scheduled(dp, t, _schedule());
        bytes32 digest = _propose(dp, FIRST, t);
        _accept(dp, FIRST, digest, BUYER);
        bytes32 op = _op();
        vm.prank(BUYER);
        dp.depositBuyerEscrow{value: 40}(FIRST, digest, op);
        dp.prepare(FIRST, digest, _op());

        DPPerformanceV23 p = dp.performanceModule();
        p.startPerformance(FIRST, 0, _op());
        p.reportPerformance(FIRST, 0, DELIVERY, 40, EVIDENCE, _op());
        op = _op();
        vm.prank(VERIFIER);
        p.confirmPerformance(DELIVERY, EVIDENCE, op);
        vm.warp(960);
        _completeStage(p, FIRST, 0);
        require(dp.timeline().warrantyDeadline(FIRST, t.termsHash) == 1020, "warranty lost time");
        vm.warp(1019);
        op = _op();
        vm.expectRevert(Deadline.selector);
        vm.prank(VERIFIER);
        p.attestSecurityRelease(FIRST, 10, EVIDENCE, op);
        vm.warp(1020);
        vm.prank(VERIFIER);
        p.attestSecurityRelease(FIRST, 10, EVIDENCE, op);
        p.releaseSellerSecurity(FIRST, 10, EVIDENCE, _op());
        require(_ledger(dp).Rc == 0 && _ledger(dp).E == 40, "security affected price escrow");
    }

    function testREActivationOptOutUsesActualNoticeAndSeparateExecution() public {
        DP23.Mode mode = DP23.Mode.M3;
        DP23.Policy memory policy =
            _policy(mode, DP23.ApprovalPolicy.Conditional, DP23.ApprovalPolicy.None, DP23.ApprovalPolicy.None);
        policy.rules[0] = _rule(DP23.ApprovalPolicy.Conditional, DP23.TimeoutPolicy.AutoAuthorize);
        DPProtocolV23 dp = _deploy(mode, 500, policy);
        bytes32 digest = _open(dp, FIRST, _scheduled(dp, _terms(5, DP23.PaymentOrder.PerformFirst), _schedule()));
        vm.warp(998);
        bytes32 op = _op();
        vm.prank(VERIFIER);
        dp.attestActivationNotice(FIRST, digest, EVIDENCE, op);
        vm.warp(1047);
        vm.expectRevert(Deadline.selector);
        dp.processActivationTimeout(FIRST, _op());
        vm.warp(1067);
        dp.processActivationTimeout(FIRST, _op());
        require(
            dp.getOrder(FIRST).everActive && dp.timeline().performanceDeadline(FIRST, 0) == 1157,
            "incorrect OptOut trigger"
        );
    }

    function _standard() private returns (DPProtocolV23) {
        DP23.Mode mode = DP23.Mode.M3;
        return
            _deploy(
                mode, 500, _policy(mode, DP23.ApprovalPolicy.None, DP23.ApprovalPolicy.None, DP23.ApprovalPolicy.None)
            );
    }

    function _required() private returns (DPProtocolV23) {
        DP23.Mode mode = DP23.Mode.M3;
        return _deploy(
            mode, 500, _policy(mode, DP23.ApprovalPolicy.Required, DP23.ApprovalPolicy.None, DP23.ApprovalPolicy.None)
        );
    }

    function _exchangeAccount() private returns (DPProtocolV23) {
        DP23.Mode mode = DP23.Mode.M3;
        DP23.Policy memory policy =
            _policy(mode, DP23.ApprovalPolicy.None, DP23.ApprovalPolicy.None, DP23.ApprovalPolicy.Conditional);
        policy.rules[2] = _rule(DP23.ApprovalPolicy.Conditional, DP23.TimeoutPolicy.AutoAuthorize);
        policy.rules[2].threshold = 100;
        return _deploy(mode, 500, policy);
    }

    function _schedule() private pure returns (DPTimelineV23.Schedule memory cfg) {
        cfg.acceptance = 40;
        cfg.request = 40;
        cfg.activationApproval = 100;
        cfg.activationObjection = 50;
        cfg.activationExecution = 20;
        cfg.review = 50;
        cfg.performance = 90;
        cfg.invoice = 30;
        cfg.settlementApproval = 100;
        cfg.settlementObjection = 50;
        cfg.settlementExecution = 10;
        cfg.exchangeExecution = 10;
        cfg.warranty = 60;
    }

    function _scheduled(DPProtocolV23 dp, DP23.Terms memory t, DPTimelineV23.Schedule memory cfg)
        private
        returns (DP23.Terms memory)
    {
        delete t.dates;
        t.termsHash = dp.timeline().registerSchedule(EVIDENCE, cfg);
        return t;
    }

    function _openExchange(DPProtocolV23 dp, DPTimelineV23.Schedule memory cfg) private {
        DP23.Terms memory t = _scheduled(dp, _terms(40, DP23.PaymentOrder.AtomicExchange), cfg);
        t.verification = DP23.VerificationType.AtomicTestDelivery;
        DP23.StageTerms[] memory plan = new DP23.StageTerms[](1);
        plan[0] = DP23.StageTerms(40, 0, 0, DELIVERY);
        bytes32 digest = _proposePlan(dp, FIRST, t, plan);
        _accept(dp, FIRST, digest, MERCHANT);
        dp.prepare(FIRST, digest, _op());
        bytes32 op = _op();
        DPPerformanceV23 performance = dp.performanceModule();
        vm.prank(MERCHANT);
        performance.registerMockEntitlement(DELIVERY, op);
    }

    function _exchangeInvoice(DPSettlementV23 s) private returns (bytes32) {
        bytes32 op = _op();
        vm.prank(MERCHANT);
        return s.submitConditionalExchangeInvoice(
            DPSettlementV23.Submission(FIRST, INVOICE, DELIVERY, 0, 40, EVIDENCE, true), op
        );
    }

    function _completeStage(DPPerformanceV23 p, bytes32 id, uint8 stage) private {
        bytes32 op = _op();
        vm.prank(VERIFIER);
        p.completeStage(id, stage, EVIDENCE, op);
    }
}
