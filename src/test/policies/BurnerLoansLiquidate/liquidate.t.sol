// SPDX-License-Identifier: Unlicense
pragma solidity >=0.8.24;

// Interfaces
import {IERC20} from "src/interfaces/IERC20.sol";
import {IEnabler} from "src/periphery/interfaces/IEnabler.sol";
import {IBurnerLoansCore} from "src/policies/interfaces/burnerloans/IBurnerLoansCore.sol";
import {IBurnerLoansErrors} from "src/policies/interfaces/burnerloans/IBurnerLoansErrors.sol";
import {IBurnerLoansRisk} from "src/policies/interfaces/burnerloans/IBurnerLoansRisk.sol";
import {IBurnerLoansLiquidate} from "src/policies/interfaces/burnerloans/IBurnerLoansLiquidate.sol";

// Libraries
import {PolicyDependency} from "src/libraries/PolicyDependency.sol";
import {BL_LIQUIDATION_POLICY_ROLE} from "src/policies/burnerloans/libraries/LoanActionRoles.sol";

// Contracts
import {Actions} from "src/Kernel.sol";
import {ROLESv1} from "src/modules/ROLES/ROLES.v1.sol";
import {BurnerLoansLiquidateTestBase} from "src/test/policies/BurnerLoansLiquidate/fixtures/BurnerLoansLiquidateTestBase.sol";

// Literals are independent expected values and boundary seeds.
// Fixture casts are bounded; seed loops intentionally call external contracts.
// The literal boolean is an expected ABI argument.
// forge-lint: disable-start(boolean-cst, calls-loop, literal-instead-of-constant, unsafe-typecast)

contract BurnerLoansLiquidateTest is BurnerLoansLiquidateTestBase {
    // Scenarios: BLLIQ-ACTION-D12.
    function test_givenDepositManagerInactive_whenLiquidatedOrPreviewed_reverts(
        address keeper_
    ) public {
        _executeFixtureKernelAction(Actions.DeactivatePolicy, address(_depositManager));
        _expectRejected(
            abi.encodeWithSelector(
                PolicyDependency.PolicyDependency_NotActive.selector,
                address(_depositManager)
            ),
            _borrowers(),
            keeper_
        );
    }

    // Scenarios: BLLIQ-ACTION-D11.
    function test_givenDepositPeriodDisabled_whenLiquidated_thenExitRemainsAvailable() public {
        vm.prank(_fixtureAdmin);
        _depositManager.disableAssetPeriod(IERC20(address(_asset)), 1, address(_core));
        _assertSingleLiquidation();
    }

    // Scenarios: BLLIQ-ACTION-D10.
    function test_givenDepositManagerPaused_whenLiquidatedOrPreviewed_reverts(
        address keeper_
    ) public {
        vm.prank(_fixtureAdmin);
        _depositManager.disable("");
        _expectRejected(
            abi.encodeWithSelector(
                IBurnerLoansCore.BurnerLoansCore_InvalidDepositManager.selector,
                address(_depositManager)
            ),
            _borrowers(),
            keeper_
        );
    }

    // Scenarios: BLLIQ-ACTION-A01, BLLIQ-ACTION-L01.
    function test_whenPermissionlessKeeperLiquidates_thenForwardsKeeperAndCoreResult(
        address keeper_,
        uint256 reward_,
        uint256 treasury_
    ) public {
        address[] memory borrowers = _borrowers();
        IBurnerLoansCore.LiquidationPreview memory result = IBurnerLoansCore.LiquidationPreview(
            100e9,
            2000e6,
            address(_asset),
            treasury_,
            reward_
        );
        bytes memory settlement = abi.encodeCall(
            IBurnerLoansCore.settleLiquidation,
            (address(_asset), borrowers, keeper_)
        );
        bytes32 beforeState = _liquidateDigest(keeper_);
        vm.prank(keeper_);
        IBurnerLoansCore.LiquidationPreview memory quote = _liquidation.previewLiquidateFor(
            _recipient,
            address(_asset),
            borrowers
        );
        assertEq(
            quote.keeperReward,
            7,
            "Permissionless preview uses explicit actor, not view caller"
        );
        assertEq(
            _liquidateDigest(keeper_),
            beforeState,
            "Permissionless preview preserves every ledger and custody component"
        );
        vm.mockCall(address(_core), settlement, abi.encode(result));
        vm.expectCall(address(_core), settlement, 1);
        vm.prank(keeper_);
        (address token, uint256 reward, uint256 treasury) = _liquidation.liquidate(
            address(_asset),
            borrowers
        );
        assertEq(token, address(_asset), "Return Core token unchanged");
        assertEq(reward, reward_, "Action never recalculates Core reward");
        assertEq(treasury, treasury_, "Action never recalculates Core Treasury allocation");
        assertEq(_position().principalDue, 100e9, "Mocked settlement owns mutations, not action");
    }

    // Scenarios: BLLIQ-ACTION-P07, BLLIQ-ACTION-P10, BLLIQ-ACTION-P12.
    function test_givenUnhealthyDebt_whenLiquidated_thenDefaultAndPayoutConserveOutput() public {
        vm.expectCall(
            address(_risk),
            abi.encodeCall(
                IBurnerLoansRisk.keeperReward,
                (
                    _core.marketId(address(_asset)),
                    uint256(100e9),
                    uint256(2000e6),
                    uint256(2000e6),
                    false
                )
            ),
            2
        );
        _assertSingleLiquidation();
    }

    // Scenarios: BLLIQ-ACTION-I01.
    function test_whenBatchEmpty_reverts(address caller_) public {
        _expectRejected(
            abi.encodeWithSelector(IBurnerLoansLiquidate.BurnerLoans_InvalidBatch.selector),
            new address[](0),
            caller_
        );
    }

    // Scenarios: BLLIQ-ACTION-I02.
    function test_whenLargeBatchContainsZeroBorrower_reverts(
        uint256 length_,
        address caller_
    ) public {
        length_ = bound(length_, 51, 256);
        _expectRejected(
            abi.encodeWithSelector(IBurnerLoansErrors.BurnerLoans_ZeroAddress.selector),
            new address[](length_),
            caller_
        );
    }

    // Scenarios: BLLIQ-ACTION-I03.
    function test_whenBorrowerZero_reverts(address caller_) public {
        _expectRejected(
            abi.encodeWithSelector(IBurnerLoansErrors.BurnerLoans_ZeroAddress.selector),
            new address[](1),
            caller_
        );
    }

    // Scenarios: BLLIQ-ACTION-P01.
    function test_whenAdjacentDuplicate_reverts(address caller_) public {
        address[] memory borrowers = new address[](2);
        borrowers[0] = _borrower;
        borrowers[1] = _borrower;
        _expectRejected(
            abi.encodeWithSelector(
                IBurnerLoansLiquidate.BurnerLoans_DuplicateBorrower.selector,
                _borrower
            ),
            borrowers,
            caller_
        );
    }

    // Scenarios: BLLIQ-ACTION-P02.
    function test_whenNonAdjacentDuplicate_reverts(address caller_) public {
        address[] memory borrowers = new address[](3);
        borrowers[0] = _borrower;
        borrowers[1] = _recipient;
        borrowers[2] = _borrower;
        _expectRejected(
            abi.encodeWithSelector(
                IBurnerLoansLiquidate.BurnerLoans_DuplicateBorrower.selector,
                _borrower
            ),
            borrowers,
            caller_
        );
    }

    // Scenarios: BLLIQ-ACTION-P03.
    function test_whenBorrowerHasNoDebt_reverts(address caller_) public {
        address[] memory borrowers = new address[](2);
        borrowers[0] = _borrower;
        borrowers[1] = _recipient;
        _expectRejected(
            abi.encodeWithSelector(IBurnerLoansCore.BurnerLoansCore_NoDebt.selector),
            borrowers,
            caller_
        );
    }

    // Scenarios: BLLIQ-ACTION-P04, BLLIQ-ACTION-P05.
    function test_givenHealthyUnexpiredDebt_whenLiquidated_reverts(
        uint256 health_,
        address caller_
    ) public {
        health_ = bound(health_, 1e18, type(uint256).max);
        vm.mockCall(
            address(_risk),
            abi.encodeWithSelector(IBurnerLoansRisk.health.selector),
            abi.encode(health_)
        );
        _expectRejected(
            abi.encodeWithSelector(
                IBurnerLoansLiquidate.BurnerLoans_PositionNotLiquidatable.selector,
                _borrower
            ),
            _borrowers(),
            caller_
        );
    }

    // Scenarios: BLLIQ-ACTION-P08.
    function test_givenExactlyExpiredHealthyDebt_whenLiquidated_thenAllowed() public {
        vm.warp(_position().maturity);
        vm.mockCallRevert(
            address(_risk),
            abi.encodeWithSelector(IBurnerLoansRisk.health.selector),
            abi.encodeWithSelector(DefaultFailed.selector)
        );
        _assertSingleLiquidation();
    }

    // Scenarios: BLLIQ-ACTION-P09.
    function test_givenExpiredHealthyDebt_whenLiquidated_thenAllowed(uint48 elapsed_) public {
        elapsed_ = uint48(bound(elapsed_, 1, type(uint48).max - _position().maturity));
        vm.warp(uint256(_position().maturity) + elapsed_);
        vm.mockCallRevert(
            address(_risk),
            abi.encodeWithSelector(IBurnerLoansRisk.health.selector),
            abi.encodeWithSelector(DefaultFailed.selector)
        );
        _assertSingleLiquidation();
    }

    // Scenarios: BLLIQ-ACTION-P06.
    function test_givenInsolventCustody_whenLiquidated_reverts() public {
        vm.mockCall(
            address(_depositManager),
            abi.encodeWithSignature(
                "getOperatorAssets(address,address)",
                address(_asset),
                address(_core)
            ),
            abi.encode(uint256(2000e6), uint256(2000e6 - 1))
        );
        _expectRejected(
            abi.encodeWithSelector(
                IBurnerLoansCore.BurnerLoansCore_Insolvent.selector,
                address(_asset),
                uint256(2000e6),
                uint256(2000e6 - 1),
                uint256(0)
            ),
            _borrowers(),
            _recipient
        );
    }

    // Scenarios: BLLIQ-ACTION-I03.
    function test_givenZeroBorrowerAtAnyIndex_whenLiquidated_reverts(
        uint8 length_,
        uint8 index_,
        address caller_
    ) public {
        length_ = uint8(bound(length_, 1, 50));
        index_ = uint8(bound(index_, 0, uint256(length_) - 1));
        address[] memory borrowers = new address[](length_);
        for (uint256 i; i < length_; ++i) borrowers[i] = address(uint160(0x10000 + i));
        borrowers[index_] = address(0);
        _expectRejected(
            abi.encodeWithSelector(IBurnerLoansErrors.BurnerLoans_ZeroAddress.selector),
            borrowers,
            caller_
        );
    }

    // Scenarios: BLLIQ-ACTION-P04, BLLIQ-ACTION-P05.
    function test_whenHealthAtAndAboveThreshold_reverts() public {
        test_givenHealthyUnexpiredDebt_whenLiquidated_reverts(1e18, address(0));
        test_givenHealthyUnexpiredDebt_whenLiquidated_reverts(1e18 + 1, _borrower);
        test_givenHealthyUnexpiredDebt_whenLiquidated_reverts(type(uint256).max, address(this));
    }

    // Scenarios: BLLIQ-ACTION-P07.
    function test_givenUnexpiredDebt_whenHealthBelowThreshold_thenLiquidates(
        uint256 health_
    ) public {
        health_ = bound(health_, 0, 1e18 - 1);
        vm.mockCall(
            address(_risk),
            abi.encodeWithSelector(IBurnerLoansRisk.health.selector),
            abi.encode(health_)
        );
        _assertSingleLiquidation();
    }

    // Scenarios: BLLIQ-ACTION-P07.
    function test_whenHealthOneUnitBelowThreshold_thenLiquidates() public {
        test_givenUnexpiredDebt_whenHealthBelowThreshold_thenLiquidates(1e18 - 1);
    }

    // Scenarios: BLLIQ-ACTION-P07.
    function test_whenHealthZero_thenLiquidates() public {
        test_givenUnexpiredDebt_whenHealthBelowThreshold_thenLiquidates(0);
    }

    // Scenarios: BLLIQ-ACTION-P09.
    function test_givenExpiredDebt_whenTimeIsMaximum_thenLiquidates() public {
        test_givenExpiredHealthyDebt_whenLiquidated_thenAllowed(
            type(uint48).max - _position().maturity
        );
    }

    // Scenarios: BLLIQ-ACTION-P09.
    function test_givenExpiredDebt_whenTimeJustAfterMaturity_thenLiquidates() public {
        test_givenExpiredHealthyDebt_whenLiquidated_thenAllowed(1);
    }

    // Scenarios: BLLIQ-ACTION-P04.
    function test_givenHealthyDebt_whenOneSecondBeforeMaturity_reverts() public {
        vm.warp(_position().maturity - 1);
        test_givenHealthyUnexpiredDebt_whenLiquidated_reverts(1e18, _recipient);
    }

    // Scenarios: BLLIQ-ACTION-I02.
    function test_whenBatchFiftyOneContainsZeroBorrower_reverts() public {
        test_whenLargeBatchContainsZeroBorrower_reverts(51, _borrower);
    }

    // Scenarios: BLLIQ-ACTION-I03.
    function test_whenZeroBorrowerAtFirstMiddleAndLast_reverts() public {
        test_givenZeroBorrowerAtAnyIndex_whenLiquidated_reverts(50, 0, address(0));
        test_givenZeroBorrowerAtAnyIndex_whenLiquidated_reverts(50, 25, _borrower);
        test_givenZeroBorrowerAtAnyIndex_whenLiquidated_reverts(50, 49, address(this));
    }

    // Scenarios: BLLIQ-ACTION-A01, BLLIQ-ACTION-L01.
    function test_whenCallerAndResultBoundarySeeds_thenForwardsUnchanged() public {
        test_whenPermissionlessKeeperLiquidates_thenForwardsKeeperAndCoreResult(
            address(0),
            0,
            type(uint256).max
        );
        test_whenPermissionlessKeeperLiquidates_thenForwardsKeeperAndCoreResult(
            _borrower,
            type(uint256).max,
            0
        );
        test_whenPermissionlessKeeperLiquidates_thenForwardsKeeperAndCoreResult(
            address(this),
            1,
            1
        );
    }

    // Scenarios: BLLIQ-ACTION-D04.
    function test_givenInventoryUnavailable_whenLiquidated_reverts(
        bool active_,
        bool enabled_,
        address caller_
    ) public {
        vm.assume(!active_ || !enabled_);
        _setPolicyLifecycle(_inventory, active_, enabled_);
        _expectRejected(
            abi.encodeWithSelector(
                PolicyDependency.PolicyDependency_NotActive.selector,
                address(_inventory)
            ),
            _borrowers(),
            caller_
        );
    }

    // Scenarios: BLLIQ-ACTION-A02.
    function test_givenSettlementRoleRevoked_whenLiquidated_reverts(address caller_) public {
        _revokeFixtureRole(BL_LIQUIDATION_POLICY_ROLE, address(_liquidation));
        _expectRejected(
            abi.encodeWithSelector(ROLESv1.ROLES_RequireRole.selector, BL_LIQUIDATION_POLICY_ROLE),
            _borrowers(),
            caller_
        );
    }

    // Scenarios: BLLIQ-ACTION-A03.
    function test_givenReportedKernelMismatch_whenLiquidated_thenGetterIsNotRead() public {
        vm.mockCall(
            address(_liquidation),
            abi.encodeWithSignature("kernel()"),
            abi.encode(address(0x1234))
        );
        vm.expectCall(address(_liquidation), abi.encodeWithSignature("kernel()"), uint64(0));
        _assertSingleLiquidation();
    }

    // Scenarios: BLLIQ-ACTION-A03.
    function test_givenActionKernelGetterReverts_whenLiquidated_thenGetterIsNotRead() public {
        vm.mockCallRevert(
            address(_liquidation),
            abi.encodeWithSignature("kernel()"),
            hex"deadbeef"
        );
        vm.expectCall(address(_liquidation), abi.encodeWithSignature("kernel()"), uint64(0));
        _assertSingleLiquidation();
    }

    // Scenarios: BLLIQ-ACTION-A03.
    function test_givenReportedKernelMismatch_whenAnyKeeperLiquidates(address caller_) public {
        vm.mockCall(
            address(_liquidation),
            abi.encodeWithSignature("kernel()"),
            abi.encode(address(0x1234))
        );
        vm.expectCall(address(_liquidation), abi.encodeWithSignature("kernel()"), uint64(0));
        test_whenPermissionlessKeeperLiquidates_thenForwardsKeeperAndCoreResult(
            caller_,
            7,
            1_999_999_993
        );
    }

    // Scenarios: BLLIQ-ACTION-A03.
    function test_givenActionKernelGetterReverts_whenAnyKeeperLiquidates(address caller_) public {
        vm.mockCallRevert(
            address(_liquidation),
            abi.encodeWithSignature("kernel()"),
            hex"deadbeef"
        );
        vm.expectCall(address(_liquidation), abi.encodeWithSignature("kernel()"), uint64(0));
        test_whenPermissionlessKeeperLiquidates_thenForwardsKeeperAndCoreResult(
            caller_,
            7,
            1_999_999_993
        );
    }

    // Scenarios: BLLIQ-ACTION-L06, BLLIQ-ACTION-L07, BLLIQ-ACTION-L08, BLLIQ-ACTION-L09, BLLIQ-ACTION-L10, BLLIQ-ACTION-L11, BLLIQ-ACTION-L12, BLLIQ-ACTION-L13.
    function test_givenInactiveAction_whenLiquidated_thenOwnPolicyIdentified(
        bool enabled_,
        bool coreActive_,
        bool coreEnabled_,
        address caller_
    ) public {
        _setPolicyLifecycle(_liquidation, true, enabled_);
        _executeFixtureKernelAction(Actions.DeactivatePolicy, address(_liquidation));
        _setPolicyLifecycle(_core, coreActive_, coreEnabled_);
        _expectAdmissionRejected(
            abi.encodeWithSelector(
                IBurnerLoansErrors.BurnerLoans_PolicyNotActive.selector,
                address(_liquidation)
            ),
            caller_
        );
    }

    // Scenarios: BLLIQ-ACTION-L02, BLLIQ-ACTION-L03, BLLIQ-ACTION-L04, BLLIQ-ACTION-L05.
    function test_givenDisabledAction_whenLiquidated_thenLocalPauseWins(
        bool coreActive_,
        bool coreEnabled_,
        address caller_
    ) public {
        vm.prank(_fixtureAdmin);
        _liquidation.disable("");
        _setPolicyLifecycle(_core, coreActive_, coreEnabled_);
        _expectAdmissionRejected(abi.encodeWithSelector(IEnabler.NotEnabled.selector), caller_);
    }

    // Scenarios: BLLIQ-ACTION-D01, BLLIQ-ACTION-D02, BLLIQ-ACTION-D03.
    function test_givenCoreUnavailable_whenLiquidated_thenDependencyIdentified(
        bool active_,
        bool enabled_,
        address caller_
    ) public {
        vm.assume(!active_ || !enabled_);
        _setPolicyLifecycle(_core, active_, enabled_);
        _expectAdmissionRejected(
            abi.encodeWithSelector(
                PolicyDependency.PolicyDependency_NotActive.selector,
                address(_core)
            ),
            caller_
        );
    }

    // Scenarios: BLLIQ-ACTION-D08.
    function test_givenPayoutReportsAnotherKernel_whenLiquidatedOrPreviewed_reverts(
        address caller_
    ) public {
        address reported = makeAddr("foreignPayoutKernel");
        vm.mockCall(address(_payout), abi.encodeWithSignature("kernel()"), abi.encode(reported));
        _expectRejected(
            abi.encodeWithSelector(
                PolicyDependency.PolicyDependency_KernelMismatch.selector,
                address(_payout),
                address(_kernel),
                reported
            ),
            _borrowers(),
            caller_
        );
    }

    // Scenarios: BLLIQ-ACTION-D05, BLLIQ-ACTION-D06, BLLIQ-ACTION-D07.
    function test_givenPayoutUnavailable_whenLiquidatedOrPreviewed_reverts(
        bool active_,
        bool enabled_,
        address caller_
    ) public {
        vm.assume(!active_ || !enabled_);
        _setPolicyLifecycle(_payout, active_, enabled_);
        _expectRejected(
            abi.encodeWithSelector(
                PolicyDependency.PolicyDependency_NotActive.selector,
                address(_payout)
            ),
            _borrowers(),
            caller_
        );
    }

    // Scenarios: BLLIQ-ACTION-D05, BLLIQ-ACTION-D06, BLLIQ-ACTION-D07.
    function test_givenEachUnavailablePayoutState_whenLiquidated_thenDependencyIdentified() public {
        uint256 checkpoint = vm.snapshotState();
        test_givenPayoutUnavailable_whenLiquidatedOrPreviewed_reverts(true, false, address(0));
        assertTrue(vm.revertToState(checkpoint), "Restore Payout for inactive state");
        test_givenPayoutUnavailable_whenLiquidatedOrPreviewed_reverts(false, true, _borrower);
        assertTrue(vm.revertToState(checkpoint), "Restore Payout for both flags off");
        test_givenPayoutUnavailable_whenLiquidatedOrPreviewed_reverts(false, false, address(this));
    }

    // Scenarios: BLLIQ-ACTION-L01.
    function test_givenActionReEnabled_whenLiquidated_thenDefaultSucceeds() public {
        vm.prank(_fixtureAdmin);
        _liquidation.disable("");
        vm.prank(_fixtureAdmin);
        _liquidation.reEnable();
        _assertSingleLiquidation();
    }

    // Scenarios: BLLIQ-ACTION-L01.
    function test_givenActionReactivated_whenLiquidated_thenDefaultSucceeds() public {
        _executeFixtureKernelAction(Actions.DeactivatePolicy, address(_liquidation));
        _executeFixtureKernelAction(Actions.ActivatePolicy, address(_liquidation));
        _assertSingleLiquidation();
    }

    // Scenarios: BLLIQ-ACTION-L02, BLLIQ-ACTION-L03, BLLIQ-ACTION-L04, BLLIQ-ACTION-L05.
    function test_givenDisabledActionAndEveryCoreState_whenLiquidated_thenLocalPauseWins() public {
        for (uint256 active; active < 2; ++active) {
            for (uint256 enabled; enabled < 2; ++enabled) {
                uint256 checkpoint = vm.snapshotState();
                test_givenDisabledAction_whenLiquidated_thenLocalPauseWins(
                    active != 0,
                    enabled != 0,
                    address(0)
                );
                assertTrue(vm.revertToState(checkpoint), "Restore lifecycle for local pause seed");
            }
        }
    }

    // Scenarios: BLLIQ-ACTION-L06, BLLIQ-ACTION-L07, BLLIQ-ACTION-L08, BLLIQ-ACTION-L09, BLLIQ-ACTION-L10, BLLIQ-ACTION-L11, BLLIQ-ACTION-L12, BLLIQ-ACTION-L13.
    function test_givenInactiveActionAndEveryOtherState_whenLiquidated_thenOwnPolicyIdentified()
        public
    {
        for (uint256 localEnabled; localEnabled < 2; ++localEnabled) {
            for (uint256 active; active < 2; ++active) {
                for (uint256 enabled; enabled < 2; ++enabled) {
                    uint256 checkpoint = vm.snapshotState();
                    test_givenInactiveAction_whenLiquidated_thenOwnPolicyIdentified(
                        localEnabled != 0,
                        active != 0,
                        enabled != 0,
                        _borrower
                    );
                    assertTrue(
                        vm.revertToState(checkpoint),
                        "Restore lifecycle for inactive action seed"
                    );
                }
            }
        }
    }

    // Scenarios: BLLIQ-ACTION-D01, BLLIQ-ACTION-D02, BLLIQ-ACTION-D03.
    function test_givenEveryUnavailableCoreState_whenLiquidated_thenDependencyIdentified() public {
        uint256 checkpoint = vm.snapshotState();
        test_givenCoreUnavailable_whenLiquidated_thenDependencyIdentified(true, false, address(0));
        assertTrue(vm.revertToState(checkpoint), "Restore Core for inactive seed");
        test_givenCoreUnavailable_whenLiquidated_thenDependencyIdentified(false, true, _borrower);
        assertTrue(vm.revertToState(checkpoint), "Restore Core for both flags off");
        test_givenCoreUnavailable_whenLiquidated_thenDependencyIdentified(
            false,
            false,
            address(this)
        );
    }

    // Scenarios: BLLIQ-ACTION-D04.
    function test_givenEachUnavailableInventoryState_whenLiquidated_thenDependencyIdentified()
        public
    {
        uint256 checkpoint = vm.snapshotState();
        test_givenInventoryUnavailable_whenLiquidated_reverts(true, false, address(0));
        assertTrue(vm.revertToState(checkpoint), "Restore Inventory for inactive seed");
        test_givenInventoryUnavailable_whenLiquidated_reverts(false, true, _borrower);
        assertTrue(vm.revertToState(checkpoint), "Restore Inventory for both flags off");
        test_givenInventoryUnavailable_whenLiquidated_reverts(false, false, address(this));
    }
}

// forge-lint: disable-end(boolean-cst, calls-loop, literal-instead-of-constant, unsafe-typecast)
