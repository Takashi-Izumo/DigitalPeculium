// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {DPManagerV2 as DP} from "../src/DPManagerV2.sol";
import {DPFixture, Vm} from "./DPManagerV2.t.sol";

contract ProtectedAccountsHandler {
    Vm private constant vm = Vm(address(uint160(uint256(keccak256("hevm cheat code")))));
    address private constant AGENT_A = address(0xa001);
    address private constant AGENT_B = address(0xa002);
    address private constant MERCHANT_A = address(0xb001);
    address private constant MERCHANT_B = address(0xb002);
    address private constant ARBITER = address(0xc001);
    bytes32 private constant PURPOSE = keccak256("repair");
    bytes32 private constant TERMS = keccak256("synthetic liability terms");
    bytes32 private constant EVIDENCE = keccak256("synthetic evidence");
    uint64 private constant START = 1000;
    uint64 private constant END = 2000;

    DP public immutable dp;
    DP public immutable conventional;
    bytes32[] private admittedOrders;
    uint256 private requestSequence;
    uint256 private operationSequence;
    mapping(address => uint256) public deliveredPerAccount;

    constructor() payable {
        require(msg.value == 200, "initial deposits");
        dp = new DP(DP.Mode.M2, 0);
        conventional = new DP(DP.Mode.M4, 0);
        _configure(AGENT_A);
        _both(address(this), abi.encodeCall(dp.setMerchant, (MERCHANT_A, true)), bytes4(0));
        _both(address(this), abi.encodeCall(dp.setMerchant, (MERCHANT_B, true)), bytes4(0));
        _both(address(this), abi.encodeCall(dp.setPurpose, (PURPOSE, true)), bytes4(0));
        _fund(100);
        _newOrder(MERCHANT_A, DP.Payment.Immediate, 7);
        _newOrder(MERCHANT_B, DP.Payment.Deferred, 13);
    }

    receive() external payable {}

    function orders() external view returns (bytes32[] memory) {
        return admittedOrders;
    }

    function fund(uint256 seed) external {
        _fund(seed % 50 + 1);
    }

    function withdraw(uint256 seed) external {
        uint256 amount = seed % 100 + 1;
        bytes4 expected = amount > dp.available() ? DP.InsufficientAvailable.selector : bytes4(0);
        _both(address(this), abi.encodeCall(dp.withdraw, (_op(), amount)), expected);
    }

    function newOrder(uint256 seed, bool useSecondMerchant, bool deferred) external {
        _newOrder(
            useSecondMerchant ? MERCHANT_B : MERCHANT_A,
            deferred ? DP.Payment.Deferred : DP.Payment.Immediate,
            seed % 100 + 1
        );
    }

    function report(uint256 orderSeed) external {
        (bytes32 id, DP.Order memory item) = _select(orderSeed);
        if (item.status != DP.Status.Reserved) return;
        _both(item.beneficiary, abi.encodeCall(dp.reportPerformance, (id, _op(), EVIDENCE)), bytes4(0));
    }

    function dispute(uint256 orderSeed, bool merchantInitiates) external {
        (bytes32 id, DP.Order memory item) = _select(orderSeed);
        if (item.status != DP.Status.Reserved && item.status != DP.Status.PerformanceReported) return;
        address actor = merchantInitiates ? item.beneficiary : address(this);
        _both(actor, abi.encodeCall(dp.raiseDispute, (id, _op(), EVIDENCE)), bytes4(0));
    }

    function settle(uint256 orderSeed, uint256 amountSeed) external {
        (bytes32 id, DP.Order memory item) = _select(orderSeed);
        if (item.status != DP.Status.PerformanceReported) return;
        uint256 amount = amountSeed % item.remaining + 1;
        _both(address(this), abi.encodeCall(dp.settle, (id, _op(), amount)), bytes4(0));
    }

    function release(uint256 orderSeed, uint256 amountSeed) external {
        (bytes32 id, DP.Order memory item) = _select(orderSeed);
        if (item.remaining == 0) return;
        uint256 amount = amountSeed % item.remaining + 1;
        _both(item.beneficiary, abi.encodeCall(dp.release, (id, _op(), amount)), bytes4(0));
    }

    function resolve(uint256 orderSeed, uint256 paymentSeed, uint256 releaseSeed) external {
        (bytes32 id, DP.Order memory item) = _select(orderSeed);
        if (item.status != DP.Status.Disputed) return;
        uint256 payment = paymentSeed % (item.remaining + 1);
        uint256 releaseAmount =
            payment == 0 ? releaseSeed % item.remaining + 1 : releaseSeed % (item.remaining - payment + 1);
        _both(ARBITER, abi.encodeCall(dp.resolveDispute, (id, _op(), payment, releaseAmount)), bytes4(0));
    }

    function claim(bool useSecondMerchant, uint256 amountSeed) external {
        address merchant = useSecondMerchant ? MERCHANT_B : MERCHANT_A;
        uint256 currentCredit = dp.credit(merchant);
        if (currentCredit == 0) return;
        uint256 amount = amountSeed % currentCredit + 1;
        uint256 balance = merchant.balance;
        _both(merchant, abi.encodeCall(dp.claim, (_op(), amount)), bytes4(0));
        require(merchant.balance - balance == 2 * amount, "incorrect ETH delivery");
        deliveredPerAccount[merchant] += amount;
    }

    function toggleSuspension(bool suspended) external {
        _both(address(this), abi.encodeCall(dp.suspend, (suspended)), bytes4(0));
    }

    function rotateAgent(bool useSecondAgent) external {
        _configure(useSecondAgent ? AGENT_B : AGENT_A);
    }

    function updateMerchant(bool useSecondMerchant, bool allowed) external {
        address merchant = useSecondMerchant ? MERCHANT_B : MERCHANT_A;
        _both(address(this), abi.encodeCall(dp.setMerchant, (merchant, allowed)), bytes4(0));
    }

    function _fund(uint256 amount) private {
        bytes32 id = _op();
        dp.fund{value: amount}(id);
        conventional.fund{value: amount}(id);
    }

    function _configure(address agent) private {
        bytes memory input = abi.encodeCall(dp.configureMandate, (agent, START, END, DP.Confirmation.None, 0, false));
        _both(address(this), input, bytes4(0));
    }

    function _newOrder(address merchant, DP.Payment payment, uint256 amount) private {
        (address agent, uint256 version,,,,,, bool suspended) = dp.mandate();
        bool deferred = payment == DP.Payment.Deferred;
        DP.Proposal memory p = DP.Proposal({
            requestId: bytes32(++requestSequence),
            mandateVersion: version,
            agent: agent,
            beneficiary: merchant,
            amount: amount,
            purpose: PURPOSE,
            admissionDeadline: END,
            performanceDeadline: deferred ? END : 0,
            liabilityTerms: TERMS,
            arbiter: deferred ? ARBITER : address(0),
            payment: payment,
            conflict: false
        });
        _both(merchant, abi.encodeCall(dp.accept, (p)), bytes4(0));

        bytes4 expected;
        if (suspended) expected = DP.MandateInactive.selector;
        else if (!dp.permittedMerchant(merchant)) expected = DP.MerchantNotPermitted.selector;
        else if (amount > dp.available()) expected = DP.InsufficientAvailable.selector;
        bytes32 id = _op();
        _both(agent, abi.encodeCall(dp.admit, (p, id)), expected);

        require(dp.operationUsed(id) == (expected == bytes4(0)), "DP operation result");
        require(conventional.operationUsed(id) == (expected == bytes4(0)), "conventional operation result");
        if (expected == bytes4(0)) {
            admittedOrders.push(p.requestId);
            require(dp.order(p.requestId).proposalDigest == dp.digest(p), "DP gate record");
            require(
                conventional.order(p.requestId).proposalDigest == conventional.digest(p), "conventional gate record"
            );
        }
    }

    function _select(uint256 seed) private view returns (bytes32 id, DP.Order memory item) {
        id = admittedOrders[seed % admittedOrders.length];
        item = dp.order(id);
    }

    function _op() private returns (bytes32) {
        return bytes32(++operationSequence);
    }

    function _both(address actor, bytes memory input, bytes4 expected) private {
        _checkCall(dp, actor, input, expected);
        _checkCall(conventional, actor, input, expected);
    }

    function _checkCall(DP account, address actor, bytes memory input, bytes4 expected) private {
        vm.prank(actor);
        (bool ok, bytes memory result) = address(account).call(input);
        if (expected == bytes4(0)) require(ok, "expected handler operation to succeed");
        else require(!ok && result.length == 4 && bytes4(result) == expected, "unexpected handler refusal");
    }
}

contract DPInvariantTest is DPFixture {
    ProtectedAccountsHandler private handler;

    function setUp() public override {
        super.setUp();
        handler = new ProtectedAccountsHandler{value: 200}();
        vm.deal(address(handler), 100_000);
    }

    function targetContracts() external view returns (address[] memory targets) {
        targets = new address[](1);
        targets[0] = address(handler);
    }

    function invariantLedgerConservesAndProtectedModesAgree() public view {
        DP a = handler.dp();
        DP b = handler.conventional();
        DP.Accounting memory ledger = a.accounting();
        require(keccak256(abi.encode(ledger)) == keccak256(abi.encode(b.accounting())), "mode accounting diverged");
        require(ledger.B == ledger.I - ledger.W - ledger.S, "pool conservation");
        require(ledger.S == ledger.P + ledger.D, "payment conservation");
        require(ledger.R == ledger.C && ledger.B >= ledger.R && ledger.F == ledger.B - ledger.R, "reservation backing");
        require(ledger.cash == ledger.B + ledger.P && ledger.surplus == 0, "cash solvency");
        require(address(a).balance == ledger.cash && address(b).balance == ledger.cash, "actual cash");
        require(
            a.credit(MERCHANT) == b.credit(MERCHANT) && a.credit(SECOND_MERCHANT) == b.credit(SECOND_MERCHANT),
            "mode beneficiary credits diverged"
        );
        require(a.credit(MERCHANT) + a.credit(SECOND_MERCHANT) == ledger.P, "sum of merchant credits");
        require(MERCHANT.balance + SECOND_MERCHANT.balance == 2 * ledger.D, "actual cash delivered");

        bytes32[] memory ids = handler.orders();
        uint256 totalRemaining;
        uint256 allocatedToFirst;
        uint256 allocatedToSecond;
        for (uint256 i; i < ids.length; ++i) {
            DP.Order memory left = a.order(ids[i]);
            DP.Order memory right = b.order(ids[i]);
            require(left.proposalDigest != right.proposalDigest, "deployment-scoped terms collided");
            left.proposalDigest = bytes32(0);
            right.proposalDigest = bytes32(0);
            require(keccak256(abi.encode(left)) == keccak256(abi.encode(right)), "mode order records diverged");
            require(left.amount > 0 && left.status != DP.Status.None, "missing admitted order");
            require(left.amount == left.remaining + left.allocated + left.released, "order conservation");
            require((left.status == DP.Status.Closed) == (left.remaining == 0), "open order must have positive amount");
            totalRemaining += left.remaining;
            if (left.beneficiary == MERCHANT) allocatedToFirst += left.allocated;
            else if (left.beneficiary == SECOND_MERCHANT) allocatedToSecond += left.allocated;
            else revert("unknown beneficiary");
        }
        require(totalRemaining == ledger.C && allocatedToFirst + allocatedToSecond == ledger.S, "sum of order records");
        require(allocatedToFirst == a.credit(MERCHANT) + handler.deliveredPerAccount(MERCHANT), "first merchant");
        require(
            allocatedToSecond == a.credit(SECOND_MERCHANT) + handler.deliveredPerAccount(SECOND_MERCHANT),
            "second merchant"
        );
    }
}
