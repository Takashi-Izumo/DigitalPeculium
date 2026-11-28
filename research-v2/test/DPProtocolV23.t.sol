// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {
    DP23,
    DPProtocolV23,
    DPVaultV23,
    DPGovernanceV23,
    DPSettlementV23,
    DPVaultFactoryV23,
    DPSettlementFactoryV23,
    DPPerformanceV23,
    DPPerformanceFactoryV23,
    DPAmendmentV23,
    DPAmendmentFactoryV23,
    DPGovernanceFactoryV23,
    DPTimelineFactoryV23,
    Unauthorized,
    InvalidInput,
    InvalidState,
    StaleTerms,
    Deadline,
    Held,
    Capacity,
    Replayed,
    TransferFailed,
    Reentrancy
} from "../src/DPProtocolV23.sol";

interface Vm23 {
    function deal(address who, uint256 value) external;
    function getCode(string calldata artifact) external view returns (bytes memory);
    function prank(address who) external;
    function warp(uint256 timestamp) external;
    function expectRevert(bytes4 selector) external;
    function chainId(uint256 chain) external;
    function readFile(string calldata path) external view returns (string memory);
    function projectRoot() external view returns (string memory);
    function parseJson(string calldata json, string calldata key) external pure returns (bytes memory);
}

abstract contract ProtocolFixtureV23 {
    Vm23 internal constant vm = Vm23(address(uint160(uint256(keccak256("hevm cheat code")))));
    address internal constant AGENT = address(0xa001);
    address internal constant BUYER = address(0xb001);
    address internal constant MERCHANT = address(0xb002);
    address internal constant VERIFIER = address(0xc001);
    address internal constant ARBITER = address(0xc002);
    address internal constant FALLBACK = address(0xc003);
    address internal constant LEGAL = address(0xc004);
    address internal constant CLEARANCE = address(0xc005);
    address internal constant RECOVERY = address(0xc006);
    address internal constant SUCCESSOR = address(0xd001);
    bytes32 internal constant PURPOSE = keccak256("synthetic repair");
    bytes32 internal constant EVIDENCE = keccak256("synthetic evidence");
    bytes32 internal constant FIRST = bytes32(uint256(101));
    bytes32 internal constant SECOND = bytes32(uint256(102));
    bytes32 internal constant DELIVERY = bytes32(uint256(201));
    bytes32 internal constant INVOICE = bytes32(uint256(301));
    DPVaultFactoryV23 internal vaultFactory;
    DPSettlementFactoryV23 internal settlementFactory;
    DPPerformanceFactoryV23 internal performanceFactory;
    DPAmendmentFactoryV23 internal amendmentFactory;
    DPGovernanceFactoryV23 internal governanceFactory;
    DPTimelineFactoryV23 internal timelineFactory;
    uint256 private operationSequence;

    receive() external payable {}

    function setUp() public virtual {
        vm.warp(900);
        vm.deal(address(this), 10_000_000);
        vm.deal(BUYER, 10_000);
        vm.deal(MERCHANT, 0);
        vaultFactory = DPVaultFactoryV23(_create("DPVaultFactoryV23", ""));
        settlementFactory = DPSettlementFactoryV23(_create("DPSettlementFactoryV23", ""));
        performanceFactory = DPPerformanceFactoryV23(_create("DPPerformanceFactoryV23", ""));
        amendmentFactory = DPAmendmentFactoryV23(_create("DPAmendmentFactoryV23", ""));
        governanceFactory = DPGovernanceFactoryV23(_create("DPGovernanceFactoryV23", ""));
        timelineFactory = DPTimelineFactoryV23(_create("DPTimelineFactoryV23", abi.encode(true)));
    }

    function _op() internal returns (bytes32) {
        return bytes32(++operationSequence);
    }

    function _rule(DP23.ApprovalPolicy mode, DP23.TimeoutPolicy timeout) internal pure returns (DP23.Rule memory) {
        bool opt = timeout == DP23.TimeoutPolicy.AutoAuthorize;
        return DP23.Rule(
            mode,
            timeout,
            DP23.TimeoutPolicy.RejectOrExpire,
            opt,
            true,
            false,
            300,
            opt ? uint64(50) : uint64(0),
            10,
            bytes32(0)
        );
    }

    function _policy(
        DP23.Mode mode,
        DP23.ApprovalPolicy order,
        DP23.ApprovalPolicy acceptance,
        DP23.ApprovalPolicy settle
    ) internal pure returns (DP23.Policy memory p) {
        p.agent = AGENT;
        p.validFrom = 850;
        p.validUntil = 2000;
        p.roles = DP23.Roles(VERIFIER, ARBITER, FALLBACK, 200);
        p.rules[0] = _rule(order, DP23.TimeoutPolicy.RejectOrExpire);
        p.rules[1] = _rule(acceptance, DP23.TimeoutPolicy.RejectOrExpire);
        p.rules[2] = _rule(settle, DP23.TimeoutPolicy.RejectOrExpire);
        p.limits.allowedOptions = 1023;
        p.limits.maxPendingOrders = 32;
        p.limits.maxOpenProposals = 64;
        p.limits.maxPendingDPExposure = 1000;
        p.limits.maxPendingWait = 300;
        p.limits.maxProposalWait = 300;
        if (mode == DP23.Mode.M1b) _limit(p, DP23.Cap.Lifetime, 100);
    }

    function _limit(DP23.Policy memory p, DP23.Cap cap, uint256 value) internal pure {
        p.limits.enabledCaps |= uint16(1) << uint8(cap);
        p.limits.caps[uint8(cap)] = value;
    }

    function _deploy(DP23.Mode mode, uint256 balance, DP23.Policy memory p) internal returns (DPProtocolV23 dp) {
        dp = _newProtocol(mode);
        DPGovernanceV23 gov = dp.governance();
        gov.configureMandate(p, _op());
        gov.setMerchant(MERCHANT, true, _op());
        gov.setMerchant(BUYER, true, _op());
        gov.setPurpose(PURPOSE, true, _op());
        if (balance != 0) dp.vault().fundManual{value: balance}(_op());
    }

    function _newProtocol(DP23.Mode mode) internal returns (DPProtocolV23) {
        return DPProtocolV23(
            _create(
                "DPProtocolV23",
                abi.encode(
                    mode,
                    keccak256("test principal"),
                    [LEGAL, CLEARANCE, RECOVERY],
                    uint64(50),
                    uint64(0),
                    uint64(100),
                    vaultFactory,
                    settlementFactory,
                    performanceFactory,
                    amendmentFactory,
                    governanceFactory,
                    timelineFactory
                )
            )
        );
    }

    function _create(string memory name, bytes memory args) internal returns (address instance) {
        bytes memory code = abi.encodePacked(vm.getCode(string.concat("DPProtocolV23.sol:", name)), args);
        assembly ("memory-safe") { instance := create(0, add(code, 32), mload(code)) }
        require(instance != address(0), "ordinary EVM deployment failed");
    }

    function _terms(uint256 price, DP23.PaymentOrder payment) internal pure returns (DP23.Terms memory t) {
        t.counterparty = MERCHANT;
        t.price = price;
        t.payment = payment;
        t.purpose = PURPOSE;
        t.termsHash = EVIDENCE;
        t.dates = DP23.Deadlines(950, 1000, 1000, 1100, 1500, 1600, 1800, 0, 1300, 1700);
    }

    function _propose(DPProtocolV23 dp, bytes32 id, DP23.Terms memory terms) internal returns (bytes32) {
        return _proposePlan(dp, id, terms, new DP23.StageTerms[](0));
    }

    function _proposePlan(DPProtocolV23 dp, bytes32 id, DP23.Terms memory terms, DP23.StageTerms[] memory plan)
        internal
        returns (bytes32)
    {
        bytes32 op = _op();
        vm.prank(AGENT);
        return dp.propose(id, terms, plan, op);
    }

    function _accept(DPProtocolV23 dp, bytes32 id, bytes32 digest, address actor) internal {
        bytes32 op = _op();
        vm.prank(actor);
        dp.acceptTerms(id, digest, op);
    }

    function _open(DPProtocolV23 dp, bytes32 id, DP23.Terms memory terms) internal returns (bytes32 digest) {
        digest = _propose(dp, id, terms);
        _accept(dp, id, digest, terms.counterparty);
        dp.prepare(id, digest, _op());
    }

    function _report(DPSettlementV23 settlement, bytes32 id, bytes32 delivery, uint8 stage, uint256 amount) internal {
        DPPerformanceV23 performance = settlement.protocol().performanceModule();
        bytes32 op = _op();
        vm.prank(MERCHANT);
        performance.startPerformance(id, stage, op);
        op = _op();
        vm.prank(MERCHANT);
        performance.reportPerformance(id, stage, delivery, amount, EVIDENCE, op);
        op = _op();
        vm.prank(VERIFIER);
        performance.confirmPerformance(delivery, EVIDENCE, op);
    }

    function _invoice(
        DPSettlementV23 s,
        bytes32 order,
        bytes32 id,
        bytes32 delivery,
        uint8 stage,
        uint256 amount,
        bool finalInvoice,
        address giver
    ) internal returns (bytes32) {
        bytes32 op = _op();
        vm.prank(giver);
        return s.submitInvoice(order, id, delivery, stage, amount, EVIDENCE, finalInvoice, op);
    }

    function _claim(DPProtocolV23 dp, uint256 lot, uint256 amount, address receiver) internal {
        bytes32 op = _op();
        DPVaultV23 vault = dp.vault();
        vm.prank(receiver);
        vault.claim(lot, amount, payable(receiver), op);
    }

    function _ledger(DPProtocolV23 dp) internal view returns (DP23.Ledger memory a) {
        uint256 free;
        uint256 surplus;
        (a, free, surplus) = dp.vault().accounting();
        require(free == a.B - a.Rp - a.Rc && a.B == a.I + a.T + a.Y - a.W - a.SB, "pool conservation");
        require(a.B + a.V + a.E + a.P == a.externalIn - a.externalOut, "external conservation");
        require(address(dp.vault()).balance == a.B + a.V + a.E + a.P + surplus, "real balance");
    }
}

contract PhaseABuyTest is ProtocolFixtureV23 {
    function testA01A02A03X01Y03ExplicitActivationUsesOwnBacking() public {
        DP23.Policy memory policy =
            _policy(DP23.Mode.M3, DP23.ApprovalPolicy.Required, DP23.ApprovalPolicy.None, DP23.ApprovalPolicy.None);
        _limit(policy, DP23.Cap.GrossEpoch, 100);
        _limit(policy, DP23.Cap.Lifetime, 100);
        DPProtocolV23 dp = _deploy(DP23.Mode.M3, 100, policy);
        bytes32 digest = _propose(dp, FIRST, _terms(100, DP23.PaymentOrder.PerformFirst));
        bytes32 op = _op();
        vm.expectRevert(InvalidState.selector);
        dp.prepare(FIRST, digest, op);
        require(!dp.operationUsed(op), "failed prepare consumes no id");
        _accept(dp, FIRST, digest, MERCHANT);
        dp.prepare(FIRST, digest, op);
        DP23.Ledger memory a = _ledger(dp);
        require(a.Rp == 100 && a.Rc == 0 && a.Cp == 100 && dp.vault().free() == 0, "provisional");
        require(dp.pendingExposure() == 100 && dp.pendingOrders() == 1, "pending capacity");
        vm.warp(999);
        dp.approveAndActivate(FIRST, digest, _op());
        a = _ledger(dp);
        require(a.Rp == 0 && a.Rc == 100 && a.Cp == 0 && a.Cc == 100, "atomic activation");
        require(dp.vault().grossInEpoch(9) == 100 && dp.pendingOrders() == 0, "no new charge");
        require(dp.getOrder(FIRST).activationApprover == address(this), "same transaction approval");
        vm.warp(1000);
        op = _op();
        vm.expectRevert(InvalidState.selector);
        dp.processActivationTimeout(FIRST, op);
        require(!dp.operationUsed(op) && _ledger(dp).Rc == 100, "active expiry");
    }

    function testA04A05A20L10S18X01X06X07PreActivationClaimDoesNotHold() public {
        DPProtocolV23 dp = _deploy(
            DP23.Mode.M3,
            500,
            _policy(DP23.Mode.M3, DP23.ApprovalPolicy.Required, DP23.ApprovalPolicy.None, DP23.ApprovalPolicy.None)
        );
        bytes32 digest = _open(dp, FIRST, _terms(200, DP23.PaymentOrder.PerformFirst));
        bytes32 op = _op();
        DPPerformanceV23 performance = dp.performanceModule();
        vm.expectRevert(InvalidState.selector);
        vm.prank(MERCHANT);
        performance.startPerformance(FIRST, 0, op);
        vm.prank(MERCHANT);
        dp.recordPreActivationClaim(FIRST, EVIDENCE, op);
        vm.warp(1000);
        op = _op();
        vm.expectRevert(Deadline.selector);
        dp.approveAndActivate(FIRST, digest, op);
        dp.processActivationTimeout(FIRST, op);
        require(dp.getOrder(FIRST).status == DP23.OrderStatus.Expired && _ledger(dp).Rp == 0, "expiry");
        op = _op();
        vm.expectRevert(InvalidState.selector);
        dp.processActivationTimeout(FIRST, op);
        require(!dp.operationUsed(op), "duplicate expiry");
    }

    function testA06A10L04X06X07HoldAndReviewAreSeparate() public {
        DP23.Policy memory p =
            _policy(DP23.Mode.M3, DP23.ApprovalPolicy.Required, DP23.ApprovalPolicy.None, DP23.ApprovalPolicy.None);
        p.rules[0].timeout = DP23.TimeoutPolicy.ReferToReviewer;
        DPProtocolV23 dp = _deploy(DP23.Mode.M3, 100, p);
        _open(dp, FIRST, _terms(30, DP23.PaymentOrder.PerformFirst));
        _open(dp, SECOND, _terms(30, DP23.PaymentOrder.PerformFirst));
        bytes32 op = _op();
        bytes32 holdId = keccak256("order preservation");
        DPGovernanceV23 gov = dp.governance();
        vm.prank(LEGAL);
        gov.setLegalHold(holdId, DP23.HoldScope.Order, FIRST, EVIDENCE, op);
        vm.warp(1000);
        dp.processActivationTimeout(SECOND, _op());
        require(
            dp.getOrder(FIRST).status == DP23.OrderStatus.PreActivationReview
                && dp.getOrder(SECOND).status == DP23.OrderStatus.PreActivationReview,
            "separate review paths"
        );
        vm.warp(1300);
        op = _op();
        vm.expectRevert(Held.selector);
        dp.cleanupPending(FIRST, op);
        dp.cleanupPending(SECOND, op);
        require(_ledger(dp).Rp == 30, "hold persists after review deadline");
        op = _op();
        vm.prank(CLEARANCE);
        gov.clearLegalHold(holdId, EVIDENCE, op);
        dp.cleanupPending(FIRST, _op());
        require(_ledger(dp).Rp == 0, "released after clearance");
    }

    function testA08A09Y01Y02OptOutFiniteWindow() public {
        uint64[4] memory times = [uint64(999), 1000, 1099, 1100];
        for (uint256 i; i < times.length; ++i) {
            vm.warp(900);
            DP23.Policy memory p =
                _policy(DP23.Mode.M3, DP23.ApprovalPolicy.None, DP23.ApprovalPolicy.None, DP23.ApprovalPolicy.None);
            p.rules[0] = _rule(DP23.ApprovalPolicy.None, DP23.TimeoutPolicy.AutoAuthorize);
            DPProtocolV23 dp = _deploy(DP23.Mode.M3, 100, p);
            bytes32 digest = _open(dp, FIRST, _terms(100, DP23.PaymentOrder.PerformFirst));
            vm.warp(910);
            bytes32 op = _op();
            vm.prank(VERIFIER);
            dp.attestActivationNotice(FIRST, digest, EVIDENCE, op);
            vm.warp(times[i]);
            op = _op();
            if (i == 0) vm.expectRevert(Deadline.selector);
            dp.processActivationTimeout(FIRST, op);
            DP23.Ledger memory a = _ledger(dp);
            if (i == 0) require(a.Rp == 100 && !dp.operationUsed(op), "early opt-out");
            else if (i == 3) require(a.Rp + a.Rc == 0 && !dp.getOrder(FIRST).everActive, "late opt-out");
            else require(a.Rp == 0 && a.Rc == 100 && dp.getOrder(FIRST).everActive, "within window");
        }
    }

    function testA07X03TriggeredConditionalCannotUseNotice() public {
        DP23.Policy memory p =
            _policy(DP23.Mode.M3, DP23.ApprovalPolicy.Conditional, DP23.ApprovalPolicy.None, DP23.ApprovalPolicy.None);
        p.rules[0] = _rule(DP23.ApprovalPolicy.Required, DP23.TimeoutPolicy.AutoAuthorize);
        DPProtocolV23 dp = _newProtocol(DP23.Mode.M3);
        bytes32 op = _op();
        DPGovernanceV23 gov = dp.governance();
        vm.expectRevert(InvalidInput.selector);
        gov.configureMandate(p, op);
        p.rules[0].mode = DP23.ApprovalPolicy.Conditional;
        dp = _deploy(DP23.Mode.M3, 100, p);
        bytes32 digest = _open(dp, FIRST, _terms(11, DP23.PaymentOrder.PerformFirst));
        require(dp.getOrder(FIRST).authorization == DP23.AuthorizationKind.Explicit, "triggered");
        op = _op();
        vm.expectRevert(Deadline.selector);
        vm.prank(VERIFIER);
        dp.attestActivationNotice(FIRST, digest, EVIDENCE, op);
        vm.warp(1000);
        dp.processActivationTimeout(FIRST, op);
        require(dp.getOrder(FIRST).status == DP23.OrderStatus.Expired && _ledger(dp).Rp == 0, "no silence");
    }

    function testF01C04C05X09CompareDeferredShortfallAndActualDelivery() public {
        for (uint8 selected = 2; selected <= 5; ++selected) {
            DP23.Mode mode = DP23.Mode(selected);
            DPProtocolV23 dp = _deploy(
                mode,
                100,
                _policy(mode, DP23.ApprovalPolicy.Required, DP23.ApprovalPolicy.None, DP23.ApprovalPolicy.Required)
            );
            bytes32 digest = _open(dp, FIRST, _terms(80, DP23.PaymentOrder.PerformFirst));
            dp.approveAndActivate(FIRST, digest, _op());
            bytes32 op = _op();
            DPVaultV23 vault = dp.vault();
            if (selected != 2) vm.expectRevert(Capacity.selector);
            vault.withdrawFree(60, payable(address(this)), op);
            DPSettlementV23 s = dp.settlement();
            _report(s, FIRST, DELIVERY, 0, 80);
            bytes32 invoice = _invoice(s, FIRST, INVOICE, DELIVERY, 0, 80, true, MERCHANT);
            s.approveSettlement(INVOICE, invoice, _op());
            op = _op();
            if (selected == 2) {
                vm.expectRevert(Capacity.selector);
                s.settle(INVOICE, 80, op);
                DP23.Ledger memory a = _ledger(dp);
                require(a.B == 40 && a.Cc == 80 && a.Rc == 0 && a.P == 0, "unsecured shortfall");
                require(
                    s.Q(FIRST) == 80 && s.getInvoice(INVOICE).approvedBy == address(this) && !dp.operationUsed(op),
                    "failure leaves claim and approval"
                );
            } else {
                s.settle(INVOICE, 80, op);
                uint256 before = MERCHANT.balance;
                _claim(dp, 1, 80, MERCHANT);
                DP23.Ledger memory a = _ledger(dp);
                require(
                    a.B == 20 && a.Cc + a.Rc + a.P == 0 && a.D == 80 && MERCHANT.balance - before == 80,
                    "protected price and delivery"
                );
            }
        }
    }

    function testC01C02C03C08ImmediateSixModes() public {
        _repeat(20, 8, [uint256(160), 160, 96, 96, 96, 96]);
        _repeat(1, 40, [uint256(40), 0, 0, 40, 0, 40]);
        _repeat(15, 10, [uint256(150), 150, 100, 100, 100, 100]);
    }

    function _repeat(uint256 count, uint256 price, uint256[6] memory expected) private {
        for (uint8 mode; mode < 6; ++mode) {
            bool conditional = mode == 1 || mode == 2 || mode == 4;
            DPProtocolV23 dp = _deploy(
                DP23.Mode(mode),
                mode < 3 ? 200 : 100,
                _policy(
                    DP23.Mode(mode),
                    conditional ? DP23.ApprovalPolicy.Conditional : DP23.ApprovalPolicy.None,
                    DP23.ApprovalPolicy.None,
                    DP23.ApprovalPolicy.None
                )
            );
            uint256[] memory successfulLots = new uint256[](count);
            uint256 successes;
            for (uint256 n = 1; n <= count; ++n) {
                bytes32 id = bytes32(n);
                bytes32 digest = _propose(dp, id, _terms(price, DP23.PaymentOrder.PayFirst));
                _accept(dp, id, digest, MERCHANT);
                bytes32 op = _op();
                if (n * price > expected[mode]) {
                    vm.expectRevert(price > 10 && conditional ? InvalidState.selector : Capacity.selector);
                    vm.prank(AGENT);
                    dp.executeImmediate(id, digest, op);
                    require(!dp.operationUsed(op), "rolled back");
                } else {
                    vm.prank(AGENT);
                    dp.executeImmediate(id, digest, op);
                    successfulLots[successes++] = dp.vault().lotCount();
                }
            }
            uint256 before = MERCHANT.balance;
            for (uint256 j; j < successes; ++j) {
                _claim(dp, successfulLots[j], price, MERCHANT);
            }
            DP23.Ledger memory a = _ledger(dp);
            require(
                a.SBuy == expected[mode] && a.D == expected[mode] && a.P == 0
                    && MERCHANT.balance - before == expected[mode],
                "immediate comparison"
            );
        }
    }
}

contract PhaseBInvoiceTest is ProtocolFixtureV23 {
    function _purchase(uint256 balance, DP23.ApprovalPolicy settlementRule) private returns (DPProtocolV23) {
        DP23.Mode mode = DP23.Mode.M3;
        return _deploy(mode, balance, _policy(mode, DP23.ApprovalPolicy.None, DP23.ApprovalPolicy.None, settlementRule));
    }

    function _openEstimate(DPProtocolV23 dp, uint256 cap) private returns (bytes32) {
        DP23.Terms memory t = _terms(cap, DP23.PaymentOrder.PerformFirst);
        t.priceType = DP23.PriceType.CappedEstimate;
        return _open(dp, FIRST, t);
    }

    function testS01S02SettledEstimateAndAgreedRemainder() public {
        DPProtocolV23 dp = _purchase(500, DP23.ApprovalPolicy.Required);
        _openEstimate(dp, 200);
        DPSettlementV23 s = dp.settlement();
        _report(s, FIRST, DELIVERY, 0, 150);
        bytes32 op = _op();
        vm.expectRevert(InvalidInput.selector);
        vm.prank(MERCHANT);
        s.submitInvoice(FIRST, INVOICE, DELIVERY, 0, 250, EVIDENCE, true, op);
        bytes32 digest = _invoice(s, FIRST, INVOICE, DELIVERY, 0, 150, true, MERCHANT);
        s.approveAndSettle(INVOICE, digest, 150, op);
        require(_ledger(dp).Rc == 50 && s.Q(FIRST) == 0, "unused remains locked");
        DPPerformanceV23 performance = dp.performanceModule();
        performance.completePerformance(FIRST, _op());
        op = _op();
        vm.prank(VERIFIER);
        performance.assentClosure(FIRST, false, EVIDENCE, op);
        performance.closePrice(FIRST, EVIDENCE, _op());
        performance.closeOrder(FIRST, _op());
        _claim(dp, 1, 150, MERCHANT);
        DP23.Ledger memory a = _ledger(dp);
        require(a.B == 350 && a.Rc == 0 && a.D == 150 && a.P == 0, "estimate and delivery");
    }

    function testX04X05TwoInvoiceCapacityAndCancellation() public {
        DPProtocolV23 dp = _purchase(500, DP23.ApprovalPolicy.None);
        _openEstimate(dp, 200);
        DPSettlementV23 s = dp.settlement();
        DPPerformanceV23 p = dp.performanceModule();
        _report(s, FIRST, DELIVERY, 0, 120);
        bytes32 op = _op();
        vm.prank(MERCHANT);
        p.reportPerformance(FIRST, 0, SECOND, 80, EVIDENCE, op);
        op = _op();
        vm.prank(VERIFIER);
        p.confirmPerformance(SECOND, EVIDENCE, op);
        _invoice(s, FIRST, INVOICE, DELIVERY, 0, 120, false, MERCHANT);
        op = _op();
        vm.expectRevert(InvalidInput.selector);
        vm.prank(MERCHANT);
        s.submitInvoice(FIRST, SECOND, SECOND, 0, 100, EVIDENCE, false, op);
        bytes32 digest = _invoice(s, FIRST, SECOND, SECOND, 0, 80, true, MERCHANT);
        s.finalize(INVOICE, 30, _op());
        require(dp.getOrder(FIRST).K == 170 && s.Q(FIRST) == 170, "capacity equality");
        op = _op();
        vm.prank(MERCHANT);
        s.cancelInvoice(SECOND, digest, op);
        require(dp.getOrder(FIRST).K == 170 && s.Q(FIRST) == 90 && _ledger(dp).Rc == 170, "cancel Q only");
        op = _op();
        vm.expectRevert(InvalidInput.selector);
        vm.prank(MERCHANT);
        s.submitInvoice(FIRST, SECOND, SECOND, 0, 80, EVIDENCE, true, op);
        op = _op();
        vm.prank(VERIFIER);
        p.confirmInvoiceCorrection(SECOND, bytes32(uint256(333)), EVIDENCE, op);
        _invoice(s, FIRST, bytes32(uint256(333)), SECOND, 0, 80, true, MERCHANT);
    }

    function testX19Y13WithinOrderAggregateButSeparateOrders() public {
        DP23.Policy memory cfg = _policy(
            DP23.Mode.M3, DP23.ApprovalPolicy.Conditional, DP23.ApprovalPolicy.None, DP23.ApprovalPolicy.Conditional
        );
        DPProtocolV23 dp = _deploy(DP23.Mode.M3, 100, cfg);
        _open(dp, FIRST, _terms(6, DP23.PaymentOrder.PerformFirst));
        _open(dp, SECOND, _terms(6, DP23.PaymentOrder.PerformFirst));
        require(dp.getOrder(FIRST).everActive && dp.getOrder(SECOND).everActive, "separate individual approvals");
        _limit(cfg, DP23.Cap.GrossEpoch, 10);
        dp = _deploy(DP23.Mode.M3, 100, cfg);
        _open(dp, FIRST, _terms(6, DP23.PaymentOrder.PerformFirst));
        bytes32 d = _propose(dp, SECOND, _terms(6, DP23.PaymentOrder.PerformFirst));
        _accept(dp, SECOND, d, MERCHANT);
        vm.expectRevert(Capacity.selector);
        dp.prepare(SECOND, d, _op());

        dp = _purchase(100, DP23.ApprovalPolicy.Conditional);
        _open(dp, FIRST, _terms(12, DP23.PaymentOrder.PerformFirst));
        DPSettlementV23 s = dp.settlement();
        _report(s, FIRST, DELIVERY, 0, 12);
        d = _invoice(s, FIRST, INVOICE, DELIVERY, 0, 6, false, MERCHANT);
        require(!s.getInvoice(INVOICE).explicitRequired, "first invoice alone");
        _invoice(s, FIRST, SECOND, DELIVERY, 0, 6, true, MERCHANT);
        require(s.getInvoice(INVOICE).explicitRequired && s.getInvoice(SECOND).explicitRequired, "cumulative trigger");
        vm.expectRevert(InvalidState.selector);
        s.finalize(INVOICE, 6, _op());
        s.approveAndSettle(INVOICE, d, 6, _op());
        require(_ledger(dp).P == 6 && s.Q(FIRST) == 6, "actual progress");
    }

    function testL01L02L03L11Y06Y07X18DisputeAfterApprovalAndPartialPayment() public {
        DPProtocolV23 dp = _purchase(100, DP23.ApprovalPolicy.Required);
        _open(dp, FIRST, _terms(80, DP23.PaymentOrder.PerformFirst));
        DPSettlementV23 s = dp.settlement();
        _report(s, FIRST, DELIVERY, 0, 80);
        bytes32 digest = _invoice(s, FIRST, INVOICE, DELIVERY, 0, 80, true, MERCHANT);
        s.approveSettlement(INVOICE, digest, _op());
        vm.warp(1200);
        s.rejectSettlement(INVOICE, digest, EVIDENCE, _op());
        require(s.getInvoice(INVOICE).approvedBy == address(this), "approval history");
        bytes32 op = _op();
        vm.expectRevert(InvalidState.selector);
        s.finalize(INVOICE, 80, op);
        vm.expectRevert(InvalidState.selector);
        s.processSettlementTimeout(INVOICE, op);
        vm.expectRevert(Unauthorized.selector);
        s.resolveDispute(INVOICE, 30, 10, EVIDENCE, op);
        require(!dp.operationUsed(op) && _ledger(dp).Rc == 80 && s.Q(FIRST) == 80, "no allocation");
        vm.prank(ARBITER);
        s.resolveDispute(INVOICE, 30, 10, EVIDENCE, op);
        DP23.Ledger memory a = _ledger(dp);
        require(a.B == 70 && a.Rc == 40 && a.P == 30 && s.Q(FIRST) == 40, "partial award");
        op = _op();
        vm.prank(ARBITER);
        s.resolveDispute(INVOICE, 20, 20, EVIDENCE, op);
        a = _ledger(dp);
        require(a.B == 50 && a.Rc == 0 && a.P == 50 && s.Q(FIRST) == 0, "final award");

        for (uint256 paid = 60; paid <= 150; paid += 90) {
            vm.warp(900);
            dp = _purchase(200, DP23.ApprovalPolicy.Required);
            _open(dp, FIRST, _terms(150, DP23.PaymentOrder.PerformFirst));
            s = dp.settlement();
            _report(s, FIRST, DELIVERY, 0, 150);
            digest = _invoice(s, FIRST, INVOICE, DELIVERY, 0, 150, true, MERCHANT);
            if (paid == 150) {
                s.approveSettlement(INVOICE, digest, _op());
                vm.warp(1200);
                s.finalize(INVOICE, 150, _op());
                vm.expectRevert(InvalidState.selector);
            } else {
                s.approveAndSettle(INVOICE, digest, paid, _op());
            }
            s.rejectSettlement(INVOICE, digest, EVIDENCE, _op());
            require(s.getInvoice(INVOICE).remaining == 150 - paid && _ledger(dp).P == paid, "credit remains");
            _claim(dp, 1, paid, MERCHANT);
        }
    }

    function testY04X13S12AtomicExchangeIsOnlyAllocationPath() public {
        DPProtocolV23 dp = _purchase(100, DP23.ApprovalPolicy.Required);
        DP23.Terms memory t = _terms(80, DP23.PaymentOrder.AtomicExchange);
        t.verification = DP23.VerificationType.AtomicTestDelivery;
        DP23.StageTerms[] memory stages = new DP23.StageTerms[](1);
        stages[0] = DP23.StageTerms(80, 1500, 1600, DELIVERY);
        bytes32 d = _proposePlan(dp, FIRST, t, stages);
        _accept(dp, FIRST, d, MERCHANT);
        dp.prepare(FIRST, d, _op());
        DPSettlementV23 s = dp.settlement();
        DPPerformanceV23 performance = dp.performanceModule();
        bytes32 op = _op();
        vm.prank(MERCHANT);
        performance.registerMockEntitlement(DELIVERY, op);
        DPSettlementV23.Submission memory sub =
            DPSettlementV23.Submission(FIRST, INVOICE, DELIVERY, 0, 80, EVIDENCE, true);
        op = _op();
        vm.prank(MERCHANT);
        d = s.submitConditionalExchangeInvoice(sub, op);
        op = _op();
        vm.expectRevert(InvalidState.selector);
        s.executeAtomicExchange(INVOICE, d, op);
        require(
            !dp.operationUsed(op) && s.Q(FIRST) == 80 && performance.mockOwner(DELIVERY) == MERCHANT
                && _ledger(dp).P == 0,
            "rollback exchange"
        );
        vm.expectRevert(InvalidState.selector);
        s.approveAndSettle(INVOICE, d, 80, op);
        require(s.getInvoice(INVOICE).approvedBy == address(0) && !dp.operationUsed(op), "atomic approval rejected");
        s.approveSettlement(INVOICE, d, op);
        vm.expectRevert(InvalidState.selector);
        s.finalize(INVOICE, 80, _op());
        s.executeAtomicExchange(INVOICE, d, _op());
        require(
            performance.mockConsumed(DELIVERY) && performance.mockOwner(DELIVERY) == address(dp) && s.Q(FIRST) == 0
                && _ledger(dp).P == 80,
            "both effects"
        );
        vm.expectRevert(InvalidState.selector);
        s.executeAtomicExchange(INVOICE, d, _op());
    }

    function testS03X20Y05AmendmentIsExclusiveAndBaseBound() public {
        DPProtocolV23 dp = _purchase(250, DP23.ApprovalPolicy.None);
        bytes32 base = _openEstimate(dp, 200);
        DPAmendmentV23 a = dp.amendments();
        bytes32 rev = a.proposeAmendment(FIRST, 1, base, 250, EVIDENCE, 1100, _op());
        vm.expectRevert(InvalidInput.selector);
        a.proposeAmendment(FIRST, 1, base, 230, EVIDENCE, 1100, _op());
        vm.expectRevert(InvalidState.selector);
        a.applyAmendment(FIRST, rev, _op());
        bytes32 op = _op();
        vm.prank(MERCHANT);
        a.acceptAmendment(FIRST, rev, op);
        dp.vault().withdrawFree(1, payable(address(this)), _op());
        op = _op();
        vm.expectRevert(Capacity.selector);
        a.applyAmendment(FIRST, rev, op);
        require(dp.getOrder(FIRST).K == 200 && !dp.operationUsed(op), "old reservation");
        dp.vault().fundManual{value: 1}(_op());
        a.applyAmendment(FIRST, rev, op);
        require(
            dp.getOrder(FIRST).K == 250 && dp.getOrder(FIRST).revision == 2 && _ledger(dp).Rc == 250
                && dp.vault().grossInEpoch(9) == 250,
            "one revision and incremental gross"
        );
        vm.expectRevert(StaleTerms.selector);
        a.proposeAmendment(FIRST, 1, base, 240, EVIDENCE, 1100, _op());
    }

    function testS04Y12MilestonesAndClosureWithLiveQ() public {
        DPProtocolV23 dp = _purchase(500, DP23.ApprovalPolicy.None);
        DP23.Terms memory t = _terms(200, DP23.PaymentOrder.Milestone);
        DP23.StageTerms[] memory plan = new DP23.StageTerms[](2);
        plan[0] = DP23.StageTerms(70, 1400, 1600, 0);
        plan[1] = DP23.StageTerms(130, 1500, 1600, 0);
        bytes32 d = _proposePlan(dp, FIRST, t, plan);
        _accept(dp, FIRST, d, MERCHANT);
        dp.prepare(FIRST, d, _op());
        DPSettlementV23 s = dp.settlement();
        DPPerformanceV23 p = dp.performanceModule();
        _report(s, FIRST, DELIVERY, 0, 70);
        _invoice(s, FIRST, INVOICE, DELIVERY, 0, 70, false, MERCHANT);
        vm.expectRevert(InvalidState.selector);
        p.closePrice(FIRST, EVIDENCE, _op());
        vm.expectRevert(InvalidState.selector);
        p.completePerformance(FIRST, _op());
        s.finalize(INVOICE, 70, _op());
        require(_ledger(dp).Rc == 130 && _ledger(dp).B == 430, "independent stage");
        bytes32 completionOp = _op();
        vm.prank(VERIFIER);
        p.completeStage(FIRST, 0, EVIDENCE, completionOp);
        _report(s, FIRST, SECOND, 1, 130);
        completionOp = _op();
        vm.prank(VERIFIER);
        p.completeStage(FIRST, 1, EVIDENCE, completionOp);
        _invoice(s, FIRST, SECOND, SECOND, 1, 130, true, MERCHANT);
        s.finalize(SECOND, 130, _op());
        p.closePrice(FIRST, EVIDENCE, _op());
        vm.expectRevert(InvalidState.selector);
        p.closeOrder(FIRST, _op());
        p.completePerformance(FIRST, _op());
        p.closeOrder(FIRST, _op());
        require(_ledger(dp).B == 300 && _ledger(dp).P == 200, "credits independent of closure");
    }
}

contract PhaseCFundingAndSalesTest is ProtocolFixtureV23 {
    function _standard(uint256 balance) private returns (DPProtocolV23) {
        DP23.Mode mode = DP23.Mode.M3;
        return _deploy(
            mode, balance, _policy(mode, DP23.ApprovalPolicy.None, DP23.ApprovalPolicy.None, DP23.ApprovalPolicy.None)
        );
    }

    function _sell(uint256 amount, uint256 security, DP23.PaymentOrder payment, DP23.RevenueRoute route)
        internal
        pure
        returns (DP23.Terms memory t)
    {
        t = _terms(amount, payment);
        t.counterparty = BUYER;
        t.direction = DP23.Direction.Sell;
        t.security = security;
        t.revenue = route;
    }

    function _fundedOffer(DPProtocolV23 dp, bytes32 id, DP23.Terms memory t, uint256 escrow)
        internal
        returns (bytes32 digest)
    {
        digest = _propose(dp, id, t);
        _accept(dp, id, digest, BUYER);
        bytes32 op = _op();
        vm.prank(BUYER);
        dp.depositBuyerEscrow{value: escrow}(id, digest, op);
    }

    function _verifySell(DPProtocolV23 dp, uint256 amount) private {
        DPPerformanceV23 p = dp.performanceModule();
        p.startPerformance(FIRST, 0, _op());
        p.reportPerformance(FIRST, 0, DELIVERY, amount, EVIDENCE, _op());
        bytes32 op = _op();
        vm.prank(VERIFIER);
        p.confirmPerformance(DELIVERY, EVIDENCE, op);
    }

    function testF02F03F04F05F06X11FixedEpochAndScheduledFunding() public {
        DPProtocolV23 dp = _standard(100);
        DPVaultV23 vault = dp.vault();
        vault.fundScheduleVault{value: 300}(_op());
        DPVaultV23.Plan memory recurring = DPVaultV23.Plan(DP23.FundingMode.Periodic, 900, 1800, 1, 50, 100, 0, 0);
        vault.configureFundingPlan(recurring, _op());
        require(vault.executeFunding(_op()) == 50, "first epoch");
        recurring.interval = 2;
        recurring.perEpoch = 100;
        vault.configureFundingPlan(recurring, _op());
        bytes32 op = _op();
        vm.expectRevert(InvalidState.selector);
        vault.executeFunding(op);
        require(!dp.operationUsed(op) && _ledger(dp).V == 250, "same epoch");
        vm.warp(1100);
        require(vault.executeFunding(op) == 50, "plan lifetime limit");
        require(_ledger(dp).B == 200 && _ledger(dp).T == 100 && vault.externalContributions() == 400, "separate totals");
        vm.warp(1300);
        vm.expectRevert(Capacity.selector);
        vault.executeFunding(_op());
        dp.governance().pauseNewBusiness(true, _op());
        vm.expectRevert(InvalidState.selector);
        vault.executeFunding(_op());
        vault.withdrawScheduleVault(50, payable(address(this)), _op());
        require(_ledger(dp).V == 150 && vault.externalContributions() == 400, "vault withdrawal does not reset");

        vm.warp(900);
        dp = _standard(100);
        vault = dp.vault();
        _open(dp, FIRST, _terms(80, DP23.PaymentOrder.PerformFirst));
        vault.fundScheduleVault{value: 100}(_op());
        vault.configureFundingPlan(
            DPVaultV23.Plan(DP23.FundingMode.BalanceTriggered, 900, 1800, 1, 40, 200, 30, 150), _op()
        );
        require(vault.executeFunding(_op()) == 40, "threshold uses F, target uses B");
        DP23.Ledger memory a = _ledger(dp);
        require(a.B == 140 && a.Rc == 80 && a.V == 60 && vault.free() == 60, "triggered ledger");
    }

    function testF08F09F10S16X10X17RevenueRefundAndWarrantyAreIndependent() public {
        for (uint256 variant; variant < 3; ++variant) {
            DP23.Mode mode = DP23.Mode.M3;
            DP23.Policy memory cfg =
                _policy(mode, DP23.ApprovalPolicy.None, DP23.ApprovalPolicy.None, DP23.ApprovalPolicy.None);
            if (variant == 2) _limit(cfg, DP23.Cap.Balance, 550);
            DPProtocolV23 dp = _deploy(mode, 500, cfg);
            DP23.RevenueRoute route = variant == 1 ? DP23.RevenueRoute.PrincipalCredit : DP23.RevenueRoute.ReinvestDP;
            DP23.Terms memory t = _sell(100, 30, DP23.PaymentOrder.PerformFirst, route);
            t.priceType = DP23.PriceType.CappedEstimate;
            bytes32 d = _fundedOffer(dp, FIRST, t, 100);
            dp.prepare(FIRST, d, _op());
            _verifySell(dp, 80);
            DPSettlementV23 s = dp.settlement();
            _invoice(s, FIRST, INVOICE, DELIVERY, 0, 80, true, address(this));
            s.finalize(INVOICE, 80, _op());
            DPPerformanceV23 p = dp.performanceModule();
            bytes32 op = _op();
            vm.prank(VERIFIER);
            p.assentClosure(FIRST, false, EVIDENCE, op);
            p.closePrice(FIRST, EVIDENCE, _op());
            p.completePerformance(FIRST, _op());
            uint256 reinvested = variant == 0 ? 80 : variant == 1 ? 0 : 50;
            DP23.Ledger memory a = _ledger(dp);
            require(
                a.B == 500 + reinvested && a.E == 0 && a.Rc == 30 && a.P == 100 - reinvested && a.Y == reinvested,
                "separate sources"
            );
            require(
                dp.getOrder(FIRST).priceState == DP23.PriceState.Closed
                    && dp.getOrder(FIRST).securityState == DP23.SecurityState.Open,
                "price closure retains security"
            );
            vm.expectRevert(InvalidState.selector);
            p.closeOrder(FIRST, _op());
            op = _op();
            vm.prank(BUYER);
            p.raiseSecurityDispute(FIRST, EVIDENCE, op);
            op = _op();
            vm.prank(ARBITER);
            p.resolveSellerSecurity(FIRST, 12, 0, EVIDENCE, op);
            a = _ledger(dp);
            require(a.B == 488 + reinvested && a.Rc == 18 && a.P == 112 - reinvested, "only G paid");
            op = _op();
            vm.prank(ARBITER);
            p.resolveSellerSecurity(FIRST, 0, 18, EVIDENCE, op);
            p.closeOrder(FIRST, _op());
            require(_ledger(dp).Rc == 0 && _ledger(dp).B == 488 + reinvested, "G release does not debit B");
            _claim(dp, dp.vault().lotCount(), 12, BUYER);
        }
    }

    function testA18A19X12Y09PendingEscrowRefundCompetesWithActivation() public {
        for (uint256 variant; variant < 4; ++variant) {
            vm.warp(900);
            DP23.Mode mode = DP23.Mode.M3;
            DP23.Policy memory cfg =
                _policy(mode, DP23.ApprovalPolicy.None, DP23.ApprovalPolicy.Required, DP23.ApprovalPolicy.None);
            _limit(cfg, DP23.Cap.GrossEpoch, 30);
            DPProtocolV23 dp = _deploy(mode, 30, cfg);
            bytes32 d = _fundedOffer(
                dp,
                FIRST,
                _sell(100, 30, DP23.PaymentOrder.PerformFirst, DP23.RevenueRoute.ReinvestDP),
                variant == 0 ? 40 : 100
            );
            if (variant == 0) {
                vm.expectRevert(Capacity.selector);
                dp.prepare(FIRST, d, _op());
                vm.warp(950);
                dp.cleanupPending(FIRST, _op());
                require(_ledger(dp).E == 0 && _ledger(dp).P == 40, "partial refund");
                continue;
            }
            dp.prepare(FIRST, d, _op());
            require(_ledger(dp).E == 100 && _ledger(dp).Rp == 30 && dp.vault().free() == 0, "cash sources");
            vm.expectRevert(Deadline.selector);
            dp.cleanupPending(FIRST, _op());
            if (variant == 1) {
                vm.warp(999);
                dp.approveAndActivate(FIRST, d, _op());
                require(
                    _ledger(dp).Rc == 30 && _ledger(dp).E == 100 && dp.vault().grossInEpoch(9) == 30,
                    "Sell activation uses prepared G only"
                );
                vm.expectRevert(InvalidState.selector);
                dp.cleanupPending(FIRST, _op());
            } else {
                if (variant == 2) {
                    vm.warp(1000);
                } else {
                    bytes32 op = _op();
                    vm.prank(BUYER);
                    dp.withdrawPendingAcceptance(FIRST, d, op);
                }
                if (variant == 2) dp.cleanupPending(FIRST, _op());
                vm.expectRevert(Deadline.selector);
                dp.approveAndActivate(FIRST, d, _op());
                require(
                    _ledger(dp).B == 30 && _ledger(dp).E == 0 && _ledger(dp).Rp == 0 && _ledger(dp).P == 100,
                    "refund and release only once"
                );
                require(dp.pendingOrders() == 0 && dp.pendingExposure() == 0, "capacity restored");
                _claim(dp, 1, 100, BUYER);
            }
        }
    }

    function testX12Y05SellAmendmentExtraEscrowIsRevisionScoped() public {
        DPProtocolV23 dp = _standard(100);
        DP23.Terms memory t = _sell(200, 30, DP23.PaymentOrder.PerformFirst, DP23.RevenueRoute.ReinvestDP);
        t.priceType = DP23.PriceType.CappedEstimate;
        bytes32 base = _fundedOffer(dp, FIRST, t, 200);
        dp.prepare(FIRST, base, _op());
        DPAmendmentV23 a = dp.amendments();
        bytes32 revision = a.proposeAmendment(FIRST, 1, base, 250, EVIDENCE, 1000, _op());
        vm.expectRevert(InvalidInput.selector);
        a.proposeAmendment(FIRST, 1, base, 240, EVIDENCE, 1000, _op());
        bytes32 op = _op();
        vm.prank(BUYER);
        a.acceptAmendment(FIRST, revision, op);
        op = _op();
        vm.prank(BUYER);
        a.depositAmendmentEscrow{value: 40}(FIRST, revision, op);
        vm.warp(1000);
        a.expireAmendment(FIRST, revision, _op());
        require(
            dp.getOrder(FIRST).escrow == 200 && _ledger(dp).E == 200 && _ledger(dp).Rc == 30 && _ledger(dp).P == 40,
            "only extra escrow refunded"
        );
        revision = a.proposeAmendment(FIRST, 1, base, 250, EVIDENCE, 1100, _op());
        op = _op();
        vm.prank(BUYER);
        a.acceptAmendment(FIRST, revision, op);
        op = _op();
        vm.prank(BUYER);
        a.depositAmendmentEscrow{value: 50}(FIRST, revision, op);
        a.applyAmendment(FIRST, revision, _op());
        require(
            dp.getOrder(FIRST).escrow == 250 && dp.getOrder(FIRST).revision == 2 && _ledger(dp).E == 250
                && _ledger(dp).Rc == 30 && dp.vault().grossInEpoch(10) == 50,
            "extra exact escrow"
        );
    }

    function testX08Y10S09SellPayFirstRequiresActualPrincipalReceipt() public {
        for (uint256 variant; variant < 3; ++variant) {
            vm.warp(900);
            DP23.Mode mode = DP23.Mode.M3;
            DP23.Policy memory cfg =
                _policy(mode, DP23.ApprovalPolicy.None, DP23.ApprovalPolicy.None, DP23.ApprovalPolicy.None);
            if (variant == 0) _limit(cfg, DP23.Cap.Balance, 550);
            DPProtocolV23 dp = _deploy(mode, 500, cfg);
            DP23.RevenueRoute route = variant == 1 ? DP23.RevenueRoute.PrincipalCredit : DP23.RevenueRoute.ReinvestDP;
            DP23.Terms memory t = _sell(100, 0, DP23.PaymentOrder.PayFirst, route);
            bytes32 d = _fundedOffer(dp, FIRST, t, 100);
            dp.prepare(FIRST, d, _op());
            DPSettlementV23 s = dp.settlement();
            _invoice(s, FIRST, INVOICE, 0, 0, 100, true, address(this));
            s.finalize(INVOICE, 100, _op());
            uint256 internalReceipt = variant == 0 ? 50 : variant == 1 ? 0 : 100;
            DPPerformanceV23 p = dp.performanceModule();
            require(_ledger(dp).Y == internalReceipt && _ledger(dp).D == 0, "internal and external receipt separate");
            if (variant < 2) {
                require(!dp.paymentDelivered(FIRST), "credit alone");
                vm.expectRevert(InvalidState.selector);
                p.startPerformance(FIRST, 0, _op());
                if (variant == 0) {
                    _claim(dp, 1, 50, address(this));
                } else {
                    vm.warp(1500);
                    p.processPerformanceTimeout(FIRST, _op());
                    require(_ledger(dp).P == 100 && !dp.paymentDelivered(FIRST), "timeout retains price credit");
                    continue;
                }
            }
            require(dp.paymentDelivered(FIRST), "received");
            p.startPerformance(FIRST, 0, _op());
        }
    }

    function testL06X14Y11RecoveryPreservesApprovalAndIndependentHolds() public {
        DPProtocolV23 dp = _standard(100);
        DPGovernanceV23 g = dp.governance();
        DPVaultV23 v = dp.vault();
        v.fundScheduleVault{value: 30}(_op());
        v.pauseFunding(true, _op());
        bytes32 op = _op();
        vm.prank(RECOVERY);
        bytes32 recovery = g.proposeControllerRecovery(SUCCESSOR, EVIDENCE, op);
        _open(dp, FIRST, _terms(50, DP23.PaymentOrder.PerformFirst));
        v.withdrawFree(10, payable(address(this)), _op());
        v.withdrawScheduleVault(10, payable(address(this)), _op());
        require(_ledger(dp).V == 20 && _ledger(dp).B == 90 && _ledger(dp).Rc == 50, "waiting risk");
        op = _op();
        vm.prank(LEGAL);
        g.setLegalHold(bytes32(uint256(40)), DP23.HoldScope.FreeDP, 0, EVIDENCE, op);
        vm.expectRevert(Held.selector);
        v.withdrawFree(10, payable(address(this)), _op());
        op = _op();
        vm.prank(LEGAL);
        g.setLegalHold(bytes32(uint256(41)), DP23.HoldScope.FundingVault, 0, EVIDENCE, op);
        vm.expectRevert(Held.selector);
        v.withdrawScheduleVault(10, payable(address(this)), _op());
        DPSettlementV23 s = dp.settlement();
        _report(s, FIRST, DELIVERY, 0, 50);
        bytes32 invoice = _invoice(s, FIRST, INVOICE, DELIVERY, 0, 50, true, MERCHANT);
        s.approveSettlement(INVOICE, invoice, _op());

        op = _op();
        vm.prank(SUCCESSOR);
        g.acceptControllerRecovery(recovery, true, op);
        vm.expectRevert(Deadline.selector);
        g.executeControllerRecovery(recovery, _op());
        vm.warp(950);
        g.executeControllerRecovery(recovery, _op());
        require(dp.controller() == SUCCESSOR && g.paused() && _ledger(dp).Rc == 50, "existing protection");
        vm.expectRevert(Unauthorized.selector);
        v.withdrawFree(1, payable(address(this)), _op());
        op = _op();
        vm.expectRevert(Held.selector);
        vm.prank(SUCCESSOR);
        v.withdrawFree(1, payable(SUCCESSOR), op);
        s.finalize(INVOICE, 50, _op());
        require(
            s.getInvoice(INVOICE).approvedBy == address(this) && _ledger(dp).P == 50, "old lawful approval persists"
        );
        _claim(dp, 1, 50, MERCHANT);
    }

    function testX15X23LotHoldsDoNotBlockOtherCreditsOrReservedAllocations() public {
        DPProtocolV23 dp = _standard(100);
        _open(dp, FIRST, _terms(20, DP23.PaymentOrder.PerformFirst));
        _open(dp, SECOND, _terms(30, DP23.PaymentOrder.PerformFirst));
        DPSettlementV23 s = dp.settlement();
        _report(s, FIRST, DELIVERY, 0, 20);
        _report(s, SECOND, INVOICE, 0, 30);
        _invoice(s, FIRST, INVOICE, DELIVERY, 0, 20, true, MERCHANT);
        _invoice(s, SECOND, SECOND, INVOICE, 0, 30, true, MERCHANT);
        DPGovernanceV23 g = dp.governance();
        bytes32 op = _op();
        vm.prank(LEGAL);
        g.setLegalHold(bytes32(uint256(710)), DP23.HoldScope.FreeDP, 0, EVIDENCE, op);
        s.finalize(INVOICE, 20, _op());
        s.finalize(SECOND, 30, _op());
        for (uint256 i; i < 2; ++i) {
            op = _op();
            vm.prank(LEGAL);
            g.setLegalHold(bytes32(711 + i), DP23.HoldScope.CreditLot, bytes32(uint256(1)), EVIDENCE, op);
        }
        op = _op();
        vm.prank(CLEARANCE);
        g.clearLegalHold(bytes32(uint256(711)), EVIDENCE, op);
        DPVaultV23 v = dp.vault();
        op = _op();
        vm.expectRevert(Held.selector);
        vm.prank(MERCHANT);
        v.claim(1, 20, payable(MERCHANT), op);
        _claim(dp, 2, 30, MERCHANT);
        op = _op();
        vm.prank(CLEARANCE);
        g.clearLegalHold(bytes32(uint256(712)), EVIDENCE, op);
        _claim(dp, 1, 20, MERCHANT);
        require(g.isHeld(DP23.HoldScope.FreeDP, 0) && _ledger(dp).D == 50, "independent scopes");
    }
}
