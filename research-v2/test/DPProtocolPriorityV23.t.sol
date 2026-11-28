// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {
    DP23,
    DPProtocolV23,
    DPGovernanceV23,
    DPSettlementV23,
    DPPerformanceV23,
    InvalidInput,
    InvalidState
} from "../src/DPProtocolV23.sol";
import {ProtocolFixtureV23} from "./DPProtocolV23.t.sol";

contract DPProtocolPriorityV23Test is ProtocolFixtureV23 {
    bytes32 private constant NEXT_DELIVERY = bytes32(uint256(202));
    bytes32 private constant NEXT_INVOICE = bytes32(uint256(302));

    function testRANomineeIsReservedWithoutPausingOrdinaryBusiness() public {
        DPProtocolV23 dp = _account(DP23.ApprovalPolicy.None);
        DPGovernanceV23 g = dp.governance();
        g.setMerchant(SUCCESSOR, true, _op());

        bytes32 digest = _propose(dp, FIRST, _terms(10, DP23.PaymentOrder.PayFirst));
        _accept(dp, FIRST, digest, MERCHANT);
        bytes32 op = _op();
        vm.prank(AGENT);
        dp.executeImmediate(FIRST, digest, op);

        bytes32 recoveryId = _nominate(g);
        uint256 version = g.mandateVersion();
        DP23.Policy memory policy = g.getPolicy(version);
        op = _op();
        policy.agent = SUCCESSOR;
        vm.expectRevert(InvalidInput.selector);
        g.configureMandate(policy, op);
        policy.agent = AGENT;
        policy.roles.verifier = SUCCESSOR;
        vm.expectRevert(InvalidInput.selector);
        g.configureMandate(policy, op);
        policy.roles.verifier = VERIFIER;
        policy.roles.arbiter = SUCCESSOR;
        vm.expectRevert(InvalidInput.selector);
        g.configureMandate(policy, op);
        policy.roles.arbiter = ARBITER;
        policy.roles.fallbackReviewer = SUCCESSOR;
        vm.expectRevert(InvalidInput.selector);
        g.configureMandate(policy, op);
        require(g.mandateVersion() == version && !dp.operationUsed(op), "rejected grant changed state");

        vm.prank(SUCCESSOR);
        g.acceptControllerRecovery(recoveryId, true, op);
        DP23.Terms memory terms = _terms(20, DP23.PaymentOrder.PerformFirst);
        terms.counterparty = SUCCESSOR;
        bytes32 proposalId = bytes32(uint256(999));
        op = _op();
        vm.expectRevert(InvalidInput.selector);
        vm.prank(AGENT);
        dp.propose(proposalId, terms, new DP23.StageTerms[](0), op);
        require(!dp.orderExists(proposalId) && !dp.operationUsed(op), "prelisted nominee became a counterparty");

        terms.direction = DP23.Direction.Sell;
        terms.counterparty = BUYER;
        terms.security = 5;
        bytes32 offer = _propose(dp, SECOND, terms);
        _accept(dp, SECOND, offer, BUYER);
        vm.prank(BUYER);
        dp.depositBuyerEscrow{value: 20}(SECOND, offer, op);
        dp.prepare(SECOND, offer, _op());
        op = _op();
        vm.expectRevert(InvalidInput.selector);
        g.assignExistingPerformer(SECOND, SUCCESSOR, EVIDENCE, op);
        dp.vault().withdrawFree(1, payable(address(this)), op);

        bytes32 holdId = bytes32(uint256(55));
        op = _op();
        vm.prank(LEGAL);
        g.setLegalHold(holdId, DP23.HoldScope.FreeDP, 0, EVIDENCE, op);
        bytes32 ledgerBefore = keccak256(abi.encode(_ledger(dp)));
        bytes32 orderBefore = keccak256(abi.encode(dp.getOrder(SECOND)));
        bytes32 lotBefore = keccak256(abi.encode(dp.vault().getCreditLot(1)));
        vm.warp(950);
        g.executeControllerRecovery(recoveryId, _op());
        require(dp.controller() == SUCCESSOR && g.paused(), "nominee recovery did not execute");
        require(keccak256(abi.encode(_ledger(dp))) == ledgerBefore, "recovery changed the ledger");
        require(keccak256(abi.encode(dp.getOrder(SECOND))) == orderBefore, "recovery changed sale terms");
        require(keccak256(abi.encode(dp.vault().getCreditLot(1))) == lotBefore, "recovery changed merchant credit");
        require(g.getHold(holdId).active, "recovery cleared independent hold");
        _claim(dp, 1, 10, MERCHANT);
    }

    function testRACancellationReleasesNomineeReservation() public {
        DPProtocolV23 dp = _account(DP23.ApprovalPolicy.None);
        DPGovernanceV23 g = dp.governance();
        bytes32 recoveryId = _nominate(g);
        bytes32 op = _op();
        vm.prank(SUCCESSOR);
        g.acceptControllerRecovery(recoveryId, true, op);
        op = _op();
        vm.prank(SUCCESSOR);
        g.acceptControllerRecovery(recoveryId, false, op);

        op = _op();
        vm.expectRevert(InvalidInput.selector);
        g.setMerchant(SUCCESSOR, true, op);
        require(!dp.operationUsed(op), "nomination remains active after declining acceptance");
        bytes32 cancelOp = _op();
        vm.prank(RECOVERY);
        g.cancelControllerRecovery(recoveryId, cancelOp);
        g.setMerchant(SUCCESSOR, true, op);
        require(g.merchantAllowed(SUCCESSOR), "cancelled nomination still blocks new roles");

        DP23.Policy memory policy = g.getPolicy(g.mandateVersion());
        policy.agent = SUCCESSOR;
        g.configureMandate(policy, _op());
        op = _op();
        vm.expectRevert(InvalidInput.selector);
        vm.prank(RECOVERY);
        g.proposeControllerRecovery(SUCCESSOR, EVIDENCE, op);
        require(!dp.operationUsed(op), "participant became a nominee");
    }

    function testRCTerminationBlocksExistingAndNewExchangeThenAllowsCancellation() public {
        DPProtocolV23 dp = _exchangeOrder();
        DPSettlementV23 s = dp.settlement();
        DPPerformanceV23 p = dp.performanceModule();
        bytes32 digest = _approveExchange(s, INVOICE, DELIVERY, 0, 30, false);
        _terminate(p);
        bytes32 orderBefore = keccak256(abi.encode(dp.getOrder(FIRST)));
        bytes32 invoiceBefore = keccak256(abi.encode(s.getInvoice(INVOICE)));
        bytes32 ledgerBefore = keccak256(abi.encode(_ledger(dp)));

        bytes32 op = _op();
        vm.expectRevert(InvalidState.selector);
        s.executeAtomicExchange(INVOICE, digest, op);
        DPSettlementV23.Submission memory next =
            DPSettlementV23.Submission(FIRST, NEXT_INVOICE, NEXT_DELIVERY, 1, 50, EVIDENCE, true);
        vm.expectRevert(InvalidState.selector);
        vm.prank(MERCHANT);
        s.submitConditionalExchangeInvoice(next, op);
        require(!dp.operationUsed(op), "blocked exchange consumed an operation ID");
        require(!s.invoiceExists(NEXT_INVOICE) && p.exchangeInvoice(NEXT_DELIVERY) == 0, "new entitlement was booked");
        require(p.mockOwner(DELIVERY) == MERCHANT && !p.mockConsumed(DELIVERY), "approved entitlement moved");
        require(s.Q(FIRST) == 30 && keccak256(abi.encode(s.getInvoice(INVOICE))) == invoiceBefore, "invoice changed");
        require(keccak256(abi.encode(dp.getOrder(FIRST))) == orderBefore, "order changed");
        require(keccak256(abi.encode(_ledger(dp))) == ledgerBefore, "ledger changed");

        vm.prank(MERCHANT);
        s.cancelInvoice(INVOICE, digest, op);
        require(s.Q(FIRST) == 0 && p.exchangeInvoice(DELIVERY) == 0, "cancellation did not free the booking");
        require(
            keccak256(abi.encode(_ledger(dp))) == ledgerBefore && dp.getOrder(FIRST).K == 80, "cancellation moved funds"
        );
    }

    function testRCEarlierExchangeCreditSurvivesTerminationAndOutstandingInvoiceReview() public {
        DPProtocolV23 dp = _exchangeOrder();
        DPSettlementV23 s = dp.settlement();
        DPPerformanceV23 p = dp.performanceModule();
        bytes32 firstDigest = _approveExchange(s, INVOICE, DELIVERY, 0, 30, false);
        bytes32 nextDigest = _approveExchange(s, NEXT_INVOICE, NEXT_DELIVERY, 1, 50, true);
        s.executeAtomicExchange(INVOICE, firstDigest, _op());
        require(p.mockConsumed(DELIVERY) && p.mockOwner(DELIVERY) == address(dp), "first stage did not exchange");

        _terminate(p);
        bytes32 op = _op();
        vm.expectRevert(InvalidState.selector);
        s.executeAtomicExchange(NEXT_INVOICE, nextDigest, op);
        require(!dp.operationUsed(op) && !p.mockConsumed(NEXT_DELIVERY), "terminated stage moved");
        require(s.Q(FIRST) == 50 && _ledger(dp).P == 30 && _ledger(dp).Rc == 50, "prior credit changed");

        vm.warp(1500);
        s.processSettlementTimeout(NEXT_INVOICE, op);
        require(s.getInvoice(NEXT_INVOICE).state == DP23.InvoiceState.Review, "unexecuted invoice did not enter review");
        op = _op();
        vm.expectRevert(InvalidInput.selector);
        vm.prank(ARBITER);
        s.resolveDispute(NEXT_INVOICE, 50, 0, EVIDENCE, op);
        vm.prank(ARBITER);
        s.resolveDispute(NEXT_INVOICE, 0, 50, EVIDENCE, op);
        require(s.Q(FIRST) == 0 && _ledger(dp).Rc == 0 && _ledger(dp).P == 30, "review changed the prior credit");
        _claim(dp, 1, 30, MERCHANT);
        require(_ledger(dp).D == 30 && _ledger(dp).B == 70, "earlier exchange could not be collected");
    }

    function _account(DP23.ApprovalPolicy settlementPolicy) private returns (DPProtocolV23) {
        DP23.Mode mode = DP23.Mode.M3;
        return _deploy(mode, 100, _policy(mode, DP23.ApprovalPolicy.None, DP23.ApprovalPolicy.None, settlementPolicy));
    }

    function _nominate(DPGovernanceV23 g) private returns (bytes32) {
        bytes32 op = _op();
        vm.prank(RECOVERY);
        return g.proposeControllerRecovery(SUCCESSOR, EVIDENCE, op);
    }

    function _exchangeOrder() private returns (DPProtocolV23 dp) {
        dp = _account(DP23.ApprovalPolicy.Required);
        DP23.Terms memory terms = _terms(80, DP23.PaymentOrder.AtomicExchange);
        terms.verification = DP23.VerificationType.AtomicTestDelivery;
        DP23.StageTerms[] memory stages = new DP23.StageTerms[](2);
        stages[0] = DP23.StageTerms(30, 1500, 1600, DELIVERY);
        stages[1] = DP23.StageTerms(50, 1500, 1600, NEXT_DELIVERY);
        bytes32 digest = _proposePlan(dp, FIRST, terms, stages);
        _accept(dp, FIRST, digest, MERCHANT);
        dp.prepare(FIRST, digest, _op());
        DPPerformanceV23 p = dp.performanceModule();
        bytes32 op = _op();
        vm.prank(MERCHANT);
        p.registerMockEntitlement(DELIVERY, op);
        op = _op();
        vm.prank(MERCHANT);
        p.registerMockEntitlement(NEXT_DELIVERY, op);
    }

    function _approveExchange(
        DPSettlementV23 s,
        bytes32 invoice,
        bytes32 entitlement,
        uint8 stage,
        uint256 amount,
        bool finalInvoice
    ) private returns (bytes32 digest) {
        DPSettlementV23.Submission memory sub = DPSettlementV23.Submission(
            FIRST, invoice, entitlement, stage, amount, EVIDENCE, finalInvoice
        );
        bytes32 op = _op();
        vm.prank(MERCHANT);
        digest = s.submitConditionalExchangeInvoice(sub, op);
        s.approveSettlement(invoice, digest, _op());
    }

    function _terminate(DPPerformanceV23 p) private {
        p.assentClosure(FIRST, true, EVIDENCE, _op());
        bytes32 op = _op();
        vm.prank(MERCHANT);
        p.assentClosure(FIRST, true, EVIDENCE, op);
        p.terminatePerformance(FIRST, EVIDENCE, _op());
        require(p.performanceState(FIRST) == DP23.PerformanceState.Terminated, "termination did not take effect");
    }
}
