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
    enum Mode { M0, M1a, M1b, M2, M3, M4 }
    enum Direction { Buy, Sell }
    enum ApprovalPolicy { None, Conditional, Required }
    enum TimeoutPolicy { RejectOrExpire, AutoAuthorize, ReferToReviewer }
    enum PriceType { Fixed, CappedEstimate }
    enum PaymentOrder { PayFirst, PerformFirst, AtomicExchange, Milestone }
    enum OrderStatus {
        None, Proposed, Accepted, PendingApproval, PreActivationReview, Active, InProgress,
        AwaitingSettlement, Disputed, Closed, Expired, Rejected
    }
    enum AuthorizationKind { Immediate, Explicit, OptOut }
    enum PriceState { Open, Closed }
    enum PerformanceState { NotPermitted, Permitted, InProgress, Completed, Terminated }
    enum SecurityState { NotApplicable, Open, Closed }
    enum InvoiceState { Open, Approved, Review, Disputed, Allocated, Cancelled }
    enum HoldScope { NewBusiness, Order, Invoice, CreditLot, FreeDP, FundingVault }
    enum CreditKind { BuyPrice, SellerRevenue, BuyerRefund, SellerSecurityAward }
    enum RevenueRoute { ReinvestDP, PrincipalCredit }
    enum VerificationType { NamedVerifier, MutualConfirmation, AtomicTestDelivery }
    enum FundingMode { Manual, Periodic, BalanceTriggered }
    enum Cap { Buy, SellPrice, SellSecurity, Lifetime, GrossEpoch, ExternalTotal, ExternalEpoch,
        IntoPoolTotal, IntoPoolEpoch, Balance, RevenueTotal, RevenueEpoch }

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
        if (rule.maxWait == 0 || rule.explicitTimeout == TimeoutPolicy.AutoAuthorize
            || autoAuthorize != rule.optOutEnabled
            || (autoAuthorize && (rule.mode == ApprovalPolicy.Required || rule.objectionWindow == 0
                || rule.objectionWindow >= rule.maxWait))) revert InvalidInput();
    }

    function kind(Rule memory rule, uint256 amount, bool conflict, bytes32 purpose, bool variance)
        internal pure returns (AuthorizationKind)
    {
        if (rule.mode == ApprovalPolicy.Required || (rule.mode == ApprovalPolicy.Conditional
            && (amount > rule.threshold || (conflict && rule.triggerConflict)
            || (rule.triggerPurpose != bytes32(0) && rule.triggerPurpose == purpose)
            || (variance && rule.triggerVariance)))) return AuthorizationKind.Explicit;
        return rule.optOutEnabled ? AuthorizationKind.OptOut : AuthorizationKind.Immediate;
    }
}

/// @notice Research protocol custody and admission. Use synthetic data in a local EVM.
contract DPProtocolV23 {
    using DP23 for uint256;

    event TermsProposed(bytes32 indexed orderId, uint256 indexed revision, bytes32 digest, uint256 version, bytes32 operationId);
    event TermsAccepted(bytes32 indexed orderId, bytes32 digest, address indexed counterparty, bytes32 operationId);
    event Reserved(bytes32 indexed orderId, bytes32 indexed operationId, uint256 exposure, uint256 cash,
        uint64 explicitDeadline, uint64 objectionDeadline, uint64 latestActivationAt);
    event ActivationApproved(bytes32 indexed orderId, bytes32 digest, address indexed approver, bytes32 operationId);
    event Activated(bytes32 indexed orderId, bytes32 indexed operationId, DP23.AuthorizationKind authorization);
    event Expired(bytes32 indexed orderId, bytes32 indexed operationId, DP23.OrderStatus status);
    event NoticeAttested(bytes32 indexed orderId, bytes32 digest, uint64 at, bytes32 evidence, bytes32 operationId);
    event PreActivationClaimRecorded(bytes32 indexed orderId, address indexed actor, bytes32 evidence, bytes32 operationId);
    DP23.Mode public immutable mode;
    bool public immutable protectedBacking;
    bytes32 public immutable principalId;
    DPGovernanceV23 public immutable governance;
    uint64 public immutable epochOrigin;
    uint64 public immutable epochDuration;
    uint256 public pendingOrders;
    uint256 public pendingExposure;
    uint256 public openProposals;
    DPVaultV23 public immutable vault;
    DPSettlementV23 public immutable settlement;

    mapping(bytes32 => DP23.Order) private orders;
    mapping(bytes32 => DP23.StageTerms[]) private stages;
    mapping(bytes32 => bool) public operationUsed;
    bool public entered;

    constructor(DP23.Mode mode_, bytes32 principalId_, address[3] memory authorities,
        uint64 delay, uint64 origin, uint64 duration, DPVaultFactoryV23 vaultFactory,
        DPSettlementFactoryV23 settlementFactory)
    {
        if (principalId_ == bytes32(0) || duration == 0 || origin > block.timestamp || delay == 0) revert InvalidInput();
        mode = mode_;
        protectedBacking = uint8(mode_) >= uint8(DP23.Mode.M2);
        principalId = principalId_;
        governance = new DPGovernanceV23(address(this), msg.sender, mode_, authorities, delay);
        epochOrigin = origin;
        epochDuration = duration;
        vault = vaultFactory.deploy(address(this), protectedBacking);
        settlement = settlementFactory.deploy(this);
        if (address(vault).code.length == 0 || address(vault.protocol()) != address(this)
            || address(settlement).code.length == 0 || address(settlement.protocol()) != address(this)) revert InvalidInput();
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
        external atomic returns (bytes32 digest)
    {
        (uint256 version, uint32 maxOpen) = governance.validateProposal(msg.sender, terms, plan);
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
        digest = keccak256(abi.encode(block.chainid, address(this), principalId, id, o.revision,
            terms, keccak256(abi.encode(plan)), version, governance.policyDigest(version)));
        o.digest = digest;
        for (uint256 i; i < plan.length; ++i) stages[id].push(plan[i]);
        ++openProposals;
        governance.noteParticipant(terms.counterparty);
        emit TermsProposed(id, 1, digest, version, op);
    }

    function acceptTerms(bytes32 id, bytes32 digest, bytes32 op) external atomic {
        DP23.Order storage o = orders[id];
        if (msg.sender != o.terms.counterparty) revert Unauthorized();
        _requireCurrent(o, digest);
        if (o.status != DP23.OrderStatus.Proposed || block.timestamp >= o.terms.dates.acceptBy) revert Deadline();
        _requireClear(id, true);
        _use(op);
        o.status = DP23.OrderStatus.Accepted;
        emit TermsAccepted(id, digest, msg.sender, op);
    }

    function prepare(bytes32 id, bytes32 digest, bytes32 op) external atomic {
        _use(op);
        _prepare(id, digest, op);
        vault.checkpoint(op);
    }

    function approveAndActivate(bytes32 id, bytes32 digest, bytes32 op) external atomic onlyController {
        DP23.Order storage o = orders[id];
        _requireCurrent(o, digest);
        if (o.status != DP23.OrderStatus.PendingApproval || block.timestamp >= o.explicitDeadline
            || block.timestamp >= o.latestActivationAt) revert Deadline();
        _requireClear(id, true);
        _use(op);
        o.activationApprover = msg.sender;
        _activate(id, o, op, DP23.AuthorizationKind.Explicit);
        vault.checkpoint(op);
        emit ActivationApproved(id, digest, msg.sender, op);
    }

    function attestActivationNotice(bytes32 id, bytes32 digest, bytes32 evidence, bytes32 op) external atomic {
        DP23.Order storage o = orders[id];
        if (msg.sender != governance.rolesAt(o.policyVersion).verifier) revert Unauthorized();
        _requireCurrent(o, digest);
        DP23.Rule memory r = governance.ruleAt(o.policyVersion, uint8(o.terms.direction));
        if (o.status != DP23.OrderStatus.PendingApproval || o.authorization != DP23.AuthorizationKind.OptOut
            || evidence == bytes32(0) || o.noticeAt != 0 || block.timestamp >= o.objectionDeadline
            || block.timestamp + r.objectionWindow > o.objectionDeadline) revert Deadline();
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
        if (o.digest != digest || (o.status != DP23.OrderStatus.Accepted
            && o.status != DP23.OrderStatus.PendingApproval && o.status != DP23.OrderStatus.PreActivationReview)) {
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
        if (msg.sender != governance.agentAt(o.policyVersion)) revert Unauthorized();
        if (o.terms.direction != DP23.Direction.Buy || o.terms.priceType != DP23.PriceType.Fixed
            || o.terms.payment != DP23.PaymentOrder.PayFirst
            || _activationKind(o) != DP23.AuthorizationKind.Immediate
            || _settlementKind(o, o.terms.price, false) != DP23.AuthorizationKind.Immediate) revert InvalidState();
        _use(op);
        _prepare(id, digest, op);
        _allocatePrice(id, bytes32(0), o.revision, o, o.K);
        o.priceState = DP23.PriceState.Closed;
        vault.checkpoint(op);
    }




    function epoch() public view returns (uint256) { return (block.timestamp - epochOrigin) / epochDuration; }
    function getOrder(bytes32 id) external view returns (DP23.Order memory) { return orders[id]; }
    function getStages(bytes32 id) external view returns (DP23.StageTerms[] memory) { return stages[id]; }

    function controller() public view returns (address) { return governance.controller(); }
    function mandateVersion() external view returns (uint256) { return governance.mandateVersion(); }
    function isHeld(DP23.HoldScope scope, bytes32 target) public view returns (bool) {
        return governance.isHeld(scope, target);
    }
    function remainingLimit(DP23.Cap key, uint256 used) external view returns (uint256) {
        return governance.remainingLimit(key, used);
    }
    function externalMutationBlocked() external view returns (bool) { return entered || vault.entered(); }
    function orderExists(bytes32 id) external view returns (bool) { return orders[id].status != DP23.OrderStatus.None; }

    function _prepare(bytes32 id, bytes32 digest, bytes32 op) private {
        DP23.Order storage o = orders[id];
        _requireCurrent(o, digest);
        if (o.status != DP23.OrderStatus.Accepted) revert InvalidState();
        _requireClear(id, true);
        (uint64 grantEnd, uint64 maxPendingWait, uint32 maxPending, uint256 maxExposure) =
            governance.pendingLimits(o.policyVersion);
        DP23.Deadlines storage d = o.terms.dates;
        uint256 latest = uint256(d.activateBy).min(block.timestamp + maxPendingWait).min(grantEnd)
            .min(d.performBy).min(d.invoiceBy);
        if (d.settleBy != 0) latest = latest.min(d.settleBy);
        DP23.StageTerms[] storage plan = stages[id];
        for (uint256 i; i < plan.length; ++i) latest = latest.min(plan[i].performBy).min(plan[i].invoiceBy);
        if (block.timestamp >= d.acceptBy || block.timestamp >= latest) revert Deadline();

        DP23.AuthorizationKind kind = _activationKind(o);
        o.authorization = kind;
        o.preparedAt = block.timestamp.time();
        o.latestActivationAt = latest.time();
        DP23.Rule memory rule = governance.ruleAt(o.policyVersion, uint8(o.terms.direction));
        uint256 explicitAt = uint256(d.approveBy).min(block.timestamp + rule.maxWait).min(latest);
        if (kind == DP23.AuthorizationKind.OptOut) {
            if (block.timestamp >= d.objectionBy || d.objectionBy >= latest
                || d.objectionBy > block.timestamp + rule.maxWait) revert Deadline();
            o.objectionDeadline = d.objectionBy;
            explicitAt = explicitAt.min(d.objectionBy);
        }
        o.explicitDeadline = explicitAt.time();
        if (kind != DP23.AuthorizationKind.Immediate && (block.timestamp >= explicitAt
            || (_explicitTimeout(rule) == DP23.TimeoutPolicy.ReferToReviewer && d.reviewUntil <= explicitAt))) {
            revert Deadline();
        }

        uint256 exposure = _exposure(o);
        uint256 reservedCash = _cashExposure(o);
        bool buy = o.terms.direction == DP23.Direction.Buy;
        if (!buy && o.escrow != o.terms.price) revert Capacity();
        _requireLimit(buy ? DP23.Cap.Buy : DP23.Cap.SellPrice, 0, o.terms.price);
        if (!buy) _requireLimit(DP23.Cap.SellSecurity, 0, exposure);
        vault.reserve(buy, exposure);
        if (!buy) o.security = exposure;
        o.K = o.terms.price;

        if (kind == DP23.AuthorizationKind.Immediate) {
            _activate(id, o, op, kind);
        } else {
            if (pendingOrders >= maxPending || exposure > maxExposure
                || pendingExposure > maxExposure - exposure) revert Capacity();
            ++pendingOrders;
            pendingExposure += exposure;
            o.status = DP23.OrderStatus.PendingApproval;
        }
        emit Reserved(id, op, exposure, reservedCash, o.explicitDeadline, o.objectionDeadline, o.latestActivationAt);
    }

    function _activate(bytes32 id, DP23.Order storage o, bytes32 op, DP23.AuthorizationKind used) private {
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
        DP23.OrderStatus status = o.status;
        if (o.everActive || status == DP23.OrderStatus.None || status >= DP23.OrderStatus.Expired) revert InvalidState();
        bool invalid = !_current(o);
        if (status == DP23.OrderStatus.PreActivationReview) {
            if (o.reviewWait && !invalid && block.timestamp < o.terms.dates.reviewUntil) revert Deadline();
            if (isHeld(DP23.HoldScope.Order, id)) revert Held();
        } else if (!invalid) {
            if (status != DP23.OrderStatus.PendingApproval) {
                if (block.timestamp < o.terms.dates.acceptBy) revert Deadline();
            } else if (o.authorization == DP23.AuthorizationKind.OptOut) {
                if (block.timestamp < o.objectionDeadline) revert Deadline();
                if (block.timestamp < o.latestActivationAt && o.noticeAt != 0
                    && !isHeld(DP23.HoldScope.Order, id)) {
                    if (!allowActivation) revert InvalidState();
                    _requireClear(id, true);
                    _activate(id, o, op, DP23.AuthorizationKind.OptOut);
                    return;
                }
            } else {
                if (block.timestamp < o.explicitDeadline) revert Deadline();
                DP23.Rule memory rule = governance.ruleAt(o.policyVersion, uint8(o.terms.direction));
                if (_explicitTimeout(rule) == DP23.TimeoutPolicy.ReferToReviewer
                    && block.timestamp < o.terms.dates.reviewUntil) {
                    _dispose(id, o, true, op);
                    return;
                }
            }
        }
        _dispose(id, o, false, op);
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



    function _activationKind(DP23.Order storage o) private view returns (DP23.AuthorizationKind) {
        return DP23.kind(governance.ruleAt(o.policyVersion, uint8(o.terms.direction)),
            o.terms.price > o.terms.security ? o.terms.price : o.terms.security, o.terms.declaredConflict,
            o.terms.purpose, false);
    }

    function _settlementKind(DP23.Order storage o, uint256 amount, bool variance)
        private view returns (DP23.AuthorizationKind)
    {
        return DP23.kind(governance.ruleAt(o.policyVersion, 2), amount,
            o.terms.declaredConflict, o.terms.purpose, variance);
    }

    function _explicitTimeout(DP23.Rule memory rule) private pure returns (DP23.TimeoutPolicy) {
        return rule.mode == DP23.ApprovalPolicy.Conditional ? rule.explicitTimeout : rule.timeout;
    }

    function _exposure(DP23.Order storage o) private view returns (uint256) {
        return o.terms.direction == DP23.Direction.Buy ? o.terms.price : o.terms.security;
    }

    function _cashExposure(DP23.Order storage o) private view returns (uint256) {
        return protectedBacking ? _exposure(o) : 0;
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

    function _requireLimit(DP23.Cap key, uint256 used, uint256 amount) private view {
        if (amount > governance.remainingLimit(key, used)) revert Capacity();
    }

    function useOperation(bytes32 id) external {
        if (msg.sender != address(vault) && msg.sender != address(governance)
            && msg.sender != address(settlement)) revert Unauthorized();
        _use(id);
    }

    function allocateInvoice(bytes32 id, bytes32 invoice, uint256 revision, uint256 amount, bytes32 op)
        external atomic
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
    function remainingLimit(DP23.Cap cap, uint256 used) external view returns (uint256);
    function isHeld(DP23.HoldScope scope, bytes32 target) external view returns (bool);
    function useOperation(bytes32 op) external;
}

/// @notice Sole ETH custodian. The admission and settlement modules cannot directly transfer ETH.
contract DPVaultV23 {
    using DP23 for uint256;

    event Funded(bytes32 indexed operationId, uint256 amount, bool vault);
    event Withdrawn(bytes32 indexed operationId, address indexed to, uint256 amount, bool vault);
    event CreditIssued(uint256 indexed lotId, bytes32 indexed orderId, bytes32 indexed invoiceId,
        uint256 revision, address beneficiary, DP23.CreditKind kind, uint256 amount);
    event Claimed(uint256 indexed lotId, address indexed to, uint256 amount, bytes32 operationId);
    event StateCheckpoint(bytes32 indexed operationId, uint256 B, uint256 Rp, uint256 Rc, uint256 V,
        uint256 E, uint256 P, uint256 Cp, uint256 Cc);

    IDPProtocolV23 public immutable protocol;
    bool public immutable protectedBacking;
    bool public entered;
    uint256 public lotCount;
    DP23.Ledger private ledger;
    mapping(uint256 => DP23.CreditLot) private lots;
    mapping(uint256 => uint256) public grossInEpoch;
    mapping(bytes32 => uint256) public receivedPrice;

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
        _requireLimit(DP23.Cap.Balance, ledger.B, msg.value);
        ledger.B += msg.value;
        ledger.I += msg.value;
        ledger.externalIn += msg.value;
        _checkpoint(op);
        emit Funded(op, msg.value, false);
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

    function free() public view returns (uint256) { return ledger.B - ledger.Rp - ledger.Rc; }
    function getCreditLot(uint256 id) external view returns (DP23.CreditLot memory) { return lots[id]; }

    function reserve(bool buy, uint256 exposure) external onlyProtocol {
        uint256 cash = protectedBacking ? exposure : 0;
        if (cash > free()) revert Capacity();
        if (cash != 0 && protocol.isHeld(DP23.HoldScope.FreeDP, 0)) revert Held();
        if (buy) {
            _requireLimit(DP23.Cap.Lifetime, ledger.SBuy + ledger.Cp + ledger.Cc, exposure);
            ledger.Cp += exposure;
        }
        ledger.Rp += cash;
        uint256 currentEpoch = protocol.epoch();
        _requireLimit(DP23.Cap.GrossEpoch, grossInEpoch[currentEpoch], exposure);
        grossInEpoch[currentEpoch] += exposure;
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

    function canAllocateBuy(uint256 amount) external view returns (bool) {
        return protectedBacking || (amount <= free() && !protocol.isHeld(DP23.HoldScope.FreeDP, 0));
    }

    function allocateBuy(bytes32 id, bytes32 invoice, uint256 revision, address seller, uint256 amount)
        external onlyProtocol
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

    function allocateSellerRevenue(bytes32 id, bytes32 invoice, uint256 revision, DP23.RevenueRoute route, uint256 amount)
        external onlyProtocol
    {
        ledger.E -= amount;
        uint256 reinvested;
        if (route == DP23.RevenueRoute.ReinvestDP) {
            reinvested = amount.min(protocol.remainingLimit(DP23.Cap.Balance, ledger.B));
            ledger.Y += reinvested;
            ledger.B += reinvested;
            receivedPrice[id] += reinvested;
        }
        _credit(id, invoice, revision, address(0), DP23.CreditKind.SellerRevenue, amount - reinvested);
    }

    function checkpoint(bytes32 op) external onlyProtocol { _checkpoint(op); }

    function _credit(bytes32 id, bytes32 invoice, uint256 revision, address beneficiary,
        DP23.CreditKind kind, uint256 amount) private
    {
        if (amount == 0) return;
        ledger.P += amount;
        uint256 lotId = ++lotCount;
        lots[lotId] = DP23.CreditLot(id, invoice, revision, beneficiary, kind,
            kind == DP23.CreditKind.SellerRevenue, amount, 0);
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
    function onOrderHold(bytes32 id, bytes32 op) external;
    function vault() external view returns (DPVaultV23);
}

/// @notice Versioned mandates and scoped legal records for one fixed protocol deployment.
contract DPGovernanceV23 {
    event MandateUpdated(uint256 indexed version, address indexed agent, bytes32 policyDigest);
    event PermissionChanged(uint256 indexed version, bytes32 indexed key, bool allowed);
    event NewBusinessPaused(uint256 indexed version, bool paused);

    event LegalHoldChanged(bytes32 indexed holdId, DP23.HoldScope indexed scope,
        bytes32 indexed target, bool active, bytes32 reason, bytes32 operationId);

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
            for (uint256 j; j < i; ++j) if (authorities[i] == authorities[j]) revert InvalidInput();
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
        if (_reservedRole(policy.agent) || policy.validUntil <= policy.validFrom || policy.validUntil <= block.timestamp
            || policy.limits.maxPendingWait == 0 || policy.limits.maxProposalWait == 0
            || policy.limits.maxOpenProposals == 0 || policy.limits.maxPendingOrders == 0
            || policy.limits.maxPendingDPExposure == 0 || policy.limits.allowedOptions == 0) revert InvalidInput();
        if (mode == DP23.Mode.M1b && !_enabled(policy.limits.enabledCaps, DP23.Cap.Lifetime)) revert InvalidInput();
        if (_reservedRole(policy.roles.verifier) || _reservedRole(policy.roles.arbiter)
            || _reservedRole(policy.roles.fallbackReviewer) || policy.roles.fallbackDelay == 0
            || policy.roles.verifier == policy.agent || policy.roles.arbiter == policy.agent
            || policy.roles.fallbackReviewer == policy.agent || policy.roles.verifier == policy.roles.arbiter
            || policy.roles.verifier == policy.roles.fallbackReviewer || policy.roles.arbiter == policy.roles.fallbackReviewer) {
            revert InvalidInput();
        }
        for (uint256 i; i < 3; ++i) DP23.validRule(policy.rules[i]);
        protocol.useOperation(op);
        if (_policy(mandateVersion).agent != policy.agent) ++performerEpoch;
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
        if (stop) ++performerEpoch;
        _advancePolicy();
        emit NewBusinessPaused(mandateVersion, stop);
    }




    function setLegalHold(bytes32 id, DP23.HoldScope scope, bytes32 target, bytes32 reason, bytes32 op) external atomic {
        if (msg.sender != legalAuthority) revert Unauthorized();
        if (id == bytes32(0) || reason == bytes32(0) || holds[id].setter != address(0)) revert InvalidInput();
        if (scope == DP23.HoldScope.Order) {
            if (!protocol.orderExists(target)) revert InvalidInput();
        } else if (scope == DP23.HoldScope.CreditLot) {
            if (uint256(target) == 0 || uint256(target) > protocol.vault().lotCount()) revert InvalidInput();
        } else if (scope != DP23.HoldScope.Invoice) {
            if (target != bytes32(0)) revert InvalidInput();
        } else {
            if (target == bytes32(0)) revert InvalidInput();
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

    function getHold(bytes32 id) external view returns (Hold memory) { return holds[id]; }
    function isHeld(DP23.HoldScope scope, bytes32 target) external view returns (bool) {
        return activeHolds[scope][target] != 0;
    }

    function getPolicy(uint256 version) external view returns (DP23.Policy memory) { return _policy(version); }
    function ruleAt(uint256 version, uint256 stage) external view returns (DP23.Rule memory) {
        return _policy(version).rules[stage];
    }
    function rolesAt(uint256 version) external view returns (DP23.Roles memory) { return _policy(version).roles; }
    function agentAt(uint256 version) external view returns (address) { return _policy(version).agent; }
    function validVersion(uint256 version) external view returns (bool) {
        return version == mandateVersion && _validGrant(_policy(version));
    }

    function pendingLimits(uint256 version) external view returns (uint64, uint64, uint32, uint256) {
        DP23.Policy storage p = _policy(version);
        return (p.validUntil, p.limits.maxPendingWait, p.limits.maxPendingOrders, p.limits.maxPendingDPExposure);
    }

    function validateProposal(address actor, DP23.Terms calldata terms, DP23.StageTerms[] calldata plan)
        external view returns (uint256, uint32)
    {
        DP23.Policy storage p = _policy(mandateVersion);
        if (actor != p.agent) revert Unauthorized();
        if (!_validGrant(p)) revert InvalidState();
        _validateTerms(terms, plan, p);
        return (mandateVersion, p.limits.maxOpenProposals);
    }

    function noteParticipant(address actor) external {
        if (msg.sender != address(protocol)) revert Unauthorized();
        participant[actor] = true;
    }

    function _policy(uint256 version) private view returns (DP23.Policy storage) {
        return policies[policyKey[version]];
    }

    function _validGrant(DP23.Policy storage p) private view returns (bool) {
        return !paused && p.agent != address(0) && block.timestamp >= p.validFrom && block.timestamp < p.validUntil;
    }

    function _validateTerms(DP23.Terms calldata t, DP23.StageTerms[] calldata plan, DP23.Policy storage p)
        private view
    {
        if (!merchantAllowed[t.counterparty] || !purposeAllowed[t.purpose] || _reservedRole(t.counterparty)
            || t.counterparty == p.agent || t.counterparty == p.roles.verifier || t.counterparty == p.roles.arbiter
            || t.counterparty == p.roles.fallbackReviewer || t.termsHash == bytes32(0) || t.price == 0) revert InvalidInput();
        uint16 required = (uint16(1) << uint8(t.direction)) | (uint16(1) << (2 + uint8(t.priceType)))
            | (uint16(1) << (4 + uint8(t.payment))) | (uint16(1) << (8 + uint8(t.revenue)));
        if (p.limits.allowedOptions & required != required) revert InvalidInput();
        if ((t.direction == DP23.Direction.Sell && uint8(mode) < uint8(DP23.Mode.M2))
            || (t.direction == DP23.Direction.Buy && (t.security != 0 || t.buyerConfirmationRequired
            || t.revenue != DP23.RevenueRoute.ReinvestDP))) revert InvalidInput();
        bool exchange = t.payment == DP23.PaymentOrder.AtomicExchange;
        if (exchange != (t.verification == DP23.VerificationType.AtomicTestDelivery)) revert InvalidInput();
        DP23.Deadlines calldata d = t.dates;
        if (d.acceptBy <= block.timestamp || d.acceptBy > block.timestamp + p.limits.maxProposalWait
            || d.approveBy <= block.timestamp || d.activateBy <= block.timestamp
            || d.performBy <= block.timestamp || d.invoiceBy <= block.timestamp
            || (d.settleBy == 0) == (d.relativeSettlement == 0)
            || (d.settleBy != 0 && d.invoiceBy > d.settleBy)
            || ((t.payment == DP23.PaymentOrder.PerformFirst || t.payment == DP23.PaymentOrder.Milestone)
            && d.performBy > d.invoiceBy)) revert Deadline();
        bool staged = exchange || t.payment == DP23.PaymentOrder.Milestone;
        if ((staged && (plan.length == 0 || plan.length > 16)) || (!staged && plan.length != 0)) revert InvalidInput();
        uint256 total;
        for (uint256 i; i < plan.length; ++i) {
            DP23.StageTerms calldata s = plan[i];
            if (s.cap == 0 || s.performBy <= block.timestamp || s.performBy > d.performBy
                || s.invoiceBy <= block.timestamp || s.invoiceBy > d.invoiceBy
                || (exchange != (s.exchangeId != bytes32(0))) || (!exchange && s.performBy > s.invoiceBy)) {
                revert InvalidInput();
            }
            for (uint256 j; exchange && j < i; ++j) if (s.exchangeId == plan[j].exchangeId) revert InvalidInput();
            total += s.cap;
        }
        if (staged && total != t.price) revert InvalidInput();
    }

    function _reservedRole(address who) private view returns (bool) {
        return who == address(0) || who == address(this) || who == address(protocol) || who == controller || who == legalAuthority
            || who == clearanceAuthority || who == recoveryAuthority;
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

/// @notice Performance declarations and invoice operations against the fixed custodian.
contract DPSettlementV23 {
    using DP23 for uint256;

    event PerformanceReported(bytes32 indexed id, bytes32 indexed deliverable, uint256 amount,
        bytes32 evidence, bytes32 operationId);
    event PerformanceConfirmed(bytes32 indexed id, bytes32 indexed deliverable, address indexed verifier, bytes32 operationId);
    event InvoiceSubmitted(bytes32 indexed invoice, bytes32 indexed orderId, uint256 amount,
        bytes32 digest, uint64 deadline, bytes32 operationId);
    event SettlementApproved(bytes32 indexed invoice, bytes32 digest, address indexed controller, bytes32 operationId);
    event Allocated(bytes32 indexed orderId, bytes32 indexed invoice, uint256 amount, bytes32 operationId);

    struct Delivery {
        bytes32 orderId;
        bytes32 evidence;
        uint256 amount;
        uint256 invoiced;
        uint8 stage;
        uint8 confirmations;
        bool confirmed;
    }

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
    }

    DPProtocolV23 public immutable protocol;
    bool private entered;
    mapping(bytes32 => Delivery) private deliveries;
    mapping(bytes32 => Invoice) private invoices;
    mapping(bytes32 => uint256) public Q;
    mapping(bytes32 => bytes32) public finalIntent;
    mapping(bytes32 => uint16) public startedStages;

    constructor(DPProtocolV23 protocol_) { protocol = protocol_; }

    modifier atomic() {
        if (entered || protocol.externalMutationBlocked()) revert Reentrancy();
        entered = true;
        _;
        entered = false;
    }

    function getInvoice(bytes32 id) external view returns (Invoice memory) { return invoices[id]; }
    function getDelivery(bytes32 id) external view returns (Delivery memory) { return deliveries[id]; }
    function invoiceExists(bytes32 id) external view returns (bool) { return invoices[id].orderId != bytes32(0); }

    function startPerformance(bytes32 id, uint8 stage, bytes32 op) external atomic {
        DP23.Order memory o = _active(id);
        _giver(o);
        if (stage != 0 || startedStages[id] != 0 || block.timestamp >= o.terms.dates.performBy
            || o.terms.payment == DP23.PaymentOrder.AtomicExchange || o.terms.payment == DP23.PaymentOrder.Milestone) {
            revert InvalidState();
        }
        if (o.terms.payment == DP23.PaymentOrder.PayFirst && !paymentDelivered(id)) revert InvalidState();
        protocol.useOperation(op);
        startedStages[id] = 1;
    }

    function reportPerformance(bytes32 id, uint8 stage, bytes32 deliverable, uint256 amount, bytes32 evidence,
        bytes32 op) external atomic
    {
        DP23.Order memory o = _active(id);
        _giver(o);
        if (stage != 0 || startedStages[id] == 0 || block.timestamp >= o.terms.dates.performBy
            || deliveries[deliverable].orderId != bytes32(0) || deliverable == bytes32(0)
            || evidence == bytes32(0) || amount == 0 || amount > o.terms.price) revert InvalidState();
        protocol.useOperation(op);
        deliveries[deliverable] = Delivery(id, evidence, amount, 0, stage, 0, false);
        emit PerformanceReported(id, deliverable, amount, evidence, op);
    }

    function confirmPerformance(bytes32 deliverable, bytes32 evidence, bytes32 op) external atomic {
        Delivery storage delivery = deliveries[deliverable];
        DP23.Order memory o = _active(delivery.orderId);
        if (msg.sender != protocol.governance().rolesAt(o.policyVersion).verifier) revert Unauthorized();
        if (delivery.confirmed || evidence != delivery.evidence || block.timestamp >= o.terms.dates.performBy) {
            revert InvalidState();
        }
        protocol.useOperation(op);
        delivery.confirmed = true;
        emit PerformanceConfirmed(delivery.orderId, deliverable, msg.sender, op);
    }

    function submitInvoice(bytes32 id, bytes32 invoiceId, bytes32 deliverable, uint8 stage, uint256 amount,
        bytes32 evidence, bool finalInvoice, bytes32 op) external atomic returns (bytes32 digest)
    {
        DP23.Order memory o = _active(id);
        _giver(o);
        if (o.priceState == DP23.PriceState.Closed || stage != 0 || amount == 0 || amount > o.K - Q[id]
            || invoiceId == bytes32(0) || invoices[invoiceId].orderId != bytes32(0) || evidence == bytes32(0)
            || finalIntent[id] != bytes32(0) || o.terms.payment == DP23.PaymentOrder.AtomicExchange) {
            revert InvalidInput();
        }
        bool payFirst = o.terms.payment == DP23.PaymentOrder.PayFirst;
        if (!payFirst) {
            Delivery storage d = deliveries[deliverable];
            if (d.orderId != id || !d.confirmed || amount > d.amount - d.invoiced) revert Capacity();
            d.invoiced += amount;
        }
        DP23.Rule memory rule = protocol.governance().ruleAt(o.policyVersion, 2);
        uint256 deadline = (block.timestamp + rule.maxWait).min(o.terms.dates.settleBy == 0
            ? block.timestamp + o.terms.dates.relativeSettlement : o.terms.dates.settleBy);
        if (payFirst) deadline = deadline.min(o.terms.dates.performBy);
        if (block.timestamp >= deadline || block.timestamp >= o.terms.dates.invoiceBy) revert Deadline();
        protocol.useOperation(op);
        digest = keccak256(abi.encode(block.chainid, address(protocol), id, o.revision, o.digest,
            invoiceId, deliverable, stage, amount, evidence, finalInvoice, deadline));
        Invoice storage inv = invoices[invoiceId];
        inv.orderId = id;
        inv.digest = digest;
        inv.revision = o.revision;
        inv.amount = amount;
        inv.remaining = amount;
        inv.deadline = deadline.time();
        inv.submittedAt = block.timestamp.time();
        inv.deliverable = deliverable;
        inv.stage = stage;
        inv.evidence = evidence;
        inv.finalInvoice = finalInvoice;
        inv.explicitRequired = DP23.kind(rule, o.priceAllocated + Q[id] + amount,
            o.terms.declaredConflict, o.terms.purpose, finalInvoice && o.priceAllocated + Q[id] + amount != o.terms.price)
            == DP23.AuthorizationKind.Explicit;
        if (finalInvoice) finalIntent[id] = invoiceId;
        Q[id] += amount;
        emit InvoiceSubmitted(invoiceId, id, amount, digest, inv.deadline, op);
    }

    function approveSettlement(bytes32 id, bytes32 digest, bytes32 op) external atomic {
        if (msg.sender != protocol.controller()) revert Unauthorized();
        Invoice storage inv = invoices[id];
        _active(inv.orderId);
        if (inv.digest != digest || inv.state != DP23.InvoiceState.Open || block.timestamp >= inv.deadline) {
            revert InvalidState();
        }
        protocol.useOperation(op);
        inv.approvedAt = block.timestamp.time();
        inv.approvedBy = msg.sender;
        inv.state = DP23.InvoiceState.Approved;
        emit SettlementApproved(id, digest, msg.sender, op);
    }

    function finalize(bytes32 id, uint256 amount, bytes32 op) external atomic {
        _pay(id, amount, op);
    }

    function settle(bytes32 id, uint256 amount, bytes32 op) external atomic {
        if (msg.sender != protocol.controller()) revert Unauthorized();
        _pay(id, amount, op);
    }

    function paymentDelivered(bytes32 id) public view returns (bool) {
        DP23.Order memory o = protocol.getOrder(id);
        return o.everActive && protocol.vault().receivedPrice(id) >= o.terms.price;
    }

    function _pay(bytes32 id, uint256 amount, bytes32 op) private {
        Invoice storage inv = invoices[id];
        DP23.Order memory o = _active(inv.orderId);
        if (inv.state != DP23.InvoiceState.Open && inv.state != DP23.InvoiceState.Approved) revert InvalidState();
        if (amount == 0 || amount > inv.remaining || (inv.explicitRequired && inv.approvedBy == address(0))
            || o.terms.buyerConfirmationRequired) revert InvalidInput();
        protocol.useOperation(op);
        inv.remaining -= amount;
        Q[inv.orderId] -= amount;
        if (inv.remaining == 0) inv.state = DP23.InvoiceState.Allocated;
        protocol.allocateInvoice(inv.orderId, id, inv.revision, amount, op);
        emit Allocated(inv.orderId, id, amount, op);
    }

    function _active(bytes32 id) private view returns (DP23.Order memory o) {
        o = protocol.getOrder(id);
        if (!o.everActive || o.status == DP23.OrderStatus.Closed) revert InvalidState();
        if (protocol.isHeld(DP23.HoldScope.Order, id)) revert Held();
    }

    function _giver(DP23.Order memory o) private view {
        address actor = o.terms.direction == DP23.Direction.Buy ? o.terms.counterparty : protocol.controller();
        if (msg.sender != actor) revert Unauthorized();
    }
}

contract DPSettlementFactoryV23 {
    function deploy(DPProtocolV23 protocol) external returns (DPSettlementV23) { return new DPSettlementV23(protocol); }
}
