// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {
    DP23, DPProtocolV23, DPVaultV23, DPGovernanceV23, DPSettlementV23, DPVaultFactoryV23, DPSettlementFactoryV23,
    Unauthorized, InvalidInput, InvalidState, StaleTerms, Deadline, Held, Capacity, Replayed, TransferFailed, Reentrancy
} from "../src/DPProtocolV23.sol";

interface Vm23 {
    function deal(address who, uint256 value) external;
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
    uint256 private operationSequence;

    receive() external payable {}

    function setUp() public virtual {
        vm.warp(900);
        vm.deal(address(this), 10_000_000);
        vm.deal(BUYER, 10_000);
        vm.deal(MERCHANT, 0);
        vaultFactory = new DPVaultFactoryV23();
        settlementFactory = new DPSettlementFactoryV23();
    }

    function _op() internal returns (bytes32) { return bytes32(++operationSequence); }

    function _rule(DP23.ApprovalPolicy mode, DP23.TimeoutPolicy timeout) internal pure returns (DP23.Rule memory) {
        bool opt = timeout == DP23.TimeoutPolicy.AutoAuthorize;
        return DP23.Rule(mode, timeout, DP23.TimeoutPolicy.RejectOrExpire, opt, true, false,
            300, opt ? uint64(50) : uint64(0), 10, bytes32(0));
    }

    function _policy(DP23.Mode mode, DP23.ApprovalPolicy order, DP23.ApprovalPolicy acceptance,
        DP23.ApprovalPolicy settle) internal pure returns (DP23.Policy memory p)
    {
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

    function _deploy(DP23.Mode mode, uint256 balance, DP23.Policy memory p)
        internal returns (DPProtocolV23 dp)
    {
        dp = new DPProtocolV23(mode, keccak256("test principal"), [LEGAL, CLEARANCE, RECOVERY], 50, 0, 100,
            vaultFactory, settlementFactory);
        DPGovernanceV23 gov = dp.governance();
        gov.configureMandate(p, _op());
        gov.setMerchant(MERCHANT, true, _op());
        gov.setMerchant(BUYER, true, _op());
        gov.setPurpose(PURPOSE, true, _op());
        if (balance != 0) dp.vault().fundManual{value: balance}(_op());
    }

    function _terms(uint256 price, DP23.PaymentOrder payment) internal pure returns (DP23.Terms memory t) {
        t.counterparty = MERCHANT;
        t.price = price;
        t.payment = payment;
        t.purpose = PURPOSE;
        t.termsHash = EVIDENCE;
        t.dates = DP23.Deadlines(950, 1000, 1000, 1100, 1500, 1600, 1800, 0, 1300, 1700);
    }

    function _propose(DPProtocolV23 dp, bytes32 id, DP23.Terms memory terms)
        internal returns (bytes32)
    {
        return _proposePlan(dp, id, terms, new DP23.StageTerms[](0));
    }

    function _proposePlan(DPProtocolV23 dp, bytes32 id, DP23.Terms memory terms, DP23.StageTerms[] memory plan)
        internal returns (bytes32)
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

    function _report(DPSettlementV23 settlement, bytes32 id, bytes32 delivery, uint8 stage, uint256 amount)
        internal
    {
        bytes32 op = _op();
        vm.prank(MERCHANT);
        settlement.startPerformance(id, stage, op);
        op = _op();
        vm.prank(MERCHANT);
        settlement.reportPerformance(id, stage, delivery, amount, EVIDENCE, op);
        op = _op();
        vm.prank(VERIFIER);
        settlement.confirmPerformance(delivery, EVIDENCE, op);
    }

    function _invoice(DPSettlementV23 s, bytes32 order, bytes32 id, bytes32 delivery, uint8 stage,
        uint256 amount, bool finalInvoice, address giver) internal returns (bytes32)
    {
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
        DP23.Policy memory policy = _policy(DP23.Mode.M3, DP23.ApprovalPolicy.Required,
            DP23.ApprovalPolicy.None, DP23.ApprovalPolicy.None);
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

    function testA04A05A20X01X06X07PreActivationClaimDoesNotHold() public {
        DPProtocolV23 dp = _deploy(DP23.Mode.M3, 500, _policy(DP23.Mode.M3, DP23.ApprovalPolicy.Required,
            DP23.ApprovalPolicy.None, DP23.ApprovalPolicy.None));
        bytes32 digest = _open(dp, FIRST, _terms(200, DP23.PaymentOrder.PerformFirst));
        bytes32 op = _op();
        DPSettlementV23 settlement = dp.settlement();
        vm.expectRevert(InvalidState.selector);
        vm.prank(MERCHANT);
        settlement.startPerformance(FIRST, 0, op);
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

    function testA06A10X06X07HoldAndReviewAreSeparate() public {
        DP23.Policy memory p = _policy(DP23.Mode.M3, DP23.ApprovalPolicy.Required,
            DP23.ApprovalPolicy.None, DP23.ApprovalPolicy.None);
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
        require(dp.getOrder(FIRST).status == DP23.OrderStatus.PreActivationReview
            && dp.getOrder(SECOND).status == DP23.OrderStatus.PreActivationReview, "separate review paths");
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
            DP23.Policy memory p = _policy(DP23.Mode.M3, DP23.ApprovalPolicy.None,
                DP23.ApprovalPolicy.None, DP23.ApprovalPolicy.None);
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
        DP23.Policy memory p = _policy(DP23.Mode.M3, DP23.ApprovalPolicy.Conditional,
            DP23.ApprovalPolicy.None, DP23.ApprovalPolicy.None);
        p.rules[0] = _rule(DP23.ApprovalPolicy.Required, DP23.TimeoutPolicy.AutoAuthorize);
        DPProtocolV23 dp = new DPProtocolV23(DP23.Mode.M3, EVIDENCE, [LEGAL, CLEARANCE, RECOVERY], 50,
            0, 100, vaultFactory, settlementFactory);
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
            DPProtocolV23 dp = _deploy(mode, 100, _policy(mode, DP23.ApprovalPolicy.Required,
                DP23.ApprovalPolicy.None, DP23.ApprovalPolicy.Required));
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
                require(s.Q(FIRST) == 80 && s.getInvoice(INVOICE).approvedBy == address(this) && !dp.operationUsed(op),
                    "failure leaves claim and approval");
            } else {
                s.settle(INVOICE, 80, op);
                uint256 before = MERCHANT.balance;
                _claim(dp, 1, 80, MERCHANT);
                DP23.Ledger memory a = _ledger(dp);
                require(a.B == 20 && a.Cc + a.Rc + a.P == 0 && a.D == 80 && MERCHANT.balance - before == 80,
                    "protected price and delivery");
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
            DPProtocolV23 dp = _deploy(DP23.Mode(mode), mode < 3 ? 200 : 100,
                _policy(DP23.Mode(mode), conditional ? DP23.ApprovalPolicy.Conditional : DP23.ApprovalPolicy.None,
                    DP23.ApprovalPolicy.None, DP23.ApprovalPolicy.None));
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
            for (uint256 j; j < successes; ++j) _claim(dp, successfulLots[j], price, MERCHANT);
            DP23.Ledger memory a = _ledger(dp);
            require(a.SBuy == expected[mode] && a.D == expected[mode] && a.P == 0
                && MERCHANT.balance - before == expected[mode], "immediate comparison");
        }
    }
}
