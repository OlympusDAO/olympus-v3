// SPDX-License-Identifier: Unlicense
pragma solidity >=0.8.24;

// Interfaces
import {IBurnerLoansLens} from "src/policies/interfaces/burnerloans/IBurnerLoansLens.sol";
import {IBurnerLoansCoreBound} from "src/policies/interfaces/burnerloans/IBurnerLoansCoreBound.sol";

// Libraries
import {ADMIN_ROLE, BURNER_LOANS_ADMIN_ROLE, BURNER_LOANS_LIQUIDATOR_ROLE, HEART_ROLE} from "src/policies/utils/RoleDefinitions.sol";

// Contracts
import {MockLiquidatorTaskDependency} from "./fixtures/MockLiquidatorTaskDependency.sol";
import {Test} from "@forge-std-1.16.2/Test.sol";
import {Actions, Kernel, Policy} from "src/Kernel.sol";
import {OlympusRoles} from "src/modules/ROLES/OlympusRoles.sol";
import {RolesAdmin} from "src/policies/RolesAdmin.sol";
import {BurnerLoansLiquidate} from "src/policies/burnerloans/BurnerLoansLiquidate.sol";
import {BurnerLoansLiquidatorTask} from "src/policies/burnerloans/BurnerLoansLiquidatorTask.sol";
import {MockERC20} from "src/test/mocks/MockERC20.sol";

abstract contract BurnerLoansLiquidatorTaskTest is Test {
    error UnexpectedOperationalRead();

    address internal _liquidatorHeart;

    address internal constant _ALICE = address(0xA11CE);
    address internal constant _BOB = address(0xB0B);
    address internal constant _DAVE = address(0xDA9E);
    uint32 internal constant _EXECUTION_GAS_LIMIT = 10_000_000;
    uint32 internal constant _GRACE_PERIOD = 7 days;

    Kernel internal _kernel;
    OlympusRoles internal _roles;
    address internal _liquidatorExecutor = makeAddr("liquidator executor");
    address internal _liquidatorRolesAdministrator = makeAddr("liquidator roles administrator");
    address internal _liquidatorAdmin = makeAddr("liquidator admin");
    RolesAdmin internal _rolesAdmin;
    MockLiquidatorTaskDependency internal _core;
    BurnerLoansLiquidate internal _liquidation;
    IBurnerLoansLens internal _lens;
    BurnerLoansLiquidatorTask internal _task;
    MockERC20 internal _asset;
    MockERC20 internal _otherAsset;

    function setUp() public virtual {
        vm.prank(_liquidatorExecutor);
        _kernel = new Kernel();
        _roles = new OlympusRoles(_kernel);
        vm.prank(_liquidatorRolesAdministrator);
        _rolesAdmin = new RolesAdmin(_kernel);
        _core = new MockLiquidatorTaskDependency(_kernel, address(0));
        _liquidation = BurnerLoansLiquidate(
            address(new MockLiquidatorTaskDependency(_kernel, address(_core)))
        );
        _lens = IBurnerLoansLens(
            address(new MockLiquidatorTaskDependency(_kernel, address(_core)))
        );
        _asset = new MockERC20("Asset", "AST", 6);
        _otherAsset = new MockERC20("Other", "OTH", 6);
        _core.setAssetRegistered(address(_asset), true);
        _core.setAssetRegistered(address(_otherAsset), true);
        _executeLiquidatorKernelAction(Actions.InstallModule, address(_roles));
        _executeLiquidatorKernelAction(Actions.ActivatePolicy, address(_rolesAdmin));
        _executeLiquidatorKernelAction(Actions.ActivatePolicy, address(_core));
        _executeLiquidatorKernelAction(Actions.ActivatePolicy, address(_liquidation));
        _grantLiquidatorRole(ADMIN_ROLE, _liquidatorAdmin);
        _liquidatorHeart = makeAddr("liquidatorHeart");
        _grantLiquidatorRole(HEART_ROLE, _liquidatorHeart);
        _task = new BurnerLoansLiquidatorTask(
            _kernel,
            _liquidation,
            _lens,
            500,
            25,
            _EXECUTION_GAS_LIMIT
        );
        _executeLiquidatorKernelAction(Actions.ActivatePolicy, address(_task));
        _grantLiquidatorRole(BURNER_LOANS_LIQUIDATOR_ROLE, address(_task));
        vm.prank(_liquidatorAdmin);
        _task.enable("");
    }

    modifier givenTaskDisabled() {
        _setTaskEnabled(false);
        _;
    }

    modifier givenTaskReEnabled() {
        _setTaskEnabled(false);
        vm.prank(_liquidatorAdmin);
        _task.reEnable();
        _;
    }

    function _setTaskEnabled(bool enabled_) internal {
        if (_task.isEnabled() == enabled_) return;
        if (enabled_) {
            vm.prank(_liquidatorAdmin);
            _task.enable("");
        } else {
            vm.prank(_liquidatorAdmin);
            _task.disable("");
        }
    }

    function _setPolicyActive(address policy_, bool active_) internal {
        if (_kernel.isPolicyActive(Policy(policy_)) == active_) return;
        _executeLiquidatorKernelAction(
            active_ ? Actions.ActivatePolicy : Actions.DeactivatePolicy,
            policy_
        );
    }

    function _grantTaskAdmin(address caller_, uint8 roleClass_) internal {
        vm.assume(caller_ != address(0));
        vm.assume(
            !_roles.hasRole(caller_, ADMIN_ROLE) &&
                !_roles.hasRole(caller_, BURNER_LOANS_ADMIN_ROLE)
        );
        if (roleClass_ != 1) _grantLiquidatorRole(ADMIN_ROLE, caller_);
        if (roleClass_ != 0) _grantLiquidatorRole(BURNER_LOANS_ADMIN_ROLE, caller_);
    }

    function _seedTaskAdmins() internal returns (address[3] memory callers) {
        callers = [
            makeAddr("task admin only"),
            makeAddr("task burner loans admin only"),
            makeAddr("task both admin roles")
        ];
        _grantTaskAdmin(callers[0], 0);
        _grantTaskAdmin(callers[1], 1);
        _grantTaskAdmin(callers[2], 2);
    }

    function _breakRoleReads() internal {
        vm.mockCallRevert(
            address(_roles),
            bytes(""),
            abi.encodeWithSelector(UnexpectedOperationalRead.selector)
        );
    }

    function _setCoreLifecycle(bool active_, bool enabled_) internal {
        if (!enabled_) _core.disable("");
        if (!active_) _executeLiquidatorKernelAction(Actions.DeactivatePolicy, address(_core));
    }

    function _breakOperationalReads() internal {
        bytes memory failure = abi.encodeWithSelector(UnexpectedOperationalRead.selector);
        vm.mockCallRevert(address(_core), bytes(""), failure);
        vm.mockCallRevert(address(_liquidation), bytes(""), failure);
        vm.mockCallRevert(address(_lens), bytes(""), failure);
    }

    function _activationRead(
        uint8 read_
    ) internal view returns (address target, bytes memory input) {
        if (read_ == 2) return (address(_liquidation), abi.encodeCall(_liquidation.isEnabled, ()));
        target = read_ == 0 ? address(_liquidation) : address(_lens);
        input = abi.encodeCall(IBurnerLoansCoreBound.core, ());
    }

    function _mockMalformedActivationRead(uint8 read_, bool short_) internal {
        (address target, bytes memory input) = _activationRead(read_);
        bytes memory output = short_
            ? bytes(hex"01")
            : abi.encode(read_ == 2 ? uint256(2) : uint256(1) << 160);
        vm.mockCall(target, input, output);
    }

    function _activationState() internal view returns (bytes32) {
        return keccak256(abi.encode(_registryState(), _task.isEnabled(), _task.lastTransitionAt()));
    }

    function _registryState() internal view returns (bytes32) {
        return
            keccak256(
                abi.encode(
                    _task.getAssets(),
                    _task.nextAssetIndex(),
                    _task.expiredAssetCursor(address(_asset)),
                    _task.unhealthyAssetCursor(address(_asset)),
                    _task.expiredAssetCursor(address(_otherAsset)),
                    _task.unhealthyAssetCursor(address(_otherAsset))
                )
            );
    }

    function _mockCount(uint256 population_) internal {
        MockLiquidatorTaskDependency(address(_lens)).setPopulation(address(_asset), population_);
    }

    function _boundedScan(address asset_, uint256 start_) internal view returns (bytes memory) {
        return
            abi.encodeCall(
                IBurnerLoansLens.getUnhealthyBorrowersBoundedFor,
                (
                    address(_task),
                    asset_,
                    start_,
                    uint256(_task.maxBorrowersToCheck()),
                    uint256(_task.maxBorrowersToLiquidate())
                )
            );
    }

    function _one(address account_) internal pure returns (address[] memory accounts) {
        accounts = new address[](1);
        accounts[0] = account_;
    }

    function _two(
        address first_,
        address second_
    ) internal pure returns (address[] memory accounts) {
        accounts = new address[](2);
        accounts[0] = first_;
        accounts[1] = second_;
    }

    function _setBothBorrowerCursors(address asset_, uint256 index_) internal {
        vm.prank(_liquidatorAdmin);
        _task.setExpiredAssetCursor(asset_, index_);
        vm.prank(_liquidatorAdmin);
        _task.setUnhealthyAssetCursor(asset_, index_);
    }

    function _executeAsHeart(BurnerLoansLiquidatorTask task_) internal {
        vm.prank(_liquidatorHeart);
        task_.execute();
    }

    function _executeLiquidatorKernelAction(Actions action_, address target_) internal {
        vm.prank(_liquidatorExecutor);
        _kernel.executeAction(action_, target_);
    }

    function _grantLiquidatorRole(bytes32 role_, address account_) internal {
        vm.prank(_liquidatorRolesAdministrator);
        _rolesAdmin.grantRole(role_, account_);
    }

    function _revokeLiquidatorRole(bytes32 role_, address account_) internal {
        vm.prank(_liquidatorRolesAdministrator);
        _rolesAdmin.revokeRole(role_, account_);
    }
}
