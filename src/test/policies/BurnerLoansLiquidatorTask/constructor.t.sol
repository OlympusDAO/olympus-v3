// SPDX-License-Identifier: Unlicense
pragma solidity >=0.8.24;

// Interfaces
import {IERC165} from "@openzeppelin-5.7.0/interfaces/IERC165.sol";
import {IBurnerLoansCore} from "src/policies/interfaces/burnerloans/IBurnerLoansCore.sol";
import {IBurnerLoansCoreBound} from "src/policies/interfaces/burnerloans/IBurnerLoansCoreBound.sol";
import {IBurnerLoansLens} from "src/policies/interfaces/burnerloans/IBurnerLoansLens.sol";
import {IBurnerLoansLiquidate} from "src/policies/interfaces/burnerloans/IBurnerLoansLiquidate.sol";
import {IBurnerLoansLiquidatorTask} from "src/policies/interfaces/burnerloans/IBurnerLoansLiquidatorTask.sol";

// Libraries
import {PolicyDependency} from "src/libraries/PolicyDependency.sol";

// Contracts
import {MockLegacyBurnerLoansLens} from "./fixtures/MockLegacyBurnerLoansLens.sol";
import {BurnerLoansLiquidatorTaskTest} from "./BurnerLoansLiquidatorTaskTest.sol";
import {Actions, Kernel} from "src/Kernel.sol";
import {BurnerLoansLiquidatorTask} from "src/policies/burnerloans/BurnerLoansLiquidatorTask.sol";

// Boundary literals are independent constructor inputs.
// forge-lint: disable-start(literal-instead-of-constant,unsafe-typecast)
contract BurnerLoansLiquidatorTaskConstructorTest is BurnerLoansLiquidatorTaskTest {
    error BindingReadFailed();

    // Scenarios: BLSZC-P01, BLSZC-P03, BLSZC-P05, BLSZC-N01.
    function test_whenBindingsMatch_thenCoreIsDerived(
        address caller_,
        uint16 checks_,
        uint8 liquidate_,
        uint32 gas_
    ) public {
        checks_ = uint16(bound(checks_, 1, type(uint16).max));
        liquidate_ = uint8(
            bound(liquidate_, 1, checks_ < type(uint8).max ? checks_ : type(uint8).max)
        );
        gas_ = uint32(bound(gas_, 1, type(uint32).max));
        vm.prank(caller_);
        BurnerLoansLiquidatorTask task = new BurnerLoansLiquidatorTask(
            _kernel,
            _liquidation,
            _lens,
            checks_,
            liquidate_,
            gas_
        );
        assertEq(
            IBurnerLoansCoreBound(address(task.liquidate())).core(),
            address(_core),
            "Core is derived from Liquidate"
        );
        assertEq(task.lens(), address(_lens), "Lens bound directly");
        assertEq(
            address(task.liquidate()),
            address(_liquidation),
            "Task interface exposes its direct Liquidate dependency"
        );
        assertEq(task.maxBorrowersToCheck(), checks_, "Full scan width accepted");
        assertEq(task.maxBorrowersToLiquidate(), liquidate_, "Full liquidation width accepted");
        assertEq(task.executionGasLimit(), gas_, "Full gas width accepted");
        assertFalse(task.isEnabled(), "Deployment starts disabled");
        assertFalse(_kernel.isPolicyActive(task), "Deployment does not activate policy");
        assertEq(task.getAssets().length, 0, "Initial managed asset set is empty");
        assertEq(task.nextAssetIndex(), 0, "Initial asset iterator is zero");
        assertEq(task.expiredAssetCursor(address(_asset)), 0, "Initial borrower cursor is zero");
        assertEq(task.unhealthyAssetCursor(address(_asset)), 0, "Initial borrower cursor is zero");
        assertEq(task.lastTransitionAt(), 0, "Deployment has no prior local transition");
        assertEq(task.gracePeriod(), 7 days, "Initial re-enable grace is seven days");
    }

    // Scenarios: BLSZC-I04.
    function test_whenLiquidateZero_reverts(address caller_) public {
        vm.expectRevert(
            abi.encodeWithSelector(
                IBurnerLoansLiquidatorTask.BurnerLoansLiquidator_InvalidLiquidationAction.selector,
                address(0)
            )
        );
        vm.prank(caller_);
        new BurnerLoansLiquidatorTask(_kernel, IBurnerLoansLiquidate(address(0)), _lens, 1, 1, 1);
    }

    // Scenarios: BLSZC-I05.
    function test_whenLiquidateHasNoCode_reverts(address liquidate_) public {
        vm.assume(liquidate_ != address(0) && liquidate_.code.length == 0);
        vm.expectRevert(
            abi.encodeWithSelector(
                IBurnerLoansLiquidatorTask.BurnerLoansLiquidator_InvalidLiquidationAction.selector,
                liquidate_
            )
        );
        new BurnerLoansLiquidatorTask(_kernel, IBurnerLoansLiquidate(liquidate_), _lens, 1, 1, 1);
    }

    // Scenarios: BLSZC-I01, BLSZC-I02.
    function test_whenLensHasNoCode_reverts(address lens_) public {
        vm.assume(lens_.code.length == 0);
        vm.expectRevert(
            abi.encodeWithSelector(
                IBurnerLoansLiquidatorTask.BurnerLoansLiquidator_InvalidLens.selector,
                lens_
            )
        );
        new BurnerLoansLiquidatorTask(_kernel, _liquidation, IBurnerLoansLens(lens_), 1, 1, 1);
    }

    // Scenarios: BLSZC-I03, BLSZC-D05.
    function test_whenLensReportsDifferentCore_reverts(address otherCore_) public {
        vm.assume(otherCore_ != address(_core));
        vm.mockCall(
            address(_lens),
            abi.encodeCall(IBurnerLoansCoreBound.core, ()),
            abi.encode(otherCore_)
        );
        vm.expectRevert(
            abi.encodeWithSelector(
                IBurnerLoansLiquidatorTask.BurnerLoansLiquidator_InvalidLens.selector,
                address(_lens)
            )
        );
        new BurnerLoansLiquidatorTask(_kernel, _liquidation, _lens, 1, 1, 1);
    }

    // Scenarios: BLSZC-D06.
    function test_whenLiquidateReportsDifferentKernel_reverts(address otherKernel_) public {
        vm.assume(otherKernel_ != address(_kernel));
        vm.mockCall(
            address(_liquidation),
            abi.encodeCall(_liquidation.kernel, ()),
            abi.encode(otherKernel_)
        );
        vm.expectRevert(
            abi.encodeWithSelector(
                PolicyDependency.PolicyDependency_KernelMismatch.selector,
                address(_liquidation),
                address(_kernel),
                otherKernel_
            )
        );
        new BurnerLoansLiquidatorTask(_kernel, _liquidation, _lens, 1, 1, 1);
    }

    // Scenarios: BLSZC-P03.
    function test_whenCoreLifecycleUnreadable_thenDeploymentUsesLiquidateBinding(
        address caller_
    ) public {
        bytes memory kernelRead = abi.encodeCall(_core.kernel, ());
        bytes memory enabledRead = abi.encodeCall(_core.isEnabled, ());
        vm.mockCallRevert(address(_core), kernelRead, hex"aabbccdd");
        vm.mockCallRevert(address(_core), enabledRead, hex"aabbccdd");
        vm.expectCall(address(_core), kernelRead, uint64(0));
        vm.expectCall(address(_core), enabledRead, uint64(0));
        vm.expectCall(
            address(_kernel),
            abi.encodeWithSignature("isPolicyActive(address)", address(_core)),
            uint64(0)
        );
        vm.prank(caller_);
        BurnerLoansLiquidatorTask task = _newTask();
        assertEq(address(task.liquidate()), address(_liquidation), "Direct Liquidate binding");
        assertEq(
            IBurnerLoansCoreBound(address(task.liquidate())).core(),
            address(_core),
            "Derived Core binding"
        );
        assertFalse(task.isEnabled(), "Starts disabled");
    }

    // Scenarios: BLSZC-L01, BLSZC-L02, BLSZC-L03.
    function test_givenLiquidateLifecycleState_whenDeployed_thenBindingStillSucceeds(
        address caller_,
        bool liquidateActive_,
        bool liquidateEnabled_
    ) public {
        if (!liquidateEnabled_) {
            vm.prank(_liquidatorAdmin);
            _liquidation.disable("");
        }
        if (!liquidateActive_)
            _executeLiquidatorKernelAction(Actions.DeactivatePolicy, address(_liquidation));
        vm.prank(caller_);
        BurnerLoansLiquidatorTask task = new BurnerLoansLiquidatorTask(
            _kernel,
            _liquidation,
            _lens,
            1,
            1,
            1
        );
        assertEq(
            IBurnerLoansCoreBound(address(task.liquidate())).core(),
            address(_core),
            "Construction checks identity without operational readiness"
        );
    }

    // Scenarios: BLSZC-D01, BLSZC-D02, BLSZC-D03.
    function test_whenLiquidateInterfaceInvalid_reverts(address caller_, uint8 failure_) public {
        failure_ = uint8(bound(failure_, 0, 2));
        bytes memory query = abi.encodeWithSignature(
            "supportsInterface(bytes4)",
            type(IBurnerLoansLiquidate).interfaceId
        );
        if (failure_ == 0) vm.mockCall(address(_liquidation), query, abi.encode(false));
        else if (failure_ == 1) vm.mockCallRevert(address(_liquidation), query, hex"aabbccdd");
        else vm.mockCall(address(_liquidation), query, hex"01");
        vm.expectRevert(
            abi.encodeWithSelector(
                IBurnerLoansLiquidatorTask.BurnerLoansLiquidator_InvalidLiquidationAction.selector,
                address(_liquidation)
            )
        );
        vm.prank(caller_);
        new BurnerLoansLiquidatorTask(_kernel, _liquidation, _lens, 1, 1, 1);
    }

    // Scenarios: BLSZC-I06.
    function test_whenScanLimitZero_reverts(uint8 liquidate_) public {
        liquidate_ = uint8(bound(liquidate_, 1, type(uint8).max));
        vm.expectRevert(
            abi.encodeWithSelector(
                IBurnerLoansLiquidatorTask.BurnerLoansLiquidator_InvalidScanLimits.selector,
                uint16(0),
                liquidate_
            )
        );
        new BurnerLoansLiquidatorTask(_kernel, _liquidation, _lens, 0, liquidate_, 1);
    }

    // Scenarios: BLSZC-I07.
    function test_whenLiquidateLimitZero_reverts(uint16 checks_) public {
        checks_ = uint16(bound(checks_, 1, type(uint16).max));
        vm.expectRevert(
            abi.encodeWithSelector(
                IBurnerLoansLiquidatorTask.BurnerLoansLiquidator_InvalidScanLimits.selector,
                checks_,
                uint8(0)
            )
        );
        new BurnerLoansLiquidatorTask(_kernel, _liquidation, _lens, checks_, 0, 1);
    }

    // Scenarios: BLSZC-I08.
    function test_whenLiquidateLimitExceedsScanLimit_reverts(
        uint16 checks_,
        uint8 liquidate_
    ) public {
        checks_ = uint16(bound(checks_, 1, type(uint8).max - 1));
        liquidate_ = uint8(bound(liquidate_, checks_ + 1, type(uint8).max));
        vm.expectRevert(
            abi.encodeWithSelector(
                IBurnerLoansLiquidatorTask.BurnerLoansLiquidator_InvalidScanLimits.selector,
                checks_,
                liquidate_
            )
        );
        new BurnerLoansLiquidatorTask(_kernel, _liquidation, _lens, checks_, liquidate_, 1);
    }

    // Scenarios: BLSZC-P04.
    function test_whenConstructorGasLimitZero_reverts() public {
        vm.expectRevert(
            IBurnerLoansLiquidatorTask.BurnerLoansLiquidator_InvalidExecutionGasLimit.selector
        );
        new BurnerLoansLiquidatorTask(_kernel, _liquidation, _lens, 1, 1, 0);
    }

    // Scenarios: BLSZC-P01, BLSZC-P03, BLSZC-P05, BLSZC-N01.
    function test_whenConstructorBoundariesSeeded_thenAccepted() public {
        test_whenBindingsMatch_thenCoreIsDerived(_ALICE, 1, 1, 1);
        test_whenBindingsMatch_thenCoreIsDerived(
            _ALICE,
            type(uint16).max,
            type(uint8).max,
            type(uint32).max
        );
        test_whenBindingsMatch_thenCoreIsDerived(_ALICE, 501, 51, 1);
    }

    // Scenarios: BLSZC-I01.
    function test_whenLensZero_reverts() public {
        test_whenLensHasNoCode_reverts(address(0));
    }

    // Scenarios: BLSZC-P02.
    function test_whenLiquidateCoreGetterReverts_thenErrorPropagates() public {
        vm.mockCallRevert(
            address(_liquidation),
            abi.encodeCall(IBurnerLoansCoreBound.core, ()),
            abi.encodeWithSelector(BindingReadFailed.selector)
        );
        vm.expectRevert(BindingReadFailed.selector);
        new BurnerLoansLiquidatorTask(_kernel, _liquidation, _lens, 1, 1, 1);
    }

    // Scenarios: BLSZC-T01.
    function test_whenLensCoreGetterReverts_thenErrorPropagates() public {
        vm.mockCallRevert(
            address(_lens),
            abi.encodeCall(IBurnerLoansCoreBound.core, ()),
            abi.encodeWithSelector(BindingReadFailed.selector)
        );
        vm.expectRevert(BindingReadFailed.selector);
        new BurnerLoansLiquidatorTask(_kernel, _liquidation, _lens, 1, 1, 1);
    }

    // Scenarios: BLSZC-D15.
    function test_givenSameCoreLegacyLens_whenConstructed_reverts(address caller_) public {
        MockLegacyBurnerLoansLens legacy = new MockLegacyBurnerLoansLens(address(_core));
        vm.expectRevert(
            abi.encodeWithSelector(
                IBurnerLoansLiquidatorTask.BurnerLoansLiquidator_InvalidLens.selector,
                address(legacy)
            )
        );
        vm.prank(caller_);
        new BurnerLoansLiquidatorTask(
            _kernel,
            _liquidation,
            IBurnerLoansLens(address(legacy)),
            1,
            1,
            1
        );
    }

    // Scenarios: BLSZC-D16.
    function test_givenLensRejectsCurrentInterface_whenConstructed_reverts(address caller_) public {
        vm.mockCall(
            address(_lens),
            abi.encodeCall(IERC165.supportsInterface, (type(IBurnerLoansLens).interfaceId)),
            abi.encode(false)
        );
        _expectInvalidLens();
        vm.prank(caller_);
        _newTask();
    }

    // Scenarios: BLSZC-D17.
    function test_givenLensInterfaceProbeReverts_whenConstructed_reverts(address caller_) public {
        vm.mockCallRevert(
            address(_lens),
            abi.encodeCall(IERC165.supportsInterface, (type(IBurnerLoansLens).interfaceId)),
            abi.encodeWithSelector(BindingReadFailed.selector)
        );
        _expectInvalidLens();
        vm.prank(caller_);
        _newTask();
    }

    // Scenarios: BLSZC-D18.
    function test_givenLensInterfaceProbeMalformed_whenConstructed_reverts(address caller_) public {
        vm.mockCall(
            address(_lens),
            abi.encodeCall(IERC165.supportsInterface, (type(IBurnerLoansLens).interfaceId)),
            hex"01"
        );
        _expectInvalidLens();
        vm.prank(caller_);
        _newTask();
    }

    function _expectInvalidLens() private {
        vm.expectRevert(
            abi.encodeWithSelector(
                IBurnerLoansLiquidatorTask.BurnerLoansLiquidator_InvalidLens.selector,
                address(_lens)
            )
        );
    }

    function _newTask() private returns (BurnerLoansLiquidatorTask) {
        return new BurnerLoansLiquidatorTask(_kernel, _liquidation, _lens, 1, 1, 1);
    }

    function _expectInvalidCore(address core_) private {
        vm.expectRevert(
            abi.encodeWithSelector(
                IBurnerLoansLiquidatorTask.BurnerLoansLiquidatorTask_InvalidCore.selector,
                core_
            )
        );
    }

    function _mockCoreBinding(address core_) private {
        vm.mockCall(
            address(_liquidation),
            abi.encodeCall(IBurnerLoansCoreBound.core, ()),
            abi.encode(core_)
        );
        vm.mockCall(
            address(_lens),
            abi.encodeCall(IBurnerLoansCoreBound.core, ()),
            abi.encode(core_)
        );
    }

    // Scenarios: BLSZC-D07.
    function test_givenZeroCore_whenConstructed_reverts(address caller_) public {
        _mockCoreBinding(address(0));
        _expectInvalidCore(address(0));
        vm.prank(caller_);
        _newTask();
    }

    // Scenarios: BLSZC-D08.
    function test_givenEoaCore_whenConstructed_reverts(address caller_, address core_) public {
        vm.assume(core_ != address(0) && core_.code.length == 0);
        _mockCoreBinding(core_);
        _expectInvalidCore(core_);
        vm.prank(caller_);
        _newTask();
    }

    // Scenarios: BLSZC-D09.
    function test_givenMissingCoreInterface_whenConstructed_reverts(address caller_) public {
        bytes memory probe = abi.encodeCall(
            IERC165.supportsInterface,
            (type(IBurnerLoansCore).interfaceId)
        );
        vm.mockCall(address(_core), probe, abi.encode(false));
        _expectInvalidCore(address(_core));
        vm.prank(caller_);
        _newTask();
    }

    // Scenarios: BLSZC-D10.
    function test_givenRevertingCoreInterface_whenConstructed_reverts(address caller_) public {
        bytes memory probe = abi.encodeCall(
            IERC165.supportsInterface,
            (type(IBurnerLoansCore).interfaceId)
        );
        vm.mockCallRevert(address(_core), probe, hex"deadbeef");
        _expectInvalidCore(address(_core));
        vm.prank(caller_);
        _newTask();
    }

    // Scenarios: BLSZC-D11.
    function test_givenMalformedCoreInterface_whenConstructed_reverts(address caller_) public {
        bytes memory probe = abi.encodeCall(
            IERC165.supportsInterface,
            (type(IBurnerLoansCore).interfaceId)
        );
        vm.mockCall(address(_core), probe, hex"01");
        _expectInvalidCore(address(_core));
        vm.prank(caller_);
        _newTask();
    }

    // Scenarios: BLSZC-P06.
    function test_givenCoreLifecycle_whenConstructed(
        address caller_,
        bool active_,
        bool enabled_
    ) public {
        _setCoreLifecycle(active_, enabled_);
        test_whenBindingsMatch_thenCoreIsDerived(caller_, 1, 1, 1);
    }

    // Scenarios: BLSZC-P06.
    function test_whenCoreLifecycleStatesSeeded_thenAccepted() public {
        uint256 snapshot = vm.snapshotState();
        test_givenCoreLifecycle_whenConstructed(_ALICE, false, false);
        assertTrue(vm.revertToState(snapshot), "Restore disabled inactive Core");
        test_givenCoreLifecycle_whenConstructed(_ALICE, false, true);
        assertTrue(vm.revertToState(snapshot), "Restore enabled inactive Core");
        test_givenCoreLifecycle_whenConstructed(_ALICE, true, false);
        assertTrue(vm.revertToState(snapshot), "Restore disabled active Core");
        test_givenCoreLifecycle_whenConstructed(_ALICE, true, true);
        assertTrue(vm.revertToStateAndDelete(snapshot), "Restore enabled active Core");
    }

    // Scenarios: BLSZC-D12.
    function test_whenLiquidateKernelReadReverts_rejectsDependency(address caller_) public {
        vm.mockCallRevert(
            address(_liquidation),
            abi.encodeCall(_liquidation.kernel, ()),
            abi.encodeWithSelector(BindingReadFailed.selector)
        );
        _expectInvalidLiquidateDependency();
        vm.prank(caller_);
        _newTask();
    }

    // Scenarios: BLSZC-D12.
    function test_whenLiquidateKernelReadMalformed_rejectsDependency(
        address caller_,
        bool short_
    ) public {
        vm.mockCall(
            address(_liquidation),
            abi.encodeCall(_liquidation.kernel, ()),
            _malformedAddress(short_)
        );
        _expectInvalidLiquidateDependency();
        vm.prank(caller_);
        _newTask();
    }

    // Scenarios: BLSZC-T02.
    function test_whenLiquidateCoreBindingMalformed_reverts(address caller_, bool short_) public {
        vm.mockCall(
            address(_liquidation),
            abi.encodeCall(IBurnerLoansCoreBound.core, ()),
            _malformedAddress(short_)
        );
        // Solidity ABI decoding rejects malformed address returns without custom error data.
        vm.expectRevert(bytes(""));
        vm.prank(caller_);
        _newTask();
    }

    // Scenarios: BLSZC-T03.
    function test_whenLensCoreBindingMalformed_reverts(address caller_, bool short_) public {
        vm.mockCall(
            address(_lens),
            abi.encodeCall(IBurnerLoansCoreBound.core, ()),
            _malformedAddress(short_)
        );
        // Solidity ABI decoding rejects malformed address returns without custom error data.
        vm.expectRevert(bytes(""));
        vm.prank(caller_);
        _newTask();
    }

    // Scenarios: BLSZC-I09.
    function test_whenBothScanLimitsZero_reverts(address caller_) public {
        _expectInvalidScanLimits(0, 0);
        vm.prank(caller_);
        new BurnerLoansLiquidatorTask(_kernel, _liquidation, _lens, 0, 0, 1);
    }

    // Scenarios: BLSZC-I10.
    function test_whenScanLimitsInvalidAndGasZero_thenScanErrorWins(
        address caller_,
        uint16 checks_,
        uint8 liquidate_
    ) public {
        vm.assume(checks_ == 0 || liquidate_ == 0 || liquidate_ > checks_);
        _expectInvalidScanLimits(checks_, liquidate_);
        vm.prank(caller_);
        new BurnerLoansLiquidatorTask(_kernel, _liquidation, _lens, checks_, liquidate_, 0);
    }

    // Scenarios: BLSZC-I10.
    function test_whenInvalidScanFamiliesAndGasZeroSeeded_reverts() public {
        test_whenScanLimitsInvalidAndGasZero_thenScanErrorWins(_ALICE, 0, 0);
        test_whenScanLimitsInvalidAndGasZero_thenScanErrorWins(_ALICE, 0, type(uint8).max);
        test_whenScanLimitsInvalidAndGasZero_thenScanErrorWins(_ALICE, type(uint16).max, 0);
        test_whenScanLimitsInvalidAndGasZero_thenScanErrorWins(_ALICE, 1, 2);
    }

    // Scenarios: BLSZC-D13.
    function test_givenInactiveDisabledLiquidateAndForeignKernel_whenConstructed_reverts(
        address caller_,
        address otherKernel_
    ) public {
        vm.assume(otherKernel_ != address(_kernel));
        _setPolicyActive(address(_liquidation), false);
        _liquidation.disable("");
        vm.mockCall(
            address(_liquidation),
            abi.encodeCall(_liquidation.kernel, ()),
            abi.encode(otherKernel_)
        );
        vm.expectRevert(
            abi.encodeWithSelector(
                PolicyDependency.PolicyDependency_KernelMismatch.selector,
                address(_liquidation),
                address(_kernel),
                otherKernel_
            )
        );
        vm.prank(caller_);
        _newTask();
    }

    // Scenarios: BLSZC-D14.
    function test_givenInvalidLiquidateInterfaceAndZeroLimits_whenConstructed_thenInterfaceErrorWins(
        address caller_
    ) public {
        vm.mockCall(
            address(_liquidation),
            abi.encodeCall(IERC165.supportsInterface, (type(IBurnerLoansLiquidate).interfaceId)),
            abi.encode(false)
        );
        vm.expectRevert(
            abi.encodeWithSelector(
                IBurnerLoansLiquidatorTask.BurnerLoansLiquidator_InvalidLiquidationAction.selector,
                address(_liquidation)
            )
        );
        vm.prank(caller_);
        new BurnerLoansLiquidatorTask(_kernel, _liquidation, _lens, 0, 0, 0);
    }

    // Scenarios: BLSZC-P08.
    function test_givenMatchingKernelHasNoCode_whenConstructed_thenStoresBinding(
        address caller_,
        address kernel_
    ) public {
        vm.assume(kernel_.code.length == 0);
        vm.mockCall(
            address(_liquidation),
            abi.encodeCall(_liquidation.kernel, ()),
            abi.encode(kernel_)
        );
        vm.prank(caller_);
        BurnerLoansLiquidatorTask task = new BurnerLoansLiquidatorTask(
            Kernel(kernel_),
            _liquidation,
            _lens,
            1,
            1,
            1
        );
        assertEq(address(task.kernel()), kernel_, "Constructor stores the matching Kernel");
        assertFalse(task.isEnabled(), "Construction alone does not enable the task");
        assertEq(
            address(task.ROLES()),
            address(0),
            "Construction performs no dependency resolution"
        );
    }

    // Scenarios: BLSZC-P08.
    function test_whenKernelAddressBoundariesSeeded() public {
        test_givenMatchingKernelHasNoCode_whenConstructed_thenStoresBinding(_ALICE, address(0));
        test_givenMatchingKernelHasNoCode_whenConstructed_thenStoresBinding(
            _ALICE,
            address(type(uint160).max)
        );
    }

    function _expectInvalidLiquidateDependency() internal {
        vm.expectRevert(
            abi.encodeWithSelector(
                PolicyDependency.PolicyDependency_InvalidDependency.selector,
                address(_liquidation)
            )
        );
    }

    function _expectInvalidScanLimits(uint16 checks_, uint8 liquidate_) internal {
        vm.expectRevert(
            abi.encodeWithSelector(
                IBurnerLoansLiquidatorTask.BurnerLoansLiquidator_InvalidScanLimits.selector,
                checks_,
                liquidate_
            )
        );
    }

    function _malformedAddress(bool short_) internal pure returns (bytes memory) {
        return short_ ? bytes(hex"01") : abi.encode(uint256(1) << 160);
    }
}
// forge-lint: disable-end(literal-instead-of-constant,unsafe-typecast)
