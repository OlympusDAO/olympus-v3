// SPDX-License-Identifier: AGPL-3.0-only
/// forge-lint: disable-start(mixed-case-function,mixed-case-variable)
pragma solidity ^0.8.15;

// ============  INTERFACES ============ //

import {IERC165} from "@openzeppelin-5.7.0/interfaces/IERC165.sol";
import {IVersioned} from "src/interfaces/IVersioned.sol";

// =========== LIBRARIES ===========
import {TransferHelper} from "libraries/TransferHelper.sol";
import {ERC20} from "@solmate-6.2.0/tokens/ERC20.sol";

// =========== CONTRACTS ===========
import {MINTRv1} from "modules/MINTR/MINTR.v1.sol";
import {ROLESv1} from "modules/ROLES/ROLES.v1.sol";
import {TRSRYv1} from "modules/TRSRY/TRSRY.v1.sol";
import {Kernel, Keycode, Permissions, Policy, toKeycode} from "src/Kernel.sol";
import {PolicyEnabler} from "src/policies/utils/PolicyEnabler.sol";

/// @title Olympus Burner Policy
/// @notice Olympus Burner Policy Contract
/// @dev This policy is to enable burning of OHM by the DAO MS to support test runs of new products which have not been automated yet.
///      This policy will be removed once the protocol completes feature development and the DAO no longer needs to test products.
///      This policy requires categories to be created to designate the purpose for burned OHM, which can be tracked externally from automated systems.
contract Burner is Policy, PolicyEnabler, IVersioned {
    using TransferHelper for ERC20;

    // ========== ERRORS ========== //

    error Burner_CategoryNotApproved();
    error Burner_CategoryApproved();

    // ========== EVENTS ========== //

    event Burn(address indexed from, bytes32 indexed category, uint256 amount);
    event CategoryAdded(bytes32 category);
    event CategoryRemoved(bytes32 category);

    // ========== STATE ========== //

    /// forge-lint: disable-start(mixed-case-variable)

    // Modules
    TRSRYv1 internal TRSRY;
    MINTRv1 internal MINTR;

    // ROLES is already declared in PolicyAdmin/PolicyEnabler

    // Olympus contract dependencies
    /// @notice OHM token
    ERC20 public immutable OHM;

    // Burn metadata
    /// @notice List of approved categories for logging OHM burns
    bytes32[] public categories;

    /// @notice Whether a category is approved for logging
    /// @dev This is used to prevent logging of burn events that are not consistent with standardized names
    mapping(bytes32 => bool) public categoryApproved;

    /// forge-lint: disable-end(mixed-case-variable)

    // ========= POLICY SETUP ========= //

    constructor(Kernel kernel_, ERC20 ohm_) Policy(kernel_) {
        OHM = ohm_;

        // Disabled by default
    }

    /// @inheritdoc Policy
    function configureDependencies() external override returns (Keycode[] memory dependencies) {
        // The fixed-length array matches the following dependency or permission entries.
        // forge-lint: disable-next-line(literal-instead-of-constant)
        dependencies = new Keycode[](3);
        dependencies[0] = toKeycode("TRSRY");
        dependencies[1] = toKeycode("MINTR");
        dependencies[2] = toKeycode("ROLES");

        TRSRY = TRSRYv1(getModuleAddress(dependencies[0]));
        MINTR = MINTRv1(getModuleAddress(dependencies[1]));
        ROLES = ROLESv1(getModuleAddress(dependencies[2]));

        // Kernel dependency compatibility is keyed on the module's major version.
        // forge-lint: disable-next-line(unused-return)
        (uint8 trsryMajor, ) = TRSRY.VERSION();
        // Kernel dependency compatibility is keyed on the module's major version.
        // forge-lint: disable-next-line(unused-return)
        (uint8 mintrMajor, ) = MINTR.VERSION();
        // Kernel dependency compatibility is keyed on the module's major version.
        // forge-lint: disable-next-line(unused-return)
        (uint8 rolesMajor, ) = ROLES.VERSION();

        // Ensure Modules are using the expected major version.
        // Modules should be sorted in alphabetical order.
        bytes memory expected = abi.encode([1, 1, 1]);
        if (mintrMajor != 1 || rolesMajor != 1 || trsryMajor != 1)
            revert Policy_WrongModuleVersion(expected);

        // Approve MINTR for burning OHM (called here so that it is re-approved on updates)
        OHM.safeApprove(address(MINTR), type(uint256).max);
    }

    /// @inheritdoc Policy
    function requestPermissions() external view override returns (Permissions[] memory requests) {
        Keycode trsryKeycode = toKeycode("TRSRY");

        // The fixed-length array matches the following dependency or permission entries.
        // forge-lint: disable-next-line(literal-instead-of-constant)
        requests = new Permissions[](3);
        requests[0] = Permissions({keycode: MINTR.KEYCODE(), funcSelector: MINTR.burnOhm.selector});
        requests[1] = Permissions({
            keycode: trsryKeycode,
            funcSelector: TRSRY.withdrawReserves.selector
        });
        requests[2] = Permissions({
            keycode: trsryKeycode,
            funcSelector: TRSRY.increaseWithdrawApproval.selector
        });
    }

    // ========= BURN FUNCTIONS ========= //

    modifier onlyApproved(bytes32 category_) {
        _onlyApproved(category_);
        _;
    }

    function _onlyApproved(bytes32 category_) internal view {
        if (!categoryApproved[category_]) revert Burner_CategoryNotApproved();
    }

    /// @notice Burn OHM from the treasury
    /// @param amount_ Amount of OHM to burn
    function burnFromTreasury(
        uint256 amount_,
        bytes32 category_
    ) external onlyEnabled onlyRole("burner_admin") onlyApproved(category_) {
        // Withdraw OHM from the treasury
        TRSRY.increaseWithdrawApproval(address(this), OHM, amount_);
        TRSRY.withdrawReserves(address(this), OHM, amount_);

        // Burn the OHM
        MINTR.burnOhm(address(this), amount_);

        // Emit a burn event
        emit Burn(address(TRSRY), category_, amount_);
    }

    /// @notice Burn OHM from an address
    /// @param from_ Address to burn OHM from
    /// @param amount_ Amount of OHM to burn
    /// @dev Burning OHM from an address requires it to have approved the MINTR for their OHM.
    ///      Here, we transfer from the user and burn from this address to avoid approving a
    ///      a different contract.
    function burnFrom(
        address from_,
        uint256 amount_,
        bytes32 category_
    ) external onlyEnabled onlyRole("burner_admin") onlyApproved(category_) {
        // Transfer OHM from the user to this contract
        // The burner role, category approval and holder's token allowance authorize this burn.
        // forge-lint: disable-next-line(arbitrary-send-erc20)
        OHM.safeTransferFrom(from_, address(this), amount_);

        // Burn the OHM
        MINTR.burnOhm(address(this), amount_);

        // Emit a burn event
        emit Burn(from_, category_, amount_);
    }

    /// @notice Burn OHM in this contract
    /// @param amount_ Amount of OHM to burn
    function burn(
        uint256 amount_,
        bytes32 category_
    ) external onlyEnabled onlyRole("burner_admin") onlyApproved(category_) {
        // Burn the OHM
        MINTR.burnOhm(address(this), amount_);

        // Emit a burn event
        emit Burn(address(this), category_, amount_);
    }

    // ========== ADMIN FUNCTIONS ========== //

    /// @notice Add a category to the list of approved burn categories
    /// @param category_ Category to add
    function addCategory(bytes32 category_) external onlyEnabled onlyRole("burner_admin") {
        if (categoryApproved[category_]) revert Burner_CategoryApproved();
        categories.push(category_);
        categoryApproved[category_] = true;

        emit CategoryAdded(category_);
    }

    /// @notice Remove a category from the list of approved burn categories
    /// @param category_ Category to remove
    function removeCategory(bytes32 category_) external onlyEnabled onlyRole("burner_admin") {
        if (!categoryApproved[category_]) revert Burner_CategoryNotApproved();
        uint256 len = categories.length;
        for (uint256 i; i < len; ++i) {
            if (categories[i] == category_) {
                // Swap-and-pop updates the array at the removed entry before returning.
                // forge-lint: disable-next-line(costly-loop)
                categories[i] = categories[len - 1];
                categories.pop();
                break;
            }
        }
        categoryApproved[category_] = false;

        emit CategoryRemoved(category_);
    }

    // =========  VERSION ========= //

    /// @inheritdoc IVersioned
    function VERSION() external pure returns (uint8, uint8) {
        return (1, 0);
    }

    // =========  ERC165 ========= //

    /// @notice ERC165 interface support
    /// @dev    Supports IERC165, IVersioned, and IEnabler (via PolicyEnabler)
    function supportsInterface(bytes4 interfaceId) public view virtual override returns (bool) {
        return
            interfaceId == type(IERC165).interfaceId ||
            interfaceId == type(IVersioned).interfaceId ||
            super.supportsInterface(interfaceId);
    }

    // ========== VIEW FUNCTIONS ========== //

    /// @notice Get the list of approved burn categories
    function getCategories() external view returns (bytes32[] memory) {
        return categories;
    }
}
/// forge-lint: disable-end(mixed-case-function,mixed-case-variable)
