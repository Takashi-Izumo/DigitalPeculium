// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {DPManagerV2 as DP} from "../src/DPManagerV2.sol";

interface Vm {
    struct Log {
        bytes32[] topics;
        bytes data;
        address emitter;
    }

    function deal(address account, uint256 balance) external;
    function prank(address sender) external;
    function warp(uint256 timestamp) external;
    function chainId(uint256 chainId_) external;
    function expectRevert(bytes4 selector) external;
    function recordLogs() external;
    function getRecordedLogs() external returns (Log[] memory);
}

abstract contract DPFixture {
    Vm internal constant vm = Vm(address(uint160(uint256(keccak256("hevm cheat code")))));
    address internal constant AGENT = address(0xa001);
    address internal constant SECOND_AGENT = address(0xa002);
    address internal constant MERCHANT = address(0xb001);
    address internal constant SECOND_MERCHANT = address(0xb002);
    address internal constant ARBITER = address(0xc001);
    address internal constant STRANGER = address(0xd001);
    bytes32 internal constant PURPOSE = keccak256("repair");
    bytes32 internal constant TERMS = keccak256("synthetic liability terms");
    bytes32 internal constant EVIDENCE = keccak256("synthetic performance or dispute evidence");
    uint64 internal constant START = 1000;
    uint64 internal constant ADMISSION = 1600;
    uint64 internal constant PERFORMANCE = 1800;
    uint64 internal constant END = 2000;
    uint256 private operationSequence;

    receive() external payable {}

    function setUp() public virtual {
        vm.warp(START);
        vm.deal(address(this), 10_000_000);
        vm.deal(MERCHANT, 0);
        vm.deal(SECOND_MERCHANT, 0);
    }

    function _new(DP.Mode mode, uint256 opening, DP.Confirmation confirmation) internal returns (DP dp) {
        return _newWithCap(mode, opening, confirmation, mode == DP.Mode.M1b ? 100 : 0, false);
    }

    function _newWithCap(DP.Mode mode, uint256 opening, DP.Confirmation confirmation, uint256 cap, bool conflicts)
        internal
        returns (DP dp)
    {
        dp = new DP(mode, cap);
        _configure(dp, AGENT, confirmation, conflicts);
        dp.setMerchant(MERCHANT, true);
        dp.setMerchant(SECOND_MERCHANT, true);
        dp.setPurpose(PURPOSE, true);
        if (opening != 0) dp.fund{value: opening}(_op());
    }

    function _configure(DP dp, address agent, DP.Confirmation confirmation, bool conflicts) internal {
        dp.configureMandate(
            agent, START, END, confirmation, confirmation == DP.Confirmation.AboveThreshold ? 10 : 0, conflicts
        );
    }

    function _proposal(DP dp, uint256 id, uint256 amount, address beneficiary, DP.Payment payment)
        internal
        view
        returns (DP.Proposal memory)
    {
        (address agent, uint256 version,,,,,,) = dp.mandate();
        bool deferred = payment == DP.Payment.Deferred;
        return DP.Proposal({
            requestId: bytes32(id),
            mandateVersion: version,
            agent: agent,
            beneficiary: beneficiary,
            amount: amount,
            purpose: PURPOSE,
            admissionDeadline: ADMISSION,
            performanceDeadline: deferred ? PERFORMANCE : 0,
            liabilityTerms: TERMS,
            arbiter: deferred ? ARBITER : address(0),
            payment: payment,
            conflict: false
        });
    }

    function _op() internal returns (bytes32) {
        return bytes32(++operationSequence);
    }

    function _accept(DP dp, DP.Proposal memory proposal) internal {
        vm.prank(proposal.beneficiary);
        dp.accept(proposal);
    }

    function _admit(DP dp, DP.Proposal memory proposal, bytes32 operationId) internal {
        vm.prank(proposal.agent);
        dp.admit(proposal, operationId);
    }

    function _open(DP dp, DP.Proposal memory proposal) internal {
        _accept(dp, proposal);
        _admit(dp, proposal, _op());
    }

    function _report(DP dp, DP.Proposal memory proposal) internal {
        bytes32 id = _op();
        vm.prank(proposal.beneficiary);
        dp.reportPerformance(proposal.requestId, id, EVIDENCE);
    }

    function _claim(DP dp, address beneficiary, uint256 amount) internal {
        bytes32 id = _op();
        vm.prank(beneficiary);
        dp.claim(id, amount);
    }

    function _expectAdmit(DP dp, DP.Proposal memory proposal, bytes4 reason) internal {
        bytes32 id = _op();
        DP.Accounting memory beforeState = dp.accounting();
        vm.expectRevert(reason);
        _admit(dp, proposal, id);
        _unchanged(dp, beforeState);
        require(!dp.operationUsed(id), "failed admission consumed an operation");
    }

    function _unchanged(DP dp, DP.Accounting memory previous) internal view {
        require(keccak256(abi.encode(dp.accounting())) == keccak256(abi.encode(previous)), "accounting changed");
    }

    function _state(DP dp, uint256 B, uint256 C, uint256 R, uint256 F, uint256 S, uint256 P, uint256 D) internal view {
        DP.Accounting memory a = dp.accounting();
        require(a.B == B && a.C == C && a.R == R && a.F == F, "B/C/R/F");
        require(a.S == S && a.P == P && a.D == D, "S/P/D");
        require(a.B == a.I - a.W - a.S && a.S == a.P + a.D, "conservation");
        require(a.F == a.B - a.R && a.cash == a.B + a.P + a.surplus, "cash and backing");
        require(dp.available() == F && dp.reserved() == R, "backing getters");
    }

    function _policy(DP.Mode mode) internal pure returns (bool) {
        return mode == DP.Mode.M1a || mode == DP.Mode.M1b || mode == DP.Mode.M3;
    }
}

contract DPGateTest is DPFixture {
    function testIndependentAuthenticationAndWhitelists() public {
        DP dp = _new(DP.Mode.M3, 100, DP.Confirmation.AboveThreshold);
        DP.Proposal memory p = _proposal(dp, 1, 40, MERCHANT, DP.Payment.Immediate);
        _expectAdmit(dp, p, DP.ConfirmationRequired.selector);
        vm.expectRevert(DP.Unauthorized.selector);
        vm.prank(AGENT);
        dp.approve(p, ADMISSION);
        dp.approve(p, ADMISSION);
        _expectAdmit(dp, p, DP.AcceptanceRequired.selector);
        vm.expectRevert(DP.Unauthorized.selector);
        vm.prank(SECOND_MERCHANT);
        dp.accept(p);
        _accept(dp, p);
        vm.expectRevert(DP.Unauthorized.selector);
        vm.prank(STRANGER);
        dp.admit(p, bytes32(uint256(900)));
        p.purpose = keccak256("unsupported purpose");
        _expectAdmit(dp, p, DP.PurposeNotPermitted.selector);
        p.purpose = PURPOSE;
        p.beneficiary = STRANGER;
        _expectAdmit(dp, p, DP.MerchantNotPermitted.selector);
        p.beneficiary = MERCHANT;
        _admit(dp, p, _op());
        _state(dp, 60, 0, 0, 60, 40, 40, 0);
    }

    function testCanonicalTermsBindEveryFieldAndTheTwoRecords() public {
        DP dp = _new(DP.Mode.M3, 300, DP.Confirmation.EveryOrder);
        DP.Proposal memory original = _proposal(dp, 1, 80, MERCHANT, DP.Payment.Deferred);
        dp.approve(original, ADMISSION);
        _accept(dp, original);
        bytes32 digest = dp.digest(original);
        bytes32 expected = keccak256(
            abi.encode(
                keccak256("DigitalPeculium.Proposal.v1"), block.chainid, address(dp), address(this), uint8(1), original
            )
        );
        require(digest == expected, "ABI encoding");
        bytes32 otherPurpose = keccak256("other purpose");
        dp.setPurpose(otherPurpose, true);
        original = _proposal(dp, 2, 80, MERCHANT, DP.Payment.Deferred);
        digest = dp.digest(original);
        dp.approve(original, ADMISSION);
        _accept(dp, original);
        for (uint256 i; i < 7; ++i) {
            DP.Proposal memory changed = _proposal(dp, 2, 80, MERCHANT, DP.Payment.Deferred);
            if (i == 0) changed.amount = 81;
            if (i == 1) changed.beneficiary = SECOND_MERCHANT;
            if (i == 2) changed.purpose = otherPurpose;
            if (i == 3) changed.liabilityTerms = keccak256("different liability terms");
            if (i == 4) changed.arbiter = STRANGER;
            if (i == 5) changed.performanceDeadline++;
            if (i == 6) changed.conflict = true;
            require(dp.digest(changed) != digest, "alteration must change digest");
            _expectAdmit(dp, changed, DP.ConfirmationRequired.selector);
            dp.approve(changed, ADMISSION);
            _expectAdmit(dp, changed, DP.AcceptanceRequired.selector);
        }
        _admit(dp, original, _op());
        DP.Order memory item = dp.order(original.requestId);
        require(item.proposalDigest == digest && item.requiredApprovalUntil == ADMISSION, "gate snapshot");
        require(item.releaseRuleVersion == 1 && item.arbiter == ARBITER, "release snapshot");
    }

    function testExpiryAndInclusiveBoundary() public {
        DP dp = _new(DP.Mode.M3, 100, DP.Confirmation.AboveThreshold);
        DP.Proposal memory p = _proposal(dp, 1, 40, MERCHANT, DP.Payment.Immediate);
        vm.expectRevert(DP.InvalidApprovalExpiry.selector);
        dp.approve(p, ADMISSION + 1);
        dp.approve(p, START + 1);
        _accept(dp, p);
        vm.warp(START + 2);
        _expectAdmit(dp, p, DP.ConfirmationExpired.selector);
        dp.approve(p, ADMISSION);
        vm.warp(ADMISSION);
        _admit(dp, p, _op());
        DP.Proposal memory expired = _proposal(dp, 2, 10, MERCHANT, DP.Payment.Immediate);
        vm.warp(ADMISSION + 1);
        _expectAdmit(dp, expired, DP.AdmissionExpired.selector);

        p = _proposal(dp, 3, 10, MERCHANT, DP.Payment.Immediate);
        p.admissionDeadline = END + 10;
        _accept(dp, p);
        vm.warp(END + 1);
        _expectAdmit(dp, p, DP.MandateInactive.selector);
        dp.configureMandate(AGENT, END + 5, END + 20, DP.Confirmation.None, 0, false);
        p = _proposal(dp, 4, 10, MERCHANT, DP.Payment.Immediate);
        p.admissionDeadline = END + 20;
        _accept(dp, p);
        _expectAdmit(dp, p, DP.MandateInactive.selector);
        vm.warp(END + 5);
        _admit(dp, p, _op());
    }

    function testRevocationsAndProspectiveVersioning() public {
        DP dp = _new(DP.Mode.M3, 100, DP.Confirmation.AboveThreshold);
        DP.Proposal memory p = _proposal(dp, 1, 40, MERCHANT, DP.Payment.Immediate);
        dp.approve(p, ADMISSION);
        _accept(dp, p);
        vm.prank(MERCHANT);
        dp.withdrawAcceptance(p);
        _expectAdmit(dp, p, DP.AcceptanceRequired.selector);
        _accept(dp, p);
        dp.revokeApproval(dp.digest(p));
        _expectAdmit(dp, p, DP.ConfirmationRequired.selector);
        dp.approve(p, ADMISSION);
        dp.setPurpose(PURPOSE, true);
        require(dp.accepted(dp.digest(p)), "no-op permission refresh altered evidence");
        dp.setMerchant(SECOND_MERCHANT, false);
        _expectAdmit(dp, p, DP.StaleMandate.selector);
        DP.Proposal memory revised = _proposal(dp, 1, 40, MERCHANT, DP.Payment.Immediate);
        _expectAdmit(dp, revised, DP.ConfirmationRequired.selector);
        dp.approve(revised, ADMISSION);
        _expectAdmit(dp, revised, DP.AcceptanceRequired.selector);
        _open(dp, revised);
    }

    function testEveryOrderAndDeclaredConflict() public {
        DP all = _new(DP.Mode.M1a, 100, DP.Confirmation.EveryOrder);
        DP.Proposal memory p = _proposal(all, 1, 1, MERCHANT, DP.Payment.Immediate);
        _accept(all, p);
        _expectAdmit(all, p, DP.ConfirmationRequired.selector);
        all.approve(p, ADMISSION);
        _admit(all, p, _op());

        DP conflict = _newWithCap(DP.Mode.M3, 100, DP.Confirmation.None, 0, true);
        p = _proposal(conflict, 1, 1, MERCHANT, DP.Payment.Immediate);
        p.conflict = true;
        _accept(conflict, p);
        _expectAdmit(conflict, p, DP.ConfirmationRequired.selector);
        conflict.approve(p, ADMISSION);
        _admit(conflict, p, _op());
    }

    function testExceptionalApprovalCannotCreateBackingOrBypassCap() public {
        DP protectedAccount = _new(DP.Mode.M3, 100, DP.Confirmation.AboveThreshold);
        DP.Proposal memory p = _proposal(protectedAccount, 1, 101, MERCHANT, DP.Payment.Immediate);
        protectedAccount.approve(p, ADMISSION);
        _accept(protectedAccount, p);
        _expectAdmit(protectedAccount, p, DP.InsufficientAvailable.selector);
        protectedAccount.fund{value: 1}(_op());
        _admit(protectedAccount, p, _op());
        _state(protectedAccount, 0, 0, 0, 0, 101, 101, 0);

        DP capped = _newWithCap(DP.Mode.M1b, 200, DP.Confirmation.AboveThreshold, 3, false);
        p = _proposal(capped, 1, 40, MERCHANT, DP.Payment.Immediate);
        capped.approve(p, ADMISSION);
        _accept(capped, p);
        _expectAdmit(capped, p, DP.CapExceeded.selector);
        p = _proposal(capped, 2, 3, MERCHANT, DP.Payment.Immediate);
        _open(capped, p);
        _state(capped, 197, 0, 0, 197, 3, 3, 0);
    }

    function testDomainSeparationAcrossDeploymentsAndChains() public {
        DP a = _new(DP.Mode.M3, 100, DP.Confirmation.EveryOrder);
        DP b = _new(DP.Mode.M3, 100, DP.Confirmation.EveryOrder);
        DP.Proposal memory p = _proposal(a, 1, 10, MERCHANT, DP.Payment.Immediate);
        a.approve(p, ADMISSION);
        _accept(a, p);
        bytes32 original = a.digest(p);
        require(b.digest(p) != original, "deployment separation");
        _expectAdmit(b, p, DP.ConfirmationRequired.selector);
        b.approve(p, ADMISSION);
        _expectAdmit(b, p, DP.AcceptanceRequired.selector);

        uint256 chain = block.chainid;
        vm.chainId(chain + 1);
        require(a.digest(p) != original, "chain separation");
        _expectAdmit(a, p, DP.ConfirmationRequired.selector);
        a.approve(p, ADMISSION);
        _expectAdmit(a, p, DP.AcceptanceRequired.selector);
        vm.chainId(chain);
        _admit(a, p, _op());
    }

    function testInvalidInputsAndUnauthorizedPrincipalActions() public {
        vm.expectRevert(DP.InvalidConfiguration.selector);
        new DP(DP.Mode.M1b, 0);
        vm.expectRevert(DP.InvalidConfiguration.selector);
        new DP(DP.Mode.M2, 10);
        DP dp = _new(DP.Mode.M2, 100, DP.Confirmation.None);
        vm.expectRevert(DP.InvalidIdentity.selector);
        _configure(dp, address(this), DP.Confirmation.None, false);
        vm.expectRevert(DP.InvalidConfiguration.selector);
        _configure(dp, AGENT, DP.Confirmation.EveryOrder, false);
        vm.expectRevert(DP.Unauthorized.selector);
        vm.prank(AGENT);
        dp.withdraw(bytes32(uint256(301)), 1);
        vm.expectRevert(DP.InvalidAmount.selector);
        dp.fund(bytes32(uint256(302)));
        vm.expectRevert(DP.InvalidAmount.selector);
        dp.withdraw(bytes32(uint256(303)), 0);
        vm.expectRevert(DP.InvalidOperationId.selector);
        dp.withdraw(bytes32(0), 1);

        DP.Proposal memory p = _proposal(dp, 1, 0, MERCHANT, DP.Payment.Immediate);
        _expectAdmit(dp, p, DP.InvalidAmount.selector);
        p.amount = 10;
        p.beneficiary = address(0);
        _expectAdmit(dp, p, DP.InvalidIdentity.selector);
        p.beneficiary = MERCHANT;
        p.arbiter = ARBITER;
        _expectAdmit(dp, p, DP.InvalidTerms.selector);
        p = _proposal(dp, 2, 10, MERCHANT, DP.Payment.Deferred);
        p.arbiter = MERCHANT;
        _expectAdmit(dp, p, DP.InvalidIdentity.selector);
        p.arbiter = ARBITER;
        p.performanceDeadline = ADMISSION - 1;
        _expectAdmit(dp, p, DP.InvalidTerms.selector);
        p = _proposal(dp, 0, 10, MERCHANT, DP.Payment.Immediate);
        _expectAdmit(dp, p, DP.InvalidTerms.selector);
    }
}

contract DPLifecycleTest is DPFixture {
    function testPartialSettlementPersistsAcrossSuspensionReplacementAndRevocations() public {
        DP dp = _new(DP.Mode.M3, 100, DP.Confirmation.AboveThreshold);
        DP.Proposal memory p = _proposal(dp, 1, 80, MERCHANT, DP.Payment.Deferred);
        dp.approve(p, ADMISSION);
        _open(dp, p);
        bytes32 originalOrder = keccak256(abi.encode(dp.order(p.requestId)));
        dp.suspend(true);
        dp.setMerchant(MERCHANT, false);
        _configure(dp, SECOND_AGENT, DP.Confirmation.EveryOrder, true);
        dp.revokeApproval(dp.digest(p));
        vm.prank(MERCHANT);
        dp.withdrawAcceptance(p);
        require(keccak256(abi.encode(dp.order(p.requestId))) == originalOrder, "admitted order changed");
        DP.Proposal memory q = _proposal(dp, 2, 1, SECOND_MERCHANT, DP.Payment.Immediate);
        _expectAdmit(dp, q, DP.MandateInactive.selector);
        vm.expectRevert(DP.InsufficientAvailable.selector);
        dp.withdraw(bytes32(uint256(301)), 21);
        dp.withdraw(_op(), 20);
        _report(dp, p);
        dp.settle(p.requestId, _op(), 30);
        _state(dp, 50, 50, 50, 0, 30, 30, 0);
        dp.settle(p.requestId, _op(), 50);
        _state(dp, 0, 0, 0, 0, 80, 80, 0);
        _claim(dp, MERCHANT, 80);
        _state(dp, 0, 0, 0, 0, 80, 0, 80);
        require(MERCHANT.balance == 80 && dp.order(p.requestId).status == DP.Status.Closed, "delivery and closure");
        dp.suspend(false);
        _expectAdmit(dp, q, DP.StaleMandate.selector);
    }

    function testDisputedRemaindersAndAuthorizedResolution() public {
        DP dp = _new(DP.Mode.M2, 100, DP.Confirmation.None);
        DP.Proposal memory p = _proposal(dp, 1, 80, MERCHANT, DP.Payment.Deferred);
        _open(dp, p);
        bytes32 report = _op();
        vm.expectRevert(DP.Unauthorized.selector);
        vm.prank(STRANGER);
        dp.reportPerformance(p.requestId, report, EVIDENCE);
        _report(dp, p);
        vm.expectRevert(DP.Unauthorized.selector);
        vm.prank(SECOND_MERCHANT);
        dp.raiseDispute(p.requestId, report, EVIDENCE);
        dp.raiseDispute(p.requestId, _op(), EVIDENCE);

        vm.expectRevert(DP.InvalidOrderStatus.selector);
        dp.settle(p.requestId, report, 30);
        vm.expectRevert(DP.Unauthorized.selector);
        dp.release(p.requestId, report, 10);
        vm.expectRevert(DP.Unauthorized.selector);
        dp.resolveDispute(p.requestId, report, 30, 10);
        vm.expectRevert(DP.InvalidAmount.selector);
        vm.prank(ARBITER);
        dp.resolveDispute(p.requestId, report, 30, type(uint256).max);
        require(!dp.operationUsed(report), "failed operation consumed ID");

        vm.warp(PERFORMANCE + 100);
        _state(dp, 100, 80, 80, 20, 0, 0, 0);
        vm.prank(ARBITER);
        dp.resolveDispute(p.requestId, report, 30, 10);
        _state(dp, 70, 40, 40, 30, 30, 30, 0);
        require(dp.order(p.requestId).status == DP.Status.Disputed, "remainder lost dispute status");
        bytes32 finalResolution = _op();
        vm.prank(ARBITER);
        dp.resolveDispute(p.requestId, finalResolution, 20, 20);
        _state(dp, 50, 0, 0, 50, 50, 50, 0);
        DP.Order memory item = dp.order(p.requestId);
        require(item.status == DP.Status.Closed && item.allocated == 50 && item.released == 30, "final resolution");
    }

    function testDeadlineIsAnEvidenceMarkerAndNeverReleasesBacking() public {
        DP dp = _new(DP.Mode.M2, 100, DP.Confirmation.None);
        DP.Proposal memory p = _proposal(dp, 1, 80, MERCHANT, DP.Payment.Deferred);
        _open(dp, p);
        vm.warp(PERFORMANCE + 1);
        _state(dp, 100, 80, 80, 20, 0, 0, 0);
        require(dp.order(p.requestId).status == DP.Status.Reserved, "automatic expiry");
        vm.recordLogs();
        _report(dp, p);
        Vm.Log[] memory logs = vm.getRecordedLogs();
        require(logs.length == 1, "expected one report event");
        require(logs[0].topics[0] == keccak256("PerformanceReported(bytes32,bytes32,bytes32,bool)"), "report topic");
        (bytes32 evidence, bool late) = abi.decode(logs[0].data, (bytes32, bool));
        require(evidence == EVIDENCE && late, "late performance evidence");
        dp.settle(p.requestId, _op(), 80);
        _state(dp, 20, 0, 0, 20, 80, 80, 0);
    }

    function testBeneficiaryPartialReleaseBeforeAndDuringDispute() public {
        DP dp = _new(DP.Mode.M4, 100, DP.Confirmation.None);
        DP.Proposal memory p = _proposal(dp, 1, 80, MERCHANT, DP.Payment.Deferred);
        _open(dp, p);
        bytes32 partialRelease = _op();
        vm.prank(MERCHANT);
        dp.release(p.requestId, partialRelease, 20);
        _state(dp, 100, 60, 60, 40, 0, 0, 0);
        bytes32 dispute = _op();
        vm.prank(MERCHANT);
        dp.raiseDispute(p.requestId, dispute, EVIDENCE);
        bytes32 secondRelease = _op();
        vm.prank(MERCHANT);
        dp.release(p.requestId, secondRelease, 59);
        require(dp.order(p.requestId).status == DP.Status.Disputed, "beneficiary release cleared dispute");
        _state(dp, 100, 1, 1, 99, 0, 0, 0);
        bytes32 lastRelease = _op();
        vm.prank(MERCHANT);
        dp.release(p.requestId, lastRelease, 1);
        _state(dp, 100, 0, 0, 100, 0, 0, 0);
    }

    function testReplayAndRollbackWithUsableAmounts() public {
        DP dp = _new(DP.Mode.M2, 100, DP.Confirmation.None);
        DP.Proposal memory p = _proposal(dp, 1, 80, MERCHANT, DP.Payment.Deferred);
        bytes32 admitId = _op();
        _accept(dp, p);
        _admit(dp, p, admitId);
        _expectAdmit(dp, p, DP.RequestConsumed.selector);
        _report(dp, p);
        bytes32 settleId = _op();
        dp.settle(p.requestId, settleId, 30);
        DP.Accounting memory prior = dp.accounting();
        vm.expectRevert(DP.OperationAlreadyUsed.selector);
        dp.settle(p.requestId, settleId, 1);
        _unchanged(dp, prior);

        bytes32 claimId = _op();
        vm.prank(MERCHANT);
        dp.claim(claimId, 10);
        prior = dp.accounting();
        vm.expectRevert(DP.OperationAlreadyUsed.selector);
        vm.prank(MERCHANT);
        dp.claim(claimId, 1);
        vm.expectRevert(DP.OperationAlreadyUsed.selector);
        dp.withdraw(admitId, 1);
        _unchanged(dp, prior);

        dp.settle(p.requestId, _op(), 50);
        _expectAdmit(dp, p, DP.RequestConsumed.selector);
        dp.withdraw(_op(), 20);
        _claim(dp, MERCHANT, 70);
        _state(dp, 0, 0, 0, 0, 80, 0, 80);
    }

    function testOrionRepairAndRevisedEstimate() public {
        DP dp = _new(DP.Mode.M3, 500, DP.Confirmation.AboveThreshold);
        DP.Proposal memory repair = _proposal(dp, 1, 100, MERCHANT, DP.Payment.Deferred);
        dp.approve(repair, ADMISSION);
        _open(dp, repair);
        _state(dp, 500, 100, 100, 400, 0, 0, 0);
        vm.expectRevert(DP.InsufficientAvailable.selector);
        dp.withdraw(bytes32(uint256(301)), 450);
        _report(dp, repair);
        dp.settle(repair.requestId, _op(), 100);
        _claim(dp, MERCHANT, 100);
        _state(dp, 400, 0, 0, 400, 100, 0, 100);

        dp = _new(DP.Mode.M3, 500, DP.Confirmation.AboveThreshold);
        DP.Proposal memory tooLarge = _proposal(dp, 1, 1000, MERCHANT, DP.Payment.Deferred);
        dp.approve(tooLarge, ADMISSION);
        _accept(dp, tooLarge);
        _expectAdmit(dp, tooLarge, DP.InsufficientAvailable.selector);
        repair = _proposal(dp, 2, 100, MERCHANT, DP.Payment.Deferred);
        dp.approve(repair, ADMISSION);
        _open(dp, repair);
        DP.Proposal memory revised = _proposal(dp, 2, 120, MERCHANT, DP.Payment.Deferred);
        _expectAdmit(dp, revised, DP.RequestConsumed.selector);
        revised.requestId = bytes32(uint256(3));
        _expectAdmit(dp, revised, DP.ConfirmationRequired.selector);
        dp.approve(revised, ADMISSION);
        _expectAdmit(dp, revised, DP.AcceptanceRequired.selector);
        bytes32 release = _op();
        vm.prank(MERCHANT);
        dp.release(repair.requestId, release, 100);
        _open(dp, revised);
        _state(dp, 500, 120, 120, 380, 0, 0, 0);
        require(dp.order(repair.requestId).released == 100, "original order history");
    }
}

contract DPComparisonTest is DPFixture {
    event Observation(
        uint8 mode,
        string step,
        bytes32 requestId,
        uint256 requested,
        uint256 explicitlyConfirmed,
        uint256 admitted,
        bytes4 refusal,
        DP.Accounting state
    );
    event AdmissionGas(uint8 indexed mode, uint256 sample, uint256 callGas);

    function testTraceRepeatedEight() public {
        _immediateRow(20, 8, [uint256(160), 160, 96, 96, 96, 96]);
    }

    function testTraceSingleForty() public {
        _immediateRow(1, 40, [uint256(40), 0, 0, 40, 0, 40]);
    }

    function testTraceRepeatedTen() public {
        _immediateRow(15, 10, [uint256(150), 150, 100, 100, 100, 100]);
    }

    function _immediateRow(uint256 count, uint256 amount, uint256[6] memory expected) private {
        for (uint8 i; i < 6; ++i) {
            DP.Mode mode = DP.Mode(i);
            uint256 opening = i < 3 ? 200 : 100;
            DP dp = _new(mode, opening, _policy(mode) ? DP.Confirmation.AboveThreshold : DP.Confirmation.None);
            for (uint256 request = 1; request <= count; ++request) {
                DP.Proposal memory p = _proposal(dp, request, amount, MERCHANT, DP.Payment.Immediate);
                _accept(dp, p);
                (bytes4 refusal, uint256 callGas) = _tryAdmit(dp, p);
                bytes4 expectedRefusal = _expectedRefusal(i, request, amount, expected[i]);
                require(refusal == expectedRefusal, "unexpected refusal");
                _observeAdmission(dp, "immediate", p, 0, refusal);
                if (request == 1 && refusal == bytes4(0)) emit AdmissionGas(i, amount, callGas);
            }
            uint256 total = expected[i];
            _state(dp, opening - total, 0, 0, opening - total, total, total, 0);
            if (total != 0) _claim(dp, MERCHANT, total);
            _observe(dp, "immediate delivery", total, bytes4(0));
            _state(dp, opening - total, 0, 0, opening - total, total, 0, total);
        }
    }

    function _expectedRefusal(uint8 mode, uint256 request, uint256 amount, uint256 total)
        private
        pure
        returns (bytes4)
    {
        if (request * amount <= total) return bytes4(0);
        if (amount > 10 && (mode == 1 || mode == 2 || mode == 4)) return DP.ConfirmationRequired.selector;
        if (mode == 2) return DP.CapExceeded.selector;
        return DP.InsufficientAvailable.selector;
    }

    function testTraceMatchedWithdrawalWithAndWithoutConfirmation() public {
        for (uint8 i; i < 6; ++i) {
            _deferredWithdrawal(DP.Mode(i), false);
            if (_policy(DP.Mode(i))) _deferredWithdrawal(DP.Mode(i), true);
        }
    }

    function _deferredWithdrawal(DP.Mode mode, bool requireConfirmation) private {
        DP dp = _new(mode, 100, requireConfirmation ? DP.Confirmation.AboveThreshold : DP.Confirmation.None);
        DP.Proposal memory p = _proposal(dp, 1, 80, MERCHANT, DP.Payment.Deferred);
        _accept(dp, p);
        (bytes4 refusal,) = _tryAdmit(dp, p);
        if (requireConfirmation) {
            require(refusal == DP.ConfirmationRequired.selector, "missing approval");
            _observeAdmission(dp, "deferred before confirmation", p, 0, refusal);
            dp.approve(p, ADMISSION);
            (refusal,) = _tryAdmit(dp, p);
        }
        require(refusal == bytes4(0), "legitimate deferred order declined");
        _observeAdmission(
            dp,
            requireConfirmation ? "deferred confirmed" : "deferred no confirmation",
            p,
            requireConfirmation ? 80 : 0,
            refusal
        );

        bool protectedCash = dp.protectedBacking();
        _state(dp, 100, 80, protectedCash ? 80 : 0, protectedCash ? 20 : 100, 0, 0, 0);
        (refusal,) = _call(dp, address(this), abi.encodeCall(dp.withdraw, (_op(), 60)));
        require(refusal == (protectedCash ? DP.InsufficientAvailable.selector : bytes4(0)), "withdrawal outcome");
        _observe(dp, "withdraw", 60, refusal);

        _report(dp, p);
        bytes32 settleId = _op();
        (refusal,) = _call(dp, address(this), abi.encodeCall(dp.settle, (p.requestId, settleId, 80)));
        require(refusal == (protectedCash ? bytes4(0) : DP.InsufficientAvailable.selector), "settlement outcome");
        _observe(dp, "settle", 80, refusal);
        if (protectedCash) {
            _state(dp, 20, 0, 0, 20, 80, 80, 0);
            uint256 oldMerchantCash = MERCHANT.balance;
            _claim(dp, MERCHANT, 80);
            _observe(dp, "deferred delivery", 80, bytes4(0));
            _state(dp, 20, 0, 0, 20, 80, 0, 80);
            require(address(dp).balance == 20 && MERCHANT.balance == oldMerchantCash + 80, "delivery");
        } else {
            _state(dp, 40, 80, 0, 40, 0, 0, 0);
            require(dp.order(p.requestId).remaining == 80 && !dp.operationUsed(settleId), "unsecured shortfall");
        }
    }

    function testTraceSeventyAndFiftyInBothOrders() public {
        for (uint8 mode; mode < 6; ++mode) {
            _competition(DP.Mode(mode), 70);
            _competition(DP.Mode(mode), 50);
        }
    }

    function _competition(DP.Mode mode, uint256 first) private {
        DP dp = _new(mode, 100, DP.Confirmation.None);
        DP.Proposal memory a = _proposal(dp, 1, first, MERCHANT, DP.Payment.Deferred);
        DP.Proposal memory b = _proposal(dp, 2, 120 - first, SECOND_MERCHANT, DP.Payment.Deferred);
        _accept(dp, a);
        _accept(dp, b);
        (bytes4 refusal,) = _tryAdmit(dp, a);
        require(refusal == bytes4(0), "first order declined");
        _observeAdmission(dp, "competition first", a, 0, refusal);
        (refusal,) = _tryAdmit(dp, b);
        bool protectedCash = dp.protectedBacking();
        bytes4 secondRefusal;
        if (protectedCash) secondRefusal = DP.InsufficientAvailable.selector;
        else if (mode == DP.Mode.M1b) secondRefusal = DP.CapExceeded.selector;
        require(refusal == secondRefusal, "wrong competing-order refusal");
        _observeAdmission(dp, "competition second", b, 0, refusal);
        _state(
            dp,
            100,
            secondRefusal == bytes4(0) ? 120 : first,
            protectedCash ? first : 0,
            protectedCash ? 100 - first : 100,
            0,
            0,
            0
        );
    }

    function testCapTracksUnpaidReleaseAndLifetimeAllocations() public {
        DP dp = _new(DP.Mode.M1b, 100, DP.Confirmation.None);
        DP.Proposal memory a = _proposal(dp, 1, 80, MERCHANT, DP.Payment.Deferred);
        DP.Proposal memory b = _proposal(dp, 2, 50, SECOND_MERCHANT, DP.Payment.Deferred);
        _open(dp, a);
        _accept(dp, b);
        _expectAdmit(dp, b, DP.CapExceeded.selector);
        _report(dp, a);
        dp.settle(a.requestId, _op(), 30);
        _expectAdmit(dp, b, DP.CapExceeded.selector);
        bytes32 release = _op();
        vm.prank(MERCHANT);
        dp.release(a.requestId, release, 30);
        _admit(dp, b, _op());
        _state(dp, 70, 70, 0, 70, 30, 30, 0);
        _claim(dp, MERCHANT, 30);

        dp.withdraw(_op(), 60);
        dp.fund{value: 500}(_op());
        vm.warp(START + 1 days);
        dp.configureMandate(
            AGENT, uint64(block.timestamp), uint64(block.timestamp + 100), DP.Confirmation.None, 0, false
        );
        DP.Proposal memory c = _proposal(dp, 3, 1, MERCHANT, DP.Payment.Immediate);
        c.admissionDeadline = uint64(block.timestamp + 100);
        _accept(dp, c);
        _expectAdmit(dp, c, DP.CapExceeded.selector);
    }

    function testImmediateAggregateEquivalenceUnderMatchedConfirmation() public {
        DP comparator = _new(DP.Mode.M1b, 200, DP.Confirmation.AboveThreshold);
        DP funded = _new(DP.Mode.M3, 100, DP.Confirmation.AboveThreshold);
        uint256[12] memory requests = [uint256(10), 20, 30, 10, 21, 7, 1, 2, 37, 29, 8, 1];
        for (uint256 i; i < requests.length; ++i) {
            DP.Proposal memory a = _proposal(comparator, i + 1, requests[i], MERCHANT, DP.Payment.Immediate);
            DP.Proposal memory b = _proposal(funded, i + 1, requests[i], MERCHANT, DP.Payment.Immediate);
            if (i == 1 || i == 4 || i == 8 || i == 9) {
                comparator.approve(a, ADMISSION);
                funded.approve(b, ADMISSION);
            }
            _accept(comparator, a);
            _accept(funded, b);
            (bytes4 comparatorRefusal,) = _tryAdmit(comparator, a);
            (bytes4 fundedRefusal,) = _tryAdmit(funded, b);
            require((comparatorRefusal == bytes4(0)) == (fundedRefusal == bytes4(0)), "different immediate decision");
            require(comparator.accounting().S == funded.accounting().S, "different cumulative allocation");
        }
        uint256 total = funded.accounting().S;
        require(total == 100, "unexpected matched total");
        _claim(comparator, MERCHANT, total);
        _claim(funded, MERCHANT, total);
        require(comparator.accounting().D == funded.accounting().D, "different delivery");
    }

    function testTracePerformedServicePositionsAndExternalOrder() public {
        DP paid = _new(DP.Mode.M2, 100, DP.Confirmation.None);
        DP secured = _new(DP.Mode.M2, 100, DP.Confirmation.None);
        DP unsecured = _new(DP.Mode.M1b, 100, DP.Confirmation.None);
        DP.Proposal memory p = _proposal(paid, 1, 80, MERCHANT, DP.Payment.Immediate);
        _open(paid, p);
        _state(paid, 20, 0, 0, 20, 80, 80, 0);
        _observe(paid, "performed credited", 80, bytes4(0));
        _claim(paid, MERCHANT, 80);
        _state(paid, 20, 0, 0, 20, 80, 0, 80);
        _observe(paid, "performed delivered", 80, bytes4(0));
        p = _proposal(secured, 1, 80, MERCHANT, DP.Payment.Deferred);
        _open(secured, p);
        _report(secured, p);
        _state(secured, 100, 80, 80, 20, 0, 0, 0);
        _observe(secured, "performed reserved", 80, bytes4(0));
        p = _proposal(unsecured, 1, 80, MERCHANT, DP.Payment.Deferred);
        _open(unsecured, p);
        _report(unsecured, p);
        _state(unsecured, 100, 80, 0, 100, 0, 0, 0);
        _observe(unsecured, "performed unsecured", 80, bytes4(0));

        DP externalOrder = _new(DP.Mode.M2, 100, DP.Confirmation.None);
        p = _proposal(externalOrder, 1, 150, MERCHANT, DP.Payment.Immediate);
        _state(externalOrder, 100, 0, 0, 100, 0, 0, 0);
        require(externalOrder.order(p.requestId).status == DP.Status.None, "off-account communication entered ledger");
        _accept(externalOrder, p);
        (bytes4 refusal,) = _tryAdmit(externalOrder, p);
        require(refusal == DP.InsufficientAvailable.selector, "external payment outcome");
        _observeAdmission(externalOrder, "external order attempted payment", p, 0, refusal);
        _state(externalOrder, 100, 0, 0, 100, 0, 0, 0);
    }

    function _tryAdmit(DP dp, DP.Proposal memory p) private returns (bytes4, uint256) {
        bytes32 operation = _op();
        return _call(dp, p.agent, abi.encodeCall(dp.admit, (p, operation)));
    }

    function _call(DP dp, address caller, bytes memory input) private returns (bytes4 refusal, uint256 callGas) {
        vm.prank(caller);
        uint256 beforeCall = gasleft();
        (bool ok, bytes memory result) = address(dp).call(input);
        callGas = beforeCall - gasleft();
        if (!ok) {
            require(result.length == 4, "expected custom error selector");
            refusal = bytes4(result);
        }
    }

    function _observeAdmission(DP dp, string memory step, DP.Proposal memory p, uint256 confirmed, bytes4 refusal)
        private
    {
        uint256 admitted = refusal == bytes4(0) ? p.amount : 0;
        emit Observation(uint8(dp.mode()), step, p.requestId, p.amount, confirmed, admitted, refusal, dp.accounting());
    }

    function _observe(DP dp, string memory step, uint256 amount, bytes4 refusal) private {
        emit Observation(uint8(dp.mode()), step, bytes32(0), amount, 0, 0, refusal, dp.accounting());
    }
}

contract ForcedETH {
    constructor(address payable recipient) payable {
        selfdestruct(recipient);
    }
}

contract TestReceiver {
    enum Behavior {
        Accept,
        Reject,
        CheckReentrancy
    }
    Behavior private behavior;
    DP private account;
    bytes32 public constant CALLBACK_ID = bytes32(uint256(800));
    bytes4 public callbackError;

    function accept(DP account_, DP.Proposal calldata p) external {
        account = account_;
        account.accept(p);
    }

    function setBehavior(Behavior behavior_) external {
        behavior = behavior_;
    }

    function claim(bytes32 operationId, uint256 amount) external {
        account.claim(operationId, amount);
    }

    receive() external payable {
        if (behavior == Behavior.Reject) revert("synthetic recipient rejection");
        if (behavior == Behavior.CheckReentrancy) {
            (bool ok, bytes memory result) = address(account).call(abi.encodeCall(account.claim, (CALLBACK_ID, 1)));
            require(!ok && result.length == 4, "unexpected nested call result");
            callbackError = bytes4(result);
        }
    }
}

contract RejectingPrincipal {
    function open() external payable returns (DP dp) {
        dp = new DP(DP.Mode.M2, 0);
        dp.fund{value: msg.value}(bytes32(uint256(1)));
    }

    function withdraw(DP dp, bytes32 id, uint256 amount) external {
        dp.withdraw(id, amount);
    }
}

contract DPSecurityTest is DPFixture {
    function testBeneficiaryIsolationAndNoPrivilegedDrain() public {
        DP dp = _new(DP.Mode.M2, 100, DP.Confirmation.None);
        DP.Proposal memory a = _proposal(dp, 1, 10, MERCHANT, DP.Payment.Immediate);
        DP.Proposal memory b = _proposal(dp, 2, 70, SECOND_MERCHANT, DP.Payment.Deferred);
        _open(dp, a);
        _open(dp, b);
        bytes32 id = _op();
        vm.expectRevert(DP.InvalidAmount.selector);
        vm.prank(SECOND_MERCHANT);
        dp.claim(id, 1);
        vm.expectRevert(DP.InvalidAmount.selector);
        dp.claim(id, 1);
        vm.expectRevert(DP.InsufficientAvailable.selector);
        dp.withdraw(id, 21);
        (bool swept,) = address(dp).call(abi.encodeWithSignature("sweep(address,uint256)", address(this), 80));
        require(!swept && !dp.operationUsed(id), "unexpected privileged drain");
        dp.withdraw(id, 20);
        _report(dp, b);
        dp.settle(b.requestId, _op(), 70);
        _state(dp, 0, 0, 0, 0, 80, 80, 0);
        require(dp.credit(MERCHANT) + dp.credit(SECOND_MERCHANT) == 80, "sum of credits");
        _claim(dp, SECOND_MERCHANT, 70);
        _claim(dp, MERCHANT, 10);
        _state(dp, 0, 0, 0, 0, 80, 0, 80);
        require(MERCHANT.balance == 10 && SECOND_MERCHANT.balance == 70, "claims crossed");
    }

    function testRejectingBeneficiaryCanRetryAndNestedClaimIsGuarded() public {
        DP dp = _new(DP.Mode.M2, 100, DP.Confirmation.None);
        TestReceiver merchant = new TestReceiver();
        dp.setMerchant(address(merchant), true);
        DP.Proposal memory p = _proposal(dp, 1, 80, address(merchant), DP.Payment.Immediate);
        merchant.setBehavior(TestReceiver.Behavior.Reject);
        merchant.accept(dp, p);
        _admit(dp, p, _op());
        _state(dp, 20, 0, 0, 20, 80, 80, 0);

        bytes32 id = _op();
        vm.expectRevert(DP.TransferFailed.selector);
        merchant.claim(id, 20);
        require(dp.credit(address(merchant)) == 80 && !dp.operationUsed(id), "failed claim changed state");
        _state(dp, 20, 0, 0, 20, 80, 80, 0);

        merchant.setBehavior(TestReceiver.Behavior.CheckReentrancy);
        merchant.claim(id, 20);
        require(merchant.callbackError() == DP.ReentrantCall.selector, "unexpected nested error");
        require(!dp.operationUsed(merchant.CALLBACK_ID()), "nested claim consumed ID");
        _state(dp, 20, 0, 0, 20, 80, 60, 20);
        merchant.setBehavior(TestReceiver.Behavior.Accept);
        merchant.claim(_op(), 60);
        _state(dp, 20, 0, 0, 20, 80, 0, 80);
        require(address(merchant).balance == 80, "merchant actual cash");
    }

    function testRejectingPrincipalTransferRollsBack() public {
        RejectingPrincipal principal = new RejectingPrincipal();
        DP dp = principal.open{value: 100}();
        bytes32 id = bytes32(uint256(2));
        vm.expectRevert(DP.TransferFailed.selector);
        principal.withdraw(dp, id, 80);
        _state(dp, 100, 0, 0, 100, 0, 0, 0);
        require(!dp.operationUsed(id), "failed withdrawal consumed ID");
    }

    function testForcedETHIsVisibleButCannotBackAnOrderOrWithdrawal() public {
        DP dp = _new(DP.Mode.M2, 100, DP.Confirmation.None);
        (bool acceptedDirect,) = address(dp).call{value: 1}("");
        require(!acceptedDirect, "direct transfer accepted");
        new ForcedETH{value: 100}(payable(address(dp)));
        require(dp.accounting().surplus == 100 && address(dp).balance == 200, "forced surplus");
        DP.Proposal memory oversized = _proposal(dp, 1, 101, MERCHANT, DP.Payment.Deferred);
        _accept(dp, oversized);
        _expectAdmit(dp, oversized, DP.InsufficientAvailable.selector);
        vm.expectRevert(DP.InsufficientAvailable.selector);
        dp.withdraw(bytes32(uint256(300)), 101);
        DP.Proposal memory p = _proposal(dp, 2, 100, MERCHANT, DP.Payment.Deferred);
        _open(dp, p);
        _report(dp, p);
        dp.settle(p.requestId, _op(), 100);
        _claim(dp, MERCHANT, 100);
        _state(dp, 0, 0, 0, 0, 100, 0, 100);
        require(address(dp).balance == 100 && dp.accounting().surplus == 100, "forced surplus spent");
    }

    function testFuzzExactBackingAndPartialSettlement(uint256 seed, uint256 split) public {
        uint256 amount = seed % 1000 + 1;
        uint256 pay = split % amount + 1;
        DP dp = _new(DP.Mode.M2, amount, DP.Confirmation.None);
        DP.Proposal memory p = _proposal(dp, 1, amount, MERCHANT, DP.Payment.Deferred);
        _open(dp, p);
        _state(dp, amount, amount, amount, 0, 0, 0, 0);
        _report(dp, p);
        dp.settle(p.requestId, _op(), pay);
        uint256 remainder = amount - pay;
        _state(dp, remainder, remainder, remainder, 0, pay, pay, 0);
        if (remainder != 0) {
            bytes32 id = _op();
            vm.prank(MERCHANT);
            dp.release(p.requestId, id, remainder);
        }
        _claim(dp, MERCHANT, pay);
        _state(dp, remainder, 0, 0, remainder, pay, 0, pay);
        require(dp.order(p.requestId).status == DP.Status.Closed, "unclosed order");
    }
}
