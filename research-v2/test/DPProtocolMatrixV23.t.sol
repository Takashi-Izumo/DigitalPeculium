// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {
    DP23,
    DPProtocolV23,
    DPGovernanceV23,
    DPSettlementV23,
    DPPerformanceV23,
    InvalidState,
    InvalidInput,
    Deadline,
    Capacity
} from "../src/DPProtocolV23.sol";
import {ProtocolFixtureV23} from "./DPProtocolV23.t.sol";

/// @dev Structural classifier for the six-mode baseline grid. M2/M4 may share additional policies in other experiments.
contract BaselineCompatibilityV23 {
    error IncompatibleBaseline();

    function validate(
        DP23.Mode mode,
        DP23.Direction direction,
        DP23.PriceType,
        DP23.PaymentOrder,
        DP23.ApprovalPolicy activation,
        DP23.ApprovalPolicy settlement,
        DP23.TimeoutPolicy activationTimeout,
        DP23.TimeoutPolicy settlementTimeout
    ) external pure {
        bool additionalPolicies =
            mode == DP23.Mode.M1a || mode == DP23.Mode.M1b || mode == DP23.Mode.M3;
        if (direction == DP23.Direction.Sell && uint8(mode) < uint8(DP23.Mode.M2)) revert IncompatibleBaseline();
        _validateStage(additionalPolicies, activation, activationTimeout);
        _validateStage(additionalPolicies, settlement, settlementTimeout);
    }

    function _validateStage(bool extra, DP23.ApprovalPolicy mode, DP23.TimeoutPolicy timeout) private pure {
        if (!extra && (mode != DP23.ApprovalPolicy.None || timeout == DP23.TimeoutPolicy.AutoAuthorize)) {
            revert IncompatibleBaseline();
        }
        if (mode == DP23.ApprovalPolicy.Required && timeout == DP23.TimeoutPolicy.AutoAuthorize) {
            revert IncompatibleBaseline();
        }
    }
}

contract PhaseDMatrixValidatorTest {
    event CompatibilityRow(uint256 indexed id, bool eligible);
    event CompatibilityTotals(uint256 accepted, uint256 rejected);

    function testCompatibilityGrid7776Rows() public {
        BaselineCompatibilityV23 classifier = new BaselineCompatibilityV23();
        uint256 accepted;
        uint256 rejected;
        for (uint256 row; row < 7776; ++row) {
            uint256 key = row;
            DP23.TimeoutPolicy st = DP23.TimeoutPolicy(key % 3);
            key /= 3;
            DP23.TimeoutPolicy at = DP23.TimeoutPolicy(key % 3);
            key /= 3;
            DP23.ApprovalPolicy sp = DP23.ApprovalPolicy(key % 3);
            key /= 3;
            DP23.ApprovalPolicy ap = DP23.ApprovalPolicy(key % 3);
            key /= 3;
            DP23.PaymentOrder payment = DP23.PaymentOrder(key % 4);
            key /= 4;
            DP23.PriceType price = DP23.PriceType(key % 2);
            key /= 2;
            DP23.Direction direction = DP23.Direction(key % 2);
            DP23.Mode mode = DP23.Mode(key / 2);
            try classifier.validate(mode, direction, price, payment, ap, sp, at, st) {
                ++accepted;
                emit CompatibilityRow(row + 1, true);
            } catch (bytes memory reason) {
                require(
                    reason.length == 4 && bytes4(reason) == BaselineCompatibilityV23.IncompatibleBaseline.selector,
                    "unexpected structural failure"
                );
                ++rejected;
                emit CompatibilityRow(row + 1, false);
            }
        }
        require(accepted == 2208 && rejected == 5568, "structural totals");
        emit CompatibilityTotals(accepted, rejected);
    }
}

contract PhaseDApprovalMatrixTest is ProtocolFixtureV23 {
    event ApprovalExecution(
        uint256 indexed configuration,
        DP23.Direction indexed direction,
        uint256 amount,
        bool conflict,
        bool activationExplicit,
        bool settlementExplicit,
        uint256 delivered
    );
    event ApprovalTimeout(
        uint256 indexed configuration, DP23.Direction indexed direction, bool activation, bool settlement
    );

    function testApprovalMatrixAP01ToAP09() public {
        _runConfigurations(0, 9);
    }

    function testApprovalMatrixAP10ToAP18() public {
        _runConfigurations(9, 18);
    }

    function testApprovalMatrixAP19ToAP27() public {
        _runConfigurations(18, 27);
    }

    function _runConfigurations(uint256 first, uint256 end) private {
        for (uint256 config = first; config < end; ++config) {
            vm.warp(900);
            DP23.ApprovalPolicy ordering = DP23.ApprovalPolicy(config / 9);
            DP23.ApprovalPolicy acceptance = DP23.ApprovalPolicy(config / 3 % 3);
            DP23.ApprovalPolicy settling = DP23.ApprovalPolicy(config % 3);
            DPProtocolV23 dp = _deploy(DP23.Mode.M3, 100, _policy(DP23.Mode.M3, ordering, acceptance, settling));
            for (uint8 side; side < 2; ++side) {
                DP23.Direction direction = DP23.Direction(side);
                DP23.ApprovalPolicy applicable = side == 0 ? ordering : acceptance;
                for (uint256 variant; variant < 4; ++variant) {
                    uint256 amount = variant == 3 ? 9 : 9 + variant;
                    bool conflict = variant == 3;
                    bytes32 id = bytes32(uint256(10 + side * 10) + variant);
                    _runOrder(dp, id, config + 1, direction, applicable, settling, amount, conflict);
                }
            }
            _timeouts(dp, config + 1, ordering, acceptance, settling);
        }
    }

    function _runOrder(
        DPProtocolV23 dp,
        bytes32 id,
        uint256 config,
        DP23.Direction direction,
        DP23.ApprovalPolicy applicable,
        DP23.ApprovalPolicy settling,
        uint256 amount,
        bool conflict
    ) private {
        (bytes32 digest, DP23.Terms memory t) = _createOrder(dp, id, direction, amount, conflict);
        bool activationExplicit = _explicit(applicable, amount, conflict);
        require(dp.getOrder(id).everActive != activationExplicit, "direction-specific activation rule");
        if (activationExplicit) {
            bytes32 op = _op();
            DPPerformanceV23 performance = dp.performanceModule();
            vm.expectRevert(InvalidState.selector);
            vm.prank(_giver(t));
            performance.startPerformance(id, 0, op);
            dp.approveAndActivate(id, digest, op);
        }
        (bytes32 invoiceId, bytes32 invoiceDigest) = _submit(dp, id, t);
        bool settlementExplicit = _explicit(settling, amount, conflict);
        DPSettlementV23 s = dp.settlement();
        require(s.getInvoice(invoiceId).explicitRequired == settlementExplicit, "settlement rule");
        if (t.buyerConfirmationRequired) {
            bytes32 op = _op();
            vm.expectRevert(InvalidState.selector);
            s.finalize(invoiceId, amount, op);
            vm.prank(BUYER);
            s.confirmBuyerPayment(invoiceId, invoiceDigest, op);
        }
        if (settlementExplicit) {
            vm.expectRevert(InvalidState.selector);
            s.finalize(invoiceId, amount, _op());
            s.approveSettlement(invoiceId, invoiceDigest, _op());
        }
        s.finalize(invoiceId, amount, _op());
        _claim(dp, dp.vault().lotCount(), amount, _giver(t));
        require(s.Q(id) == 0 && dp.getOrder(id).priceAllocated == amount && dp.paymentDelivered(id), "positive control");
        emit ApprovalExecution(config, direction, amount, conflict, activationExplicit, settlementExplicit, amount);
    }

    function _timeouts(
        DPProtocolV23 dp,
        uint256 config,
        DP23.ApprovalPolicy order,
        DP23.ApprovalPolicy acceptance,
        DP23.ApprovalPolicy settlementRule
    ) private {
        bool settlementExpires = _explicit(settlementRule, 11, false);
        for (uint8 side; side < 2; ++side) {
            vm.warp(900);
            DP23.Direction direction = DP23.Direction(side);
            bool activationExpires = _explicit(side == 0 ? order : acceptance, 11, false);
            if (settlementExpires) {
                bytes32 activeId = bytes32(uint256(60 + side));
                (bytes32 digest, DP23.Terms memory t) = _createOrder(dp, activeId, direction, 11, false);
                if (activationExpires) dp.approveAndActivate(activeId, digest, _op());
                (bytes32 invoice, bytes32 invoiceDigest) = _submit(dp, activeId, t);
                if (t.buyerConfirmationRequired) {
                    bytes32 op = _op();
                    DPSettlementV23 s = dp.settlement();
                    vm.prank(BUYER);
                    s.confirmBuyerPayment(invoice, invoiceDigest, op);
                }
            }
            bytes32 waiting = bytes32(uint256(70 + side));
            if (activationExpires) _createOrder(dp, waiting, direction, 11, false);
            vm.warp(1000);
            if (activationExpires) {
                dp.processActivationTimeout(waiting, _op());
                require(dp.getOrder(waiting).status == DP23.OrderStatus.Expired, "expiration");
            }
            vm.warp(1200);
            if (settlementExpires) {
                bytes32 invoice = _invoiceId(bytes32(uint256(60 + side)));
                DPSettlementV23 s = dp.settlement();
                s.processSettlementTimeout(invoice, _op());
                require(
                    s.getInvoice(invoice).state == DP23.InvoiceState.Review && s.getInvoice(invoice).remaining == 11,
                    "accrued invoice review"
                );
            }
            emit ApprovalTimeout(config, direction, activationExpires, settlementExpires);
        }
    }

    function _createOrder(DPProtocolV23 dp, bytes32 id, DP23.Direction direction, uint256 amount, bool conflict)
        private
        returns (bytes32 digest, DP23.Terms memory t)
    {
        t = _terms(amount, DP23.PaymentOrder.PerformFirst);
        t.direction = direction;
        t.declaredConflict = conflict;
        if (direction == DP23.Direction.Sell) {
            t.counterparty = BUYER;
            t.revenue = DP23.RevenueRoute.PrincipalCredit;
            t.buyerConfirmationRequired = true;
        }
        digest = _propose(dp, id, t);
        _accept(dp, id, digest, t.counterparty);
        if (direction == DP23.Direction.Sell) {
            bytes32 op = _op();
            vm.prank(BUYER);
            dp.depositBuyerEscrow{value: amount}(id, digest, op);
        }
        dp.prepare(id, digest, _op());
    }

    function _submit(DPProtocolV23 dp, bytes32 id, DP23.Terms memory t)
        private
        returns (bytes32 invoiceId, bytes32 digest)
    {
        address giver = _giver(t);
        DPPerformanceV23 p = dp.performanceModule();
        bytes32 op = _op();
        vm.prank(giver);
        p.startPerformance(id, 0, op);
        bytes32 delivered = keccak256(abi.encode("matrix delivery", id));
        op = _op();
        vm.prank(giver);
        p.reportPerformance(id, 0, delivered, t.price, EVIDENCE, op);
        op = _op();
        vm.prank(VERIFIER);
        p.confirmPerformance(delivered, EVIDENCE, op);
        invoiceId = _invoiceId(id);
        digest = _invoice(dp.settlement(), id, invoiceId, delivered, 0, t.price, true, giver);
    }

    function _giver(DP23.Terms memory t) private view returns (address) {
        return t.direction == DP23.Direction.Buy ? MERCHANT : address(this);
    }

    function _invoiceId(bytes32 id) private pure returns (bytes32) {
        return keccak256(abi.encode("matrix invoice", id));
    }

    function _explicit(DP23.ApprovalPolicy policy, uint256 amount, bool conflict) private pure returns (bool) {
        return policy == DP23.ApprovalPolicy.Required
            || (policy == DP23.ApprovalPolicy.Conditional && (amount > 10 || conflict));
    }
}
