// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

error Unauthorized();
error InvalidInput();
error InvalidState();
error StaleTerms();
error Deadline();
error Held();
error Capacity();
error Replayed();
error TransferFailed();
error Reentrancy();

library DP23 {
    enum Mode {
        M0,
        M1a,
        M1b,
        M2,
        M3,
        M4
    }
    enum Direction {
        Buy,
        Sell
    }
    enum ApprovalPolicy {
        None,
        Conditional,
        Required
    }
    enum TimeoutPolicy {
        RejectOrExpire,
        AutoAuthorize,
        ReferToReviewer
    }
    enum PriceType {
        Fixed,
        CappedEstimate
    }
    enum PaymentOrder {
        PayFirst,
        PerformFirst,
        AtomicExchange,
        Milestone
    }
    enum OrderStatus {
        None,
        Proposed,
        Accepted,
        PendingApproval,
        PreActivationReview,
        Active,
        InProgress,
        AwaitingSettlement,
        Disputed,
        Closed,
        Expired,
        Rejected
    }
    enum AuthorizationKind {
        Immediate,
        Explicit,
        OptOut
    }
    enum PriceState {
        Open,
        Closed
    }
    enum PerformanceState {
        NotPermitted,
        Permitted,
        InProgress,
        Completed,
        Terminated
    }
    enum SecurityState {
        NotApplicable,
        Open,
        Closed
    }
    enum InvoiceState {
        Open,
        Approved,
        Review,
        Disputed,
        Allocated,
        Cancelled
    }
    enum HoldScope {
        NewBusiness,
        Order,
        Invoice,
        CreditLot,
        FreeDP,
        FundingVault
    }
    enum CreditKind {
        BuyPrice,
        SellerRevenue,
        BuyerRefund,
        SellerSecurityAward
    }
    enum RevenueRoute {
        ReinvestDP,
        PrincipalCredit
    }
    enum VerificationType {
        NamedVerifier,
        MutualConfirmation,
        AtomicTestDelivery
    }
    enum FundingMode {
        Manual,
        Periodic,
        BalanceTriggered
    }
    enum Cap {
        Buy,
        SellPrice,
        SellSecurity,
        Lifetime,
        GrossEpoch,
        ExternalTotal,
        ExternalEpoch,
        IntoPoolTotal,
        IntoPoolEpoch,
        Balance,
        RevenueTotal,
        RevenueEpoch
    }

    struct Rule {
        ApprovalPolicy mode;
        TimeoutPolicy timeout;
        TimeoutPolicy explicitTimeout;
        bool optOutEnabled;
        bool triggerConflict;
        bool triggerVariance;
        uint64 maxWait;
        uint64 objectionWindow;
        uint256 threshold;
        bytes32 triggerPurpose;
    }

    struct Roles {
        address verifier;
        address arbiter;
        address fallbackReviewer;
        uint64 fallbackDelay;
    }

    struct Limits {
        uint16 enabledCaps;
        uint256[12] caps;
        uint256 maxPendingDPExposure;
        uint32 maxOpenProposals;
        uint32 maxPendingOrders;
        uint64 maxPendingWait;
        uint64 maxProposalWait;
        uint16 allowedOptions;
    }

    struct Policy {
        address agent;
        uint64 validFrom;
        uint64 validUntil;
        Rule[3] rules;
        Roles roles;
        Limits limits;
    }

    struct Deadlines {
        uint64 acceptBy;
        uint64 approveBy;
        uint64 objectionBy;
        uint64 activateBy;
        uint64 performBy;
        uint64 invoiceBy;
        uint64 settleBy;
        uint64 relativeSettlement;
        uint64 reviewUntil;
        uint64 warrantyUntil;
    }

    struct Terms {
        address counterparty;
        Direction direction;
        PriceType priceType;
        PaymentOrder payment;
        RevenueRoute revenue;
        VerificationType verification;
        bool declaredConflict;
        bool buyerConfirmationRequired;
        bool earlyTermination;
        uint256 price;
        uint256 security;
        bytes32 purpose;
        bytes32 termsHash;
        Deadlines dates;
    }

    struct StageTerms {
        uint256 cap;
        uint64 performBy;
        uint64 invoiceBy;
        bytes32 exchangeId;
    }

    struct ActivationTiming {
        AuthorizationKind kind;
        uint64 latest;
        uint64 approval;
        uint64 objection;
    }

    struct Order {
        Terms terms;
        bytes32 digest;
        uint256 policyVersion;
        uint256 revision;
        uint256 chainId;
        uint256 authorizedPrice;
        uint256 K;
        uint256 priceAllocated;
        uint256 priceReleased;
        uint256 escrow;
        uint256 security;
        uint64 preparedAt;
        uint64 explicitDeadline;
        uint64 objectionDeadline;
        uint64 latestActivationAt;
        uint64 noticeAt;
        address activationApprover;
        AuthorizationKind authorization;
        OrderStatus status;
        PriceState priceState;
        SecurityState securityState;
        bool everActive;
        bool reviewWait;
        bool rejected;
    }

    struct Ledger {
        uint256 B;
        uint256 Rp;
        uint256 Rc;
        uint256 V;
        uint256 E;
        uint256 P;
        uint256 I;
        uint256 T;
        uint256 Y;
        uint256 W;
        uint256 SB;
        uint256 SBuy;
        uint256 D;
        uint256 Cp;
        uint256 Cc;
        uint256 externalIn;
        uint256 externalOut;
    }

    struct CreditLot {
        bytes32 orderId;
        bytes32 invoiceId;
        uint256 revision;
        address beneficiary;
        CreditKind kind;
        bool principalCredit;
        uint256 allocated;
        uint256 delivered;
    }

    function min(uint256 a, uint256 b) internal pure returns (uint256) {
        return a < b ? a : b;
    }

    function time(uint256 value) internal pure returns (uint64) {
        if (value > type(uint64).max) revert InvalidInput();
        return uint64(value);
    }

    function validRule(Rule calldata rule) internal pure {
        bool autoAuthorize = rule.timeout == TimeoutPolicy.AutoAuthorize;
        if (
            rule.maxWait == 0 || rule.explicitTimeout == TimeoutPolicy.AutoAuthorize
                || autoAuthorize != rule.optOutEnabled
                || (autoAuthorize
                    && (rule.mode == ApprovalPolicy.Required
                        || rule.objectionWindow == 0
                        || rule.objectionWindow > rule.maxWait))
        ) revert InvalidInput();
    }

    function kind(Rule memory rule, uint256 amount, bool conflict, bytes32 purpose, bool variance)
        internal
        pure
        returns (AuthorizationKind)
    {
        if (
            rule.mode == ApprovalPolicy.Required
                || (rule.mode == ApprovalPolicy.Conditional
                    && (amount > rule.threshold
                        || (conflict && rule.triggerConflict)
                        || (rule.triggerPurpose != bytes32(0) && rule.triggerPurpose == purpose)
                        || (variance && rule.triggerVariance)))
        ) return AuthorizationKind.Explicit;
        return rule.optOutEnabled ? AuthorizationKind.OptOut : AuthorizationKind.Immediate;
    }
}

/// @notice Research protocol custody and admission. Use synthetic data in a local EVM.
/// @dev Fixed delegate targets are deployed by their factories and are never upgradeable.
abstract contract DPFixedActionsV23 {
    function _runFixedActions(address actions) internal {
        assembly ("memory-safe") {
            let ptr := mload(0x40)
            calldatacopy(ptr, 0, calldatasize())
            let ok := delegatecall(gas(), actions, ptr, calldatasize(), 0, 0)
            returndatacopy(ptr, 0, returndatasize())
            if iszero(ok) { revert(ptr, returndatasize()) }
            return(ptr, returndatasize())
        }
    }
}

abstract contract DPProtocolStorageV23 {
    uint256 public pendingOrders;
    uint256 public pendingExposure;
    uint256 public openProposals;
    mapping(bytes32 => DP23.Order) internal orders;
    mapping(bytes32 => DP23.StageTerms[]) internal stages;
    mapping(bytes32 => bool) public operationUsed;
    bool public entered;
}

contract DPProtocolV23 is DPProtocolStorageV23, DPFixedActionsV23 {
    using DP23 for uint256;

    event TermsProposed(
        bytes32 indexed orderId, uint256 indexed revision, bytes32 digest, uint256 version, bytes32 operationId
    );
    event TermsAccepted(bytes32 indexed orderId, bytes32 digest, address indexed counterparty, bytes32 operationId);
    event BuyerEscrowDeposited(bytes32 indexed id, uint256 indexed revision, uint256 amount, bytes32 operationId);
    event SecurityChanged(
        bytes32 indexed id, uint256 remaining, uint256 awarded, uint256 released, bytes32 operationId
    );
    event Reserved(
        bytes32 indexed orderId,
        bytes32 indexed operationId,
        uint256 exposure,
        uint256 cash,
        uint64 explicitDeadline,
        uint64 objectionDeadline,
        uint64 latestActivationAt
    );
    event ActivationApproved(bytes32 indexed orderId, bytes32 digest, address indexed approver, bytes32 operationId);
    event Activated(bytes32 indexed orderId, bytes32 indexed operationId, DP23.AuthorizationKind authorization);
    event Expired(bytes32 indexed orderId, bytes32 indexed operationId, DP23.OrderStatus status);
    event NoticeAttested(bytes32 indexed orderId, bytes32 digest, uint64 at, bytes32 evidence, bytes32 operationId);
    event PreActivationClaimRecorded(
        bytes32 indexed orderId, address indexed actor, bytes32 evidence, bytes32 operationId
    );
    DP23.Mode public immutable mode;
    bool public immutable protectedBacking;
    bytes32 public immutable principalId;
    DPGovernanceV23 public immutable governance;
    uint64 public immutable epochOrigin;
    uint64 public immutable epochDuration;
    DPVaultV23 public immutable vault;
    DPSettlementV23 public immutable settlement;
    DPPerformanceV23 public immutable performanceModule;
    DPAmendmentV23 public immutable amendments;
    DPTimelineV23 public immutable timeline;

    address private immutable priceActions;

    constructor(
        DP23.Mode mode_,
        bytes32 principalId_,
        address[3] memory authorities,
        uint64 delay,
        uint64 origin,
        uint64 duration,
        DPVaultFactoryV23 vaultFactory,
        DPSettlementFactoryV23 settlementFactory,
        DPPerformanceFactoryV23 performanceFactory,
        DPAmendmentFactoryV23 amendmentFactory,
        DPGovernanceFactoryV23 governanceFactory,
        DPTimelineFactoryV23 timelineFactory
    ) {
        if (principalId_ == bytes32(0) || duration == 0 || origin > block.timestamp || delay == 0) revert InvalidInput();
        mode = mode_;
        protectedBacking = uint8(mode_) >= uint8(DP23.Mode.M2);
        principalId = principalId_;
        governance = governanceFactory.deploy(address(this), msg.sender, mode_, authorities, delay);
        if (address(governance.protocol()) != address(this) || governance.controller() != msg.sender) {
            revert InvalidInput();
        }
        epochOrigin = origin;
        epochDuration = duration;
        vault = vaultFactory.deploy(address(this), protectedBacking);
        settlement = settlementFactory.deploy(this);
        performanceModule = performanceFactory.deploy(this);
        amendments = amendmentFactory.deploy(this);
        priceActions = amendmentFactory.priceActions();
        timeline = timelineFactory.deploy(this);
        if (
            address(vault).code.length == 0 || address(vault.protocol()) != address(this)
                || address(settlement).code.length == 0 || address(settlement.protocol()) != address(this)
                || address(performanceModule).code.length == 0 || address(performanceModule.protocol()) != address(this)
                || address(amendments).code.length == 0 || address(amendments.protocol()) != address(this)
                || priceActions.code.length == 0 || address(timeline).code.length == 0
                || address(timeline.protocol()) != address(this)
        ) revert InvalidInput();
    }

    modifier onlyController() {
        if (msg.sender != controller()) revert Unauthorized();
        _;
    }

    modifier atomic() {
        if (entered || vault.entered()) revert Reentrancy();
        entered = true;
        _;
        entered = false;
    }

    function propose(bytes32 id, DP23.Terms calldata terms, DP23.StageTerms[] calldata plan, bytes32 op)
        external
        atomic
        returns (bytes32 digest)
    {
        uint256 version;
        uint32 maxOpen;
        (version, maxOpen, digest) = governance.validateProposal(msg.sender, id, terms, plan);
        if (id == bytes32(0) || orders[id].status != DP23.OrderStatus.None) revert InvalidState();
        if (isHeld(DP23.HoldScope.NewBusiness, 0)) revert Held();
        if (openProposals >= maxOpen) revert Capacity();
        _use(op);
        DP23.Order storage o = orders[id];
        o.terms = terms;
        o.policyVersion = version;
        o.revision = 1;
        o.chainId = block.chainid;
        o.authorizedPrice = terms.price;
        o.status = DP23.OrderStatus.Proposed;
        o.digest = digest;
        for (uint256 i; i < plan.length; ++i) {
            stages[id].push(plan[i]);
        }
        ++openProposals;
        governance.noteOrder(id, terms.counterparty);
        if (terms.dates.acceptBy == 0) timeline.noteProposal(id);
        emit TermsProposed(id, 1, digest, version, op);
    }

    function acceptTerms(bytes32 id, bytes32 digest, bytes32 op) external atomic {
        DP23.Order storage o = orders[id];
        if (msg.sender != o.terms.counterparty) revert Unauthorized();
        _requireCurrent(o, digest);
        if (o.status != DP23.OrderStatus.Proposed || block.timestamp >= _proposalDeadline(id, o)) {
            revert Deadline();
        }
        _requireClear(id, true);
        _use(op);
        o.status = DP23.OrderStatus.Accepted;
        if (o.terms.dates.acceptBy == 0) timeline.noteAcceptance(id);
        emit TermsAccepted(id, digest, msg.sender, op);
    }

    function depositBuyerEscrow(bytes32 id, bytes32 digest, bytes32 op) external payable atomic {
        DP23.Order storage o = orders[id];
        if (msg.sender != o.terms.counterparty) revert Unauthorized();
        _requireCurrent(o, digest);
        _requireClear(id, true);
        if (
            o.terms.direction != DP23.Direction.Sell || o.status != DP23.OrderStatus.Accepted
                || block.timestamp >= _proposalDeadline(id, o) || msg.value == 0 || msg.value > o.terms.price - o.escrow
        ) revert InvalidInput();
        _use(op);
        o.escrow += msg.value;
        vault.receiveEscrow{value: msg.value}();
        vault.checkpoint(op);
        emit BuyerEscrowDeposited(id, o.revision, msg.value, op);
    }

    function prepare(bytes32 id, bytes32 digest, bytes32 op) external atomic {
        _use(op);
        _prepare(id, digest, op);
        vault.checkpoint(op);
    }

    function approveAndActivate(bytes32 id, bytes32 digest, bytes32 op) external atomic onlyController {
        _approveActivation(id, digest, op);
        this.activate(id, op, DP23.AuthorizationKind.Explicit);
        vault.checkpoint(op);
    }

    function approveActivation(bytes32 id, bytes32 digest, bytes32 op) external atomic onlyController {
        if (orders[id].terms.dates.acceptBy != 0) revert InvalidState();
        _approveActivation(id, digest, op);
    }

    function executeApprovedActivation(bytes32 id, bytes32 digest, bytes32 op) external atomic {
        DP23.Order storage o = orders[id];
        _requireCurrent(o, digest);
        if (
            o.status != DP23.OrderStatus.PendingApproval || o.activationApprover == address(0)
                || block.timestamp >= o.latestActivationAt
        ) revert Deadline();
        _requireClear(id, true);
        _use(op);
        this.activate(id, op, DP23.AuthorizationKind.Explicit);
        vault.checkpoint(op);
    }

    function _approveActivation(bytes32 id, bytes32 digest, bytes32 op) private {
        DP23.Order storage o = orders[id];
        _requireCurrent(o, digest);
        if (
            o.status != DP23.OrderStatus.PendingApproval || o.activationApprover != address(0)
                || block.timestamp >= o.explicitDeadline || block.timestamp >= o.latestActivationAt
        ) revert Deadline();
        _requireClear(id, true);
        _use(op);
        if (o.terms.dates.acceptBy == 0) {
            o.latestActivationAt = timeline.approvalExecutionDeadline(o.terms.termsHash, o.latestActivationAt);
        }
        o.activationApprover = msg.sender;
        emit ActivationApproved(id, digest, msg.sender, op);
    }

    function attestActivationNotice(bytes32 id, bytes32 digest, bytes32 evidence, bytes32 op) external atomic {
        DP23.Order storage o = orders[id];
        if (msg.sender != governance.rolesAt(o.policyVersion).verifier) revert Unauthorized();
        _requireCurrent(o, digest);
        if (
            o.status != DP23.OrderStatus.PendingApproval || o.authorization != DP23.AuthorizationKind.OptOut
                || evidence == bytes32(0) || o.noticeAt != 0 || o.activationApprover != address(0)
        ) revert Deadline();
        if (o.terms.dates.acceptBy == 0) {
            (o.objectionDeadline, o.latestActivationAt) =
                timeline.noticeDeadline(o.terms.termsHash, o.explicitDeadline, o.latestActivationAt);
        } else {
            DP23.Rule memory r = governance.ruleAt(o.policyVersion, uint8(o.terms.direction));
            if (block.timestamp >= o.objectionDeadline || block.timestamp + r.objectionWindow > o.objectionDeadline) {
                revert Deadline();
            }
        }
        _use(op);
        o.noticeAt = block.timestamp.time();
        emit NoticeAttested(id, digest, o.noticeAt, evidence, op);
    }

    function processActivationTimeout(bytes32 id, bytes32 op) external atomic {
        _use(op);
        _timeout(id, true, op);
        vault.checkpoint(op);
    }

    function cleanupPending(bytes32 id, bytes32 op) external atomic {
        _use(op);
        _timeout(id, false, op);
        vault.checkpoint(op);
    }

    function rejectActivation(bytes32 id, bytes32 digest, bytes32 op) external atomic onlyController {
        DP23.Order storage o = orders[id];
        if (o.digest != digest || o.status != DP23.OrderStatus.PendingApproval) revert InvalidState();
        uint64 cutoff = o.authorization == DP23.AuthorizationKind.OptOut ? o.latestActivationAt : o.explicitDeadline;
        if (block.timestamp >= cutoff) revert Deadline();
        _use(op);
        o.rejected = true;
        _dispose(id, o, false, op);
        vault.checkpoint(op);
    }

    function withdrawPendingAcceptance(bytes32 id, bytes32 digest, bytes32 op) external atomic {
        DP23.Order storage o = orders[id];
        if (msg.sender != o.terms.counterparty) revert Unauthorized();
        if (
            o.digest != digest
                || (o.status != DP23.OrderStatus.Accepted
                    && o.status != DP23.OrderStatus.PendingApproval
                    && o.status != DP23.OrderStatus.PreActivationReview)
        ) {
            revert InvalidState();
        }
        _use(op);
        o.rejected = true;
        _dispose(id, o, false, op);
        vault.checkpoint(op);
    }

    function recordPreActivationClaim(bytes32 id, bytes32 evidence, bytes32 op) external atomic {
        DP23.Order storage o = orders[id];
        if (msg.sender != o.terms.counterparty && msg.sender != controller()) revert Unauthorized();
        if (o.status == DP23.OrderStatus.None || o.everActive || evidence == bytes32(0)) revert InvalidState();
        _use(op);
        emit PreActivationClaimRecorded(id, msg.sender, evidence, op);
    }

    function executeImmediate(bytes32 id, bytes32 digest, bytes32 op) external atomic {
        DP23.Order storage o = orders[id];
        governance.checkImmediate(id, msg.sender);
        _use(op);
        _prepare(id, digest, op);
        _allocatePrice(id, bytes32(0), o.revision, o, o.K);
        o.priceState = DP23.PriceState.Closed;
        vault.checkpoint(op);
    }

    function paymentDelivered(bytes32 id) external view returns (bool) {
        DP23.Order storage o = orders[id];
        uint256 required = o.authorizedPrice - o.priceReleased;
        return o.everActive && required != 0 && vault.receivedPrice(id) >= required;
    }

    function epoch() public view returns (uint256) {
        return (block.timestamp - epochOrigin) / epochDuration;
    }

    function getOrder(bytes32 id) external view returns (DP23.Order memory) {
        return orders[id];
    }

    function stageCount(bytes32 id) external view returns (uint256) {
        return stages[id].length;
    }

    function getStage(bytes32 id, uint8 index) external view returns (DP23.StageTerms memory) {
        return stages[id][index];
    }

    function controller() public view returns (address) {
        return governance.controller();
    }

    function mandateVersion() external view returns (uint256) {
        return governance.mandateVersion();
    }

    function isHeld(DP23.HoldScope scope, bytes32 target) public view returns (bool) {
        return governance.isHeld(scope, target);
    }

    function remainingLimit(DP23.Cap key, uint256 used) external view returns (uint256) {
        return governance.remainingLimit(key, used);
    }

    function externalMutationBlocked() external view returns (bool) {
        return entered || vault.entered();
    }

    function orderExists(bytes32 id) external view returns (bool) {
        return orders[id].status != DP23.OrderStatus.None;
    }

    function fundingGrant() external view returns (bool, uint256) {
        return (governance.validVersion(governance.mandateVersion()), governance.fundingEpoch());
    }

    function _prepare(bytes32 id, bytes32 digest, bytes32 op) private {
        DP23.Order storage o = orders[id];
        _requireCurrent(o, digest);
        if (o.status != DP23.OrderStatus.Accepted) revert InvalidState();
        _requireClear(id, true);
        DP23.ActivationTiming memory timing = timeline.activationTiming(id);
        (,, uint32 maxPending, uint256 maxExposure) = governance.pendingLimits(o.policyVersion);
        DP23.AuthorizationKind kind = timing.kind;
        o.authorization = kind;
        o.preparedAt = block.timestamp.time();
        o.latestActivationAt = timing.latest;
        o.objectionDeadline = timing.objection;
        o.explicitDeadline = timing.approval;

        uint256 exposure = _exposure(o);
        uint256 reservedCash = _cashExposure(o);
        bool buy = o.terms.direction == DP23.Direction.Buy;
        if (!buy && o.escrow != o.terms.price) revert Capacity();
        vault.reserve(buy, o.terms.price, exposure);
        if (!buy) o.security = exposure;
        o.K = o.terms.price;

        if (kind == DP23.AuthorizationKind.Immediate) {
            this.activate(id, op, kind);
        } else {
            if (pendingOrders >= maxPending || exposure > maxExposure || pendingExposure > maxExposure - exposure) {
                revert Capacity();
            }
            ++pendingOrders;
            pendingExposure += exposure;
            o.status = DP23.OrderStatus.PendingApproval;
        }
        emit Reserved(id, op, exposure, reservedCash, o.explicitDeadline, o.objectionDeadline, o.latestActivationAt);
    }

    function activate(bytes32 id, bytes32 op, DP23.AuthorizationKind used) external {
        if (msg.sender != address(this)) revert Unauthorized();
        DP23.Order storage o = orders[id];
        if (o.terms.dates.acceptBy == 0) timeline.noteActivation(id);
        uint256 exposure = _exposure(o);
        uint256 cash = _cashExposure(o);
        if (o.status == DP23.OrderStatus.PendingApproval) {
            --pendingOrders;
            pendingExposure -= exposure;
        }
        --openProposals;
        bool buy = o.terms.direction == DP23.Direction.Buy;
        vault.activate(buy, exposure);
        if (!buy && cash != 0) o.securityState = DP23.SecurityState.Open;
        o.everActive = true;
        o.status = DP23.OrderStatus.Active;
        emit Activated(id, op, used);
    }

    function _timeout(bytes32 id, bool allowActivation, bytes32 op) private {
        DP23.Order storage o = orders[id];
        uint8 action = governance.timeoutAction(id);
        if (action == 2) {
            if (!allowActivation) revert InvalidState();
            _requireClear(id, true);
            this.activate(id, op, DP23.AuthorizationKind.OptOut);
        } else {
            _dispose(id, o, action == 1, op);
        }
    }

    function _dispose(bytes32 id, DP23.Order storage o, bool review, bytes32 op) private {
        if (review || isHeld(DP23.HoldScope.Order, id)) {
            if (o.status == DP23.OrderStatus.PreActivationReview) revert InvalidState();
            o.status = DP23.OrderStatus.PreActivationReview;
            o.reviewWait = review;
        } else {
            if (o.K != 0) {
                --pendingOrders;
                pendingExposure -= _exposure(o);
                vault.cancelReservation(o.terms.direction == DP23.Direction.Buy, _exposure(o));
                o.K = 0;
                o.security = 0;
            }
            --openProposals;
            o.status = o.rejected ? DP23.OrderStatus.Rejected : DP23.OrderStatus.Expired;
            if (o.escrow != 0) {
                uint256 refund = o.escrow;
                o.escrow = 0;
                vault.refundEscrow(id, o.revision, o.terms.counterparty, refund);
            }
        }
        emit Expired(id, op, o.status);
    }

    function _exposure(DP23.Order storage o) private view returns (uint256) {
        return o.terms.direction == DP23.Direction.Buy ? o.terms.price : o.terms.security;
    }

    function _cashExposure(DP23.Order storage o) private view returns (uint256) {
        return protectedBacking ? _exposure(o) : 0;
    }

    function _proposalDeadline(bytes32 id, DP23.Order storage o) private view returns (uint256) {
        uint256 legacy = o.terms.dates.acceptBy;
        return legacy == 0 ? timeline.acceptanceDeadline(id, o.terms.termsHash) : legacy;
    }

    function _requireCurrent(DP23.Order storage o, bytes32 digest) private view {
        if (digest == bytes32(0) || o.digest != digest || !_current(o)) revert StaleTerms();
    }

    function _current(DP23.Order storage o) private view returns (bool) {
        return o.chainId == block.chainid && governance.validVersion(o.policyVersion);
    }

    function _requireClear(bytes32 id, bool newBusiness) private view {
        if (isHeld(DP23.HoldScope.Order, id) || (newBusiness && isHeld(DP23.HoldScope.NewBusiness, 0))) revert Held();
    }

    function useOperation(bytes32 id) external {
        if (
            msg.sender != address(vault) && msg.sender != address(governance) && msg.sender != address(settlement)
                && msg.sender != address(performanceModule) && msg.sender != address(amendments)
        ) revert Unauthorized();
        _use(id);
    }

    function allocateInvoice(bytes32 id, bytes32 invoice, uint256 revision, uint256 amount, bytes32 op)
        external
        atomic
    {
        if (msg.sender != address(settlement)) revert Unauthorized();
        DP23.Order storage o = orders[id];
        if (!o.everActive || o.status == DP23.OrderStatus.Closed || o.priceState == DP23.PriceState.Closed) {
            revert InvalidState();
        }
        _requireClear(id, false);
        if (isHeld(DP23.HoldScope.Invoice, invoice)) revert Held();
        _allocatePrice(id, invoice, revision, o, amount);
        vault.checkpoint(op);
    }

    function releasePrice(bytes32 id, bytes32 invoice, uint256 amount, bool close, bytes32 op) external atomic {
        if (msg.sender != (close ? address(performanceModule) : address(settlement))) revert Unauthorized();
        DP23.Order storage o = orders[id];
        if (!o.everActive || o.priceState != DP23.PriceState.Open || amount > o.K || (close && amount != o.K)) {
            revert InvalidState();
        }
        _requireClear(id, false);
        if (invoice != bytes32(0) && isHeld(DP23.HoldScope.Invoice, invoice)) revert Held();
        if (amount != 0) _releaseActivePrice(id, o, amount);
        _checkOrder(o);
        if (close) o.priceState = DP23.PriceState.Closed;
        vault.checkpoint(op);
    }

    function closeFromSettlement(bytes32 id) external atomic {
        if (msg.sender != address(performanceModule)) revert Unauthorized();
        DP23.Order storage o = orders[id];
        _requireClear(id, false);
        if (
            !o.everActive || o.status == DP23.OrderStatus.Closed || o.priceState != DP23.PriceState.Closed || o.K != 0
                || o.escrow != 0 || o.securityState == DP23.SecurityState.Open
                || amendments.pendingDigest(id) != bytes32(0)
        ) revert InvalidState();
        o.status = DP23.OrderStatus.Closed;
    }

    function depositAmendmentFunds(bytes32) external payable {
        _runFixedActions(priceActions);
    }

    function refundAmendmentFunds(bytes32, uint256, uint256, bytes32) external {
        _runFixedActions(priceActions);
    }

    function applyPriceRevision(bytes32, bytes32, uint256, uint256, bytes32) external {
        _runFixedActions(priceActions);
    }

    function applySecurityResolution(bytes32, uint256, uint256, bytes32) external {
        _runFixedActions(priceActions);
    }

    function _releaseActivePrice(bytes32 id, DP23.Order storage o, uint256 amount) private {
        o.K -= amount;
        o.priceReleased += amount;
        if (o.terms.direction == DP23.Direction.Buy) {
            vault.releaseBuy(amount);
        } else {
            o.escrow -= amount;
            vault.refundEscrow(id, o.revision, o.terms.counterparty, amount);
        }
    }

    function onOrderHold(bytes32 id, bytes32 op) external {
        if (msg.sender != address(governance)) revert Unauthorized();
        DP23.Order storage o = orders[id];
        if (o.status == DP23.OrderStatus.PendingApproval) _dispose(id, o, false, op);
    }

    function _allocatePrice(bytes32 id, bytes32 invoice, uint256 revision, DP23.Order storage o, uint256 amount)
        private
    {
        if (amount == 0 || amount > o.K) revert Capacity();
        o.K -= amount;
        o.priceAllocated += amount;
        if (o.terms.direction == DP23.Direction.Buy) {
            vault.allocateBuy(id, invoice, revision, o.terms.counterparty, amount);
        } else {
            o.escrow -= amount;
            vault.allocateSellerRevenue(id, invoice, revision, o.terms.revenue, amount);
        }
        _checkOrder(o);
    }

    function _checkOrder(DP23.Order storage o) private view {
        assert(o.K == o.authorizedPrice - o.priceAllocated - o.priceReleased);
        if (o.terms.direction == DP23.Direction.Sell) assert(o.K == o.escrow);
    }

    function _use(bytes32 id) private {
        if (id == bytes32(0)) revert InvalidInput();
        if (operationUsed[id]) revert Replayed();
        operationUsed[id] = true;
    }
}

interface IDPProtocolV23 {
    function controller() external view returns (address);
    function entered() external view returns (bool);
    function epoch() external view returns (uint256);
    function epochOrigin() external view returns (uint64);
    function epochDuration() external view returns (uint64);
    function fundingGrant() external view returns (bool, uint256);
    function remainingLimit(DP23.Cap cap, uint256 used) external view returns (uint256);
    function isHeld(DP23.HoldScope scope, bytes32 target) external view returns (bool);
    function useOperation(bytes32 op) external;
}

/// @notice Sole ETH custodian. The admission and settlement modules cannot directly transfer ETH.
contract DPVaultV23 {
    using DP23 for uint256;

    event Funded(bytes32 indexed operationId, uint256 amount, bool vault);
    event Withdrawn(bytes32 indexed operationId, address indexed to, uint256 amount, bool vault);
    event CreditIssued(
        uint256 indexed lotId,
        bytes32 indexed orderId,
        bytes32 indexed invoiceId,
        uint256 revision,
        address beneficiary,
        DP23.CreditKind kind,
        uint256 amount
    );
    event Claimed(uint256 indexed lotId, address indexed to, uint256 amount, bytes32 operationId);
    event StateCheckpoint(
        bytes32 indexed operationId,
        uint256 B,
        uint256 Rp,
        uint256 Rc,
        uint256 V,
        uint256 E,
        uint256 P,
        uint256 Cp,
        uint256 Cc
    );

    event FundingPlanChanged(uint256 indexed version, DP23.FundingMode indexed mode, bytes32 operationId);
    event FundingExecuted(uint256 indexed epoch, uint256 amount, bytes32 operationId);
    event FundingPaused(bool paused, bytes32 operationId);

    struct Plan {
        DP23.FundingMode mode;
        uint64 start;
        uint64 end;
        uint32 interval;
        uint256 perEpoch;
        uint256 totalLimit;
        uint256 thresholdFree;
        uint256 targetPool;
    }

    struct EpochFunding {
        uint256 contributed;
        uint256 intoPool;
        uint256 reinvested;
        bool executed;
    }

    Plan private fundingPlan;
    bool public fundingPaused;
    uint256 public fundingVersion;
    uint256 private planFundingEpoch;
    uint256 public externalContributions;
    uint256 public intoPoolTotal;
    mapping(uint256 => EpochFunding) public fundingByEpoch;

    IDPProtocolV23 public immutable protocol;
    bool public immutable protectedBacking;
    bool public entered;
    uint256 public lotCount;
    DP23.Ledger private ledger;
    mapping(uint256 => DP23.CreditLot) private lots;
    mapping(uint256 => uint256) public grossInEpoch;
    mapping(bytes32 => uint256) public receivedPrice;
    mapping(bytes32 => uint64) public lastReceiptAt;

    constructor(address protocol_, bool protectedBacking_) {
        protocol = IDPProtocolV23(protocol_);
        protectedBacking = protectedBacking_;
    }

    modifier onlyProtocol() {
        if (msg.sender != address(protocol)) revert Unauthorized();
        _;
    }

    modifier onlyController() {
        if (msg.sender != protocol.controller()) revert Unauthorized();
        _;
    }

    modifier atomic() {
        if (entered || protocol.entered()) revert Reentrancy();
        entered = true;
        _;
        entered = false;
    }

    function fundManual(bytes32 op) external payable atomic onlyController {
        if (msg.value == 0) revert InvalidInput();
        protocol.useOperation(op);
        uint256 current = protocol.epoch();
        if (msg.value > _intoPoolRoom(current)) revert Capacity();
        _countContribution(current, msg.value);
        _countIntoPool(current, msg.value);
        ledger.B += msg.value;
        ledger.I += msg.value;
        ledger.externalIn += msg.value;
        _checkpoint(op);
        emit Funded(op, msg.value, false);
    }

    function fundScheduleVault(bytes32 op) external payable atomic onlyController {
        if (msg.value == 0) revert InvalidInput();
        protocol.useOperation(op);
        _countContribution(protocol.epoch(), msg.value);
        ledger.V += msg.value;
        ledger.externalIn += msg.value;
        _checkpoint(op);
        emit Funded(op, msg.value, true);
    }

    function configureFundingPlan(Plan calldata plan, bytes32 op) external atomic onlyController {
        if (
            plan.interval == 0 || plan.start < protocol.epochOrigin() || plan.start >= plan.end
                || plan.end <= block.timestamp || (plan.mode != DP23.FundingMode.Manual && plan.perEpoch == 0)
        ) {
            revert InvalidInput();
        }
        protocol.useOperation(op);
        fundingPlan = plan;
        emit FundingPlanChanged(++fundingVersion, plan.mode, op);
    }

    function pauseFunding(bool stop, bytes32 op) external atomic onlyController {
        (bool active, uint256 scopedEpoch) = protocol.fundingGrant();
        if (!stop && !active) revert InvalidState();
        protocol.useOperation(op);
        if (!stop) planFundingEpoch = scopedEpoch;
        fundingPaused = stop;
        emit FundingPaused(stop, op);
    }

    function getFundingPlan() external view returns (Plan memory) {
        return fundingPlan;
    }

    function executeFunding(bytes32 op) external atomic returns (uint256 amount) {
        (bool active, uint256 scopedEpoch) = protocol.fundingGrant();
        if (!active || fundingPaused || scopedEpoch != planFundingEpoch) revert InvalidState();
        if (protocol.isHeld(DP23.HoldScope.FundingVault, 0) || protocol.isHeld(DP23.HoldScope.NewBusiness, 0)) {
            revert Held();
        }
        Plan storage plan = fundingPlan;
        if (plan.mode == DP23.FundingMode.Manual || block.timestamp < plan.start || block.timestamp >= plan.end) {
            revert Deadline();
        }
        uint256 current = protocol.epoch();
        uint256 first = (plan.start - protocol.epochOrigin()) / protocol.epochDuration();
        if (fundingByEpoch[current].executed || (current - first) % plan.interval != 0) revert InvalidState();
        amount = plan.perEpoch;
        if (plan.mode == DP23.FundingMode.BalanceTriggered) {
            if (free() >= plan.thresholdFree || ledger.B >= plan.targetPool) revert Capacity();
            amount = amount.min(plan.targetPool - ledger.B);
        }
        if (ledger.T >= plan.totalLimit) revert Capacity();
        amount = amount.min(ledger.V).min(plan.totalLimit - ledger.T).min(_intoPoolRoom(current));
        if (amount == 0) revert Capacity();
        protocol.useOperation(op);
        fundingByEpoch[current].executed = true;
        _countIntoPool(current, amount);
        ledger.V -= amount;
        ledger.B += amount;
        ledger.T += amount;
        _checkpoint(op);
        emit FundingExecuted(current, amount, op);
    }

    function withdrawScheduleVault(uint256 amount, address payable to, bytes32 op) external atomic onlyController {
        (bool active, uint256 scopedEpoch) = protocol.fundingGrant();
        if (active && !fundingPaused && scopedEpoch == planFundingEpoch) revert InvalidState();
        if (protocol.isHeld(DP23.HoldScope.FundingVault, 0)) revert Held();
        if (amount == 0 || amount > ledger.V) revert Capacity();
        protocol.useOperation(op);
        ledger.V -= amount;
        ledger.externalOut += amount;
        _send(to, amount);
        _checkpoint(op);
        emit Withdrawn(op, to, amount, true);
    }

    function _countContribution(uint256 current, uint256 amount) private {
        _requireLimit(DP23.Cap.ExternalTotal, externalContributions, amount);
        _requireLimit(DP23.Cap.ExternalEpoch, fundingByEpoch[current].contributed, amount);
        externalContributions += amount;
        fundingByEpoch[current].contributed += amount;
    }

    function _intoPoolRoom(uint256 current) private view returns (uint256) {
        return protocol.remainingLimit(DP23.Cap.IntoPoolTotal, intoPoolTotal)
            .min(protocol.remainingLimit(DP23.Cap.IntoPoolEpoch, fundingByEpoch[current].intoPool))
            .min(protocol.remainingLimit(DP23.Cap.Balance, ledger.B));
    }

    function _countIntoPool(uint256 current, uint256 amount) private {
        intoPoolTotal += amount;
        fundingByEpoch[current].intoPool += amount;
    }

    function withdrawFree(uint256 amount, address payable to, bytes32 op) external atomic onlyController {
        if (amount == 0 || amount > free()) revert Capacity();
        if (protocol.isHeld(DP23.HoldScope.FreeDP, 0)) revert Held();
        protocol.useOperation(op);
        ledger.B -= amount;
        ledger.W += amount;
        ledger.externalOut += amount;
        _send(to, amount);
        _checkpoint(op);
        emit Withdrawn(op, to, amount, false);
    }

    function claim(uint256 lotId, uint256 amount, address payable to, bytes32 op) external atomic {
        DP23.CreditLot storage lot = lots[lotId];
        if (msg.sender != (lot.principalCredit ? protocol.controller() : lot.beneficiary)) revert Unauthorized();
        if (amount == 0 || amount > lot.allocated - lot.delivered) revert Capacity();
        if (protocol.isHeld(DP23.HoldScope.CreditLot, bytes32(lotId))) revert Held();
        protocol.useOperation(op);
        lot.delivered += amount;
        if (lot.kind == DP23.CreditKind.BuyPrice || lot.kind == DP23.CreditKind.SellerRevenue) {
            receivedPrice[lot.orderId] += amount;
            lastReceiptAt[lot.orderId] = DP23.time(block.timestamp);
        }
        ledger.P -= amount;
        ledger.D += amount;
        ledger.externalOut += amount;
        _send(to, amount);
        _checkpoint(op);
        emit Claimed(lotId, to, amount, op);
    }

    function accounting() external view returns (DP23.Ledger memory, uint256 F, uint256 surplus) {
        uint256 accounted = ledger.B + ledger.V + ledger.E + ledger.P;
        return (ledger, free(), address(this).balance - accounted);
    }

    function free() public view returns (uint256) {
        return ledger.B - ledger.Rp - ledger.Rc;
    }

    function getCreditLot(uint256 id) external view returns (DP23.CreditLot memory) {
        return lots[id];
    }

    function reserve(bool buy, uint256 price, uint256 exposure) external onlyProtocol {
        _requireLimit(buy ? DP23.Cap.Buy : DP23.Cap.SellPrice, 0, price);
        if (!buy) _requireLimit(DP23.Cap.SellSecurity, 0, exposure);
        uint256 cash = protectedBacking ? exposure : 0;
        if (cash > free()) revert Capacity();
        if (cash != 0 && protocol.isHeld(DP23.HoldScope.FreeDP, 0)) revert Held();
        if (buy) {
            _requireLimit(DP23.Cap.Lifetime, ledger.SBuy + ledger.Cp + ledger.Cc, exposure);
            ledger.Cp += exposure;
        }
        ledger.Rp += cash;
        _chargeGross(exposure);
    }

    function chargeRevision(bool buy, uint256 grantedPrice, uint256 exposure) external onlyProtocol {
        _requireLimit(buy ? DP23.Cap.Buy : DP23.Cap.SellPrice, 0, grantedPrice);
        if (buy) {
            if (protectedBacking) {
                if (exposure > free()) revert Capacity();
                if (protocol.isHeld(DP23.HoldScope.FreeDP, 0)) revert Held();
                ledger.Rc += exposure;
            }
            _requireLimit(DP23.Cap.Lifetime, ledger.SBuy + ledger.Cp + ledger.Cc, exposure);
            ledger.Cc += exposure;
        }
        _chargeGross(exposure);
    }

    function resolveSellerSecurity(bytes32 id, uint256 revision, address buyer, uint256 award, uint256 released)
        external
        onlyProtocol
    {
        ledger.Rc -= award + released;
        ledger.B -= award;
        ledger.SB += award;
        _credit(id, 0, revision, buyer, DP23.CreditKind.SellerSecurityAward, award);
    }

    function _chargeGross(uint256 amount) private {
        uint256 currentEpoch = protocol.epoch();
        _requireLimit(DP23.Cap.GrossEpoch, grossInEpoch[currentEpoch], amount);
        grossInEpoch[currentEpoch] += amount;
    }

    function activate(bool buy, uint256 exposure) external onlyProtocol {
        if (protectedBacking) {
            ledger.Rp -= exposure;
            ledger.Rc += exposure;
        }
        if (buy) {
            ledger.Cp -= exposure;
            ledger.Cc += exposure;
        }
    }

    function cancelReservation(bool buy, uint256 exposure) external onlyProtocol {
        if (protectedBacking) ledger.Rp -= exposure;
        if (buy) ledger.Cp -= exposure;
    }

    function receiveEscrow() external payable onlyProtocol {
        ledger.E += msg.value;
        ledger.externalIn += msg.value;
    }

    function refundEscrow(bytes32 id, uint256 revision, address buyer, uint256 amount) external onlyProtocol {
        ledger.E -= amount;
        _credit(id, 0, revision, buyer, DP23.CreditKind.BuyerRefund, amount);
    }

    function releaseBuy(uint256 amount) external onlyProtocol {
        ledger.Cc -= amount;
        if (protectedBacking) ledger.Rc -= amount;
    }

    function canAllocateBuy(uint256 amount) external view returns (bool) {
        return protectedBacking || (amount <= free() && !protocol.isHeld(DP23.HoldScope.FreeDP, 0));
    }

    function allocateBuy(bytes32 id, bytes32 invoice, uint256 revision, address seller, uint256 amount)
        external
        onlyProtocol
    {
        if (!protectedBacking && amount > free()) revert Capacity();
        if (!protectedBacking && protocol.isHeld(DP23.HoldScope.FreeDP, 0)) revert Held();
        ledger.B -= amount;
        ledger.SB += amount;
        ledger.SBuy += amount;
        ledger.Cc -= amount;
        if (protectedBacking) ledger.Rc -= amount;
        _credit(id, invoice, revision, seller, DP23.CreditKind.BuyPrice, amount);
    }

    function allocateSellerRevenue(
        bytes32 id,
        bytes32 invoice,
        uint256 revision,
        DP23.RevenueRoute route,
        uint256 amount
    ) external onlyProtocol {
        ledger.E -= amount;
        uint256 reinvested;
        if (route == DP23.RevenueRoute.ReinvestDP) {
            uint256 current = protocol.epoch();
            reinvested = amount.min(protocol.remainingLimit(DP23.Cap.Balance, ledger.B))
                .min(protocol.remainingLimit(DP23.Cap.RevenueTotal, ledger.Y))
                .min(protocol.remainingLimit(DP23.Cap.RevenueEpoch, fundingByEpoch[current].reinvested));
            fundingByEpoch[current].reinvested += reinvested;
            ledger.Y += reinvested;
            ledger.B += reinvested;
            receivedPrice[id] += reinvested;
            if (reinvested != 0) lastReceiptAt[id] = DP23.time(block.timestamp);
        }
        _credit(id, invoice, revision, address(0), DP23.CreditKind.SellerRevenue, amount - reinvested);
    }

    function checkpoint(bytes32 op) external onlyProtocol {
        _checkpoint(op);
    }

    function _credit(
        bytes32 id,
        bytes32 invoice,
        uint256 revision,
        address beneficiary,
        DP23.CreditKind kind,
        uint256 amount
    ) private {
        if (amount == 0) return;
        ledger.P += amount;
        uint256 lotId = ++lotCount;
        lots[lotId] =
            DP23.CreditLot(id, invoice, revision, beneficiary, kind, kind == DP23.CreditKind.SellerRevenue, amount, 0);
        emit CreditIssued(lotId, id, invoice, revision, beneficiary, kind, amount);
    }

    function _requireLimit(DP23.Cap key, uint256 used, uint256 amount) private view {
        if (amount > protocol.remainingLimit(key, used)) revert Capacity();
    }

    function _send(address payable to, uint256 amount) private {
        if (to == address(0) || to == address(this) || to == address(protocol)) revert InvalidInput();
        (bool ok,) = to.call{value: amount}("");
        if (!ok) revert TransferFailed();
    }

    function _checkpoint(bytes32 op) private {
        assert(ledger.Rp + ledger.Rc <= ledger.B);
        assert(ledger.B == ledger.I + ledger.T + ledger.Y - ledger.W - ledger.SB);
        assert(ledger.B + ledger.V + ledger.E + ledger.P == ledger.externalIn - ledger.externalOut);
        assert(address(this).balance >= ledger.B + ledger.V + ledger.E + ledger.P);
        emit StateCheckpoint(op, ledger.B, ledger.Rp, ledger.Rc, ledger.V, ledger.E, ledger.P, ledger.Cp, ledger.Cc);
    }
}

contract DPVaultFactoryV23 {
    function deploy(address protocol, bool protectedBacking) external returns (DPVaultV23) {
        return new DPVaultV23(protocol, protectedBacking);
    }
}

interface IDPGovernedV23 {
    function useOperation(bytes32 op) external;
    function externalMutationBlocked() external view returns (bool);
    function orderExists(bytes32 id) external view returns (bool);
    function getOrder(bytes32 id) external view returns (DP23.Order memory);
    function principalId() external view returns (bytes32);
    function stageCount(bytes32 id) external view returns (uint256);
    function getStage(bytes32 id, uint8 index) external view returns (DP23.StageTerms memory);
    function onOrderHold(bytes32 id, bytes32 op) external;
    function settlement() external view returns (DPSettlementV23);
    function timeline() external view returns (DPTimelineV23);
    function vault() external view returns (DPVaultV23);
}

/// @notice Versioned mandates and scoped legal records for one fixed protocol deployment.
contract DPGovernanceV23 {
    using DP23 for uint256;
    event MandateUpdated(uint256 indexed version, address indexed agent, bytes32 policyDigest);
    event PermissionChanged(uint256 indexed version, bytes32 indexed key, bool allowed);
    event NewBusinessPaused(uint256 indexed version, bool paused);

    event LegalHoldChanged(
        bytes32 indexed holdId,
        DP23.HoldScope indexed scope,
        bytes32 indexed target,
        bool active,
        bytes32 reason,
        bytes32 operationId
    );

    event RecoveryProposed(
        bytes32 indexed digest, address indexed candidate, uint256 nonce, uint64 readyAt, bytes32 operationId
    );
    event RecoveryAccepted(bytes32 indexed digest, address indexed candidate, bool accepted, bytes32 operationId);
    event RecoveryCancelled(bytes32 indexed digest, bytes32 operationId);
    event ControllerChanged(
        address indexed oldController, address indexed controller, bytes32 digest, bytes32 operationId
    );
    event PerformerAssigned(bytes32 indexed id, address indexed performer, bytes32 evidence, bytes32 operationId);

    struct Recovery {
        bytes32 digest;
        address candidate;
        uint64 readyAt;
        uint256 chainId;
        bool accepted;
    }

    struct Assignment {
        address member;
        uint256 epoch;
    }

    struct Hold {
        DP23.HoldScope scope;
        bytes32 target;
        bytes32 reason;
        address setter;
        bool active;
    }

    IDPGovernedV23 public immutable protocol;
    DP23.Mode public immutable mode;
    address public immutable legalAuthority;
    address public immutable clearanceAuthority;
    address public immutable recoveryAuthority;
    uint64 public immutable recoveryDelay;
    address public controller;
    uint256 public mandateVersion;
    uint256 public performerEpoch;
    uint256 public fundingEpoch;
    uint256 public recoveryNonce;
    Recovery public recovery;
    mapping(bytes32 => Assignment) private performer;
    mapping(bytes32 => uint256) public originalPerformerEpoch;
    bool public paused;
    bool private entered;
    mapping(uint256 => DP23.Policy) private policies;
    mapping(uint256 => uint256) private policyKey;
    mapping(uint256 => bytes32) public policyDigest;
    mapping(address => bool) public merchantAllowed;
    mapping(bytes32 => bool) public purposeAllowed;
    mapping(address => bool) private participant;
    mapping(bytes32 => Hold) private holds;
    mapping(DP23.HoldScope => mapping(bytes32 => uint256)) public activeHolds;

    constructor(address protocol_, address controller_, DP23.Mode mode_, address[3] memory authorities, uint64 delay) {
        for (uint256 i; i < 3; ++i) {
            if (authorities[i] == address(0) || authorities[i] == controller_ || authorities[i] == protocol_) {
                revert InvalidInput();
            }
            for (uint256 j; j < i; ++j) {
                if (authorities[i] == authorities[j]) revert InvalidInput();
            }
        }
        protocol = IDPGovernedV23(protocol_);
        mode = mode_;
        controller = controller_;
        legalAuthority = authorities[0];
        clearanceAuthority = authorities[1];
        recoveryAuthority = authorities[2];
        recoveryDelay = delay;
    }

    modifier onlyController() {
        if (msg.sender != controller) revert Unauthorized();
        _;
    }

    modifier atomic() {
        if (entered || protocol.externalMutationBlocked()) revert Reentrancy();
        entered = true;
        _;
        entered = false;
    }

    function configureMandate(DP23.Policy calldata policy, bytes32 op) external atomic onlyController {
        if (
            _reservedRole(policy.agent) || policy.validUntil <= policy.validFrom || policy.validUntil <= block.timestamp
                || policy.limits.maxPendingWait == 0 || policy.limits.maxProposalWait == 0
                || policy.limits.maxOpenProposals == 0 || policy.limits.maxPendingOrders == 0
                || policy.limits.maxPendingDPExposure == 0 || policy.limits.allowedOptions == 0
        ) revert InvalidInput();
        if (mode == DP23.Mode.M1b && !_enabled(policy.limits.enabledCaps, DP23.Cap.Lifetime)) revert InvalidInput();
        if (
            _reservedRole(policy.roles.verifier) || _reservedRole(policy.roles.arbiter)
                || _reservedRole(policy.roles.fallbackReviewer) || policy.roles.fallbackDelay == 0
                || policy.roles.verifier == policy.agent || policy.roles.arbiter == policy.agent
                || policy.roles.fallbackReviewer == policy.agent || policy.roles.verifier == policy.roles.arbiter
                || policy.roles.verifier == policy.roles.fallbackReviewer
                || policy.roles.arbiter == policy.roles.fallbackReviewer
        ) {
            revert InvalidInput();
        }
        for (uint256 i; i < 3; ++i) {
            DP23.validRule(policy.rules[i]);
        }
        protocol.useOperation(op);
        DP23.Policy storage previous = _policy(mandateVersion);
        if (previous.agent != policy.agent) ++performerEpoch;
        if (previous.validUntil != 0 && block.timestamp >= previous.validUntil) ++fundingEpoch;
        uint256 version = ++mandateVersion;
        policies[version] = policy;
        policyKey[version] = version;
        policyDigest[version] = keccak256(abi.encode(policy));
        participant[policy.agent] = true;
        participant[policy.roles.verifier] = true;
        participant[policy.roles.arbiter] = true;
        participant[policy.roles.fallbackReviewer] = true;
        emit MandateUpdated(version, policy.agent, policyDigest[version]);
    }

    function setMerchant(address merchant, bool allowed, bytes32 op) external atomic onlyController {
        if (_reservedRole(merchant)) revert InvalidInput();
        protocol.useOperation(op);
        merchantAllowed[merchant] = allowed;
        _advancePolicy();
        emit PermissionChanged(mandateVersion, bytes32(uint256(uint160(merchant))), allowed);
    }

    function setPurpose(bytes32 purpose, bool allowed, bytes32 op) external atomic onlyController {
        if (purpose == bytes32(0)) revert InvalidInput();
        protocol.useOperation(op);
        purposeAllowed[purpose] = allowed;
        _advancePolicy();
        emit PermissionChanged(mandateVersion, purpose, allowed);
    }

    function pauseNewBusiness(bool stop, bytes32 op) external atomic {
        if (msg.sender != controller && !(stop && msg.sender == legalAuthority)) revert Unauthorized();
        if (paused == stop) revert InvalidState();
        protocol.useOperation(op);
        paused = stop;
        if (stop) {
            ++performerEpoch;
            ++fundingEpoch;
        }
        _advancePolicy();
        emit NewBusinessPaused(mandateVersion, stop);
    }

    function setLegalHold(bytes32 id, DP23.HoldScope scope, bytes32 target, bytes32 reason, bytes32 op)
        external
        atomic
    {
        if (msg.sender != legalAuthority) revert Unauthorized();
        if (id == bytes32(0) || reason == bytes32(0) || holds[id].setter != address(0)) revert InvalidInput();
        if (scope == DP23.HoldScope.Order) {
            if (!protocol.orderExists(target)) revert InvalidInput();
        } else if (scope == DP23.HoldScope.CreditLot) {
            if (uint256(target) == 0 || uint256(target) > protocol.vault().lotCount()) revert InvalidInput();
        } else if (scope != DP23.HoldScope.Invoice) {
            if (target != bytes32(0)) revert InvalidInput();
        } else {
            if (!protocol.settlement().invoiceExists(target)) revert InvalidInput();
        }
        protocol.useOperation(op);
        holds[id] = Hold(scope, target, reason, msg.sender, true);
        ++activeHolds[scope][target];
        if (scope == DP23.HoldScope.Order) protocol.onOrderHold(target, op);
        emit LegalHoldChanged(id, scope, target, true, reason, op);
    }

    function clearLegalHold(bytes32 id, bytes32 reason, bytes32 op) external atomic {
        Hold storage hold = holds[id];
        if (msg.sender != hold.setter && msg.sender != clearanceAuthority) revert Unauthorized();
        if (!hold.active || reason == bytes32(0)) revert InvalidState();
        protocol.useOperation(op);
        hold.active = false;
        --activeHolds[hold.scope][hold.target];
        emit LegalHoldChanged(id, hold.scope, hold.target, false, reason, op);
    }

    function getHold(bytes32 id) external view returns (Hold memory) {
        return holds[id];
    }

    function isHeld(DP23.HoldScope scope, bytes32 target) external view returns (bool) {
        return activeHolds[scope][target] != 0;
    }

    function proposeControllerRecovery(address candidate, bytes32 evidence, bytes32 op)
        external
        atomic
        returns (bytes32 digest)
    {
        if (msg.sender != recoveryAuthority) revert Unauthorized();
        if (_reservedRole(candidate) || participant[candidate] || evidence == 0 || recovery.digest != 0) {
            revert InvalidInput();
        }
        protocol.useOperation(op);
        uint64 readyAt = (block.timestamp + recoveryDelay).time();
        digest = keccak256(
            abi.encode(
                block.chainid,
                address(protocol),
                protocol.principalId(),
                ++recoveryNonce,
                controller,
                candidate,
                readyAt,
                evidence
            )
        );
        recovery = Recovery(digest, candidate, readyAt, block.chainid, false);
        emit RecoveryProposed(digest, candidate, recoveryNonce, readyAt, op);
    }

    function acceptControllerRecovery(bytes32 digest, bool accept, bytes32 op) external atomic {
        if (msg.sender != recovery.candidate) revert Unauthorized();
        if (digest != recovery.digest || recovery.chainId != block.chainid || recovery.accepted == accept) {
            revert StaleTerms();
        }
        protocol.useOperation(op);
        recovery.accepted = accept;
        emit RecoveryAccepted(digest, msg.sender, accept, op);
    }

    function cancelControllerRecovery(bytes32 digest, bytes32 op) external atomic {
        if (msg.sender != recoveryAuthority) revert Unauthorized();
        if (digest == 0 || digest != recovery.digest) revert StaleTerms();
        protocol.useOperation(op);
        delete recovery;
        emit RecoveryCancelled(digest, op);
    }

    function executeControllerRecovery(bytes32 digest, bytes32 op) external atomic {
        Recovery memory wanted = recovery;
        if (
            digest == 0 || digest != wanted.digest || wanted.chainId != block.chainid || !wanted.accepted
                || participant[wanted.candidate]
        ) revert StaleTerms();
        if (block.timestamp < wanted.readyAt) revert Deadline();
        protocol.useOperation(op);
        delete recovery;
        address former = controller;
        controller = wanted.candidate;
        paused = true;
        ++performerEpoch;
        ++fundingEpoch;
        if (mandateVersion != 0) _advancePolicy();
        emit ControllerChanged(former, controller, digest, op);
    }

    function assignExistingPerformer(bytes32 id, address actor, bytes32 evidence, bytes32 op)
        external
        atomic
        onlyController
    {
        DP23.Order memory o = protocol.getOrder(id);
        DP23.Roles storage assignedRoles = _policy(o.policyVersion).roles;
        if (
            !o.everActive || o.status == DP23.OrderStatus.Closed || o.terms.direction != DP23.Direction.Sell
                || _reservedRole(actor) || actor == o.terms.counterparty || actor == assignedRoles.verifier
                || actor == assignedRoles.arbiter || actor == assignedRoles.fallbackReviewer || evidence == 0
        ) revert InvalidInput();
        if (activeHolds[DP23.HoldScope.Order][id] != 0) revert Held();
        protocol.useOperation(op);
        performer[id] = Assignment(actor, performerEpoch);
        participant[actor] = true;
        emit PerformerAssigned(id, actor, evidence, op);
    }

    function isGiver(bytes32 id, address actor) external view returns (bool) {
        DP23.Order memory o = protocol.getOrder(id);
        if (o.terms.direction == DP23.Direction.Buy) return actor == o.terms.counterparty;
        Assignment storage delegation = performer[id];
        if (actor == controller) return true;
        if (delegation.member != address(0)) return delegation.member == actor && delegation.epoch == performerEpoch;
        DP23.Policy storage current = _policy(mandateVersion);
        return actor == _policy(o.policyVersion).agent && actor == current.agent
            && originalPerformerEpoch[id] == performerEpoch && _validGrant(current);
    }

    function getPolicy(uint256 version) external view returns (DP23.Policy memory) {
        return _policy(version);
    }

    function ruleAt(uint256 version, uint256 stage) external view returns (DP23.Rule memory) {
        return _policy(version).rules[stage];
    }

    function rolesAt(uint256 version) external view returns (DP23.Roles memory) {
        return _policy(version).roles;
    }

    function agentAt(uint256 version) external view returns (address) {
        return _policy(version).agent;
    }

    function validVersion(uint256 version) external view returns (bool) {
        return version == mandateVersion && _validGrant(_policy(version));
    }

    function pendingLimits(uint256 version) external view returns (uint64, uint64, uint32, uint256) {
        DP23.Policy storage p = _policy(version);
        return (p.validUntil, p.limits.maxPendingWait, p.limits.maxPendingOrders, p.limits.maxPendingDPExposure);
    }

    // 0 expires, 1 enters a finite review, 2 activates under previously authorized OptOut.
    function timeoutAction(bytes32 id) external view returns (uint8) {
        DP23.Order memory o = protocol.getOrder(id);
        DP23.OrderStatus status = o.status;
        if (o.everActive || status == DP23.OrderStatus.None || status >= DP23.OrderStatus.Expired) {
            revert InvalidState();
        }
        bool invalid =
            o.policyVersion != mandateVersion || o.chainId != block.chainid || !_validGrant(_policy(o.policyVersion));
        bool held = activeHolds[DP23.HoldScope.Order][id] != 0;
        if (status == DP23.OrderStatus.PreActivationReview) {
            if (o.reviewWait && !invalid && block.timestamp < protocol.timeline().reviewDeadline(o) && !o.rejected) {
                revert Deadline();
            }
            if (held) revert Held();
        } else if (!invalid) {
            if (o.terms.dates.acceptBy == 0) {
                bool referExplicit = _explicitTimeout(_policy(o.policyVersion).rules[uint8(o.terms.direction)])
                    == DP23.TimeoutPolicy.ReferToReviewer;
                return protocol.timeline().timedTimeout(id, o, held, referExplicit);
            }
            if (status != DP23.OrderStatus.PendingApproval) {
                if (block.timestamp < o.terms.dates.acceptBy) revert Deadline();
            } else if (o.authorization == DP23.AuthorizationKind.OptOut) {
                if (block.timestamp < o.objectionDeadline) revert Deadline();
                if (block.timestamp < o.latestActivationAt && o.noticeAt != 0 && !held) return 2;
            } else {
                if (block.timestamp < o.explicitDeadline) revert Deadline();
                DP23.Rule storage rule = _policy(o.policyVersion).rules[uint8(o.terms.direction)];
                if (
                    _explicitTimeout(rule) == DP23.TimeoutPolicy.ReferToReviewer
                        && block.timestamp < o.terms.dates.reviewUntil
                ) return 1;
            }
        }
        return 0;
    }

    function _explicitTimeout(DP23.Rule storage rule) private view returns (DP23.TimeoutPolicy) {
        return rule.mode == DP23.ApprovalPolicy.Conditional ? rule.explicitTimeout : rule.timeout;
    }

    function checkImmediate(bytes32 id, address actor) external view {
        DP23.Order memory o = protocol.getOrder(id);
        DP23.Policy storage p = _policy(o.policyVersion);
        if (actor != p.agent) revert Unauthorized();
        DP23.Terms memory t = o.terms;
        if (
            t.direction != DP23.Direction.Buy || t.priceType != DP23.PriceType.Fixed
                || t.payment != DP23.PaymentOrder.PayFirst
                || DP23.kind(p.rules[0], t.price, t.declaredConflict, t.purpose, false)
                    != DP23.AuthorizationKind.Immediate
                || DP23.kind(p.rules[2], t.price, t.declaredConflict, t.purpose, false)
                    != DP23.AuthorizationKind.Immediate
        ) {
            revert InvalidState();
        }
    }

    function validateProposal(address actor, bytes32 id, DP23.Terms calldata terms, DP23.StageTerms[] calldata plan)
        external
        view
        returns (uint256, uint32, bytes32)
    {
        DP23.Policy storage p = _policy(mandateVersion);
        if (actor != p.agent) revert Unauthorized();
        if (!_validGrant(p)) revert InvalidState();
        _validateTerms(terms, plan, p);
        bytes32 digest = keccak256(
            abi.encode(
                block.chainid,
                address(protocol),
                protocol.principalId(),
                id,
                uint256(1),
                terms,
                keccak256(abi.encode(plan)),
                mandateVersion,
                policyDigest[mandateVersion]
            )
        );
        return (mandateVersion, p.limits.maxOpenProposals, digest);
    }

    function noteOrder(bytes32 id, address counterparty) external {
        if (msg.sender != address(protocol)) revert Unauthorized();
        participant[counterparty] = true;
        originalPerformerEpoch[id] = performerEpoch;
    }

    function _policy(uint256 version) private view returns (DP23.Policy storage) {
        return policies[policyKey[version]];
    }

    function _validGrant(DP23.Policy storage p) private view returns (bool) {
        return !paused && p.agent != address(0) && block.timestamp >= p.validFrom && block.timestamp < p.validUntil;
    }

    function _validateTerms(DP23.Terms calldata t, DP23.StageTerms[] calldata plan, DP23.Policy storage p)
        private
        view
    {
        if (
            !merchantAllowed[t.counterparty] || !purposeAllowed[t.purpose] || _reservedRole(t.counterparty)
                || t.counterparty == p.agent || t.counterparty == p.roles.verifier || t.counterparty == p.roles.arbiter
                || t.counterparty == p.roles.fallbackReviewer || t.termsHash == bytes32(0) || t.price == 0
        ) revert InvalidInput();
        uint16 required = (uint16(1) << uint8(t.direction)) | (uint16(1) << (2 + uint8(t.priceType)))
            | (uint16(1) << (4 + uint8(t.payment))) | (uint16(1) << (8 + uint8(t.revenue)));
        if (p.limits.allowedOptions & required != required) revert InvalidInput();
        if (
            (t.direction == DP23.Direction.Sell && uint8(mode) < uint8(DP23.Mode.M2))
                || (t.direction == DP23.Direction.Buy
                    && (t.security != 0 || t.buyerConfirmationRequired || t.revenue != DP23.RevenueRoute.ReinvestDP))
        ) revert InvalidInput();
        bool exchange = t.payment == DP23.PaymentOrder.AtomicExchange;
        if (exchange != (t.verification == DP23.VerificationType.AtomicTestDelivery)) revert InvalidInput();
        protocol.timeline().validateTerms(t, plan, p.limits.maxProposalWait);
    }

    function _reservedRole(address who) private view returns (bool) {
        return who == address(0) || who == address(this) || who == address(protocol) || who == controller
            || who == legalAuthority || who == clearanceAuthority || who == recoveryAuthority
            || who == recovery.candidate;
    }

    function _enabled(uint16 enabledCaps, DP23.Cap key) private pure returns (bool) {
        return enabledCaps & (uint16(1) << uint8(key)) != 0;
    }

    function remainingLimit(DP23.Cap key, uint256 used) public view returns (uint256) {
        DP23.Limits storage limits = _policy(mandateVersion).limits;
        if (!_enabled(limits.enabledCaps, key)) return type(uint256).max;
        uint256 limit = limits.caps[uint8(key)];
        return used < limit ? limit - used : 0;
    }

    function _advancePolicy() private {
        uint256 current = mandateVersion;
        if (current == 0) revert InvalidState();
        policyKey[++mandateVersion] = policyKey[current];
        policyDigest[mandateVersion] = policyDigest[current];
    }
}

contract DPGovernanceFactoryV23 {
    function deploy(address protocol, address controller, DP23.Mode mode, address[3] calldata authorities, uint64 delay)
        external
        returns (DPGovernanceV23)
    {
        return new DPGovernanceV23(protocol, controller, mode, authorities, delay);
    }
}

/// @notice Performance evidence, invoice capacity and effect of approvals for one protocol.
abstract contract DPSettlementStorageV23 {
    using DP23 for uint256;

    event InvoiceSubmitted(
        bytes32 indexed invoice,
        bytes32 indexed orderId,
        uint256 amount,
        bytes32 digest,
        uint64 deadline,
        bytes32 operationId
    );
    event SettlementApproved(bytes32 indexed invoice, bytes32 digest, address indexed controller, bytes32 operationId);
    event InvoiceNotice(bytes32 indexed invoice, uint64 at, bytes32 evidence, bytes32 operationId);
    event Allocated(bytes32 indexed orderId, bytes32 indexed invoice, uint256 amount, bytes32 operationId);
    event InvoiceCapacityChanged(
        bytes32 indexed orderId, bytes32 indexed invoice, uint256 allocatedCapacity, bytes32 operationId
    );
    event DisputeRaised(bytes32 indexed target, bytes32 reason, address indexed actor, bytes32 operationId);
    event DisputeResolved(
        bytes32 indexed invoice, uint256 paid, uint256 released, bytes32 evidence, bytes32 operationId
    );
    event UninvoicedPriceResolved(
        bytes32 indexed orderId, uint256 paid, uint256 released, bytes32 evidence, bytes32 operationId
    );
    event TimeoutProcessed(bytes32 indexed target, uint8 indexed scope, bytes32 operationId);
    event ExchangeExecuted(
        bytes32 indexed invoice, bytes32 indexed deliverable, address indexed recipient, bytes32 operationId
    );

    // A submission carries evidence/selectors only. Price terms and settlement rules come from the order.
    DPProtocolV23 public protocol;
    bool internal entered;
    mapping(bytes32 => DPSettlementV23.Invoice) internal invoices;
    mapping(bytes32 => bytes32[16]) internal openInvoices;
    mapping(bytes32 => uint256) public Q;
    mapping(bytes32 => bytes32) public finalIntent;
    mapping(bytes32 => mapping(uint8 => uint256)) public stageBooked;
    mapping(bytes32 => uint16) public pendingReviewInvoices;
    mapping(bytes32 => uint64) internal lateInvoiceReviewAt;

    modifier atomic() {
        if (entered || protocol.externalMutationBlocked()) revert Reentrancy();
        entered = true;
        _;
        entered = false;
    }

    function _active(bytes32 id) internal view returns (DP23.Order memory o) {
        o = protocol.getOrder(id);
        if (!o.everActive || o.status == DP23.OrderStatus.Closed) revert InvalidState();
        if (protocol.isHeld(DP23.HoldScope.Order, id)) revert Held();
    }

    function _invoiceClear(bytes32 id) internal view {
        if (protocol.isHeld(DP23.HoldScope.Invoice, id)) revert Held();
    }

    function _normal(DPSettlementV23.Invoice storage inv) internal view returns (bool) {
        return inv.state == DP23.InvoiceState.Open || inv.state == DP23.InvoiceState.Approved;
    }

    function _clock(DPSettlementV23.Invoice storage i) internal view returns (DPTimelineV23.InvoiceClock memory) {
        return DPTimelineV23.InvoiceClock(
            i.orderId,
            i.submittedAt,
            i.deadline,
            i.approvedAt,
            i.noticeAt,
            i.buyerConfirmedAt,
            i.stage,
            i.explicitRequired,
            i.conditionalExchange
        );
    }

    function _settlementStatus(DPSettlementV23.Invoice storage inv) internal view returns (bool, bool) {
        (bool eligible, bool review) = protocol.timeline().settlementStatus(_clock(inv));
        return (eligible && protocol.performanceModule().performanceDisputedAt(inv.orderId) == 0, review);
    }

    function _normalPerformanceWindow(bytes32 id, DP23.Order memory o) internal view returns (bool) {
        if (o.terms.payment != DP23.PaymentOrder.PayFirst) return true;
        return o.terms.dates.acceptBy != 0
            ? block.timestamp < o.terms.dates.performBy
            : !protocol.timeline().timedPerformanceExpired(id);
    }

    function _allocate(bytes32 id, DPSettlementV23.Invoice storage inv, uint256 amount, bytes32 op) internal {
        _reduce(id, inv, amount, DP23.InvoiceState.Allocated, op);
        protocol.allocateInvoice(inv.orderId, id, inv.revision, amount, op);
        emit Allocated(inv.orderId, id, amount, op);
    }

    function _reduce(
        bytes32 id,
        DPSettlementV23.Invoice storage inv,
        uint256 amount,
        DP23.InvoiceState terminal,
        bytes32 op
    ) internal {
        inv.remaining -= amount;
        Q[inv.orderId] -= amount;
        if (inv.remaining == 0) {
            if (!_normal(inv)) --pendingReviewInvoices[inv.orderId];
            inv.state = terminal;
            bytes32[16] storage active = openInvoices[inv.orderId];
            for (uint256 i; i < 16; ++i) {
                if (active[i] == id) {
                    delete active[i];
                    break;
                }
            }
            if (inv.conditionalExchange) protocol.performanceModule().unbookExchange(inv.deliverable);
        }
        emit InvoiceCapacityChanged(inv.orderId, id, Q[inv.orderId], op);
    }

    function _review(DPSettlementV23.Invoice storage inv, bytes32 op, bytes32 id) internal {
        inv.state = DP23.InvoiceState.Review;
        inv.disputedAt = block.timestamp.time();
        ++pendingReviewInvoices[inv.orderId];
        emit TimeoutProcessed(id, 0, op);
    }
}

contract DPSettlementReviewV23 is DPSettlementStorageV23 {
    using DP23 for uint256;

    function processSettlementTimeout(bytes32 id, bytes32 op) external atomic {
        DPSettlementV23.Invoice storage inv = invoices[id];
        DP23.Order memory o = _active(inv.orderId);
        _invoiceClear(id);
        if (!_normal(inv) || inv.remaining == 0) revert InvalidState();
        (bool eligible, bool review) = _settlementStatus(inv);
        if (!review) revert InvalidState();
        protocol.useOperation(op);
        if (inv.conditionalExchange && eligible) {
            (uint64 performBy,,,) = protocol.performanceModule().getStageTerms(inv.orderId, inv.stage);
            if (block.timestamp < performBy) revert Deadline();
        }
        if (
            !inv.conditionalExchange && eligible && _normalPerformanceWindow(inv.orderId, o)
                && (o.terms.direction == DP23.Direction.Sell || protocol.vault().canAllocateBuy(inv.remaining))
        ) {
            _allocate(id, inv, inv.remaining, op);
        } else {
            _review(inv, op, id);
        }
    }

    function resolveDispute(bytes32 id, uint256 payment, uint256 released, bytes32 evidence, bytes32 op)
        external
        atomic
    {
        DPSettlementV23.Invoice storage inv = invoices[id];
        DP23.Order memory o = _active(inv.orderId);
        _invoiceClear(id);
        uint64 dispute = protocol.performanceModule().performanceDisputedAt(inv.orderId);
        if (!_normal(inv)) {
            if (inv.state != DP23.InvoiceState.Disputed && inv.state != DP23.InvoiceState.Review) {
                revert InvalidState();
            }
            if (dispute == 0 || inv.disputedAt < dispute) dispute = inv.disputedAt;
        }
        if (dispute == 0) revert InvalidState();
        _resolver(o, dispute);
        if (
            evidence == bytes32(0) || payment > inv.remaining || released > inv.remaining - payment
                || (payment == 0 && released == 0) || (inv.conditionalExchange && payment != 0)
        ) revert InvalidInput();
        protocol.useOperation(op);
        if (payment != 0) _allocate(id, inv, payment, op);
        if (released != 0) {
            _reduce(id, inv, released, DP23.InvoiceState.Cancelled, op);
            protocol.releasePrice(inv.orderId, id, released, false, op);
        }
        emit DisputeResolved(id, payment, released, evidence, op);
    }

    function resolveUninvoicedPrice(bytes32 id, uint256 payment, uint256 released, bytes32 evidence, bytes32 op)
        external
        atomic
    {
        DP23.Order memory o = _active(id);
        uint64 dispute = protocol.performanceModule().performanceDisputedAt(id);
        uint64 invoiceReview = lateInvoiceReviewAt[id];
        if (dispute == 0 || (invoiceReview != 0 && invoiceReview < dispute)) dispute = invoiceReview;
        if (dispute == 0) revert InvalidState();
        _resolver(o, dispute);
        uint256 available = o.K - Q[id];
        if (
            evidence == 0 || payment > available || released > available - payment || (payment == 0 && released == 0)
                || (payment != 0 && o.terms.payment == DP23.PaymentOrder.AtomicExchange)
        ) revert InvalidInput();
        protocol.useOperation(op);
        if (payment != 0) protocol.allocateInvoice(id, 0, o.revision, payment, op);
        if (released != 0) protocol.releasePrice(id, 0, released, false, op);
        emit UninvoicedPriceResolved(id, payment, released, evidence, op);
    }

    function processInvoiceTimeout(bytes32 id, bytes32 op) external atomic {
        DP23.Order memory o = _active(id);
        uint64 deadline = o.terms.dates.invoiceBy;
        if (o.terms.dates.acceptBy == 0) {
            uint256 count = protocol.stageCount(id);
            deadline = protocol.timeline().invoiceDeadline(id, count == 0 ? 0 : uint8(count - 1), 0);
        }
        _markInvoiceReview(id, o, deadline, op);
    }

    function processDeliveryInvoiceTimeout(bytes32 delivery, bytes32 op) external atomic {
        DPPerformanceV23.Delivery memory d = protocol.performanceModule().getDelivery(delivery);
        DP23.Order memory o = _active(d.orderId);
        if (o.terms.dates.acceptBy != 0 || d.invoiced == d.amount) revert InvalidState();
        uint64 deadline = protocol.timeline().invoiceDeadline(d.orderId, d.stage, delivery);
        _markInvoiceReview(d.orderId, o, deadline, op);
    }

    function _markInvoiceReview(bytes32 id, DP23.Order memory o, uint64 deadline, bytes32 op) private {
        if (
            deadline == 0 || block.timestamp < deadline || o.priceState == DP23.PriceState.Closed
                || lateInvoiceReviewAt[id] != 0 || o.K == Q[id]
        ) revert InvalidState();
        protocol.useOperation(op);
        lateInvoiceReviewAt[id] = block.timestamp.time();
        emit TimeoutProcessed(id, 2, op);
    }

    function _resolver(DP23.Order memory o, uint64 disputedAt) private view {
        DP23.Roles memory r = protocol.governance().rolesAt(o.policyVersion);
        address actor = block.timestamp >= uint256(disputedAt) + r.fallbackDelay ? r.fallbackReviewer : r.arbiter;
        if (msg.sender != actor) revert Unauthorized();
    }
}

contract DPSettlementV23 is DPSettlementStorageV23, DPFixedActionsV23 {
    struct Invoice {
        bytes32 orderId;
        bytes32 digest;
        bytes32 deliverable;
        bytes32 evidence;
        uint256 revision;
        uint256 amount;
        uint256 remaining;
        uint64 deadline;
        uint64 submittedAt;
        uint64 approvedAt;
        uint64 noticeAt;
        uint64 disputedAt;
        address approvedBy;
        uint8 stage;
        DP23.InvoiceState state;
        bool explicitRequired;
        bool conditionalExchange;
        bool finalInvoice;
        bool buyerConfirmed;
        bool noticed;
        uint64 buyerConfirmedAt;
    }

    struct Submission {
        bytes32 orderId;
        bytes32 invoiceId;
        bytes32 deliverable;
        uint8 stage;
        uint256 amount;
        bytes32 evidence;
        bool finalInvoice;
    }

    using DP23 for uint256;
    address private immutable actions;

    constructor(DPProtocolV23 protocol_, address actions_) {
        protocol = protocol_;
        actions = actions_;
    }

    function getInvoice(bytes32 id) external view returns (Invoice memory) {
        return invoices[id];
    }

    function getOpenInvoices(bytes32 id) external view returns (bytes32[16] memory) {
        return openInvoices[id];
    }

    function lateInvoiceReview(bytes32 id) external view returns (bool) {
        return lateInvoiceReviewAt[id] != 0;
    }

    function invoiceExists(bytes32 id) external view returns (bool) {
        return invoices[id].orderId != bytes32(0);
    }

    function submitInvoice(
        bytes32 id,
        bytes32 invoiceId,
        bytes32 deliverable,
        uint8 stage,
        uint256 amount,
        bytes32 evidence,
        bool finalInvoice,
        bytes32 op
    ) external atomic returns (bytes32) {
        return _submit(Submission(id, invoiceId, deliverable, stage, amount, evidence, finalInvoice), false, op);
    }

    function submitConditionalExchangeInvoice(Submission calldata submission, bytes32 op)
        external
        atomic
        returns (bytes32)
    {
        return _submit(submission, true, op);
    }

    function _submit(Submission memory x, bool exchange, bytes32 op) private returns (bytes32 digest) {
        DP23.Order memory o = _active(x.orderId);
        if (!protocol.governance().isGiver(x.orderId, msg.sender)) revert Unauthorized();
        if (protocol.performanceModule().performanceDisputedAt(x.orderId) != 0) revert InvalidState();
        (uint64 performBy,, uint256 cap, bytes32 exchangeId) =
            protocol.performanceModule().getStageTerms(x.orderId, x.stage);
        if (
            o.priceState == DP23.PriceState.Closed || x.amount > o.K - Q[x.orderId]
                || x.amount > cap - stageBooked[x.orderId][x.stage] || (x.amount == 0 && !x.finalInvoice)
                || x.invoiceId == bytes32(0) || invoices[x.invoiceId].orderId != bytes32(0) || x.evidence == bytes32(0)
                || finalIntent[x.orderId] != bytes32(0) || lateInvoiceReviewAt[x.orderId] != 0
                || exchange != (o.terms.payment == DP23.PaymentOrder.AtomicExchange)
        ) revert InvalidInput();
        if (protocol.isHeld(DP23.HoldScope.Invoice, x.invoiceId)) revert Held();
        if (
            x.amount == 0
                && (Q[x.orderId] != 0
                    || (o.terms.payment != DP23.PaymentOrder.PayFirst
                        && !protocol.performanceModule().allVerified(x.orderId)))
        ) revert InvalidState();
        uint256 aggregate = o.priceAllocated + Q[x.orderId] + x.amount;
        if (
            x.finalInvoice && o.terms.priceType == DP23.PriceType.Fixed
                && aggregate != o.authorizedPrice - o.priceReleased
        ) revert Capacity();

        bool prepayment = o.terms.payment == DP23.PaymentOrder.PayFirst;
        if (exchange) {
            if (x.deliverable != exchangeId || x.amount != cap) revert InvalidInput();
            protocol.performanceModule().bookExchange(x.orderId, x.invoiceId, exchangeId);
        } else if (prepayment || x.amount == 0) {
            if (x.deliverable != 0) revert InvalidInput();
        } else {
            protocol.performanceModule()
                .bookDelivery(x.orderId, x.deliverable, x.stage, x.amount, x.invoiceId, x.evidence);
        }
        DP23.Rule memory rule = protocol.governance().ruleAt(o.policyVersion, 2);
        DPTimelineV23 clock = protocol.timeline();
        uint64 deadline = clock.settlementApprovalDeadline(x.orderId, rule.maxWait, performBy);
        uint64 invoiceBy = clock.invoiceDeadline(x.orderId, x.stage, x.deliverable);
        if (block.timestamp >= deadline || block.timestamp >= invoiceBy) revert Deadline();

        protocol.useOperation(op);
        digest = keccak256(
            abi.encode(
                block.chainid, address(protocol), protocol.principalId(), o.digest, o.revision, x, exchange, deadline
            )
        );
        Invoice storage inv = invoices[x.invoiceId];
        inv.orderId = x.orderId;
        inv.digest = digest;
        inv.revision = o.revision;
        inv.amount = x.amount;
        inv.remaining = x.amount;
        inv.deadline = deadline;
        inv.submittedAt = block.timestamp.time();
        inv.deliverable = x.deliverable;
        inv.stage = x.stage;
        inv.evidence = x.evidence;
        inv.finalInvoice = x.finalInvoice;
        inv.conditionalExchange = exchange;
        if (x.finalInvoice) finalIntent[x.orderId] = x.invoiceId;
        if (x.amount == 0) {
            inv.state = DP23.InvoiceState.Allocated;
        } else {
            Q[x.orderId] += x.amount;
            stageBooked[x.orderId][x.stage] += x.amount;
            _registerInvoice(x.orderId, x.invoiceId);
            _updateConditionalApprovals(x.orderId, o, rule, aggregate, op);
            clock.validateSettlementOffer(_clock(inv));
        }
        emit InvoiceCapacityChanged(x.orderId, x.invoiceId, Q[x.orderId], op);
        emit InvoiceSubmitted(x.invoiceId, x.orderId, x.amount, digest, inv.deadline, op);
    }

    function approveSettlement(bytes32 id, bytes32 digest, bytes32 op) external atomic {
        protocol.useOperation(op);
        _approve(id, digest, op);
    }

    function approveAndSettle(bytes32 id, bytes32 digest, uint256 amount, bytes32 op) external atomic {
        protocol.useOperation(op);
        _approve(id, digest, op);
        _ordinaryPay(id, amount, op);
    }

    function attestSettlementNotice(bytes32 id, bytes32 digest, bytes32 evidence, bytes32 op) external atomic {
        Invoice storage inv = invoices[id];
        DP23.Order memory o = _active(inv.orderId);
        _invoiceClear(id);
        if (msg.sender != protocol.governance().rolesAt(o.policyVersion).verifier) revert Unauthorized();
        DP23.Rule memory rule = protocol.governance().ruleAt(o.policyVersion, 2);
        if (
            digest != inv.digest || inv.state != DP23.InvoiceState.Open || inv.explicitRequired || !rule.optOutEnabled
                || inv.noticed || evidence == bytes32(0) || block.timestamp >= inv.deadline
        ) revert Deadline();
        protocol.timeline().validateSettlementNotice(_clock(inv));
        protocol.useOperation(op);
        inv.noticed = true;
        inv.noticeAt = block.timestamp.time();
        emit InvoiceNotice(id, inv.noticeAt, evidence, op);
    }

    function confirmBuyerPayment(bytes32 id, bytes32 digest, bytes32 op) external atomic {
        Invoice storage inv = invoices[id];
        DP23.Order memory o = _active(inv.orderId);
        _invoiceClear(id);
        if (msg.sender != o.terms.counterparty || !o.terms.buyerConfirmationRequired) revert Unauthorized();
        if (digest != inv.digest || !_normal(inv) || inv.buyerConfirmed || block.timestamp >= inv.deadline) {
            revert InvalidState();
        }
        protocol.useOperation(op);
        inv.buyerConfirmed = true;
        inv.buyerConfirmedAt = block.timestamp.time();
    }

    function finalize(bytes32 id, uint256 amount, bytes32 op) external atomic {
        protocol.useOperation(op);
        _ordinaryPay(id, amount, op);
    }

    function settle(bytes32 id, uint256 amount, bytes32 op) external atomic {
        if (msg.sender != protocol.controller()) revert Unauthorized();
        protocol.useOperation(op);
        _ordinaryPay(id, amount, op);
    }

    function rejectSettlement(bytes32 id, bytes32 digest, bytes32 reason, bytes32 op) external atomic {
        if (msg.sender != protocol.controller()) revert Unauthorized();
        if (invoices[id].digest != digest) revert StaleTerms();
        _disputeInvoice(id, reason, op);
    }

    function raiseDispute(bytes32 id, bytes32 reason, bytes32 op) external atomic {
        _party(protocol.getOrder(invoices[id].orderId));
        _disputeInvoice(id, reason, op);
    }

    function cancelInvoice(bytes32 id, bytes32 digest, bytes32 op) external atomic {
        Invoice storage inv = invoices[id];
        _active(inv.orderId);
        _invoiceClear(id);
        if (digest != inv.digest || !_normal(inv) || inv.remaining == 0) revert InvalidState();
        if (!protocol.governance().isGiver(inv.orderId, msg.sender)) revert Unauthorized();
        protocol.useOperation(op);
        uint256 remaining = inv.remaining;
        stageBooked[inv.orderId][inv.stage] -= remaining;
        if (inv.deliverable != 0 && !inv.conditionalExchange) {
            protocol.performanceModule().unbookDelivery(inv.deliverable, remaining);
        }
        if (inv.finalInvoice) delete finalIntent[inv.orderId];
        _reduce(id, inv, remaining, DP23.InvoiceState.Cancelled, op);
    }

    function executeAtomicExchange(bytes32 id, bytes32 digest, bytes32 op) external atomic {
        Invoice storage inv = invoices[id];
        _active(inv.orderId);
        _invoiceClear(id);
        if (!inv.conditionalExchange || inv.digest != digest || !_normal(inv) || !_eligible(inv) || inv.remaining == 0) revert InvalidState();
        protocol.useOperation(op);
        address receiver =
            protocol.performanceModule().transferExchange(inv.orderId, id, inv.deliverable, inv.stage, op);
        _allocate(id, inv, inv.remaining, op);
        emit ExchangeExecuted(id, inv.deliverable, receiver, op);
    }

    function clearInvoiceReview(bytes32 id) external {
        if (msg.sender != address(protocol.performanceModule())) revert Unauthorized();
        delete lateInvoiceReviewAt[id];
    }

    function _approve(bytes32 id, bytes32 digest, bytes32 op) private {
        if (msg.sender != protocol.controller()) revert Unauthorized();
        Invoice storage inv = invoices[id];
        _active(inv.orderId);
        _invoiceClear(id);
        if (
            inv.digest != digest || inv.state != DP23.InvoiceState.Open || inv.remaining == 0
                || block.timestamp >= inv.deadline
        ) revert InvalidState();
        inv.approvedAt = block.timestamp.time();
        inv.approvedBy = msg.sender;
        inv.state = DP23.InvoiceState.Approved;
        emit SettlementApproved(id, digest, msg.sender, op);
    }

    function _ordinaryPay(bytes32 id, uint256 amount, bytes32 op) private {
        Invoice storage inv = invoices[id];
        DP23.Order memory o = _active(inv.orderId);
        _invoiceClear(id);
        if (
            inv.conditionalExchange || !_normal(inv) || !_eligible(inv) || !_normalPerformanceWindow(inv.orderId, o)
                || amount == 0 || amount > inv.remaining
        ) revert InvalidState();
        _allocate(id, inv, amount, op);
    }

    function _eligible(Invoice storage inv) private view returns (bool eligible) {
        (eligible,) = _settlementStatus(inv);
    }

    function _registerInvoice(bytes32 orderId, bytes32 id) private {
        bytes32[16] storage active = openInvoices[orderId];
        for (uint256 i; i < 16; ++i) {
            if (active[i] == 0) {
                active[i] = id;
                return;
            }
        }
        revert Capacity();
    }

    function _updateConditionalApprovals(
        bytes32 orderId,
        DP23.Order memory o,
        DP23.Rule memory rule,
        uint256 aggregate,
        bytes32 op
    ) private {
        bytes32[16] storage active = openInvoices[orderId];
        for (uint256 i; i < 16; ++i) {
            bytes32 id = active[i];
            if (id == 0) continue;
            Invoice storage inv = invoices[id];
            if (
                DP23.kind(
                        rule,
                        aggregate,
                        o.terms.declaredConflict,
                        o.terms.purpose,
                        inv.finalInvoice && aggregate != o.terms.price
                    ) == DP23.AuthorizationKind.Explicit
            ) {
                inv.explicitRequired = true;
                if (inv.approvedBy == address(0) && _normal(inv) && block.timestamp >= inv.deadline) {
                    _review(inv, op, id);
                }
            }
        }
    }

    function _disputeInvoice(bytes32 id, bytes32 reason, bytes32 op) private {
        Invoice storage inv = invoices[id];
        _active(inv.orderId);
        if (inv.remaining == 0 || inv.state == DP23.InvoiceState.Disputed || reason == 0) revert InvalidState();
        protocol.useOperation(op);
        if (_normal(inv)) {
            ++pendingReviewInvoices[inv.orderId];
            inv.disputedAt = block.timestamp.time();
        }
        inv.state = DP23.InvoiceState.Disputed;
        emit DisputeRaised(id, reason, msg.sender, op);
    }

    function _party(DP23.Order memory o) private view returns (uint8) {
        if (msg.sender == protocol.controller()) return 1;
        if (msg.sender == o.terms.counterparty) return 2;
        revert Unauthorized();
    }

    function processSettlementTimeout(bytes32, bytes32) external {
        _runFixedActions(actions);
    }

    function resolveDispute(bytes32, uint256, uint256, bytes32, bytes32) external {
        _runFixedActions(actions);
    }

    function resolveUninvoicedPrice(bytes32, uint256, uint256, bytes32, bytes32) external {
        _runFixedActions(actions);
    }

    function processInvoiceTimeout(bytes32, bytes32) external {
        _runFixedActions(actions);
    }

    function processDeliveryInvoiceTimeout(bytes32, bytes32) external {
        _runFixedActions(actions);
    }
}

contract DPSettlementFactoryV23 {
    address public immutable actions = address(new DPSettlementReviewV23());

    function deploy(DPProtocolV23 protocol) external returns (DPSettlementV23) {
        return new DPSettlementV23(protocol, actions);
    }
}

/// @notice Independently tracked performance, verification and closure rules.
abstract contract DPPerformanceStorageV23 {
    using DP23 for uint256;
    event DisputeRaised(bytes32 indexed target, bytes32 reason, address indexed actor, bytes32 operationId);
    event TimeoutProcessed(bytes32 indexed target, uint8 indexed scope, bytes32 operationId);

    event PerformanceReported(
        bytes32 indexed id, bytes32 indexed deliverable, uint256 amount, bytes32 evidence, bytes32 operationId
    );
    event PerformanceConfirmed(
        bytes32 indexed id, bytes32 indexed deliverable, address indexed verifier, bytes32 operationId
    );
    event StageCompleted(bytes32 indexed id, uint8 indexed stage, bytes32 evidence, bytes32 operationId);
    event PerformanceDisputeResolved(bytes32 indexed id, bytes32 evidence, bytes32 operationId);
    event ClosureAssented(bytes32 indexed id, bytes32 digest, address indexed actor, bytes32 operationId);
    event PriceClosed(bytes32 indexed id, uint256 released, bytes32 operationId);
    event PerformanceChanged(bytes32 indexed id, DP23.PerformanceState state, bytes32 evidence, bytes32 operationId);
    event OrderClosed(bytes32 indexed id, bytes32 operationId);
    event SecurityDisputed(bytes32 indexed id, bytes32 evidence, bytes32 operationId);
    event SecurityReleaseConfirmed(bytes32 indexed id, bytes32 digest, bytes32 operationId);
    event SecurityDisputeResolved(
        bytes32 indexed id, uint256 award, uint256 released, bytes32 evidence, bytes32 operationId
    );
    mapping(bytes32 => uint64) public securityDisputedAt;
    mapping(bytes32 => bool) internal agreedSecurityRelease;

    DPProtocolV23 public protocol;
    bool internal entered;
    mapping(bytes32 => DPPerformanceV23.Delivery) internal deliveries;
    mapping(bytes32 => bool) public needsCorrectionVerification;
    mapping(bytes32 => uint8) internal correctionVerification;
    mapping(bytes32 => mapping(uint8 => uint256)) public stageVerified;
    mapping(bytes32 => uint16) public startedStages;
    mapping(bytes32 => uint16) public verifiedStages;
    mapping(bytes32 => mapping(uint8 => uint64)) public stageCompletedAt;
    mapping(bytes32 => uint8) internal completionAssents;
    mapping(bytes32 => DP23.PerformanceState) internal performance;
    mapping(bytes32 => uint64) public performanceDisputedAt;
    mapping(bytes32 => uint8) internal closureAssents;

    mapping(bytes32 => address) public mockOwner;
    mapping(bytes32 => bool) public mockConsumed;
    mapping(bytes32 => bytes32) public exchangeInvoice;

    modifier atomic() {
        if (entered || protocol.externalMutationBlocked()) revert Reentrancy();
        entered = true;
        _;
        entered = false;
    }

    modifier onlySettlement() {
        if (msg.sender != address(protocol.settlement())) revert Unauthorized();
        _;
    }

    function _active(bytes32 id) internal view returns (DP23.Order memory o) {
        o = protocol.getOrder(id);
        if (!o.everActive || o.status == DP23.OrderStatus.Closed) revert InvalidState();
        if (protocol.isHeld(DP23.HoldScope.Order, id)) revert Held();
    }

    function _party(DP23.Order memory o) internal view returns (uint8) {
        if (msg.sender == protocol.controller()) return 1;
        if (msg.sender == o.terms.counterparty) return 2;
        revert Unauthorized();
    }

    function _resolver(DP23.Order memory o, uint64 disputedAt) internal view {
        DP23.Roles memory r = protocol.governance().rolesAt(o.policyVersion);
        address actor = block.timestamp >= uint256(disputedAt) + r.fallbackDelay ? r.fallbackReviewer : r.arbiter;
        if (msg.sender != actor) revert Unauthorized();
    }
}

contract DPPerformanceSecurityV23 is DPPerformanceStorageV23 {
    using DP23 for uint256;

    function raiseSecurityDispute(bytes32 id, bytes32 evidence, bytes32 op) external atomic {
        DP23.Order memory o = _active(id);
        _party(o);
        if (o.securityState != DP23.SecurityState.Open || securityDisputedAt[id] != 0 || evidence == 0) {
            revert InvalidState();
        }
        protocol.useOperation(op);
        securityDisputedAt[id] = block.timestamp.time();
        emit SecurityDisputed(id, evidence, op);
    }

    function attestSecurityRelease(bytes32 id, uint256 amount, bytes32 evidence, bytes32 op) external atomic {
        DP23.Order memory o = _active(id);
        if (msg.sender != o.terms.counterparty) {
            if (msg.sender != protocol.governance().rolesAt(o.policyVersion).verifier) revert Unauthorized();
            uint64 warrantyBy = o.terms.dates.acceptBy != 0
                ? o.terms.dates.warrantyUntil
                : protocol.timeline().warrantyDeadline(id, o.terms.termsHash);
            if (block.timestamp < warrantyBy) revert Deadline();
        }
        if (
            o.securityState != DP23.SecurityState.Open || securityDisputedAt[id] != 0 || amount == 0
                || amount > o.security || evidence == 0
        ) revert InvalidState();
        bytes32 digest = _securityReleaseDigest(id, o, amount, evidence);
        if (agreedSecurityRelease[digest]) revert Replayed();
        protocol.useOperation(op);
        agreedSecurityRelease[digest] = true;
        emit SecurityReleaseConfirmed(id, digest, op);
    }

    function releaseSellerSecurity(bytes32 id, uint256 amount, bytes32 evidence, bytes32 op) external atomic {
        DP23.Order memory o = _active(id);
        bytes32 digest = _securityReleaseDigest(id, o, amount, evidence);
        if (!agreedSecurityRelease[digest] || securityDisputedAt[id] != 0) revert InvalidState();
        protocol.useOperation(op);
        delete agreedSecurityRelease[digest];
        protocol.applySecurityResolution(id, 0, amount, op);
    }

    function resolveSellerSecurity(bytes32 id, uint256 award, uint256 released, bytes32 evidence, bytes32 op)
        external
        atomic
    {
        DP23.Order memory o = _active(id);
        uint64 dispute = securityDisputedAt[id];
        if (
            dispute == 0 || o.securityState != DP23.SecurityState.Open || award > o.security
                || released > o.security - award || (award == 0 && released == 0) || evidence == 0
        ) revert InvalidState();
        _resolver(o, dispute);
        protocol.useOperation(op);
        if (award + released == o.security) delete securityDisputedAt[id];
        protocol.applySecurityResolution(id, award, released, op);
        emit SecurityDisputeResolved(id, award, released, evidence, op);
    }

    function _securityReleaseDigest(bytes32 id, DP23.Order memory o, uint256 amount, bytes32 evidence)
        private
        pure
        returns (bytes32)
    {
        return keccak256(abi.encode(id, o.digest, amount, o.security, evidence));
    }
}

contract DPPerformanceV23 is DPPerformanceStorageV23, DPFixedActionsV23 {
    struct Delivery {
        bytes32 orderId;
        bytes32 evidence;
        uint256 amount;
        uint256 invoiced;
        uint8 stage;
        uint8 confirmations;
        bool confirmed;
        uint64 confirmedAt;
    }

    using DP23 for uint256;
    address private immutable actions;

    constructor(DPProtocolV23 protocol_, address actions_) {
        protocol = protocol_;
        actions = actions_;
    }

    function bookDelivery(
        bytes32 id,
        bytes32 deliverable,
        uint8 stage,
        uint256 amount,
        bytes32 invoice,
        bytes32 evidence
    ) external onlySettlement {
        Delivery storage d = deliveries[deliverable];
        if (d.orderId != id || d.stage != stage || !d.confirmed || amount > d.amount - d.invoiced) revert Capacity();
        if (needsCorrectionVerification[deliverable]) {
            bytes32 key = keccak256(abi.encode(deliverable, invoice, evidence));
            if (correctionVerification[key] != 3) revert Unauthorized();
            delete correctionVerification[key];
        }
        d.invoiced += amount;
    }

    function unbookDelivery(bytes32 deliverable, uint256 amount) external onlySettlement {
        deliveries[deliverable].invoiced -= amount;
        needsCorrectionVerification[deliverable] = true;
    }

    function confirmInvoiceCorrection(bytes32 deliverable, bytes32 replacement, bytes32 evidence, bytes32 op)
        external
        atomic
    {
        Delivery storage d = deliveries[deliverable];
        DP23.Order memory o = _active(d.orderId);
        (, uint64 invoiceBy,,) = _stage(d.orderId, o, d.stage);
        if (
            !needsCorrectionVerification[deliverable] || replacement == 0 || evidence == 0
                || block.timestamp >= invoiceBy || protocol.settlement().invoiceExists(replacement)
        ) revert InvalidState();
        bytes32 key = keccak256(abi.encode(deliverable, replacement, evidence));
        uint8 old = correctionVerification[key];
        uint8 current;
        if (o.terms.verification == DP23.VerificationType.NamedVerifier) {
            if (msg.sender != protocol.governance().rolesAt(o.policyVersion).verifier) revert Unauthorized();
            current = 3;
        } else {
            current = old | _party(o);
        }
        if (current == old) revert Replayed();
        protocol.useOperation(op);
        correctionVerification[key] = current;
        emit PerformanceConfirmed(d.orderId, key, msg.sender, op);
    }

    function registerMockEntitlement(bytes32 id, bytes32 op) external atomic {
        if (id == bytes32(0) || mockOwner[id] != address(0)) revert InvalidInput();
        protocol.useOperation(op);
        mockOwner[id] = msg.sender == protocol.controller() ? address(protocol) : msg.sender;
    }

    function bookExchange(bytes32 id, bytes32 invoice, bytes32 entitlement) external onlySettlement {
        DP23.Order memory o = _active(id);
        if (performance[id] >= DP23.PerformanceState.Completed) revert InvalidState();
        if (
            exchangeInvoice[entitlement] != 0 || mockConsumed[entitlement]
                || mockOwner[entitlement] != _exchangeGiver(o)
        ) revert InvalidInput();
        exchangeInvoice[entitlement] = invoice;
    }

    function unbookExchange(bytes32 entitlement) external onlySettlement {
        delete exchangeInvoice[entitlement];
    }

    function transferExchange(bytes32 id, bytes32 invoice, bytes32 entitlement, uint8 stage, bytes32 op)
        external
        onlySettlement
        returns (address receiver)
    {
        DP23.Order memory o = _active(id);
        (uint64 performBy,,, bytes32 expected) = _stage(id, o, stage);
        if (
            expected != entitlement || exchangeInvoice[entitlement] != invoice || mockConsumed[entitlement]
                || mockOwner[entitlement] != _exchangeGiver(o) || block.timestamp >= performBy
                || performanceDisputedAt[id] != 0 || performance[id] >= DP23.PerformanceState.Completed
                || (stage != 0 && stageCompletedAt[id][stage - 1] == 0)
        ) {
            revert InvalidState();
        }
        receiver = _exchangeReceiver(o);
        mockConsumed[entitlement] = true;
        mockOwner[entitlement] = receiver;
        verifiedStages[id] |= uint16(1) << stage;
        stageCompletedAt[id][stage] = block.timestamp.time();
        emit StageCompleted(id, stage, entitlement, op);
    }

    function _exchangeGiver(DP23.Order memory o) private view returns (address) {
        return o.terms.direction == DP23.Direction.Buy ? o.terms.counterparty : address(protocol);
    }

    function _exchangeReceiver(DP23.Order memory o) private view returns (address) {
        return o.terms.direction == DP23.Direction.Buy ? address(protocol) : o.terms.counterparty;
    }

    function allVerified(bytes32 id) external view returns (bool) {
        return _verified(id);
    }

    function getStageTerms(bytes32 id, uint8 index)
        external
        view
        returns (uint64 performBy, uint64 invoiceBy, uint256 cap, bytes32 exchange)
    {
        DP23.Order memory o = protocol.getOrder(id);
        (performBy, invoiceBy, cap, exchange) = _stage(id, o, index);
        if (o.terms.dates.acceptBy == 0) invoiceBy = protocol.timeline().invoiceDeadline(id, index, 0);
    }

    function getDelivery(bytes32 id) external view returns (Delivery memory) {
        return deliveries[id];
    }

    function performanceState(bytes32 id) public view returns (DP23.PerformanceState) {
        DP23.PerformanceState state = performance[id];
        if (state == DP23.PerformanceState.NotPermitted && protocol.getOrder(id).everActive) {
            return DP23.PerformanceState.Permitted;
        }
        return state;
    }

    function startPerformance(bytes32 id, uint8 stage, bytes32 op) external atomic {
        DP23.Order memory o = _active(id);
        if (!protocol.governance().isGiver(id, msg.sender)) revert Unauthorized();
        (uint64 performBy,,,) = _stage(id, o, stage);
        uint16 bit = uint16(1) << stage;
        if (
            startedStages[id] & bit != 0 || block.timestamp >= performBy
                || o.terms.payment == DP23.PaymentOrder.AtomicExchange || performanceDisputedAt[id] != 0
                || performance[id] >= DP23.PerformanceState.Completed
                || (stage != 0 && stageCompletedAt[id][stage - 1] == 0)
        ) revert InvalidState();
        if (
            o.terms.dates.acceptBy != 0 && o.terms.payment == DP23.PaymentOrder.PayFirst
                && !protocol.paymentDelivered(id)
        ) {
            revert InvalidState();
        }
        protocol.useOperation(op);
        startedStages[id] |= bit;
        performance[id] = DP23.PerformanceState.InProgress;
        emit PerformanceChanged(id, DP23.PerformanceState.InProgress, 0, op);
    }

    function reportPerformance(
        bytes32 id,
        uint8 stage,
        bytes32 deliverable,
        uint256 amount,
        bytes32 evidence,
        bytes32 op
    ) external atomic {
        DP23.Order memory o = _active(id);
        if (!protocol.governance().isGiver(id, msg.sender)) revert Unauthorized();
        (uint64 performBy,, uint256 cap,) = _stage(id, o, stage);
        if (
            startedStages[id] & (uint16(1) << stage) == 0 || block.timestamp >= performBy
                || stageCompletedAt[id][stage] != 0 || performanceDisputedAt[id] != 0
                || performance[id] >= DP23.PerformanceState.Completed || deliveries[deliverable].orderId != bytes32(0)
                || deliverable == bytes32(0) || evidence == bytes32(0) || amount == 0 || amount > cap
        ) revert InvalidState();
        protocol.useOperation(op);
        deliveries[deliverable] = Delivery(id, evidence, amount, 0, stage, 0, false, 0);
        emit PerformanceReported(id, deliverable, amount, evidence, op);
    }

    function confirmPerformance(bytes32 deliverable, bytes32 evidence, bytes32 op) external atomic {
        Delivery storage d = deliveries[deliverable];
        DP23.Order memory o = _active(d.orderId);
        (uint64 performBy,, uint256 cap,) = _stage(d.orderId, o, d.stage);
        if (
            d.confirmed || evidence != d.evidence || block.timestamp >= performBy
                || performanceDisputedAt[d.orderId] != 0 || performance[d.orderId] >= DP23.PerformanceState.Completed
                || d.amount > cap - stageVerified[d.orderId][d.stage]
        ) revert InvalidState();
        uint8 confirmations = _confirmations(o, d.confirmations);
        protocol.useOperation(op);
        d.confirmations = confirmations;
        if (confirmations == 3) {
            d.confirmed = true;
            d.confirmedAt = block.timestamp.time();
            stageVerified[d.orderId][d.stage] += d.amount;
            verifiedStages[d.orderId] |= uint16(1) << d.stage;
        }
        emit PerformanceConfirmed(d.orderId, deliverable, msg.sender, op);
    }

    function completeStage(bytes32 id, uint8 stage, bytes32 evidence, bytes32 op) external atomic {
        DP23.Order memory o = _active(id);
        (uint64 performBy,,,) = _stage(id, o, stage);
        if (
            o.terms.payment == DP23.PaymentOrder.AtomicExchange || verifiedStages[id] & (uint16(1) << stage) == 0
                || evidence == 0 || stageCompletedAt[id][stage] != 0 || block.timestamp >= performBy
                || performanceDisputedAt[id] != 0 || performance[id] >= DP23.PerformanceState.Completed
        ) revert InvalidState();
        bytes32 key = keccak256(abi.encode(id, o.digest, stage, evidence));
        uint8 confirmations = _confirmations(o, completionAssents[key]);
        protocol.useOperation(op);
        completionAssents[key] = confirmations;
        if (confirmations == 3) {
            stageCompletedAt[id][stage] = block.timestamp.time();
            emit StageCompleted(id, stage, evidence, op);
        }
    }

    function _confirmations(DP23.Order memory o, uint8 prior) private view returns (uint8) {
        uint8 actor;
        if (o.terms.verification == DP23.VerificationType.NamedVerifier) {
            if (msg.sender != protocol.governance().rolesAt(o.policyVersion).verifier) revert Unauthorized();
            actor = 3;
        } else {
            actor = _party(o);
        }
        if (prior & actor != 0) revert Replayed();
        return prior | actor;
    }

    function processPerformanceTimeout(bytes32 id, bytes32 op) external atomic {
        DP23.Order memory o = _active(id);
        if (
            !_expiredPerformance(id, o) || performanceDisputedAt[id] != 0
                || performance[id] >= DP23.PerformanceState.Completed || _verified(id)
        ) revert InvalidState();
        protocol.useOperation(op);
        performanceDisputedAt[id] = block.timestamp.time();
        emit TimeoutProcessed(id, 1, op);
    }

    function recordLateEvidence(bytes32 id, bytes32 evidence, bytes32 op) external atomic {
        DP23.Order memory o = _active(id);
        if (!protocol.governance().isGiver(id, msg.sender)) revert Unauthorized();
        if (evidence == 0 || !_expiredPerformance(id, o)) revert Deadline();
        protocol.useOperation(op);
        if (performance[id] < DP23.PerformanceState.Completed && !_verified(id) && performanceDisputedAt[id] == 0) {
            performanceDisputedAt[id] = block.timestamp.time();
        }
        emit PerformanceReported(id, 0, 0, evidence, op);
    }

    function raisePerformanceDispute(bytes32 id, bytes32 evidence, bytes32 op) external atomic {
        DP23.Order memory o = _active(id);
        _party(o);
        if (evidence == 0 || performance[id] == DP23.PerformanceState.Terminated || performanceDisputedAt[id] != 0) {
            revert InvalidState();
        }
        protocol.useOperation(op);
        performanceDisputedAt[id] = block.timestamp.time();
        emit DisputeRaised(id, evidence, msg.sender, op);
    }

    function assentClosure(bytes32 id, bool terminate, bytes32 evidence, bytes32 op) external atomic {
        DP23.Order memory o = _active(id);
        if (evidence == 0) revert InvalidInput();
        uint8 actor = msg.sender == protocol.governance().rolesAt(o.policyVersion).verifier ? 4 : _party(o);
        bytes32 digest = _closureDigest(id, o, terminate, evidence);
        if (closureAssents[digest] & actor != 0) revert Replayed();
        protocol.useOperation(op);
        closureAssents[digest] |= actor;
        emit ClosureAssented(id, digest, msg.sender, op);
    }

    function closePrice(bytes32 id, bytes32 evidence, bytes32 op) external atomic {
        DP23.Order memory o = _active(id);
        if (
            o.priceState == DP23.PriceState.Closed || protocol.settlement().Q(id) != 0
                || protocol.settlement().pendingReviewInvoices(id) != 0
        ) revert InvalidState();
        if (o.K != 0) {
            bool performed = _verified(id) || performance[id] >= DP23.PerformanceState.Completed;
            bool cleanPrepayment = o.terms.payment == DP23.PaymentOrder.PayFirst && o.terms.earlyTermination
                && startedStages[id] == 0 && o.priceAllocated == 0;
            if (!performed && !cleanPrepayment) revert InvalidState();
            uint8 consents = closureAssents[_closureDigest(id, o, false, evidence)];
            if (
                consents & 3 != 3
                    && (consents & 4 == 0 || (!o.terms.earlyTermination && protocol.settlement().finalIntent(id) == 0))
            ) {
                revert Unauthorized();
            }
            if (performanceDisputedAt[id] != 0) revert InvalidState();
        }
        protocol.useOperation(op);
        protocol.settlement().clearInvoiceReview(id);
        protocol.releasePrice(id, 0, o.K, true, op);
        emit PriceClosed(id, o.K, op);
    }

    function completePerformance(bytes32 id, bytes32 op) external atomic {
        _active(id);
        if (!_verified(id) || performanceDisputedAt[id] != 0 || performance[id] >= DP23.PerformanceState.Completed) {
            revert InvalidState();
        }
        protocol.useOperation(op);
        performance[id] = DP23.PerformanceState.Completed;
        emit PerformanceChanged(id, DP23.PerformanceState.Completed, 0, op);
    }

    function terminatePerformance(bytes32 id, bytes32 evidence, bytes32 op) external atomic {
        DP23.Order memory o = _active(id);
        if (evidence == 0 || performance[id] >= DP23.PerformanceState.Completed) revert InvalidState();
        uint8 consents = closureAssents[_closureDigest(id, o, true, evidence)];
        uint64 dispute = performanceDisputedAt[id];
        if (dispute != 0) _resolver(o, dispute);
        else if (consents & 3 != 3 && (consents & 4 == 0 || !o.terms.earlyTermination)) revert Unauthorized();
        protocol.useOperation(op);
        performance[id] = DP23.PerformanceState.Terminated;
        emit PerformanceChanged(id, DP23.PerformanceState.Terminated, evidence, op);
    }

    function clearResolvedPerformanceDispute(bytes32 id, bytes32 evidence, bytes32 op) external atomic {
        DP23.Order memory o = _active(id);
        uint64 dispute = performanceDisputedAt[id];
        if (dispute == 0 || evidence == 0 || o.K != 0) revert InvalidState();
        _resolver(o, dispute);
        protocol.useOperation(op);
        delete performanceDisputedAt[id];
        emit PerformanceDisputeResolved(id, evidence, op);
    }

    function closeOrder(bytes32 id, bytes32 op) external atomic {
        _active(id);
        if (
            performance[id] < DP23.PerformanceState.Completed || protocol.settlement().Q(id) != 0
                || protocol.settlement().pendingReviewInvoices(id) != 0 || performanceDisputedAt[id] != 0
                || protocol.settlement().lateInvoiceReview(id)
        ) revert InvalidState();
        protocol.useOperation(op);
        protocol.closeFromSettlement(id);
        emit OrderClosed(id, op);
    }

    function _verified(bytes32 id) private view returns (bool) {
        uint256 count = protocol.stageCount(id);
        if (count == 0) {
            return stageCompletedAt[id][0] != 0
                || (protocol.getOrder(id).terms.dates.acceptBy != 0 && verifiedStages[id] == 1);
        }
        return stageCompletedAt[id][uint8(count - 1)] != 0;
    }

    function _expiredPerformance(bytes32 id, DP23.Order memory o) private view returns (bool) {
        if (o.terms.dates.acceptBy != 0) return block.timestamp >= o.terms.dates.performBy;
        return protocol.timeline().timedPerformanceExpired(id);
    }

    function _closureDigest(bytes32 id, DP23.Order memory o, bool terminate, bytes32 evidence)
        private
        view
        returns (bytes32)
    {
        return keccak256(
            abi.encode(address(protocol), id, o.digest, terminate, evidence, o.K, protocol.settlement().Q(id))
        );
    }

    function _stage(bytes32 id, DP23.Order memory o, uint8 index)
        private
        view
        returns (uint64 performBy, uint64 invoiceBy, uint256 cap, bytes32 exchange)
    {
        if (o.terms.payment == DP23.PaymentOrder.Milestone || o.terms.payment == DP23.PaymentOrder.AtomicExchange) {
            if (index >= protocol.stageCount(id)) revert InvalidInput();
            DP23.StageTerms memory plan = protocol.getStage(id, index);
            performBy =
                o.terms.dates.acceptBy != 0 ? plan.performBy : protocol.timeline().performanceDeadline(id, index);
            return (performBy, plan.invoiceBy, plan.cap, plan.exchangeId);
        }
        if (index != 0) revert InvalidInput();
        performBy =
            o.terms.dates.acceptBy != 0 ? o.terms.dates.performBy : protocol.timeline().performanceDeadline(id, 0);
        return (performBy, o.terms.dates.invoiceBy, o.authorizedPrice, 0);
    }

    function raiseSecurityDispute(bytes32, bytes32, bytes32) external {
        _runFixedActions(actions);
    }

    function attestSecurityRelease(bytes32, uint256, bytes32, bytes32) external {
        _runFixedActions(actions);
    }

    function releaseSellerSecurity(bytes32, uint256, bytes32, bytes32) external {
        _runFixedActions(actions);
    }

    function resolveSellerSecurity(bytes32, uint256, uint256, bytes32, bytes32) external {
        _runFixedActions(actions);
    }
}

contract DPPerformanceFactoryV23 {
    address public immutable actions = address(new DPPerformanceSecurityV23());

    function deploy(DPProtocolV23 protocol) external returns (DPPerformanceV23) {
        return new DPPerformanceV23(protocol, actions);
    }
}

/// @notice A single pending price revision per Active order. Old invoices and lots retain their identities.
contract DPAmendmentV23 {
    event AmendmentProposed(
        bytes32 indexed id,
        bytes32 indexed digest,
        uint256 baseRevision,
        bytes32 baseDigest,
        uint256 newPrice,
        uint64 deadline,
        bytes32 operationId
    );
    event AmendmentAccepted(bytes32 indexed id, bytes32 indexed digest, address buyerOrSeller, bytes32 operationId);
    event AmendmentFunded(bytes32 indexed id, bytes32 indexed digest, uint256 addedEscrow, bytes32 operationId);
    event AmendmentFinished(bytes32 indexed id, bytes32 indexed digest, bool applied, bytes32 operationId);

    struct Proposal {
        bytes32 digest;
        bytes32 baseDigest;
        uint256 baseRevision;
        uint256 grant;
        uint256 chainId;
        uint256 newPrice;
        uint256 extraEscrow;
        uint64 deadline;
        bool accepted;
    }

    DPProtocolV23 public immutable protocol;
    bool private entered;
    mapping(bytes32 => Proposal) private proposed;
    mapping(bytes32 => uint256) public nonce;

    constructor(DPProtocolV23 protocol_) {
        protocol = protocol_;
    }

    modifier atomic() {
        if (entered || protocol.externalMutationBlocked()) revert Reentrancy();
        entered = true;
        _;
        entered = false;
    }

    function pendingDigest(bytes32 id) external view returns (bytes32) {
        return proposed[id].digest;
    }

    function getAmendment(bytes32 id) external view returns (Proposal memory) {
        return proposed[id];
    }

    function proposeAmendment(
        bytes32 id,
        uint256 baseRevision,
        bytes32 baseDigest,
        uint256 newPrice,
        bytes32 termsHash,
        uint64 deadline,
        bytes32 op
    ) external atomic returns (bytes32 digest) {
        DPGovernanceV23 gov = protocol.governance();
        uint256 grant = gov.mandateVersion();
        if (msg.sender != gov.agentAt(grant) && msg.sender != gov.controller()) revert Unauthorized();
        DP23.Order memory o = protocol.getOrder(id);
        _checkClear(id);
        if (baseRevision != o.revision || baseDigest != o.digest) revert StaleTerms();
        if (
            !o.everActive || o.status == DP23.OrderStatus.Closed || o.priceState == DP23.PriceState.Closed
                || protocol.stageCount(id) != 0 || proposed[id].digest != 0 || newPrice == 0
                || newPrice == o.K + o.priceAllocated || termsHash == 0
                || (newPrice > o.K + o.priceAllocated && o.terms.priceType == DP23.PriceType.Fixed)
        ) revert InvalidInput();
        _grantPermissions(o, gov);
        uint256 grantEnd = gov.getPolicy(grant).validUntil;
        uint64 performBy = o.terms.dates.performBy;
        if (o.terms.dates.acceptBy == 0 && o.terms.payment != DP23.PaymentOrder.PayFirst) {
            performBy = protocol.timeline().performanceDeadline(id, 0);
        }
        if (!gov.validVersion(grant) || block.timestamp >= deadline || deadline > grantEnd || deadline > performBy) {
            revert Deadline();
        }
        protocol.useOperation(op);
        digest = keccak256(
            abi.encode(
                block.chainid,
                address(protocol),
                protocol.principalId(),
                id,
                ++nonce[id],
                baseRevision,
                baseDigest,
                grant,
                gov.policyDigest(grant),
                newPrice,
                termsHash,
                deadline
            )
        );
        proposed[id] = Proposal(digest, baseDigest, baseRevision, grant, block.chainid, newPrice, 0, deadline, false);
        emit AmendmentProposed(id, digest, baseRevision, baseDigest, newPrice, deadline, op);
    }

    function acceptAmendment(bytes32 id, bytes32 digest, bytes32 op) external atomic {
        Proposal storage p = proposed[id];
        DP23.Order memory o = _valid(id, p, digest);
        if (msg.sender != o.terms.counterparty) revert Unauthorized();
        if (p.accepted) revert Replayed();
        protocol.useOperation(op);
        p.accepted = true;
        emit AmendmentAccepted(id, digest, msg.sender, op);
    }

    function depositAmendmentEscrow(bytes32 id, bytes32 digest, bytes32 op) external payable atomic {
        Proposal storage p = proposed[id];
        DP23.Order memory o = _valid(id, p, digest);
        if (msg.sender != o.terms.counterparty) revert Unauthorized();
        uint256 currentPrice = o.K + o.priceAllocated;
        if (
            !p.accepted || o.terms.direction != DP23.Direction.Sell || p.newPrice <= currentPrice
                || p.extraEscrow > p.newPrice - currentPrice || msg.value == 0
                || msg.value > p.newPrice - currentPrice - p.extraEscrow
        ) revert Capacity();
        protocol.useOperation(op);
        p.extraEscrow += msg.value;
        protocol.depositAmendmentFunds{value: msg.value}(op);
        emit AmendmentFunded(id, digest, msg.value, op);
    }

    function applyAmendment(bytes32 id, bytes32 digest, bytes32 op) external atomic {
        _apply(id, digest, false, op);
    }

    function approveAndApplyAmendment(bytes32 id, bytes32 digest, bytes32 op) external atomic {
        if (msg.sender != protocol.controller()) revert Unauthorized();
        _apply(id, digest, true, op);
    }

    function expireAmendment(bytes32 id, bytes32 digest, bytes32 op) external atomic {
        Proposal memory p = proposed[id];
        DP23.Order memory o = protocol.getOrder(id);
        if (digest == 0 || digest != p.digest) revert StaleTerms();
        if (
            block.timestamp < p.deadline && protocol.governance().validVersion(p.grant) && o.digest == p.baseDigest
                && p.chainId == block.chainid && o.priceState == DP23.PriceState.Open
        ) {
            revert Deadline();
        }
        _finishRefund(id, p, op);
    }

    function withdrawAmendment(bytes32 id, bytes32 digest, bytes32 op) external atomic {
        Proposal memory p = proposed[id];
        DP23.Order memory o = protocol.getOrder(id);
        if (msg.sender != protocol.controller() && msg.sender != o.terms.counterparty) revert Unauthorized();
        if (digest == 0 || digest != p.digest) revert StaleTerms();
        _finishRefund(id, p, op);
    }

    function _finishRefund(bytes32 id, Proposal memory p, bytes32 op) private {
        _checkClear(id);
        protocol.useOperation(op);
        delete proposed[id];
        if (p.extraEscrow != 0) protocol.refundAmendmentFunds(id, p.baseRevision + 1, p.extraEscrow, op);
        emit AmendmentFinished(id, p.digest, false, op);
    }

    function _apply(bytes32 id, bytes32 digest, bool explicit, bytes32 op) private {
        Proposal storage p = proposed[id];
        DP23.Order memory o = _valid(id, p, digest);
        if (!p.accepted) revert InvalidState();
        if (!explicit) {
            DP23.Rule memory rule = protocol.governance().ruleAt(p.grant, uint8(o.terms.direction));
            uint256 maxPriceOrSecurity = p.newPrice > o.terms.security ? p.newPrice : o.terms.security;
            if (
                p.newPrice < o.K + o.priceAllocated
                    || DP23.kind(rule, maxPriceOrSecurity, o.terms.declaredConflict, o.terms.purpose, false)
                        != DP23.AuthorizationKind.Immediate
            ) revert Unauthorized();
        }
        uint256 currentPrice = o.K + o.priceAllocated;
        uint256 necessaryEscrow =
            p.newPrice > currentPrice && o.terms.direction == DP23.Direction.Sell ? p.newPrice - currentPrice : 0;
        if (p.extraEscrow != necessaryEscrow || currentPrice == p.newPrice) revert Capacity();
        protocol.useOperation(op);
        protocol.applyPriceRevision(id, digest, p.newPrice, p.extraEscrow, op);
        delete proposed[id];
        emit AmendmentFinished(id, digest, true, op);
    }

    function _valid(bytes32 id, Proposal storage p, bytes32 digest) private view returns (DP23.Order memory o) {
        _checkClear(id);
        o = protocol.getOrder(id);
        if (
            digest == 0 || p.digest != digest || p.baseRevision != o.revision || p.baseDigest != o.digest
                || p.chainId != block.chainid || !protocol.governance().validVersion(p.grant)
        ) revert StaleTerms();
        if (block.timestamp >= p.deadline) revert Deadline();
        _grantPermissions(o, protocol.governance());
    }

    function _grantPermissions(DP23.Order memory o, DPGovernanceV23 gov) private view {
        if (protocol.isHeld(DP23.HoldScope.NewBusiness, 0)) revert Held();
        DP23.Terms memory t = o.terms;
        uint16 required = (uint16(1) << uint8(t.direction)) | (uint16(1) << (2 + uint8(t.priceType)))
            | (uint16(1) << (4 + uint8(t.payment))) | (uint16(1) << (8 + uint8(t.revenue)));
        if (
            !gov.merchantAllowed(t.counterparty) || !gov.purposeAllowed(t.purpose)
                || gov.getPolicy(gov.mandateVersion()).limits.allowedOptions & required != required
        ) revert Unauthorized();
    }

    function _checkClear(bytes32 id) private view {
        if (protocol.isHeld(DP23.HoldScope.Order, id)) revert Held();
    }
}

contract DPPriceActionsV23 is DPProtocolStorageV23 {
    event SecurityChanged(
        bytes32 indexed id, uint256 remaining, uint256 awarded, uint256 released, bytes32 operationId
    );

    modifier atomic() {
        if (entered || DPProtocolV23(address(this)).vault().entered()) revert Reentrancy();
        entered = true;
        _;
        entered = false;
    }

    function depositAmendmentFunds(bytes32 op) external payable atomic {
        if (msg.sender != address(DPProtocolV23(address(this)).amendments())) revert Unauthorized();
        DPProtocolV23(address(this)).vault().receiveEscrow{value: msg.value}();
        DPProtocolV23(address(this)).vault().checkpoint(op);
    }

    function refundAmendmentFunds(bytes32 id, uint256 revision, uint256 amount, bytes32 op) external atomic {
        if (msg.sender != address(DPProtocolV23(address(this)).amendments())) revert Unauthorized();
        if (DPProtocolV23(address(this)).isHeld(DP23.HoldScope.Order, id)) revert Held();
        DPProtocolV23(address(this)).vault().refundEscrow(id, revision, orders[id].terms.counterparty, amount);
        DPProtocolV23(address(this)).vault().checkpoint(op);
    }

    function applyPriceRevision(bytes32 id, bytes32 newDigest, uint256 newPrice, uint256 addedEscrow, bytes32 op)
        external
        atomic
    {
        DPProtocolV23 protocol = DPProtocolV23(address(this));
        if (msg.sender != address(protocol.amendments())) revert Unauthorized();
        DP23.Order storage o = orders[id];
        if (protocol.isHeld(DP23.HoldScope.Order, id)) revert Held();
        if (protocol.performanceModule().performanceDisputedAt(id) != 0) revert InvalidState();
        if (
            o.priceState != DP23.PriceState.Open
                || newPrice < o.priceAllocated + DPProtocolV23(address(this)).settlement().Q(id)
        ) revert Capacity();
        uint256 oldPrice = o.priceAllocated + o.K;
        if (newPrice > oldPrice) {
            uint256 increase = newPrice - oldPrice;
            DPProtocolV23(address(this)).vault()
                .chargeRevision(o.terms.direction == DP23.Direction.Buy, o.authorizedPrice + increase, increase);
            o.escrow += addedEscrow;
            o.K += increase;
            o.authorizedPrice += increase;
        } else {
            _releaseActivePrice(id, o, oldPrice - newPrice);
        }
        o.terms.price = newPrice;
        o.digest = newDigest;
        ++o.revision;
        _checkOrder(o);
        DPProtocolV23(address(this)).vault().checkpoint(op);
    }

    function applySecurityResolution(bytes32 id, uint256 award, uint256 released, bytes32 op) external atomic {
        if (msg.sender != address(DPProtocolV23(address(this)).performanceModule())) revert Unauthorized();
        DP23.Order storage o = orders[id];
        if (DPProtocolV23(address(this)).isHeld(DP23.HoldScope.Order, id)) revert Held();
        if (o.securityState != DP23.SecurityState.Open) revert InvalidState();
        o.security -= award + released;
        if (o.security == 0) o.securityState = DP23.SecurityState.Closed;
        DPProtocolV23(address(this)).vault()
            .resolveSellerSecurity(id, o.revision, o.terms.counterparty, award, released);
        DPProtocolV23(address(this)).vault().checkpoint(op);
        emit SecurityChanged(id, o.security, award, released, op);
    }

    function _releaseActivePrice(bytes32 id, DP23.Order storage o, uint256 amount) private {
        o.K -= amount;
        o.priceReleased += amount;
        if (o.terms.direction == DP23.Direction.Buy) {
            DPProtocolV23(address(this)).vault().releaseBuy(amount);
        } else {
            o.escrow -= amount;
            DPProtocolV23(address(this)).vault().refundEscrow(id, o.revision, o.terms.counterparty, amount);
        }
    }

    function _checkOrder(DP23.Order storage o) private view {
        assert(o.K == o.authorizedPrice - o.priceAllocated - o.priceReleased);
        if (o.terms.direction == DP23.Direction.Sell) assert(o.K == o.escrow);
    }
}

contract DPAmendmentFactoryV23 {
    address public immutable priceActions = address(new DPPriceActionsV23());

    function deploy(DPProtocolV23 protocol) external returns (DPAmendmentV23) {
        return new DPAmendmentV23(protocol);
    }
}

/// @notice Immutable schedules and event-anchored clocks for one protocol deployment.
contract DPTimelineV23 {
    using DP23 for uint256;

    // All values are seconds except the optional absolute latest timestamps.
    struct Schedule {
        uint64 acceptance;
        uint64 request;
        uint64 activationApproval;
        uint64 activationObjection;
        uint64 activationExecution;
        uint64 review;
        uint64 performance;
        uint64 invoice;
        uint64 settlementApproval;
        uint64 settlementObjection;
        uint64 settlementExecution;
        uint64 exchangeExecution;
        uint64 warranty;
        uint64 latestActivation;
        uint64 latestPerformance;
        uint64 latestInvoice;
        uint64 latestSettlement;
        uint64 latestExchange;
    }

    struct InvoiceClock {
        bytes32 orderId;
        uint64 submittedAt;
        uint64 approvalBy;
        uint64 approvedAt;
        uint64 noticeAt;
        uint64 buyerConfirmedAt;
        uint8 stage;
        bool explicitRequired;
        bool exchange;
    }

    event ScheduleRegistered(bytes32 indexed termsHash, bytes32 indexed agreementHash);

    DPProtocolV23 public immutable protocol;
    bool public immutable legacyCalendarAllowed;
    mapping(bytes32 => Schedule) private schedules;
    mapping(bytes32 => uint64) public proposedAt;
    mapping(bytes32 => uint64) public acceptedAt;
    mapping(bytes32 => uint64) public activatedAt;

    error InfeasibleWindow();

    constructor(DPProtocolV23 protocol_, bool legacyCalendarAllowed_) {
        protocol = protocol_;
        legacyCalendarAllowed = legacyCalendarAllowed_;
    }

    modifier onlyProtocol() {
        if (msg.sender != address(protocol)) revert Unauthorized();
        _;
    }

    function registerSchedule(bytes32 agreementHash, Schedule calldata schedule) external returns (bytes32 hash) {
        if (agreementHash == 0 || schedule.acceptance == 0) revert InvalidInput();
        hash = keccak256(abi.encode(agreementHash, schedule));
        if (schedules[hash].acceptance != 0) revert Replayed();
        schedules[hash] = schedule;
        emit ScheduleRegistered(hash, agreementHash);
    }

    function getSchedule(bytes32 termsHash) external view returns (Schedule memory) {
        return schedules[termsHash];
    }

    function noteProposal(bytes32 id) external onlyProtocol {
        proposedAt[id] = block.timestamp.time();
    }

    function noteAcceptance(bytes32 id) external onlyProtocol {
        acceptedAt[id] = block.timestamp.time();
    }

    function noteActivation(bytes32 id) external onlyProtocol {
        DP23.Order memory o = protocol.getOrder(id);
        if (!_canActivate(id, o, block.timestamp)) revert InfeasibleWindow();
        activatedAt[id] = block.timestamp.time();
    }

    function validateTerms(DP23.Terms calldata t, DP23.StageTerms[] calldata plan, uint64 maxProposalWait)
        external
        view
    {
        DP23.Deadlines calldata d = t.dates;
        bool exchange = t.payment == DP23.PaymentOrder.AtomicExchange;
        bool staged = exchange || t.payment == DP23.PaymentOrder.Milestone;
        if ((staged && (plan.length == 0 || plan.length > 16)) || (!staged && plan.length != 0)) revert InvalidInput();
        if (d.acceptBy != 0) {
            if (!legacyCalendarAllowed) revert InvalidInput();
            if (
                d.acceptBy <= block.timestamp || d.acceptBy > block.timestamp + maxProposalWait
                    || d.approveBy <= block.timestamp || d.activateBy <= block.timestamp
                    || d.performBy <= block.timestamp || d.invoiceBy <= block.timestamp
                    || (t.security != 0 && d.warrantyUntil < d.performBy)
                    || (d.settleBy == 0) == (d.relativeSettlement == 0) || (d.settleBy != 0 && d.invoiceBy > d.settleBy)
                    || ((t.payment == DP23.PaymentOrder.PerformFirst || t.payment == DP23.PaymentOrder.Milestone)
                        && d.performBy > d.invoiceBy)
            ) revert Deadline();
        } else {
            Schedule storage config = schedules[t.termsHash];
            if (
                keccak256(abi.encode(d)) != keccak256(abi.encode(DP23.Deadlines(0, 0, 0, 0, 0, 0, 0, 0, 0, 0)))
                    || config.acceptance == 0 || config.acceptance > maxProposalWait || config.request == 0
                    || config.activationApproval == 0 || config.activationExecution == 0 || config.performance == 0
                    || config.invoice == 0 || config.settlementApproval == 0 || config.settlementExecution == 0
                    || (exchange && config.exchangeExecution == 0) || (t.security != 0 && config.warranty == 0)
            ) revert InvalidInput();
            _requireFeasible(block.timestamp, config.activationExecution, config.latestActivation);
            uint64 first = !staged || plan[0].performBy == 0 ? config.performance : plan[0].performBy;
            _requireFeasible(block.timestamp, first, config.latestPerformance);
            _requireFeasible(block.timestamp, config.invoice, config.latestInvoice);
            if (exchange) {
                if (config.exchangeExecution > first) revert InfeasibleWindow();
                _requireFeasible(block.timestamp, config.exchangeExecution, config.latestExchange);
            } else {
                _requireFeasible(block.timestamp, config.settlementExecution, config.latestSettlement);
            }
        }
        uint256 total;
        for (uint256 i; i < plan.length; ++i) {
            DP23.StageTerms calldata stage = plan[i];
            if (
                stage.cap == 0 || (exchange != (stage.exchangeId != bytes32(0)))
                    || (d.acceptBy != 0
                        && (stage.performBy <= block.timestamp
                            || stage.performBy > d.performBy
                            || stage.invoiceBy <= block.timestamp
                            || stage.invoiceBy > d.invoiceBy
                            || (!exchange && stage.performBy > stage.invoiceBy)))
            ) revert InvalidInput();
            if (exchange && d.acceptBy == 0) {
                Schedule storage config = schedules[t.termsHash];
                uint64 duration = stage.performBy == 0 ? config.performance : stage.performBy;
                if (duration < config.exchangeExecution) revert InfeasibleWindow();
            }
            for (uint256 j; exchange && j < i; ++j) {
                if (stage.exchangeId == plan[j].exchangeId) revert InvalidInput();
            }
            total += stage.cap;
        }
        if (staged && total != t.price) revert InvalidInput();
    }

    function acceptanceDeadline(bytes32 id, bytes32 termsHash) public view returns (uint256) {
        Schedule storage s = schedules[termsHash];
        uint64 accepted = acceptedAt[id];
        return accepted == 0 ? uint256(proposedAt[id]) + s.acceptance : uint256(accepted) + s.request;
    }

    function activationTiming(bytes32 id) external view returns (DP23.ActivationTiming memory result) {
        DP23.Order memory o = protocol.getOrder(id);
        DPGovernanceV23 gov = protocol.governance();
        DP23.Policy memory p = gov.getPolicy(o.policyVersion);
        DP23.Rule memory rule = p.rules[uint8(o.terms.direction)];
        uint256 amount = o.terms.price > o.terms.security ? o.terms.price : o.terms.security;
        result.kind = DP23.kind(rule, amount, o.terms.declaredConflict, o.terms.purpose, false);
        uint256 requestBy = o.terms.dates.acceptBy;
        if (requestBy == 0) requestBy = acceptanceDeadline(id, o.terms.termsHash);
        if (block.timestamp >= requestBy) revert Deadline();
        uint256 latest = (block.timestamp + p.limits.maxPendingWait).min(p.validUntil);
        if (o.terms.dates.acceptBy != 0) return _legacyActivation(id, o.terms.dates, rule, result, latest);

        Schedule storage s = schedules[o.terms.termsHash];
        if (!_canActivate(id, o, block.timestamp)) revert InfeasibleWindow();
        if (s.latestActivation != 0) latest = latest.min(s.latestActivation);
        _requireFeasible(block.timestamp, s.activationExecution, latest.time());
        result.latest = latest.time();
        uint256 approval = block.timestamp + s.activationApproval;
        if (result.kind != DP23.AuthorizationKind.Immediate) {
            if (s.activationApproval > rule.maxWait) revert InfeasibleWindow();
            uint256 execution = s.activationExecution;
            if (result.kind == DP23.AuthorizationKind.OptOut) {
                if (s.activationObjection < rule.objectionWindow) revert InfeasibleWindow();
                execution += s.activationObjection;
            }
            if (approval + execution > latest) revert InfeasibleWindow();
        }
        result.approval = approval.time();
    }

    function _legacyActivation(
        bytes32 id,
        DP23.Deadlines memory d,
        DP23.Rule memory rule,
        DP23.ActivationTiming memory result,
        uint256 latest
    ) private view returns (DP23.ActivationTiming memory) {
        latest = latest.min(d.activateBy).min(d.performBy).min(d.invoiceBy);
        if (d.settleBy != 0) latest = latest.min(d.settleBy);
        uint256 count = protocol.stageCount(id);
        for (uint8 i; i < count; ++i) {
            DP23.StageTerms memory stage = protocol.getStage(id, i);
            latest = latest.min(stage.performBy).min(stage.invoiceBy);
        }
        if (block.timestamp >= latest) revert Deadline();
        result.latest = latest.time();
        uint256 approval = uint256(d.approveBy).min(block.timestamp + rule.maxWait).min(latest);
        if (result.kind == DP23.AuthorizationKind.OptOut) {
            if (
                block.timestamp >= d.objectionBy || d.objectionBy >= latest
                    || d.objectionBy > block.timestamp + rule.maxWait
            ) revert Deadline();
            result.objection = d.objectionBy;
            approval = approval.min(d.objectionBy);
        }
        if (
            result.kind != DP23.AuthorizationKind.Immediate
                && (block.timestamp >= approval
                    || (result.kind == DP23.AuthorizationKind.Explicit
                        && _referExplicit(rule)
                        && d.reviewUntil <= approval))
        ) revert Deadline();
        result.approval = approval.time();
        return result;
    }

    function noticeDeadline(bytes32 hash, uint64 approvalBy, uint64 latest)
        external
        view
        returns (uint64 objectionBy, uint64 executeBy)
    {
        Schedule storage s = schedules[hash];
        if (block.timestamp >= approvalBy) revert Deadline();
        objectionBy = (block.timestamp + s.activationObjection).time();
        executeBy = _requireFeasible(objectionBy, s.activationExecution, latest);
    }

    function approvalExecutionDeadline(bytes32 hash, uint64 latest) external view returns (uint64) {
        return _requireFeasible(block.timestamp, schedules[hash].activationExecution, latest);
    }

    function timedTimeout(bytes32 id, DP23.Order memory o, bool held, bool referExplicit)
        external
        view
        returns (uint8)
    {
        if (o.status != DP23.OrderStatus.PendingApproval) {
            if (block.timestamp < acceptanceDeadline(id, o.terms.termsHash)) revert Deadline();
        } else if (o.activationApprover != address(0)) {
            if (block.timestamp < o.latestActivationAt && _canActivate(id, o, block.timestamp)) revert Deadline();
        } else if (o.authorization == DP23.AuthorizationKind.OptOut && o.noticeAt != 0) {
            if (block.timestamp < o.objectionDeadline) revert Deadline();
            if (block.timestamp < o.latestActivationAt && _canActivate(id, o, block.timestamp) && !held) return 2;
        } else {
            if (block.timestamp < o.explicitDeadline) revert Deadline();
            if (
                o.authorization == DP23.AuthorizationKind.Explicit && referExplicit
                    && block.timestamp < reviewDeadline(o)
            ) return 1;
        }
        return 0;
    }

    function reviewDeadline(DP23.Order memory o) public view returns (uint256) {
        if (o.terms.dates.acceptBy != 0) return o.terms.dates.reviewUntil;
        return uint256(o.explicitDeadline) + schedules[o.terms.termsHash].review;
    }

    function performanceDeadline(bytes32 id, uint8 stage) external view returns (uint64) {
        return _performanceDeadline(id, protocol.getOrder(id), stage);
    }

    function _performanceDeadline(bytes32 id, DP23.Order memory o, uint8 stage) private view returns (uint64) {
        uint64 trigger = _stageTrigger(id, o, stage);
        Schedule storage s = schedules[o.terms.termsHash];
        uint64 duration = _stageDuration(id, stage, s.performance, true);
        if (trigger == 0 && stage == 0 && o.everActive && _ends(block.timestamp, duration, s.latestPerformance) == 1) {
            return 1;
        }
        return _ends(trigger, duration, s.latestPerformance);
    }

    function invoiceDeadline(bytes32 id, uint8 stage, bytes32 delivery) external view returns (uint64) {
        DP23.Order memory o = protocol.getOrder(id);
        if (o.terms.dates.acceptBy != 0) {
            return protocol.stageCount(id) == 0 ? o.terms.dates.invoiceBy : protocol.getStage(id, stage).invoiceBy;
        }
        uint64 trigger;
        if (o.terms.payment == DP23.PaymentOrder.PayFirst || o.terms.payment == DP23.PaymentOrder.AtomicExchange) {
            trigger = o.terms.payment == DP23.PaymentOrder.PayFirst ? activatedAt[id] : _stageTrigger(id, o, stage);
        } else {
            DPPerformanceV23 performance = protocol.performanceModule();
            if (delivery == 0) {
                trigger = performance.stageCompletedAt(id, stage);
            } else {
                DPPerformanceV23.Delivery memory verified = performance.getDelivery(delivery);
                if (verified.orderId != id || verified.stage != stage) revert InvalidInput();
                trigger = verified.confirmedAt;
            }
        }
        Schedule storage s = schedules[o.terms.termsHash];
        return _ends(trigger, _stageDuration(id, stage, s.invoice, false), s.latestInvoice);
    }

    function warrantyDeadline(bytes32 id, bytes32 termsHash) external view returns (uint64) {
        // The agreed anchor is authentication of the final stage, not a later administrative call.
        uint256 count = protocol.stageCount(id);
        uint64 trigger = protocol.performanceModule().stageCompletedAt(id, count == 0 ? 0 : uint8(count - 1));
        if (trigger == 0) return type(uint64).max;
        return (uint256(trigger) + schedules[termsHash].warranty).time();
    }

    function timedPerformanceExpired(bytes32 id) external view returns (bool) {
        DP23.Order memory o = protocol.getOrder(id);
        DPPerformanceV23 performance = protocol.performanceModule();
        uint256 count = protocol.stageCount(id);
        if (count == 0) count = 1;
        for (uint8 stage; stage < count; ++stage) {
            if (performance.stageCompletedAt(id, stage) != 0) continue;
            uint64 end = _performanceDeadline(id, o, stage);
            return end != 0 && block.timestamp >= end;
        }
        return false;
    }

    function _stageTrigger(bytes32 id, DP23.Order memory o, uint8 stage) private view returns (uint64) {
        if (stage != 0) return protocol.performanceModule().stageCompletedAt(id, stage - 1);
        if (o.terms.payment != DP23.PaymentOrder.PayFirst) return activatedAt[id];
        DPVaultV23 vault = protocol.vault();
        if (vault.receivedPrice(id) < o.authorizedPrice) return 0;
        return vault.lastReceiptAt(id);
    }

    function _stageDuration(bytes32 id, uint8 stage, uint64 defaultDuration, bool performance)
        private
        view
        returns (uint64)
    {
        if (protocol.stageCount(id) == 0) return defaultDuration;
        DP23.StageTerms memory selected = protocol.getStage(id, stage);
        uint64 duration = performance ? selected.performBy : selected.invoiceBy;
        return duration == 0 ? defaultDuration : duration;
    }

    function _canActivate(bytes32 id, DP23.Order memory o, uint256 at) private view returns (bool) {
        uint256 activation = at;
        Schedule storage s = schedules[o.terms.termsHash];
        uint64 performance = _stageDuration(id, 0, s.performance, true);
        uint64 invoice = _stageDuration(id, 0, s.invoice, false);
        if (_ends(at, performance, s.latestPerformance) <= 1 || _ends(at, invoice, s.latestInvoice) <= 1) return false;
        if (o.terms.payment == DP23.PaymentOrder.AtomicExchange) {
            DP23.Rule memory rule = protocol.governance().ruleAt(o.policyVersion, 2);
            uint256 amount = protocol.getStage(id, 0).cap;
            if (
                DP23.kind(rule, amount, o.terms.declaredConflict, o.terms.purpose, false)
                    == DP23.AuthorizationKind.OptOut
            ) {
                if (s.settlementObjection < rule.objectionWindow) return false;
                at += s.settlementObjection;
            }
            uint64 window = _ends(at, s.exchangeExecution, s.latestExchange);
            return window > 1 && window <= activation + performance;
        }
        return _ends(at, s.settlementExecution, s.latestSettlement) > 1;
    }

    function settlementApprovalDeadline(bytes32 id, uint64 maxWait, uint64 performBy) external view returns (uint64) {
        DP23.Terms memory terms = protocol.getOrder(id).terms;
        DP23.Deadlines memory d = terms.dates;
        if (d.acceptBy == 0) {
            uint64 approval = schedules[terms.termsHash].settlementApproval;
            if (approval > maxWait) revert InfeasibleWindow();
            return (block.timestamp + approval).time();
        }
        uint256 deadline =
            (block.timestamp + maxWait).min(d.settleBy == 0 ? block.timestamp + d.relativeSettlement : d.settleBy);
        if (terms.payment == DP23.PaymentOrder.PayFirst || terms.payment == DP23.PaymentOrder.AtomicExchange) {
            deadline = deadline.min(performBy);
        }
        return deadline.time();
    }

    function validateSettlementNotice(InvoiceClock memory c) external view {
        (DP23.Order memory o, DP23.Rule memory rule) = _settlementTerms(c.orderId);
        if (o.terms.dates.acceptBy != 0) {
            if (block.timestamp + rule.objectionWindow > c.approvalBy) revert Deadline();
            if (c.exchange && c.approvalBy >= _exchangeCap(o, c)) revert InfeasibleWindow();
            return;
        }
        Schedule storage s = schedules[o.terms.termsHash];
        if (s.settlementObjection < rule.objectionWindow) revert InfeasibleWindow();
        uint256 ready = block.timestamp + s.settlementObjection;
        _requireFeasible(
            ready,
            c.exchange ? s.exchangeExecution : s.settlementExecution,
            c.exchange ? _exchangeCap(o, c) : s.latestSettlement
        );
    }

    function validateSettlementOffer(InvoiceClock memory c) external view {
        (DP23.Order memory o, DP23.Rule memory rule) = _settlementTerms(c.orderId);
        uint64 cap = c.exchange ? _exchangeCap(o, c) : schedules[o.terms.termsHash].latestSettlement;
        if (o.terms.dates.acceptBy != 0) {
            if (c.exchange && rule.optOutEnabled && !c.explicitRequired && c.approvalBy >= cap) {
                revert InfeasibleWindow();
            }
        } else {
            Schedule storage s = schedules[o.terms.termsHash];
            uint256 start = block.timestamp;
            if (rule.optOutEnabled && !c.explicitRequired) {
                if (s.settlementObjection < rule.objectionWindow) revert InfeasibleWindow();
                start += s.settlementObjection;
            }
            // cap == 0 denotes a stage whose contractual trigger has not occurred yet.
            if (c.exchange && cap == 0) revert InfeasibleWindow();
            _requireFeasible(start, c.exchange ? s.exchangeExecution : s.settlementExecution, cap);
        }
    }

    function settlementStatus(InvoiceClock memory c) external view returns (bool eligible, bool review) {
        (DP23.Order memory o, DP23.Rule memory rule) = _settlementTerms(c.orderId);
        uint256 trigger = c.approvedAt;
        if (o.terms.dates.acceptBy != 0) {
            eligible = (!o.terms.buyerConfirmationRequired || c.buyerConfirmedAt != 0)
                && (trigger != 0
                    || (!c.explicitRequired
                        && (!rule.optOutEnabled || (c.noticeAt != 0 && block.timestamp >= c.approvalBy))));
            return (eligible, block.timestamp >= c.approvalBy);
        }

        Schedule storage s = schedules[o.terms.termsHash];
        if (!c.explicitRequired) {
            if (!rule.optOutEnabled) {
                trigger = c.submittedAt;
            } else if (c.noticeAt != 0) {
                uint256 silence = uint256(c.noticeAt) + s.settlementObjection;
                if (trigger == 0 || silence < trigger) trigger = silence;
            }
        }
        if (trigger == 0 || (o.terms.buyerConfirmationRequired && c.buyerConfirmedAt == 0)) {
            return (false, block.timestamp >= c.approvalBy && block.timestamp >= trigger);
        }
        if (c.buyerConfirmedAt > trigger) trigger = c.buyerConfirmedAt;
        uint64 end = _ends(
            trigger,
            c.exchange ? s.exchangeExecution : s.settlementExecution,
            c.exchange ? _exchangeCap(o, c) : s.latestSettlement
        );
        if (block.timestamp < trigger) return (false, false);
        return (block.timestamp < end, block.timestamp >= end);
    }

    function _settlementTerms(bytes32 id) private view returns (DP23.Order memory o, DP23.Rule memory rule) {
        o = protocol.getOrder(id);
        rule = protocol.governance().ruleAt(o.policyVersion, 2);
    }

    function _exchangeCap(DP23.Order memory o, InvoiceClock memory c) private view returns (uint64) {
        if (o.terms.dates.acceptBy != 0) return protocol.getStage(c.orderId, c.stage).performBy;
        uint64 performance = _performanceDeadline(c.orderId, o, c.stage);
        uint64 cap = schedules[o.terms.termsHash].latestExchange;
        return cap == 0 || performance < cap ? performance : cap;
    }

    function _referExplicit(DP23.Rule memory rule) private pure returns (bool) {
        return (rule.mode == DP23.ApprovalPolicy.Conditional ? rule.explicitTimeout : rule.timeout)
            == DP23.TimeoutPolicy.ReferToReviewer;
    }

    // 0 means the contractual trigger has not occurred; 1 means the agreed period cannot fit.
    function _ends(uint256 trigger, uint64 duration, uint64 cap) private pure returns (uint64) {
        if (trigger == 0) return 0;
        uint256 end = trigger + duration;
        if ((cap != 0 && end > cap) || end > type(uint64).max) return 1;
        return uint64(end);
    }

    function _requireFeasible(uint256 trigger, uint64 duration, uint64 cap) private pure returns (uint64 end) {
        end = _ends(trigger, duration, cap);
        if (end <= 1) revert InfeasibleWindow();
    }
}

contract DPTimelineFactoryV23 {
    bool public immutable legacyCalendarAllowed;

    constructor(bool legacyCalendarAllowed_) {
        legacyCalendarAllowed = legacyCalendarAllowed_;
    }

    function deploy(DPProtocolV23 protocol) external returns (DPTimelineV23) {
        return new DPTimelineV23(protocol, legacyCalendarAllowed);
    }
}
