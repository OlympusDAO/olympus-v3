// SPDX-License-Identifier: AGPL-3.0-only
pragma solidity ^0.8.24;

// Interfaces
import {ERC165Checker} from "@openzeppelin-5.7.0/utils/introspection/ERC165Checker.sol";
import {IVersioned} from "src/interfaces/IVersioned.sol";
import {IYieldRepurchaseFacilityV2} from "src/policies/interfaces/yield-repurchase-facility/IYieldRepurchaseFacilityV2.sol";
import {IYieldRepurchaseFacilityV2Config} from "src/policies/interfaces/yield-repurchase-facility/IYieldRepurchaseFacilityV2Config.sol";
import {IYieldRepurchaseFacilityV2View} from "src/policies/interfaces/yield-repurchase-facility/IYieldRepurchaseFacilityV2View.sol";
import {IYieldRepurchaseFacilityV2Write} from "src/policies/interfaces/yield-repurchase-facility/IYieldRepurchaseFacilityV2Write.sol";
import {IConfigOperator} from "src/policies/interfaces/utils/IConfigOperator.sol";

// Libraries
import {PolicyDependency} from "src/libraries/PolicyDependency.sol";
import {YieldRepurchaseFacilityV2Constants} from "src/policies/yield-repurchase-facility/libraries/YieldRepurchaseFacilityV2Constants.sol";
import {YieldRepurchaseFacilityV2ValidationLib} from "src/policies/yield-repurchase-facility/libraries/YieldRepurchaseFacilityV2ValidationLib.sol";

// Contracts
import {EnablerV2} from "src/bases/EnablerV2.sol";
import {ReEnablerGracePeriod} from "src/bases/ReEnablerGracePeriod.sol";
import {Kernel, Keycode, Permissions, Policy} from "src/Kernel.sol";
import {ROLESv1} from "src/modules/ROLES/ROLES.v1.sol";
import {ConfigOperatorSingleStep} from "src/policies/utils/ConfigOperatorSingleStep.sol";
import {PolicyEnablerV2} from "src/policies/utils/PolicyEnablerV2.sol";

// Constants
import {ADMIN_ROLE, YRF_ADMIN_ROLE} from "src/policies/utils/RoleDefinitions.sol";

/// @title YieldRepurchaseFacilityV2Config
/// @notice The configuration policy of YieldRepurchaseFacilityV2: the configurator the facility
///         accepts for its configuration setters.
/// @dev The policy stores only the facility binding. Every setter forwards to the facility,
///      which validates the call, stores the value, and emits the event. The operator setters
///      accept the config operator of `ConfigOperatorSingleStep`, meant to be
///      `YieldRepurchaseFacilityV2ConfigTimelock`, and the admin role; the admin setters accept
///      the admin role only. Every setter requires this policy to be an active policy of its
///      kernel and to be enabled, and none requires the facility to be enabled: the facility
///      applies its configuration setters while disabled, so a correction can be applied before
///      the facility is re-enabled. `setConfigOperator` (admin) requires this policy to be an
///      active policy of its kernel and does not depend on the enabled state, so the config
///      operator can be rotated or revoked while this policy is disabled.
///
///      The validation functions apply the value rules of the operator setters
///      (`YieldRepurchaseFacilityV2ValidationLib`, which the facility compiles as well) to the
///      live state of the facility, read through its getters, so that the config timelock can
///      reject an action when it is queued. Each of them first requires the bound facility to
///      be an active policy of this policy's kernel (`_requireFacilityActive`), the condition
///      under which the facility setter accepts the call. They apply no authorization gate
///      and no enabled-state gate, and do not read the Kernel activity of this policy. The
///      facility setter applies the same rules again when the action executes, and stays the
///      final check.
///
///      Lifecycle: `enable` (admin) and `reEnable` (yrf_admin, within the grace window) require
///      this policy to be an active policy of its kernel, and the bound facility to advertise
///      the interfaces `setFacility` requires, to be an active policy of that kernel, to report
///      it as its own, and to name this policy as its configurator; `disable` (emergency or
///      admin) leaves the binding and the config operator in place and is available while this
///      policy is not an active policy of its kernel.
///      `enable` and `disable` accept only an empty payload. The grace window is strictly
///      shorter than one weekly cycle of the facility (`MAX_GRACE_PERIOD`). The facility is
///      bound once through `setFacility`, while this policy is disabled.
///
///      The admin role is expected to be held only by the OCG timelock, so every admin-gated
///      function of this contract is de-facto timelocked.
contract YieldRepurchaseFacilityV2Config is
    Policy,
    ReEnablerGracePeriod,
    PolicyEnablerV2,
    ConfigOperatorSingleStep,
    IYieldRepurchaseFacilityV2Config,
    IVersioned
{
    // ========== CONSTANTS ========== //

    /// @inheritdoc IYieldRepurchaseFacilityV2Config
    uint32 public constant override MAX_GRACE_PERIOD =
        YieldRepurchaseFacilityV2Constants.MAX_GRACE_PERIOD;

    /// @notice The number of interfaces `setFacility`, `enable`, and `reEnable` require the
    ///         facility to advertise: `IYieldRepurchaseFacilityV2Write` and
    ///         `IYieldRepurchaseFacilityV2View`.
    uint256 internal constant _FACILITY_INTERFACE_COUNT = 2;

    /// @notice Keycode for the ROLES module dependency.
    /// @dev Pre-computed to avoid the runtime cost of `toKeycode("ROLES")`.
    Keycode internal constant _KEYCODE_ROLES = Keycode.wrap(0x524f4c4553); // toKeycode("ROLES")

    // ========== STATE ========== //

    /// @inheritdoc IYieldRepurchaseFacilityV2Config
    address public override facility;

    // ========== CONSTRUCTOR ========== //

    /// @notice Deploys an unbound configuration policy.
    /// @dev The facility is bound once after deployment through `setFacility`. The policy
    ///      starts disabled.
    ///
    ///      Reverts if:
    ///      - `kernel_` is the zero address (`IYieldRepurchaseFacilityV2Config_ZeroAddress`).
    ///      - `gracePeriod_` is zero or not less than `MAX_GRACE_PERIOD`.
    /// @param kernel_ The Olympus Kernel.
    /// @param gracePeriod_ The initial re-enable grace window, in seconds.
    constructor(
        Kernel kernel_,
        uint32 gracePeriod_
    ) Policy(kernel_) ReEnablerGracePeriod(gracePeriod_) {
        if (address(kernel_) == address(0)) revert IYieldRepurchaseFacilityV2Config_ZeroAddress();
        _requireValidGracePeriod(gracePeriod_);

        // Disabled by default by EnablerV2
    }

    // ========== POLICY SETUP ========== //

    /// @inheritdoc Policy
    /// @dev Reverts if:
    ///      - The ROLES module does not report major version 1.
    function configureDependencies() external override returns (Keycode[] memory dependencies) {
        dependencies = new Keycode[](1);
        dependencies[0] = _KEYCODE_ROLES;

        ROLES = ROLESv1(getModuleAddress(dependencies[0]));

        // ROLES compatibility depends only on its major version
        // forge-lint: disable-next-line(unused-return)
        (uint8 rolesMajor, ) = ROLES.VERSION();
        if (rolesMajor != 1) revert Policy_WrongModuleVersion(abi.encode([1]));

        return dependencies;
    }

    /// @inheritdoc Policy
    /// @dev The policy does not request module permissions.
    function requestPermissions() external pure override returns (Permissions[] memory requests) {
        requests = new Permissions[](0);
    }

    /// @inheritdoc IVersioned
    function VERSION() external pure override returns (uint8 major, uint8 minor) {
        return (1, 0);
    }

    // ========== GATES ========== //

    /// @notice Reverts with `IYieldRepurchaseFacilityV2Config_PolicyNotActive` unless this
    ///         policy is an active policy of its kernel.
    modifier givenActive() {
        _requireActive();
        _;
    }

    /// @notice Reverts with `NotAuthorised` unless the caller is the config operator or holds
    ///         the admin role.
    modifier onlyConfigOperatorOrAdmin() {
        _requireAuthorized(!_isConfigOperator(msg.sender) && !_isAdmin(msg.sender));
        _;
    }

    // ========== FACILITY BINDING ========== //

    /// @inheritdoc IYieldRepurchaseFacilityV2Config
    /// @dev The binding is revalidated by `enable` and `reEnable`, together with the reverse
    ///      link `configurator()` of the facility, which the facility only sets once this
    ///      policy reports it as its `facility()`.
    ///
    ///      Reverts if:
    ///      - This policy is not an active policy of its kernel
    ///        (`IYieldRepurchaseFacilityV2Config_PolicyNotActive`).
    ///      - The contract is enabled.
    ///      - The caller does not hold the admin role.
    ///      - A facility is already bound.
    ///      - `facility_` is the zero address, or does not advertise
    ///        `IYieldRepurchaseFacilityV2Write` and `IYieldRepurchaseFacilityV2View` through
    ///        ERC165 (`IYieldRepurchaseFacilityV2Config_InvalidFacility`).
    ///      - `facility_` does not report this policy's kernel through a readable `kernel()`,
    ///        or is not an active policy of it (`PolicyDependency` errors).
    // `_requireFacilityInterfaces` rejects the zero address
    // forge-lint: disable-next-item(missing-zero-check)
    function setFacility(
        address facility_
    ) external override givenActive givenDisabled onlyAdminRole {
        if (facility != address(0)) revert IYieldRepurchaseFacilityV2Config_FacilityAlreadySet();
        _requireFacilityInterfaces(facility_);
        _requireFacilityActive(facility_);

        facility = facility_;
        emit FacilitySet(facility_);
    }

    // ========== ADMIN FUNCTIONS ========== //

    /// @inheritdoc IYieldRepurchaseFacilityV2Config
    /// @dev Reverts if:
    ///      - This policy is not an active policy of its kernel
    ///        (`IYieldRepurchaseFacilityV2Config_PolicyNotActive`).
    ///      - The contract is disabled.
    ///      - The caller does not hold the admin role.
    ///      - The facility rejects the call (see
    ///        `YieldRepurchaseFacilityV2.addAsset`).
    function addAsset(
        IYieldRepurchaseFacilityV2.AddAssetParams calldata params_
    ) external override givenActive givenEnabled onlyAdminRole {
        _facility().addAsset(params_);
    }

    /// @inheritdoc IYieldRepurchaseFacilityV2Config
    /// @dev Reverts if:
    ///      - This policy is not an active policy of its kernel
    ///        (`IYieldRepurchaseFacilityV2Config_PolicyNotActive`).
    ///      - The contract is disabled.
    ///      - The caller does not hold the admin role.
    ///      - The facility rejects the call (see `YieldRepurchaseFacilityV2.removeAsset`).
    function removeAsset(address vault_) external override givenActive givenEnabled onlyAdminRole {
        _facility().removeAsset(vault_);
    }

    /// @inheritdoc IYieldRepurchaseFacilityV2Config
    /// @dev Reverts if:
    ///      - This policy is not an active policy of its kernel
    ///        (`IYieldRepurchaseFacilityV2Config_PolicyNotActive`).
    ///      - The contract is disabled.
    ///      - The caller does not hold the admin role.
    ///      - The facility rejects the call (see `YieldRepurchaseFacilityV2.replaceAsset`).
    function replaceAsset(
        address vault_,
        address newVault_
    ) external override givenActive givenEnabled onlyAdminRole {
        _facility().replaceAsset(vault_, newVault_);
    }

    /// @inheritdoc IYieldRepurchaseFacilityV2Config
    /// @dev Reverts if:
    ///      - This policy is not an active policy of its kernel
    ///        (`IYieldRepurchaseFacilityV2Config_PolicyNotActive`).
    ///      - The contract is disabled.
    ///      - The caller does not hold the admin role.
    ///      - The facility rejects the call (see
    ///        `YieldRepurchaseFacilityV2.refreshAsyncRedeem`).
    function refreshAsyncRedeem(
        address vault_
    ) external override givenActive givenEnabled onlyAdminRole {
        _facility().refreshAsyncRedeem(vault_);
    }

    /// @inheritdoc IYieldRepurchaseFacilityV2Config
    /// @dev Reverts if:
    ///      - This policy is not an active policy of its kernel
    ///        (`IYieldRepurchaseFacilityV2Config_PolicyNotActive`).
    ///      - The contract is disabled.
    ///      - The caller does not hold the admin role.
    ///      - The facility rejects the call (see `YieldRepurchaseFacilityV2.setBackingVault`).
    function setBackingVault(
        address vault_
    ) external override givenActive givenEnabled onlyAdminRole {
        _facility().setBackingVault(vault_);
    }

    /// @inheritdoc IYieldRepurchaseFacilityV2Config
    /// @dev Reverts if:
    ///      - This policy is not an active policy of its kernel
    ///        (`IYieldRepurchaseFacilityV2Config_PolicyNotActive`).
    ///      - The contract is disabled.
    ///      - The caller does not hold the admin role.
    ///      - The facility rejects the call (see
    ///        `YieldRepurchaseFacilityV2.setClearinghouseOffset`).
    function setClearinghouseOffset(
        address clearinghouse_,
        uint256 offset_
    ) external override givenActive givenEnabled onlyAdminRole {
        _facility().setClearinghouseOffset(clearinghouse_, offset_);
    }

    /// @inheritdoc IYieldRepurchaseFacilityV2Config
    /// @dev Reverts if:
    ///      - This policy is not an active policy of its kernel
    ///        (`IYieldRepurchaseFacilityV2Config_PolicyNotActive`).
    ///      - The contract is disabled.
    ///      - The caller does not hold the admin role.
    ///      - The facility rejects the call (see
    ///        `YieldRepurchaseFacilityV2.includeClearinghouse`).
    function includeClearinghouse(
        address clearinghouse_,
        address reserve_
    ) external override givenActive givenEnabled onlyAdminRole {
        _facility().includeClearinghouse(clearinghouse_, reserve_);
    }

    /// @inheritdoc IYieldRepurchaseFacilityV2Config
    /// @dev Reverts if:
    ///      - This policy is not an active policy of its kernel
    ///        (`IYieldRepurchaseFacilityV2Config_PolicyNotActive`).
    ///      - The contract is disabled.
    ///      - The caller does not hold the admin role.
    ///      - The facility rejects the call (see
    ///        `YieldRepurchaseFacilityV2.resetClearinghouse`).
    function resetClearinghouse(
        address clearinghouse_
    ) external override givenActive givenEnabled onlyAdminRole {
        _facility().resetClearinghouse(clearinghouse_);
    }

    /// @inheritdoc IYieldRepurchaseFacilityV2Config
    /// @dev Reverts if:
    ///      - This policy is not an active policy of its kernel
    ///        (`IYieldRepurchaseFacilityV2Config_PolicyNotActive`).
    ///      - The contract is disabled.
    ///      - The caller does not hold the admin role.
    ///      - The facility rejects the call (see
    ///        `YieldRepurchaseFacilityV2.setClearinghouseYieldCap`).
    function setClearinghouseYieldCap(
        address vault_,
        uint128 newCap_
    ) external override givenActive givenEnabled onlyAdminRole {
        _facility().setClearinghouseYieldCap(vault_, newCap_);
    }

    /// @inheritdoc IYieldRepurchaseFacilityV2Config
    /// @dev Reverts if:
    ///      - This policy is not an active policy of its kernel
    ///        (`IYieldRepurchaseFacilityV2Config_PolicyNotActive`).
    ///      - The contract is disabled.
    ///      - The caller does not hold the admin role.
    ///      - The facility rejects the call (see
    ///        `YieldRepurchaseFacilityV2.setWeeklyYieldCap`).
    function setWeeklyYieldCap(
        address vault_,
        uint128 newCap_
    ) external override givenActive givenEnabled onlyAdminRole {
        _facility().setWeeklyYieldCap(vault_, newCap_);
    }

    // ========== OPERATOR FUNCTIONS ========== //

    /// @inheritdoc IYieldRepurchaseFacilityV2Config
    /// @dev Reverts if:
    ///      - This policy is not an active policy of its kernel
    ///        (`IYieldRepurchaseFacilityV2Config_PolicyNotActive`).
    ///      - The contract is disabled.
    ///      - The caller is neither the config operator nor an admin.
    ///      - The facility rejects the call (see
    ///        `YieldRepurchaseFacilityV2.setYieldBuybackShare`).
    function setYieldBuybackShare(
        address vault_,
        uint256 newShare_
    ) external override givenActive givenEnabled onlyConfigOperatorOrAdmin {
        _facility().setYieldBuybackShare(vault_, newShare_);
    }

    /// @inheritdoc IYieldRepurchaseFacilityV2Config
    /// @dev Reverts if:
    ///      - This policy is not an active policy of its kernel
    ///        (`IYieldRepurchaseFacilityV2Config_PolicyNotActive`).
    ///      - The contract is disabled.
    ///      - The caller is neither the config operator nor an admin.
    ///      - The facility rejects the call (see `YieldRepurchaseFacilityV2.setSellShares`).
    function setSellShares(
        address vault_,
        bool sellShares_
    ) external override givenActive givenEnabled onlyConfigOperatorOrAdmin {
        _facility().setSellShares(vault_, sellShares_);
    }

    /// @inheritdoc IYieldRepurchaseFacilityV2Config
    /// @dev Reverts if:
    ///      - This policy is not an active policy of its kernel
    ///        (`IYieldRepurchaseFacilityV2Config_PolicyNotActive`).
    ///      - The contract is disabled.
    ///      - The caller is neither the config operator nor an admin.
    ///      - The facility rejects the call (see `YieldRepurchaseFacilityV2.setInitialDiscount`).
    function setInitialDiscount(
        uint256 initialDiscount_
    ) external override givenActive givenEnabled onlyConfigOperatorOrAdmin {
        _facility().setInitialDiscount(initialDiscount_);
    }

    /// @inheritdoc IYieldRepurchaseFacilityV2Config
    /// @dev Reverts if:
    ///      - This policy is not an active policy of its kernel
    ///        (`IYieldRepurchaseFacilityV2Config_PolicyNotActive`).
    ///      - The contract is disabled.
    ///      - The caller is neither the config operator nor an admin.
    ///      - The facility rejects the call (see `YieldRepurchaseFacilityV2.setMaxPricePremium`).
    function setMaxPricePremium(
        uint256 maxPricePremium_
    ) external override givenActive givenEnabled onlyConfigOperatorOrAdmin {
        _facility().setMaxPricePremium(maxPricePremium_);
    }

    /// @inheritdoc IYieldRepurchaseFacilityV2Config
    /// @dev Reverts if:
    ///      - This policy is not an active policy of its kernel
    ///        (`IYieldRepurchaseFacilityV2Config_PolicyNotActive`).
    ///      - The contract is disabled.
    ///      - The caller is neither the config operator nor an admin.
    ///      - The facility rejects the call (see
    ///        `YieldRepurchaseFacilityV2.increaseClearinghouseOffset`).
    function increaseClearinghouseOffset(
        address clearinghouse_,
        uint256 additionalOffset_
    ) external override givenActive givenEnabled onlyConfigOperatorOrAdmin {
        _facility().increaseClearinghouseOffset(clearinghouse_, additionalOffset_);
    }

    /// @inheritdoc IYieldRepurchaseFacilityV2Config
    /// @dev Reverts if:
    ///      - This policy is not an active policy of its kernel
    ///        (`IYieldRepurchaseFacilityV2Config_PolicyNotActive`).
    ///      - The contract is disabled.
    ///      - The caller is neither the config operator nor an admin.
    ///      - The facility rejects the call (see `YieldRepurchaseFacilityV2.decreaseNextYield`).
    function decreaseNextYield(
        address vault_,
        uint256 expectedNextYield_,
        uint256 newNextYield_
    ) external override givenActive givenEnabled onlyConfigOperatorOrAdmin {
        _facility().decreaseNextYield(vault_, expectedNextYield_, newNextYield_);
    }

    /// @inheritdoc IYieldRepurchaseFacilityV2Config
    /// @dev Reverts if:
    ///      - This policy is not an active policy of its kernel
    ///        (`IYieldRepurchaseFacilityV2Config_PolicyNotActive`).
    ///      - The contract is disabled.
    ///      - The caller is neither the config operator nor an admin.
    ///      - The facility rejects the call (see
    ///        `YieldRepurchaseFacilityV2.excludeClearinghouse`).
    function excludeClearinghouse(
        address clearinghouse_
    ) external override givenActive givenEnabled onlyConfigOperatorOrAdmin {
        _facility().excludeClearinghouse(clearinghouse_);
    }

    /// @inheritdoc IYieldRepurchaseFacilityV2Config
    /// @dev Reverts if:
    ///      - This policy is not an active policy of its kernel
    ///        (`IYieldRepurchaseFacilityV2Config_PolicyNotActive`).
    ///      - The contract is disabled.
    ///      - The caller is neither the config operator nor an admin.
    ///      - The facility rejects the call (see `YieldRepurchaseFacilityV2.enableAsset`).
    function enableAsset(
        address vault_
    ) external override givenActive givenEnabled onlyConfigOperatorOrAdmin {
        _facility().enableAsset(vault_);
    }

    /// @inheritdoc IYieldRepurchaseFacilityV2Config
    /// @dev Reverts if:
    ///      - This policy is not an active policy of its kernel
    ///        (`IYieldRepurchaseFacilityV2Config_PolicyNotActive`).
    ///      - The contract is disabled.
    ///      - The caller is neither the config operator nor an admin.
    ///      - The facility rejects the call (see `YieldRepurchaseFacilityV2.disableAsset`).
    function disableAsset(
        address vault_
    ) external override givenActive givenEnabled onlyConfigOperatorOrAdmin {
        _facility().disableAsset(vault_);
    }

    // ========== VALIDATION ========== //

    /// @inheritdoc IYieldRepurchaseFacilityV2Config
    /// @dev Reverts if:
    ///      - The facility is unset, or is not an active policy of this policy's kernel (see
    ///        `_requireFacilityActive`).
    ///      - The vault is not registered on the facility
    ///        (`IYieldRepurchaseFacilityV2_AssetNotRegistered`).
    ///      - The share exceeds 100% (`1e18`)
    ///        (`IYieldRepurchaseFacilityV2_YieldBuybackShareTooHigh`).
    function validateSetYieldBuybackShare(
        address vault_,
        uint256 newShare_
    ) external view override {
        _requireFacilityActive(facility);
        _requireRegistered(vault_);
        YieldRepurchaseFacilityV2ValidationLib.requireValidYieldBuybackShare(newShare_);
    }

    /// @inheritdoc IYieldRepurchaseFacilityV2Config
    /// @dev Reverts if:
    ///      - The facility is unset, or is not an active policy of this policy's kernel (see
    ///        `_requireFacilityActive`).
    ///      - The vault is not registered on the facility
    ///        (`IYieldRepurchaseFacilityV2_AssetNotRegistered`).
    ///      - The stored mode already equals `sellShares_`
    ///        (`IYieldRepurchaseFacilityV2_SellSharesUnchanged`).
    ///      - `sellShares_` is unset while the asset is flagged `asyncRedeem`
    ///        (`IYieldRepurchaseFacilityV2_AsyncRedeemRequiresSellShares`).
    function validateSetSellShares(address vault_, bool sellShares_) external view override {
        _requireFacilityActive(facility);
        IYieldRepurchaseFacilityV2.ReserveAsset memory config = _requireRegistered(vault_);
        YieldRepurchaseFacilityV2ValidationLib.requireSellSharesChange(
            config.sellShares,
            sellShares_,
            config.asyncRedeem
        );
    }

    /// @inheritdoc IYieldRepurchaseFacilityV2Config
    /// @dev Reverts if:
    ///      - The facility is unset, or is not an active policy of this policy's kernel (see
    ///        `_requireFacilityActive`).
    ///      - The discount is not less than 100% (`1e18`)
    ///        (`IYieldRepurchaseFacilityV2_InitialDiscountTooHigh`).
    function validateSetInitialDiscount(uint256 initialDiscount_) external view override {
        _requireFacilityActive(facility);
        YieldRepurchaseFacilityV2ValidationLib.requireValidInitialDiscount(initialDiscount_);
    }

    /// @inheritdoc IYieldRepurchaseFacilityV2Config
    /// @dev Reverts if:
    ///      - The facility is unset, or is not an active policy of this policy's kernel (see
    ///        `_requireFacilityActive`).
    ///      - The premium is above 1,000% (`10e18`)
    ///        (`IYieldRepurchaseFacilityV2_MaxPricePremiumTooHigh`).
    function validateSetMaxPricePremium(uint256 maxPricePremium_) external view override {
        _requireFacilityActive(facility);
        YieldRepurchaseFacilityV2ValidationLib.requireValidMaxPricePremium(maxPricePremium_);
    }

    /// @inheritdoc IYieldRepurchaseFacilityV2Config
    /// @dev Reverts if:
    ///      - The facility is unset, or is not an active policy of this policy's kernel (see
    ///        `_requireFacilityActive`).
    ///      - The vault is not registered on the facility
    ///        (`IYieldRepurchaseFacilityV2_AssetNotRegistered`).
    ///      - The asset is enabled (`IYieldRepurchaseFacilityV2_AssetEnabled`).
    function validateEnableAsset(address vault_) external view override {
        _requireFacilityActive(facility);
        YieldRepurchaseFacilityV2ValidationLib.requireAssetDisabled(
            _requireRegistered(vault_).isAssetEnabled
        );
    }

    /// @inheritdoc IYieldRepurchaseFacilityV2Config
    /// @dev Reverts if:
    ///      - The facility is unset, or is not an active policy of this policy's kernel (see
    ///        `_requireFacilityActive`).
    ///      - The vault is not registered on the facility
    ///        (`IYieldRepurchaseFacilityV2_AssetNotRegistered`).
    ///      - The asset is disabled (`IYieldRepurchaseFacilityV2_AssetDisabled`).
    ///      - The vault is the backing vault (`IYieldRepurchaseFacilityV2_VaultIsBackingVault`).
    function validateDisableAsset(address vault_) external view override {
        _requireFacilityActive(facility);
        YieldRepurchaseFacilityV2ValidationLib.requireAssetEnabled(
            _requireRegistered(vault_).isAssetEnabled
        );
        YieldRepurchaseFacilityV2ValidationLib.requireNotBackingVault(
            vault_,
            _facilityView().backingVault()
        );
    }

    /// @inheritdoc IYieldRepurchaseFacilityV2Config
    /// @dev Reverts if:
    ///      - The facility is unset, or is not an active policy of this policy's kernel (see
    ///        `_requireFacilityActive`).
    ///      - The Clearinghouse is the zero address
    ///        (`IYieldRepurchaseFacilityV2_ZeroAddress`).
    ///      - The Clearinghouse is excluded
    ///        (`IYieldRepurchaseFacilityV2_ClearinghouseStatusUnchanged`).
    function validateExcludeClearinghouse(address clearinghouse_) external view override {
        _requireFacilityActive(facility);
        // The reserve of the inclusion is not a condition of the exclusion
        // forge-lint: disable-start(unused-return)
        (IYieldRepurchaseFacilityV2.ClearinghouseStatus status, ) = _facilityView()
            .clearinghouseStatus(clearinghouse_);
        // forge-lint: disable-end(unused-return)
        YieldRepurchaseFacilityV2ValidationLib.requireClearinghouseExcludable(
            clearinghouse_,
            status
        );
    }

    /// @inheritdoc IYieldRepurchaseFacilityV2Config
    /// @dev The resulting offset is the stored offset plus `additionalOffset_`; the addition
    ///      reverts with an overflow panic before the Clearinghouse is checked.
    ///
    ///      Reverts if:
    ///      - The facility is unset, or is not an active policy of this policy's kernel (see
    ///        `_requireFacilityActive`).
    ///      - The Clearinghouse is the zero address
    ///        (`IYieldRepurchaseFacilityV2_ZeroAddress`).
    ///      - The remaining gas does not cover the `principalReceivables()` read
    ///        (`IYieldRepurchaseFacilityV2_InsufficientClearinghouseReadGas`).
    ///      - The resulting offset exceeds the current `principalReceivables`
    ///        (`IYieldRepurchaseFacilityV2_OffsetExceedsReceivables`).
    function validateIncreaseClearinghouseOffset(
        address clearinghouse_,
        uint256 additionalOffset_
    ) external view override {
        _requireFacilityActive(facility);
        YieldRepurchaseFacilityV2ValidationLib.requireOffsetWithinReceivables(
            clearinghouse_,
            _facilityView().clearinghouseOffset(clearinghouse_) + additionalOffset_
        );
    }

    /// @inheritdoc IYieldRepurchaseFacilityV2Config
    /// @dev Reverts if:
    ///      - The facility is unset, or is not an active policy of this policy's kernel (see
    ///        `_requireFacilityActive`).
    ///      - The vault is not registered on the facility
    ///        (`IYieldRepurchaseFacilityV2_AssetNotRegistered`).
    ///      - The stored next yield does not equal `expectedNextYield_`
    ///        (`IYieldRepurchaseFacilityV2_NextYieldMismatch`).
    ///      - `newNextYield_` is not lower than the stored value
    ///        (`IYieldRepurchaseFacilityV2_NextYieldNotDecreased`).
    function validateDecreaseNextYield(
        address vault_,
        uint256 expectedNextYield_,
        uint256 newNextYield_
    ) external view override {
        _requireFacilityActive(facility);
        YieldRepurchaseFacilityV2ValidationLib.requireNextYieldDecrease(
            vault_,
            expectedNextYield_,
            _requireRegistered(vault_).nextYield,
            newNextYield_
        );
    }

    // ========== CONFIG OPERATOR HOOKS ========== //

    /// @inheritdoc ConfigOperatorSingleStep
    /// @dev The hook reverts on failure, so the mix-in never reports
    ///      `ConfigOperator_Unauthorized` through this policy; the mix-in then rejects the
    ///      operator already set, the zero address included, with `ConfigOperator_Unchanged`.
    ///      The enabled state is not read: the config operator can be rotated, or revoked with
    ///      the zero address, while this policy is disabled. The candidate is not called.
    ///
    ///      Reverts if:
    ///      - This policy is not an active policy of its kernel
    ///        (`IYieldRepurchaseFacilityV2Config_PolicyNotActive`).
    ///      - The caller does not hold the admin role.
    function _authorizeSetConfigOperator() internal view override returns (bool authorized) {
        _requireActive();
        _requireRole(msg.sender, ADMIN_ROLE);
        return true;
    }

    // ========== ENABLE / DISABLE ========== //

    /// @inheritdoc EnablerV2
    /// @dev Reverts if:
    ///      - This policy is not an active policy of its kernel
    ///        (`IYieldRepurchaseFacilityV2Config_PolicyNotActive`).
    ///      - `data_` is not empty (`IYieldRepurchaseFacilityV2Config_InvalidEnablerData`).
    ///      - The facility is unset, or does not advertise the interfaces `setFacility`
    ///        requires (`IYieldRepurchaseFacilityV2Config_InvalidFacility`).
    ///      - The facility does not report this policy's kernel through a readable
    ///        `kernel()`, or is not an active policy of it (`PolicyDependency` errors).
    ///      - The facility does not name this policy as its configurator.
    function _beforeEnable(bytes calldata data_) internal view override {
        _requireActive();
        _requireEmptyEnablerData(data_);
        _validateConfiguration();
    }

    /// @inheritdoc EnablerV2
    /// @dev The hook reads neither the Kernel nor the facility, so this policy can be disabled
    ///      while it is not an active policy of its kernel.
    ///
    ///      Reverts if:
    ///      - `data_` is not empty (`IYieldRepurchaseFacilityV2Config_InvalidEnablerData`).
    function _beforeDisable(bytes calldata data_) internal pure override {
        _requireEmptyEnablerData(data_);
    }

    /// @notice Authorizes a re-enable transition during the grace window.
    /// @dev The admin role is not accepted here: it restarts the policy through `enable`.
    ///
    ///      Reverts if:
    ///      - The caller does not hold the yrf_admin role.
    function _authorizeReEnable() internal view override {
        _requireRole(msg.sender, YRF_ADMIN_ROLE);
    }

    /// @notice Validates the grace window and the facility binding before the policy is
    ///         re-enabled.
    /// @dev Reverts if:
    ///      - The grace window since the last transition has elapsed (`GracePeriod_Expired`).
    ///      - This policy is not an active policy of its kernel
    ///        (`IYieldRepurchaseFacilityV2Config_PolicyNotActive`).
    ///      - The facility is unset, or does not advertise the interfaces `setFacility`
    ///        requires (`IYieldRepurchaseFacilityV2Config_InvalidFacility`).
    ///      - The facility does not report this policy's kernel through a readable
    ///        `kernel()`, or is not an active policy of it (`PolicyDependency` errors).
    ///      - The facility does not name this policy as its configurator.
    function _beforeReEnable() internal override {
        super._beforeReEnable();
        _requireActive();
        _validateConfiguration();
    }

    /// @notice Authorizes a grace window update.
    /// @dev Reverts if:
    ///      - The caller does not hold the admin role.
    function _authorizeSetGracePeriod() internal view override onlyAdminRole {}

    /// @inheritdoc ReEnablerGracePeriod
    /// @dev Bounds the window: the grace period must be strictly shorter than one weekly
    ///      cycle of the facility (`MAX_GRACE_PERIOD`).
    ///
    ///      Reverts if:
    ///      - This policy is not an active policy of its kernel
    ///        (`IYieldRepurchaseFacilityV2Config_PolicyNotActive`).
    ///      - The contract is disabled.
    ///      - The caller does not hold the admin role.
    ///      - `period_` is not less than `MAX_GRACE_PERIOD`.
    ///      - `period_` is zero.
    function setGracePeriod(uint32 period_) public override givenActive givenEnabled {
        _authorizeSetGracePeriod();
        _requireValidGracePeriod(period_);
        _setGracePeriod(period_);
    }

    // ========== INTERNAL HELPERS ========== //

    /// @notice Reverts with `IYieldRepurchaseFacilityV2Config_PolicyNotActive` unless this
    ///         policy is an active policy of its kernel.
    /// @dev `disable`, the validation functions, the views, and the Kernel hooks of `Policy`
    ///      do not call it; the validation functions require the facility to be active
    ///      (`_requireFacilityActive`).
    function _requireActive() private view {
        if (!kernel.isPolicyActive(this))
            revert IYieldRepurchaseFacilityV2Config_PolicyNotActive(address(this));
    }

    /// @notice Reverts with `IYieldRepurchaseFacilityV2Config_InvalidEnablerData` unless the
    ///         payload of `enable` or `disable` is empty.
    function _requireEmptyEnablerData(bytes calldata data_) private pure {
        if (data_.length != 0) revert IYieldRepurchaseFacilityV2Config_InvalidEnablerData();
    }

    /// @notice Returns the bound facility as its state-changing surface.
    function _facility() internal view returns (IYieldRepurchaseFacilityV2Write) {
        return IYieldRepurchaseFacilityV2Write(facility);
    }

    /// @notice Returns the bound facility as its read-only surface.
    function _facilityView() internal view returns (IYieldRepurchaseFacilityV2View) {
        return IYieldRepurchaseFacilityV2View(facility);
    }

    /// @notice Returns the configuration of a vault registered on the facility.
    /// @dev The read is the registration check: the facility reverts with
    ///      `IYieldRepurchaseFacilityV2_AssetNotRegistered` for an unregistered vault.
    function _requireRegistered(
        address vault_
    ) internal view returns (IYieldRepurchaseFacilityV2.ReserveAsset memory config) {
        return _facilityView().getAssetConfig(vault_);
    }

    /// @notice Validates the facility binding before the policy is enabled or re-enabled.
    /// @dev Reverts if:
    ///      - The facility is unset, or does not advertise the interfaces `setFacility`
    ///        requires (`IYieldRepurchaseFacilityV2Config_InvalidFacility`).
    ///      - The facility does not report this policy's kernel through a readable
    ///        `kernel()`, or is not an active policy of it (`PolicyDependency` errors).
    ///      - The facility does not name this policy as its configurator
    ///        (`IYieldRepurchaseFacilityV2Config_InvalidFacility`).
    function _validateConfiguration() internal view {
        address facility_ = facility;
        _requireFacilityInterfaces(facility_);
        _requireFacilityActive(facility_);
        if (IYieldRepurchaseFacilityV2View(facility_).configurator() != address(this))
            revert IYieldRepurchaseFacilityV2Config_InvalidFacility(facility_);
    }

    /// @notice Reverts unless `facility_` is a non-zero active policy of this policy's kernel
    ///         that reports that kernel as its own.
    /// @dev Reverts if:
    ///      - `facility_` is the zero address
    ///        (`IYieldRepurchaseFacilityV2Config_InvalidFacility`).
    ///      - The `kernel()` read of `facility_` fails or returns a malformed word
    ///        (`PolicyDependency_InvalidDependency`).
    ///      - `facility_` reports another kernel (`PolicyDependency_KernelMismatch`).
    ///      - `facility_` is not an active policy of this policy's kernel
    ///        (`PolicyDependency_NotActive`).
    function _requireFacilityActive(address facility_) internal view {
        if (facility_ == address(0))
            revert IYieldRepurchaseFacilityV2Config_InvalidFacility(facility_);
        PolicyDependency.requireActive(facility_, address(kernel));
    }

    /// @notice Reverts with `IYieldRepurchaseFacilityV2Config_InvalidFacility` unless
    ///         `facility_` advertises `IYieldRepurchaseFacilityV2Write` and
    ///         `IYieldRepurchaseFacilityV2View` through ERC165.
    /// @dev The queries run through `ERC165Checker`, which reads a failed query as an
    ///      unsupported interface: the zero address, an address without code, and a
    ///      `supportsInterface` call that reverts are rejected with the same error.
    function _requireFacilityInterfaces(address facility_) private view {
        bytes4[] memory interfaceIds = new bytes4[](_FACILITY_INTERFACE_COUNT);
        interfaceIds[0] = type(IYieldRepurchaseFacilityV2Write).interfaceId;
        interfaceIds[1] = type(IYieldRepurchaseFacilityV2View).interfaceId;
        if (!ERC165Checker.supportsAllInterfaces(facility_, interfaceIds))
            revert IYieldRepurchaseFacilityV2Config_InvalidFacility(facility_);
    }

    /// @notice Reverts unless the grace window is strictly shorter than `MAX_GRACE_PERIOD`.
    function _requireValidGracePeriod(uint32 period_) private pure {
        if (period_ >= MAX_GRACE_PERIOD)
            revert IYieldRepurchaseFacilityV2Config_GracePeriodTooLong();
    }

    // ========== ERC165 ========== //

    /// @inheritdoc EnablerV2
    /// @dev Adds `IYieldRepurchaseFacilityV2Config`, `IConfigOperator`, and `IVersioned` to
    ///      the interfaces advertised by the bases.
    function supportsInterface(
        bytes4 interfaceId_
    ) public view virtual override(EnablerV2, ReEnablerGracePeriod) returns (bool) {
        return
            interfaceId_ == type(IYieldRepurchaseFacilityV2Config).interfaceId ||
            interfaceId_ == type(IConfigOperator).interfaceId ||
            interfaceId_ == type(IVersioned).interfaceId ||
            super.supportsInterface(interfaceId_);
    }
}
