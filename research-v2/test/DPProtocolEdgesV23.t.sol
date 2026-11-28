// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {
    DP23,
    DPProtocolV23,
    DPGovernanceV23,
    DPSettlementV23,
    DPPerformanceV23,
    DPVaultV23,
    Unauthorized,
    InvalidState,
    InvalidInput,
    StaleTerms,
    Capacity,
    Deadline,
    Held,
    Replayed,
    TransferFailed,
    Reentrancy
} from "../src/DPProtocolV23.sol";
import {ProtocolFixtureV23} from "./DPProtocolV23.t.sol";

contract ForcedEtherV23 {
    constructor(address payable recipient) payable {
        selfdestruct(recipient);
    }
}

contract RejectingReceiverV23 {
    receive() external payable {
        revert();
    }
}

contract ReenteringReceiverV23 {
    DPVaultV23 private immutable vault;
    bytes4 public refusal;

    constructor(DPVaultV23 vault_) {
        vault = vault_;
    }

    receive() external payable {
        (bool ok, bytes memory result) = address(vault)
            .call(abi.encodeCall(vault.claim, (uint256(1), uint256(1), payable(address(this)), bytes32(uint256(9009)))));
        require(!ok && result.length == 4, "guard did not block callback");
        refusal = bytes4(result);
    }
}

contract PhaseDBoundariesTest is ProtocolFixtureV23 {
    function _standard(uint256 balance, DP23.ApprovalPolicy settlementRule) private returns (DPProtocolV23) {
        DP23.Mode mode = DP23.Mode.M3;
        return _deploy(mode, balance, _policy(mode, DP23.ApprovalPolicy.None, DP23.ApprovalPolicy.None, settlementRule));
    }

    function testY01Y02A09OptOutInvalidationAndCompetingActions() public {
        for (uint256 variant; variant < 7; ++variant) {
            vm.warp(900);
            DP23.Policy memory cfg =
                _policy(DP23.Mode.M3, DP23.ApprovalPolicy.None, DP23.ApprovalPolicy.None, DP23.ApprovalPolicy.None);
            cfg.rules[0] = _rule(DP23.ApprovalPolicy.None, DP23.TimeoutPolicy.AutoAuthorize);
            if (variant == 5) cfg.validUntil = 1000;
            DPProtocolV23 dp = _deploy(DP23.Mode.M3, 100, cfg);
            DPGovernanceV23 g = dp.governance();
            DP23.Terms memory t = _terms(80, DP23.PaymentOrder.PerformFirst);
            if (variant == 6) t.dates.activateBy = t.dates.objectionBy;
            if (variant >= 5) {
                bytes32 d = _propose(dp, FIRST, t);
                _accept(dp, FIRST, d, MERCHANT);
                bytes32 op = _op();
                vm.expectRevert(Deadline.selector);
                dp.prepare(FIRST, d, op);
                require(!dp.operationUsed(op) && _ledger(dp).Rp == 0 && dp.pendingOrders() == 0, "empty window");
                continue;
            }
            bytes32 digest = _open(dp, FIRST, t);
            vm.warp(variant == 0 ? 980 : 910);
            bytes32 notice = _op();
            if (variant == 0) vm.expectRevert(Deadline.selector);
            vm.prank(VERIFIER);
            dp.attestActivationNotice(FIRST, digest, EVIDENCE, notice);
            if (variant == 1) g.pauseNewBusiness(true, _op());
            vm.warp(1050);
            if (variant == 2) {
                dp.rejectActivation(FIRST, digest, _op());
            } else if (variant == 3) {
                bytes32 op = _op();
                vm.prank(MERCHANT);
                dp.withdrawPendingAcceptance(FIRST, digest, op);
            } else if (variant == 4) {
                bytes32 hold = bytes32(uint256(8100));
                bytes32 op = _op();
                vm.prank(LEGAL);
                g.setLegalHold(hold, DP23.HoldScope.Order, FIRST, EVIDENCE, op);
                require(
                    dp.getOrder(FIRST).status == DP23.OrderStatus.PreActivationReview && _ledger(dp).Rp == 80,
                    "preserved"
                );
                vm.expectRevert(Held.selector);
                dp.processActivationTimeout(FIRST, _op());
                op = _op();
                vm.prank(CLEARANCE);
                g.clearLegalHold(hold, EVIDENCE, op);
            }
            if (variant == 0 || variant == 1 || variant == 4) dp.processActivationTimeout(FIRST, _op());
            require(!dp.getOrder(FIRST).everActive && _ledger(dp).Rp == 0 && _ledger(dp).P == 0, "no activation");
        }
    }

    function testA11A12A13A14A15StaleRevisionsReplayAndDomains() public {
        DPProtocolV23 dp = _standard(100, DP23.ApprovalPolicy.None);
        DP23.Terms memory t = _terms(10, DP23.PaymentOrder.PerformFirst);
        bytes32 digest = _propose(dp, FIRST, t);
        vm.expectRevert(StaleTerms.selector);
        vm.prank(MERCHANT);
        dp.acceptTerms(FIRST, bytes32(uint256(50)), _op());
        _accept(dp, FIRST, digest, MERCHANT);
        DPProtocolV23 other = _standard(100, DP23.ApprovalPolicy.None);
        bytes32 otherDigest = _propose(other, FIRST, t);
        require(digest != otherDigest, "deployment domain");
        uint256 chain = dp.getOrder(FIRST).chainId;
        vm.chainId(chain + 1);
        vm.expectRevert(StaleTerms.selector);
        dp.prepare(FIRST, digest, _op());
        vm.chainId(chain);
        dp.prepare(FIRST, digest, _op());
        vm.expectRevert(InvalidState.selector);
        vm.prank(AGENT);
        dp.propose(FIRST, t, new DP23.StageTerms[](0), _op());
        bytes32 pending = _propose(dp, SECOND, t);
        _accept(dp, SECOND, pending, MERCHANT);
        DPGovernanceV23 gov = dp.governance();
        gov.setMerchant(MERCHANT, false, _op());
        vm.expectRevert(StaleTerms.selector);
        dp.prepare(SECOND, pending, _op());
        dp.cleanupPending(SECOND, _op());
        gov.pauseNewBusiness(true, _op());
        DPSettlementV23 s = dp.settlement();
        _report(s, FIRST, DELIVERY, 0, 10);
        _invoice(s, FIRST, INVOICE, DELIVERY, 0, 10, true, MERCHANT);
        s.finalize(INVOICE, 10, _op());
        require(_ledger(dp).P == 10 && dp.getOrder(SECOND).status == DP23.OrderStatus.Expired, "old rights persist");
    }

    function testA16A17X16CompetingReservationsAndPendingBounds() public {
        for (uint256 first = 50; first <= 70; first += 20) {
            DP23.Policy memory cfg =
                _policy(DP23.Mode.M3, DP23.ApprovalPolicy.Required, DP23.ApprovalPolicy.None, DP23.ApprovalPolicy.None);
            DPProtocolV23 dp = _deploy(DP23.Mode.M3, 100, cfg);
            _open(dp, FIRST, _terms(first, DP23.PaymentOrder.PerformFirst));
            bytes32 d = _propose(dp, SECOND, _terms(120 - first, DP23.PaymentOrder.PerformFirst));
            _accept(dp, SECOND, d, MERCHANT);
            vm.expectRevert(Capacity.selector);
            dp.prepare(SECOND, d, _op());
            require(_ledger(dp).Rp == first && dp.pendingOrders() == 1, "first reservation fits");
        }
        DP23.Policy memory cap =
            _policy(DP23.Mode.M1b, DP23.ApprovalPolicy.Required, DP23.ApprovalPolicy.None, DP23.ApprovalPolicy.None);
        cap.limits.maxPendingOrders = 1;
        cap.limits.maxPendingDPExposure = 100;
        DPProtocolV23 control = _deploy(DP23.Mode.M1b, 0, cap);
        bytes32 d = _open(control, FIRST, _terms(100, DP23.PaymentOrder.PerformFirst));
        require(_ledger(control).Cp == 100 && _ledger(control).Rp == 0, "unsecured pending C");
        control.approveAndActivate(FIRST, d, _op());
        require(_ledger(control).Cc == 100 && control.pendingOrders() == 0, "no simultaneous cap re-use");
    }

    function testS05S06S07C11SettlementOptOutNoticeAndReview() public {
        for (uint256 variant; variant < 4; ++variant) {
            vm.warp(900);
            DP23.Policy memory cfg =
                _policy(DP23.Mode.M3, DP23.ApprovalPolicy.None, DP23.ApprovalPolicy.None, DP23.ApprovalPolicy.None);
            cfg.rules[2] = variant == 3
                ? _rule(DP23.ApprovalPolicy.Required, DP23.TimeoutPolicy.ReferToReviewer)
                : _rule(DP23.ApprovalPolicy.None, DP23.TimeoutPolicy.AutoAuthorize);
            DPProtocolV23 dp = _deploy(DP23.Mode.M3, 100, cfg);
            _open(dp, FIRST, _terms(80, DP23.PaymentOrder.PerformFirst));
            DPSettlementV23 s = dp.settlement();
            _report(s, FIRST, DELIVERY, 0, 80);
            bytes32 digest = _invoice(s, FIRST, INVOICE, DELIVERY, 0, 80, true, MERCHANT);
            if (variant < 2) {
                bytes32 op = _op();
                vm.prank(VERIFIER);
                s.attestSettlementNotice(INVOICE, digest, EVIDENCE, op);
            }
            if (variant == 1) s.rejectSettlement(INVOICE, digest, EVIDENCE, _op());
            vm.warp(1200);
            if (variant == 1) {
                vm.expectRevert(InvalidState.selector);
                s.processSettlementTimeout(INVOICE, _op());
            } else {
                s.processSettlementTimeout(INVOICE, _op());
            }
            DP23.Ledger memory a = _ledger(dp);
            if (variant == 0) require(a.P == 80 && a.Rc == 0, "valid notice proceeds");
            else require(a.P == 0 && a.Rc == 80 && s.Q(FIRST) == 80, "silence cannot authorize");
        }
    }

    function testY04OptOutExchangeIntervalAndExpiredExchangeReview() public {
        for (uint256 variant; variant < 2; ++variant) {
            vm.warp(900);
            DP23.Policy memory cfg =
                _policy(DP23.Mode.M3, DP23.ApprovalPolicy.None, DP23.ApprovalPolicy.None, DP23.ApprovalPolicy.None);
            cfg.rules[2] = _rule(DP23.ApprovalPolicy.None, DP23.TimeoutPolicy.AutoAuthorize);
            DPProtocolV23 dp = _deploy(DP23.Mode.M3, 100, cfg);
            DP23.Terms memory t = _terms(80, DP23.PaymentOrder.AtomicExchange);
            t.verification = DP23.VerificationType.AtomicTestDelivery;
            DP23.StageTerms[] memory stages = new DP23.StageTerms[](1);
            stages[0] = DP23.StageTerms(80, 1500, 1600, DELIVERY);
            bytes32 d = _proposePlan(dp, FIRST, t, stages);
            _accept(dp, FIRST, d, MERCHANT);
            dp.prepare(FIRST, d, _op());
            DPPerformanceV23 p = dp.performanceModule();
            DPSettlementV23 s = dp.settlement();
            bytes32 op = _op();
            vm.prank(MERCHANT);
            p.registerMockEntitlement(DELIVERY, op);
            op = _op();
            vm.prank(MERCHANT);
            d = s.submitConditionalExchangeInvoice(
                DPSettlementV23.Submission(FIRST, INVOICE, DELIVERY, 0, 80, EVIDENCE, true), op
            );
            op = _op();
            vm.prank(VERIFIER);
            s.attestSettlementNotice(INVOICE, d, EVIDENCE, op);
            vm.warp(variant == 0 ? 1200 : 1500);
            if (variant == 0) {
                vm.expectRevert(Deadline.selector);
                s.processSettlementTimeout(INVOICE, _op());
                s.executeAtomicExchange(INVOICE, d, _op());
                require(p.mockConsumed(DELIVERY) && _ledger(dp).P == 80, "notice permits only exchange");
            } else {
                s.processSettlementTimeout(INVOICE, _op());
                op = _op();
                vm.expectRevert(InvalidInput.selector);
                vm.prank(ARBITER);
                s.resolveDispute(INVOICE, 80, 0, EVIDENCE, op);
                require(!p.mockConsumed(DELIVERY) && _ledger(dp).Rc == 80 && _ledger(dp).P == 0, "expired exchange");
            }
        }
    }

    function testY08X21DeadlineOrderingAndLateEvidence() public {
        DPProtocolV23 dp = _standard(100, DP23.ApprovalPolicy.Required);
        DP23.Terms memory t = _terms(80, DP23.PaymentOrder.PerformFirst);
        t.dates.invoiceBy = t.dates.performBy - 1;
        vm.expectRevert(Deadline.selector);
        vm.prank(AGENT);
        dp.propose(FIRST, t, new DP23.StageTerms[](0), _op());
        t.dates.invoiceBy = t.dates.performBy + 50;
        t.dates.settleBy = 0;
        t.dates.relativeSettlement = 45;
        _open(dp, FIRST, t);
        DPSettlementV23 s = dp.settlement();
        _report(s, FIRST, DELIVERY, 0, 80);
        vm.warp(950);
        bytes32 d = _invoice(s, FIRST, INVOICE, DELIVERY, 0, 80, true, MERCHANT);
        require(s.getInvoice(INVOICE).deadline == 995, "submission starts the period");
        vm.warp(994);
        s.approveSettlement(INVOICE, d, _op());
        vm.warp(995);
        s.finalize(INVOICE, 80, _op());

        vm.warp(900);
        dp = _standard(100, DP23.ApprovalPolicy.Required);
        _open(dp, FIRST, _terms(80, DP23.PaymentOrder.PerformFirst));
        DPPerformanceV23 p = dp.performanceModule();
        vm.warp(1500);
        p.processPerformanceTimeout(FIRST, _op());
        bytes32 op = _op();
        vm.prank(MERCHANT);
        p.recordLateEvidence(FIRST, EVIDENCE, op);
        require(_ledger(dp).Rc == 80 && _ledger(dp).P == 0 && p.performanceDisputedAt(FIRST) == 1500, "late evidence");
    }

    function testF07F11F12S13S15ForcedCashAndClaimRollback() public {
        DP23.Policy memory cfg =
            _policy(DP23.Mode.M3, DP23.ApprovalPolicy.None, DP23.ApprovalPolicy.None, DP23.ApprovalPolicy.None);
        _limit(cfg, DP23.Cap.ExternalTotal, 100);
        DPProtocolV23 dp = _deploy(DP23.Mode.M3, 100, cfg);
        DPVaultV23 vault = dp.vault();
        new ForcedEtherV23{value: 100}(payable(address(vault)));
        (, uint256 free, uint256 surplus) = vault.accounting();
        require(free == 100 && surplus == 100, "unaccounted surplus");
        bytes32 op = _op();
        vm.expectRevert(Capacity.selector);
        vault.withdrawFree(101, payable(address(this)), op);
        vm.expectRevert(Unauthorized.selector);
        vm.prank(AGENT);
        vault.withdrawFree(1, payable(AGENT), op);
        _open(dp, FIRST, _terms(80, DP23.PaymentOrder.PerformFirst));
        DPSettlementV23 s = dp.settlement();
        _report(s, FIRST, DELIVERY, 0, 80);
        _invoice(s, FIRST, INVOICE, DELIVERY, 0, 80, true, MERCHANT);
        s.finalize(INVOICE, 80, op);
        vm.expectRevert(Capacity.selector);
        vault.fundManual{value: 1}(_op());
        RejectingReceiverV23 rejected = new RejectingReceiverV23();
        op = _op();
        vm.expectRevert(TransferFailed.selector);
        vm.prank(MERCHANT);
        vault.claim(1, 40, payable(address(rejected)), op);
        require(!dp.operationUsed(op) && _ledger(dp).P == 80 && _ledger(dp).D == 0, "recipient rollback");
        ReenteringReceiverV23 callback = new ReenteringReceiverV23(vault);
        vm.prank(MERCHANT);
        vault.claim(1, 40, payable(address(callback)), op);
        require(callback.refusal() == Reentrancy.selector && _ledger(dp).P == 40 && _ledger(dp).D == 40, "nested claim");
        vm.expectRevert(Replayed.selector);
        vm.prank(MERCHANT);
        vault.claim(1, 1, payable(MERCHANT), op);
        _claim(dp, 1, 40, MERCHANT);
        (,, surplus) = vault.accounting();
        require(surplus == 100 && _ledger(dp).P == 0 && _ledger(dp).D == 80, "surplus still separate");
    }

    function testX02CanonicalPrincipalRulesCannotBeChangedByAgent() public {
        DP23.Policy memory cfg =
            _policy(DP23.Mode.M3, DP23.ApprovalPolicy.Required, DP23.ApprovalPolicy.None, DP23.ApprovalPolicy.None);
        _limit(cfg, DP23.Cap.Buy, 100);
        DPProtocolV23 dp = _deploy(DP23.Mode.M3, 200, cfg);
        DPGovernanceV23 g = dp.governance();
        cfg.roles.arbiter = address(0x999);
        cfg.rules[0].mode = DP23.ApprovalPolicy.None;
        cfg.rules[0].maxWait = 700;
        cfg.limits.caps[uint8(DP23.Cap.Buy)] = 200;
        bytes32 op = _op();
        vm.expectRevert(Unauthorized.selector);
        vm.prank(AGENT);
        g.configureMandate(cfg, op);
        bytes32 digest = _propose(dp, FIRST, _terms(101, DP23.PaymentOrder.PerformFirst));
        _accept(dp, FIRST, digest, MERCHANT);
        vm.expectRevert(Capacity.selector);
        dp.prepare(FIRST, digest, op);
        require(g.rolesAt(g.mandateVersion()).arbiter == ARBITER && !dp.operationUsed(op), "canonical policy");
    }

    function testS08ApprovalAndEvidenceCannotBeReplayedAcrossInvoices() public {
        DPProtocolV23 dp = _standard(100, DP23.ApprovalPolicy.Required);
        _open(dp, FIRST, _terms(80, DP23.PaymentOrder.PerformFirst));
        DPPerformanceV23 p = dp.performanceModule();
        DPSettlementV23 s = dp.settlement();
        bytes32 op = _op();
        vm.prank(MERCHANT);
        p.startPerformance(FIRST, 0, op);
        op = _op();
        vm.prank(MERCHANT);
        p.reportPerformance(FIRST, 0, DELIVERY, 80, EVIDENCE, op);
        op = _op();
        vm.expectRevert(Unauthorized.selector);
        vm.prank(BUYER);
        p.confirmPerformance(DELIVERY, EVIDENCE, op);
        vm.prank(VERIFIER);
        p.confirmPerformance(DELIVERY, EVIDENCE, op);
        bytes32 old = _invoice(s, FIRST, INVOICE, DELIVERY, 0, 80, true, MERCHANT);
        op = _op();
        vm.prank(MERCHANT);
        s.cancelInvoice(INVOICE, old, op);
        op = _op();
        vm.expectRevert(Unauthorized.selector);
        vm.prank(MERCHANT);
        s.submitInvoice(FIRST, SECOND, DELIVERY, 0, 80, EVIDENCE, true, op);
        vm.prank(VERIFIER);
        p.confirmInvoiceCorrection(DELIVERY, SECOND, EVIDENCE, op);
        bytes32 updated = _invoice(s, FIRST, SECOND, DELIVERY, 0, 80, true, MERCHANT);
        vm.expectRevert(InvalidState.selector);
        s.approveSettlement(SECOND, old, _op());
        s.approveAndSettle(SECOND, updated, 80, _op());
        require(_ledger(dp).P == 80 && s.getInvoice(INVOICE).state == DP23.InvoiceState.Cancelled, "no old claim");
    }

    function testS11S14L09IndependentTerminationAndZeroFinalIntent() public {
        DPProtocolV23 dp = _standard(100, DP23.ApprovalPolicy.Required);
        DP23.Terms memory t = _terms(100, DP23.PaymentOrder.PayFirst);
        t.earlyTermination = true;
        _open(dp, FIRST, t);
        DPPerformanceV23 p = dp.performanceModule();
        vm.warp(1200);
        vm.expectRevert(Unauthorized.selector);
        p.closePrice(FIRST, EVIDENCE, _op());
        require(_ledger(dp).Rc == 100, "time alone does not release");
        bytes32 op = _op();
        vm.prank(VERIFIER);
        p.assentClosure(FIRST, false, EVIDENCE, op);
        p.closePrice(FIRST, EVIDENCE, _op());
        require(
            _ledger(dp).B == 100 && _ledger(dp).Rc == 0 && p.performanceState(FIRST) == DP23.PerformanceState.Permitted,
            "unused prepayment released separately"
        );

        vm.warp(900);
        dp = _standard(100, DP23.ApprovalPolicy.None);
        t = _terms(80, DP23.PaymentOrder.PerformFirst);
        t.priceType = DP23.PriceType.CappedEstimate;
        _open(dp, FIRST, t);
        DPSettlementV23 s = dp.settlement();
        _report(s, FIRST, DELIVERY, 0, 20);
        _invoice(s, FIRST, INVOICE, DELIVERY, 0, 20, false, MERCHANT);
        op = _op();
        vm.expectRevert(InvalidState.selector);
        vm.prank(MERCHANT);
        s.submitInvoice(FIRST, SECOND, 0, 0, 0, EVIDENCE, true, op);
        s.finalize(INVOICE, 20, _op());
        _invoice(s, FIRST, SECOND, 0, 0, 0, true, MERCHANT);
        p = dp.performanceModule();
        vm.expectRevert(Unauthorized.selector);
        p.closePrice(FIRST, EVIDENCE, _op());
        require(_ledger(dp).Rc == 60 && _ledger(dp).P == 20, "zero does not release");
    }

    function testL05L07L08X14X22Y10S10S17SuccessorClaimsPrincipalCredit() public {
        DPProtocolV23 dp = _standard(100, DP23.ApprovalPolicy.Required);
        DP23.Terms memory t = _terms(100, DP23.PaymentOrder.PayFirst);
        t.direction = DP23.Direction.Sell;
        t.counterparty = BUYER;
        t.buyerConfirmationRequired = true;
        t.revenue = DP23.RevenueRoute.PrincipalCredit;
        bytes32 d = _propose(dp, FIRST, t);
        _accept(dp, FIRST, d, BUYER);
        bytes32 op = _op();
        vm.prank(BUYER);
        dp.depositBuyerEscrow{value: 100}(FIRST, d, op);
        dp.prepare(FIRST, d, _op());
        DPSettlementV23 s = dp.settlement();
        d = _invoice(s, FIRST, INVOICE, 0, 0, 100, true, address(this));
        s.approveSettlement(INVOICE, d, _op());
        vm.expectRevert(InvalidState.selector);
        s.finalize(INVOICE, 100, _op());
        op = _op();
        vm.prank(BUYER);
        s.confirmBuyerPayment(INVOICE, d, op);
        s.finalize(INVOICE, 100, _op());
        require(!dp.paymentDelivered(FIRST), "unclaimed principal credit");

        DPGovernanceV23 g = dp.governance();
        DPVaultV23 vault = dp.vault();
        DPPerformanceV23 p = dp.performanceModule();
        vm.expectRevert(Unauthorized.selector);
        g.setLegalHold(SECOND, DP23.HoldScope.FreeDP, 0, EVIDENCE, _op());
        vm.expectRevert(Unauthorized.selector);
        g.proposeControllerRecovery(SUCCESSOR, EVIDENCE, _op());
        op = _op();
        vm.prank(RECOVERY);
        bytes32 retired = g.proposeControllerRecovery(SUCCESSOR, EVIDENCE, op);
        op = _op();
        vm.prank(RECOVERY);
        g.cancelControllerRecovery(retired, op);
        op = _op();
        vm.prank(RECOVERY);
        bytes32 live = g.proposeControllerRecovery(SUCCESSOR, EVIDENCE, op);
        require(live != retired, "nonce changes");
        op = _op();
        vm.expectRevert(StaleTerms.selector);
        vm.prank(SUCCESSOR);
        g.acceptControllerRecovery(retired, true, op);
        vm.prank(SUCCESSOR);
        g.acceptControllerRecovery(live, true, op);
        vm.warp(950);
        g.executeControllerRecovery(live, _op());
        vm.expectRevert(Unauthorized.selector);
        vault.claim(1, 100, payable(address(this)), _op());
        op = _op();
        vm.prank(SUCCESSOR);
        vault.claim(1, 100, payable(SUCCESSOR), op);
        require(dp.paymentDelivered(FIRST) && _ledger(dp).D == 100, "new controller can receive");
        op = _op();
        vm.expectRevert(Unauthorized.selector);
        vm.prank(AGENT);
        p.startPerformance(FIRST, 0, op);
        op = _op();
        vm.prank(SUCCESSOR);
        g.assignExistingPerformer(FIRST, AGENT, EVIDENCE, op);
        op = _op();
        vm.prank(AGENT);
        p.startPerformance(FIRST, 0, op);
        op = _op();
        vm.prank(BUYER);
        p.raisePerformanceDispute(FIRST, EVIDENCE, op);
        vm.warp(1700);
        require(
            _ledger(dp).D == 100 && _ledger(dp).P == 0 && p.performanceDisputedAt(FIRST) != 0,
            "cash delivered before dispute persists"
        );
    }

    function testC07C09EqualFixedCapacityAndRefillEffect() public {
        for (uint256 variant; variant < 3; ++variant) {
            DP23.Mode mode = variant == 0 ? DP23.Mode.M1b : DP23.Mode.M2;
            DP23.Policy memory cfg =
                _policy(mode, DP23.ApprovalPolicy.None, DP23.ApprovalPolicy.None, DP23.ApprovalPolicy.None);
            if (variant == 1) _limit(cfg, DP23.Cap.Lifetime, 100);
            DPProtocolV23 dp = _deploy(mode, 100, cfg);
            _instant(dp, FIRST, 60, false);
            _instant(dp, SECOND, 40, false);
            dp.vault().fundManual{value: 20}(_op());
            _instant(dp, DELIVERY, 20, variant != 2);
            require(_ledger(dp).SBuy == (variant == 2 ? 120 : 100), "cumulative cap and refill");
        }
    }

    function testC10MatchedActivationExpiryOptOutAndReview() public {
        for (uint256 variant; variant < 3; ++variant) {
            vm.warp(900);
            DP23.Policy memory policy =
                _policy(DP23.Mode.M3, DP23.ApprovalPolicy.Required, DP23.ApprovalPolicy.None, DP23.ApprovalPolicy.None);
            if (variant == 1) policy.rules[0] = _rule(DP23.ApprovalPolicy.None, DP23.TimeoutPolicy.AutoAuthorize);
            if (variant == 2) policy.rules[0].timeout = DP23.TimeoutPolicy.ReferToReviewer;
            DPProtocolV23 dp = _deploy(DP23.Mode.M3, 100, policy);
            bytes32 digest = _open(dp, FIRST, _terms(70, DP23.PaymentOrder.PerformFirst));
            require(_ledger(dp).Rp == 70, "same initial reserve");
            if (variant == 1) {
                bytes32 op = _op();
                vm.prank(VERIFIER);
                dp.attestActivationNotice(FIRST, digest, EVIDENCE, op);
            }
            vm.warp(1000);
            dp.processActivationTimeout(FIRST, _op());
            DP23.Ledger memory a = _ledger(dp);
            if (variant == 0) {
                require(a.Rp == 0 && a.Rc == 0 && a.B == 100, "expiry");
            } else if (variant == 1) {
                require(a.Rp == 0 && a.Rc == 70, "finite opt-out");
            } else {
                require(
                    dp.getOrder(FIRST).status == DP23.OrderStatus.PreActivationReview && a.Rp == 70,
                    "review retains the same provisional amount"
                );
                vm.warp(1300);
                dp.cleanupPending(FIRST, _op());
                require(_ledger(dp).Rp == 0, "finite review");
            }
        }
    }

    function _instant(DPProtocolV23 dp, bytes32 id, uint256 amount, bool rejected) private {
        bytes32 digest = _propose(dp, id, _terms(amount, DP23.PaymentOrder.PayFirst));
        _accept(dp, id, digest, MERCHANT);
        bytes32 op = _op();
        if (rejected) vm.expectRevert(Capacity.selector);
        vm.prank(AGENT);
        dp.executeImmediate(id, digest, op);
    }
}
