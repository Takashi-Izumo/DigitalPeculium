// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

/// @notice Fixed-unit account for local comparative research.
contract DPManagerV2 {
    enum Mode {
        M0,
        M1a,
        M1b,
        M2,
        M3,
        M4
    }
    enum Confirmation {
        None,
        AboveThreshold,
        EveryOrder
    }
    enum Payment {
        Immediate,
        Deferred
    }
    enum Status {
        None,
        Reserved,
        PerformanceReported,
        Disputed,
        Closed
    }

    struct Mandate {
        address agent;
        uint256 version;
        uint64 startsAt;
        uint64 endsAt;
        Confirmation confirmation;
        uint256 threshold;
        bool confirmConflicts;
        bool suspended;
    }

    struct Proposal {
        bytes32 requestId;
        uint256 mandateVersion;
        address agent;
        address beneficiary;
        uint256 amount;
        bytes32 purpose;
        uint64 admissionDeadline;
        uint64 performanceDeadline;
        bytes32 liabilityTerms;
        address arbiter;
        Payment payment;
        bool conflict;
    }

    struct Order {
        bytes32 proposalDigest;
        uint256 mandateVersion;
        address beneficiary;
        address arbiter;
        uint256 amount;
        uint256 remaining;
        uint256 allocated;
        uint256 released;
        uint64 performanceDeadline;
        uint64 requiredApprovalUntil;
        uint8 releaseRuleVersion;
        Payment payment;
        Status status;
        bytes32 performanceEvidence;
        bytes32 disputeEvidence;
    }

    struct Accounting {
        uint256 B;
        uint256 C;
        uint256 R;
        uint256 F;
        uint256 I;
        uint256 W;
        uint256 S;
        uint256 P;
        uint256 D;
        uint256 cash;
        uint256 surplus;
    }

    error Unauthorized();
    error InvalidConfiguration();
    error InvalidIdentity();
    error InvalidAmount();
    error InvalidTerms();
    error MandateInactive();
    error StaleMandate();
    error MerchantNotPermitted();
    error PurposeNotPermitted();
    error AdmissionExpired();
    error InvalidApprovalExpiry();
    error ConfirmationRequired();
    error ConfirmationExpired();
    error AcceptanceRequired();
    error MissingGateRecord();
    error RequestConsumed();
    error InvalidOperationId();
    error OperationAlreadyUsed();
    error CapExceeded();
    error InsufficientAvailable();
    error InvalidOrderStatus();
    error TransferFailed();
    error ReentrantCall();

    event MandateConfigured(
        uint256 indexed version,
        address indexed agent,
        uint64 startsAt,
        uint64 endsAt,
        Confirmation confirmation,
        uint256 threshold,
        bool confirmConflicts
    );
    event MerchantPermission(uint256 indexed version, address indexed merchant, bool allowed);
    event PurposePermission(uint256 indexed version, bytes32 indexed purpose, bool allowed);
    event MandateSuspended(uint256 indexed version, bool suspended);
    event Approval(bytes32 indexed proposalDigest, bytes32 indexed requestId, uint64 validUntil);
    event ApprovalRevoked(bytes32 indexed proposalDigest);
    event Acceptance(
        bytes32 indexed proposalDigest, bytes32 indexed requestId, address indexed beneficiary, bool accepted
    );
    event Funded(bytes32 indexed operationId, uint256 amount);
    event Withdrawn(bytes32 indexed operationId, uint256 amount);
    event Admitted(
        bytes32 indexed requestId,
        bytes32 indexed operationId,
        address indexed beneficiary,
        bytes32 proposalDigest,
        uint256 amount,
        Payment payment,
        uint256 mandateVersion,
        uint64 requiredApprovalUntil
    );
    event PerformanceReported(bytes32 indexed requestId, bytes32 indexed operationId, bytes32 evidence, bool late);
    event Disputed(bytes32 indexed requestId, bytes32 indexed operationId, address indexed raisedBy, bytes32 evidence);
    event Allocation(
        bytes32 indexed requestId, bytes32 indexed operationId, address indexed beneficiary, uint256 amount
    );
    event Released(bytes32 indexed requestId, bytes32 indexed operationId, uint256 amount);
    event Resolved(bytes32 indexed requestId, bytes32 indexed operationId, uint256 allocated, uint256 released);
    event Closed(bytes32 indexed requestId, bytes32 indexed operationId);
    event Claimed(bytes32 indexed operationId, address indexed beneficiary, uint256 amount);

    uint8 public constant RELEASE_RULE_VERSION = 1;
    bytes32 private constant PROPOSAL_DOMAIN = keccak256("DigitalPeculium.Proposal.v1");

    address public immutable principal;
    Mode public immutable mode;
    uint256 public immutable commitmentCap;
    bool public immutable protectedBacking;
    bool public immutable policyMode;

    Mandate public mandate;
    mapping(address => bool) public permittedMerchant;
    mapping(bytes32 => bool) public permittedPurpose;
    mapping(bytes32 => uint64) public approvalUntil;
    mapping(bytes32 => bool) public accepted;
    mapping(bytes32 => bool) public operationUsed;
    mapping(address => uint256) public credit;
    mapping(bytes32 => Order) private orders;

    uint256 private pool;
    uint256 private commitments;
    uint256 private reservations;
    uint256 private deposits;
    uint256 private withdrawals;
    uint256 private allocations;
    uint256 private pending;
    uint256 private deliveries;
    bool private entered;

    constructor(Mode mode_, uint256 commitmentCap_) {
        if ((mode_ == Mode.M1b) != (commitmentCap_ != 0)) revert InvalidConfiguration();
        principal = msg.sender;
        mode = mode_;
        commitmentCap = commitmentCap_;
        protectedBacking = mode_ == Mode.M2 || mode_ == Mode.M3 || mode_ == Mode.M4;
        policyMode = mode_ == Mode.M1a || mode_ == Mode.M1b || mode_ == Mode.M3;
    }

    modifier onlyPrincipal() {
        if (msg.sender != principal) revert Unauthorized();
        _;
    }

    modifier nonReentrant() {
        if (entered) revert ReentrantCall();
        entered = true;
        _;
        entered = false;
    }

    function configureMandate(
        address agent,
        uint64 startsAt,
        uint64 endsAt,
        Confirmation confirmation,
        uint256 threshold,
        bool confirmConflicts
    ) external nonReentrant onlyPrincipal {
        if (agent == address(0) || agent == principal || agent == address(this)) {
            revert InvalidIdentity();
        }
        if (endsAt < startsAt || endsAt < block.timestamp) revert InvalidConfiguration();
        if (!policyMode && (confirmation != Confirmation.None || confirmConflicts)) revert InvalidConfiguration();
        if (confirmation != Confirmation.AboveThreshold && threshold != 0) revert InvalidConfiguration();
        uint256 version = mandate.version + 1;
        mandate =
            Mandate(agent, version, startsAt, endsAt, confirmation, threshold, confirmConflicts, mandate.suspended);
        emit MandateConfigured(version, agent, startsAt, endsAt, confirmation, threshold, confirmConflicts);
    }

    function setMerchant(address merchant, bool allowed) external nonReentrant onlyPrincipal {
        if (merchant == address(0) || merchant == principal || merchant == address(this)) revert InvalidIdentity();
        _requireConfigured();
        if (permittedMerchant[merchant] == allowed) return;
        permittedMerchant[merchant] = allowed;
        emit MerchantPermission(++mandate.version, merchant, allowed);
    }

    function setPurpose(bytes32 purpose, bool allowed) external nonReentrant onlyPrincipal {
        if (purpose == bytes32(0)) revert InvalidTerms();
        _requireConfigured();
        if (permittedPurpose[purpose] == allowed) return;
        permittedPurpose[purpose] = allowed;
        emit PurposePermission(++mandate.version, purpose, allowed);
    }

    function suspend(bool suspended) external nonReentrant onlyPrincipal {
        _requireConfigured();
        if (mandate.suspended == suspended) return;
        mandate.suspended = suspended;
        emit MandateSuspended(++mandate.version, suspended);
    }

    function digest(Proposal calldata proposal) public view returns (bytes32) {
        return
            keccak256(
                abi.encode(PROPOSAL_DOMAIN, block.chainid, address(this), principal, RELEASE_RULE_VERSION, proposal)
            );
    }

    function approve(Proposal calldata proposal, uint64 validUntil) external nonReentrant onlyPrincipal {
        _validateUnadmitted(proposal);
        if (validUntil == 0 || validUntil < block.timestamp || validUntil > proposal.admissionDeadline) {
            revert InvalidApprovalExpiry();
        }
        bytes32 terms = digest(proposal);
        approvalUntil[terms] = validUntil;
        emit Approval(terms, proposal.requestId, validUntil);
    }

    function revokeApproval(bytes32 proposalDigest) external nonReentrant onlyPrincipal {
        if (approvalUntil[proposalDigest] == 0) revert MissingGateRecord();
        delete approvalUntil[proposalDigest];
        emit ApprovalRevoked(proposalDigest);
    }

    function accept(Proposal calldata proposal) external nonReentrant {
        if (msg.sender != proposal.beneficiary) revert Unauthorized();
        _validateUnadmitted(proposal);
        bytes32 terms = digest(proposal);
        accepted[terms] = true;
        emit Acceptance(terms, proposal.requestId, msg.sender, true);
    }

    function withdrawAcceptance(Proposal calldata proposal) external nonReentrant {
        if (msg.sender != proposal.beneficiary) revert Unauthorized();
        bytes32 terms = digest(proposal);
        if (!accepted[terms]) revert MissingGateRecord();
        delete accepted[terms];
        emit Acceptance(terms, proposal.requestId, msg.sender, false);
    }

    function fund(bytes32 operationId) external payable nonReentrant onlyPrincipal {
        if (msg.value == 0) revert InvalidAmount();
        _useOperation(operationId);
        deposits += msg.value;
        pool += msg.value;
        _checkAccounting();
        emit Funded(operationId, msg.value);
    }

    function withdraw(bytes32 operationId, uint256 amount) external nonReentrant onlyPrincipal {
        if (amount == 0) revert InvalidAmount();
        if (amount > available()) revert InsufficientAvailable();
        _useOperation(operationId);
        pool -= amount;
        withdrawals += amount;
        _transfer(principal, amount);
        _checkAccounting();
        emit Withdrawn(operationId, amount);
    }

    function admit(Proposal calldata proposal, bytes32 operationId) external nonReentrant {
        _validateUnadmitted(proposal);
        Mandate memory current = mandate;
        if (msg.sender != current.agent || proposal.agent != msg.sender) revert Unauthorized();
        if (proposal.mandateVersion != current.version) revert StaleMandate();
        if (
            current.version == 0 || current.suspended || block.timestamp < current.startsAt
                || block.timestamp > current.endsAt
        ) revert MandateInactive();
        if (!permittedMerchant[proposal.beneficiary]) revert MerchantNotPermitted();
        if (!permittedPurpose[proposal.purpose]) revert PurposeNotPermitted();

        bytes32 terms = digest(proposal);
        uint64 confirmedUntil;
        if (
            current.confirmation == Confirmation.EveryOrder
                || (current.confirmation == Confirmation.AboveThreshold && proposal.amount > current.threshold)
                || (current.confirmConflicts && proposal.conflict)
        ) {
            confirmedUntil = approvalUntil[terms];
            if (confirmedUntil == 0) revert ConfirmationRequired();
            if (confirmedUntil < block.timestamp) revert ConfirmationExpired();
        }
        if (!accepted[terms]) revert AcceptanceRequired();

        uint256 amount = proposal.amount;
        if (mode == Mode.M1b && amount > commitmentCap - allocations - commitments) revert CapExceeded();
        bool immediate = proposal.payment == Payment.Immediate;
        if ((immediate || protectedBacking) && amount > available()) revert InsufficientAvailable();
        _useOperation(operationId);

        bytes32 requestId = proposal.requestId;
        Order storage item = orders[requestId];
        item.proposalDigest = terms;
        item.mandateVersion = current.version;
        item.beneficiary = proposal.beneficiary;
        item.arbiter = proposal.arbiter;
        item.amount = amount;
        item.performanceDeadline = proposal.performanceDeadline;
        item.requiredApprovalUntil = confirmedUntil;
        item.releaseRuleVersion = RELEASE_RULE_VERSION;
        item.payment = proposal.payment;
        emit Admitted(
            requestId, operationId, item.beneficiary, terms, amount, item.payment, current.version, confirmedUntil
        );

        if (immediate) {
            _allocate(item, requestId, operationId, amount);
            _finish(item, requestId, operationId);
        } else {
            item.remaining = amount;
            item.status = Status.Reserved;
            commitments += amount;
            if (protectedBacking) reservations += amount;
            _checkOrder(item);
        }
        _checkAccounting();
    }

    function reportPerformance(bytes32 requestId, bytes32 operationId, bytes32 evidence) external nonReentrant {
        Order storage item = orders[requestId];
        if (item.status != Status.Reserved) revert InvalidOrderStatus();
        if (msg.sender != item.beneficiary) revert Unauthorized();
        if (evidence == bytes32(0)) revert InvalidTerms();
        _useOperation(operationId);
        item.performanceEvidence = evidence;
        item.status = Status.PerformanceReported;
        emit PerformanceReported(requestId, operationId, evidence, block.timestamp > item.performanceDeadline);
    }

    function raiseDispute(bytes32 requestId, bytes32 operationId, bytes32 evidence) external nonReentrant {
        Order storage item = orders[requestId];
        if (item.status != Status.Reserved && item.status != Status.PerformanceReported) revert InvalidOrderStatus();
        if (msg.sender != principal && msg.sender != item.beneficiary) revert Unauthorized();
        if (evidence == bytes32(0)) revert InvalidTerms();
        _useOperation(operationId);
        item.disputeEvidence = evidence;
        item.status = Status.Disputed;
        emit Disputed(requestId, operationId, msg.sender, evidence);
    }

    function settle(bytes32 requestId, bytes32 operationId, uint256 amount) external nonReentrant onlyPrincipal {
        Order storage item = orders[requestId];
        if (item.status != Status.PerformanceReported) revert InvalidOrderStatus();
        _applyOrderChange(item, requestId, operationId, amount, 0);
    }

    function release(bytes32 requestId, bytes32 operationId, uint256 amount) external nonReentrant {
        Order storage item = orders[requestId];
        if (item.remaining == 0) revert InvalidOrderStatus();
        if (msg.sender != item.beneficiary) revert Unauthorized();
        _applyOrderChange(item, requestId, operationId, 0, amount);
    }

    function resolveDispute(bytes32 requestId, bytes32 operationId, uint256 payment, uint256 releaseAmount)
        external
        nonReentrant
    {
        Order storage item = orders[requestId];
        if (item.status != Status.Disputed) revert InvalidOrderStatus();
        if (msg.sender != item.arbiter) revert Unauthorized();
        _applyOrderChange(item, requestId, operationId, payment, releaseAmount);
        emit Resolved(requestId, operationId, payment, releaseAmount);
    }

    function claim(bytes32 operationId, uint256 amount) external nonReentrant {
        if (amount == 0 || amount > credit[msg.sender]) revert InvalidAmount();
        _useOperation(operationId);
        credit[msg.sender] -= amount;
        pending -= amount;
        deliveries += amount;
        _transfer(msg.sender, amount);
        _checkAccounting();
        emit Claimed(operationId, msg.sender, amount);
    }

    function order(bytes32 requestId) external view returns (Order memory) {
        return orders[requestId];
    }

    function reserved() external view returns (uint256) {
        return reservations;
    }

    function available() public view returns (uint256) {
        return pool - reservations;
    }

    function accounting() external view returns (Accounting memory) {
        uint256 cash = address(this).balance;
        return Accounting(
            pool,
            commitments,
            reservations,
            available(),
            deposits,
            withdrawals,
            allocations,
            pending,
            deliveries,
            cash,
            cash - pool - pending
        );
    }

    function _requireConfigured() private view {
        if (mandate.version == 0) revert InvalidConfiguration();
    }

    function _validateUnadmitted(Proposal calldata proposal) private view {
        if (proposal.requestId == bytes32(0) || proposal.purpose == bytes32(0) || proposal.liabilityTerms == bytes32(0))
        {
            revert InvalidTerms();
        }
        if (proposal.amount == 0) revert InvalidAmount();
        if (
            proposal.agent == address(0) || proposal.agent == principal || proposal.agent == address(this)
                || proposal.beneficiary == address(0) || proposal.beneficiary == principal
                || proposal.beneficiary == address(this) || proposal.beneficiary == proposal.agent
        ) revert InvalidIdentity();
        if (orders[proposal.requestId].status != Status.None) revert RequestConsumed();
        if (proposal.admissionDeadline == 0 || block.timestamp > proposal.admissionDeadline) revert AdmissionExpired();

        if (proposal.payment == Payment.Immediate) {
            if (proposal.performanceDeadline != 0 || proposal.arbiter != address(0)) revert InvalidTerms();
        } else {
            if (proposal.performanceDeadline < proposal.admissionDeadline) revert InvalidTerms();
            if (
                proposal.arbiter == address(0) || proposal.arbiter == address(this) || proposal.arbiter == principal
                    || proposal.arbiter == proposal.agent || proposal.arbiter == proposal.beneficiary
            ) revert InvalidIdentity();
        }
    }

    function _useOperation(bytes32 operationId) private {
        if (operationId == bytes32(0)) revert InvalidOperationId();
        if (operationUsed[operationId]) revert OperationAlreadyUsed();
        operationUsed[operationId] = true;
    }

    function _applyOrderChange(
        Order storage item,
        bytes32 requestId,
        bytes32 operationId,
        uint256 payment,
        uint256 releaseAmount
    ) private {
        if (
            payment > item.remaining || releaseAmount > item.remaining - payment || (payment == 0 && releaseAmount == 0)
        ) revert InvalidAmount();
        // The full remaining amount is already backed in protected modes.
        if (payment > pool) revert InsufficientAvailable();
        _useOperation(operationId);
        uint256 removed = payment + releaseAmount;
        item.remaining -= removed;
        commitments -= removed;
        if (protectedBacking) reservations -= removed;
        if (payment != 0) _allocate(item, requestId, operationId, payment);
        if (releaseAmount != 0) {
            item.released += releaseAmount;
            emit Released(requestId, operationId, releaseAmount);
        }
        _finish(item, requestId, operationId);
        _checkAccounting();
    }

    function _allocate(Order storage item, bytes32 requestId, bytes32 operationId, uint256 amount) private {
        item.allocated += amount;
        pool -= amount;
        allocations += amount;
        pending += amount;
        credit[item.beneficiary] += amount;
        emit Allocation(requestId, operationId, item.beneficiary, amount);
    }

    function _finish(Order storage item, bytes32 requestId, bytes32 operationId) private {
        if (item.remaining == 0) {
            item.status = Status.Closed;
            emit Closed(requestId, operationId);
        }
        _checkOrder(item);
    }

    function _checkOrder(Order storage item) private view {
        assert(item.amount == item.remaining + item.allocated + item.released);
        assert((item.status == Status.Closed) == (item.remaining == 0));
    }

    function _checkAccounting() private view {
        assert(reservations <= pool);
        assert(reservations == (protectedBacking ? commitments : 0));
        assert(pool == deposits - withdrawals - allocations);
        assert(allocations == pending + deliveries);
        assert(address(this).balance >= pool + pending);
        if (mode == Mode.M1b) assert(allocations + commitments <= commitmentCap);
    }

    function _transfer(address recipient, uint256 amount) private {
        (bool success,) = payable(recipient).call{value: amount}("");
        if (!success) revert TransferFailed();
    }
}
