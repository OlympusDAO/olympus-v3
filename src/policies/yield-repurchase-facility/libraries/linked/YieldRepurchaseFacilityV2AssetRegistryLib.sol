// SPDX-License-Identifier: AGPL-3.0-only
pragma solidity ^0.8.24;

// Interfaces
import {IERC4626} from "@openzeppelin-5.7.0/interfaces/IERC4626.sol";
import {IERC20} from "@openzeppelin-5.7.0/token/ERC20/IERC20.sol";
import {IERC7540Deposit} from "@openzeppelin-community-contracts-0.0.1/interfaces/IERC7540.sol";
import {IERC7575} from "@openzeppelin-community-contracts-0.0.1/interfaces/IERC7575.sol";
import {IYieldRepurchaseFacilityV2} from "src/policies/interfaces/yield-repurchase-facility/IYieldRepurchaseFacilityV2.sol";

// Libraries
import {SafeERC20} from "@openzeppelin-5.7.0/token/ERC20/utils/SafeERC20.sol";
import {ERC165Checker} from "@openzeppelin-5.7.0/utils/introspection/ERC165Checker.sol";
import {BoundedStaticCall} from "src/libraries/BoundedStaticCall.sol";
import {SafeCall} from "src/libraries/SafeCall.sol";
import {SafeCallDecoder} from "src/libraries/SafeCallDecoder.sol";
import {YieldRepurchaseFacilityV2ClearinghouseReadLib} from "src/policies/yield-repurchase-facility/libraries/YieldRepurchaseFacilityV2ClearinghouseReadLib.sol";
import {YieldRepurchaseFacilityV2Constants} from "src/policies/yield-repurchase-facility/libraries/YieldRepurchaseFacilityV2Constants.sol";
import {YieldRepurchaseFacilityV2ValidationLib} from "src/policies/yield-repurchase-facility/libraries/YieldRepurchaseFacilityV2ValidationLib.sol";
import {YieldRepurchaseFacilityV2VaultLib} from "src/policies/yield-repurchase-facility/libraries/YieldRepurchaseFacilityV2VaultLib.sol";

// Modules
import {PRICEv2} from "src/modules/PRICE/PRICE.v2.sol";

/// @title YieldRepurchaseFacilityV2AssetRegistryLib
/// @notice An external library that owns the asset registry of the
///         YieldRepurchaseFacilityV2 (the per-vault configurations, the vault list, the
///         reserve lookup, and the backing vault designation) and validates and stores
///         the registrations, the removals, the replacements of a vault, and the per-asset
///         mode, share, Clearinghouse yield cap, and weekly yield cap changes.
/// @dev The library is deployed separately and reached through `DELEGATECALL`, so the
///      storage parameters reference the calling facility's storage, the facility is
///      `address(this)`, and the emitted events and the errors belong to the facility
///      interface. The value rules are those of `YieldRepurchaseFacilityV2ValidationLib`,
///      which the facility and the configuration policy share.
library YieldRepurchaseFacilityV2AssetRegistryLib {
    /// @notice Byte length of the single word a vault probe must return.
    uint16 private constant _PROBE_RETURN_LENGTH = 32;

    /// @notice The ERC165 identifier of an ERC7575 vault (`0x2f0a18c5`): the ERC4626
    ///         vault functions combined with `share()`.
    bytes4 private constant _ERC7575_VAULT_INTERFACE_ID =
        type(IERC4626).interfaceId ^ type(IERC7575).interfaceId;

    /// @notice Gas limit of the read of the conversion rate of a vault that `replace` replaces,
    ///         in gas units.
    /// @dev The limit keeps a replaced vault that consumes all the gas it is handed from
    ///      stopping its replacement. A vault whose rate read needs more gas reads as
    ///      unreadable. Measured on Ethereum mainnet, the call of `previewRedeem` of one whole
    ///      share consumes 13_061 gas at sUSDS and 13_177 gas at sUSDe, and the call of
    ///      `convertToAssets` 12_978 and 13_200 gas, each with the storage it reads not
    ///      accessed earlier in the transaction. The limit is about fifteen times the largest
    ///      of the four.
    uint256 internal constant REPLACED_VAULT_RATE_GAS_LIMIT = 200_000;

    /// @notice Gas required on top of the limit of the rate read of a replaced vault and of the
    ///         gas the calling frame keeps back, in gas units.
    /// @dev The margin covers the gas spent between the gas check and the call of the read: the
    ///      comparison, the buffer of the returned data, and the access of a vault not accessed
    ///      earlier in the transaction (2,600 gas, EIP-2929). The calldata of the read is
    ///      encoded and the record of the asset is read before the check.
    ///
    ///      Measured with a vault that answers differently when it is handed less than the
    ///      limit of the read, as the first access of the vault in the transaction: the read is
    ///      handed the whole limit from a margin between 3,200 and 3,300 gas on in the build of
    ///      the deploy profile (solc 0.8.36, 400 optimizer runs), and between 3,000 and 3,100
    ///      gas on in the build of the default profile (Solar 0.3.1, no optimizer). The value
    ///      is above both.
    uint256 internal constant REPLACED_VAULT_RATE_GAS_MARGIN = 5_000;

    /// @notice Gas required before the rate read of a replaced vault, in gas units.
    /// @dev A call forwards at most 63/64 of the gas available to the calling frame (EIP-150),
    ///      so forwarding the limit of the read in full takes the limit plus one 63rd of it
    ///      (see `STEP_GAS_RETENTION_DIVISOR`), plus the margin: 200,000 + 3,174 + 5,000.
    uint256 internal constant REPLACED_VAULT_RATE_GAS_REQUIREMENT =
        REPLACED_VAULT_RATE_GAS_LIMIT +
            REPLACED_VAULT_RATE_GAS_LIMIT /
            YieldRepurchaseFacilityV2Constants.STEP_GAS_RETENTION_DIVISOR +
            REPLACED_VAULT_RATE_GAS_MARGIN;

    /// @notice The asset registry of the facility.
    /// @param configs The configuration and accounting of each registered vault.
    /// @param vaults The ordered list of the registered vault addresses.
    /// @param reserveVaults The registered vault of each reserve token, or the zero
    ///        address when the token is not the reserve of a registered asset. Written by
    ///        `addAsset` and `replace` and cleared by `removeAsset`; the lookup is
    ///        single-valued because a reserve token belongs to at most one registered asset.
    /// @param backingVault The backing vault, or the zero address when none is designated.
    struct Registry {
        mapping(address vault => IYieldRepurchaseFacilityV2.ReserveAsset config) configs;
        address[] vaults;
        mapping(address reserve => address vault) reserveVaults;
        address backingVault;
    }

    /// @notice Validates and registers an ERC4626 vault as a reserve asset of the
    ///         calling facility, optionally designating it as the backing vault.
    /// @dev The asset is registered in the enabled state and recorded in the reserve-to-vault
    ///      lookup. The share token is the token returned by `share()` for a vault that advertises
    ///      ERC7575 through ERC165, and the vault itself otherwise; it is stored with the asset and
    ///      is not read again for that vault. The `asyncRedeem` flag records whether the vault
    ///      advertises asynchronous redemption (ERC7540). The Clearinghouse yield cap starts at
    ///      zero and is raised through `setClearinghouseYieldCap`; the weekly yield cap is an input
    ///      of the registration and is changed through `setWeeklyYieldCap`. The supplied next yield
    ///      is not compared with the weekly yield cap, which applies when a weekly reset withdraws
    ///      it. The registration path only designates the first backing vault; an existing
    ///      designation moves to another asset only through `setBackingVault`, and follows its
    ///      asset when `replace` puts another vault in the place of the backing vault. Emits
    ///      `AssetAdded`, `NextYieldSet`, and `WeeklyYieldCapSet` for the facility, and
    ///      `BackingVaultSet` when the vault is designated.
    ///
    ///      Reverts if:
    ///      - The vault address is the zero address
    ///        (`IYieldRepurchaseFacilityV2_ZeroAddress`).
    ///      - The yield buyback share exceeds 100% (`1e18`).
    ///      - The weekly yield cap is zero (`IYieldRepurchaseFacilityV2_ZeroWeeklyYieldCap`).
    ///      - `initialConversionRate` is zero
    ///        (`IYieldRepurchaseFacilityV2_ZeroConversionRate`).
    ///      - The vault is already registered.
    ///      - The vault reports the zero address as its underlying asset
    ///        (`IYieldRepurchaseFacilityV2_VaultProbeZeroResult`).
    ///      - The `decimals()` read of the reserve or the share token fails
    ///        (`IYieldRepurchaseFacilityV2_DecimalsUnreadable`).
    ///      - The vault's underlying asset decimals exceed 18.
    ///      - The vault advertises asynchronous deposits (`IERC7540Deposit`) through
    ///        ERC165.
    ///      - The vault advertises asynchronous redemption (`IERC7540Redeem`) through
    ///        ERC165 without advertising ERC7575, or while `sellShares` is unset.
    ///      - The vault advertises ERC7575 through ERC165 and reports the zero address
    ///        as its `share()` (`IYieldRepurchaseFacilityV2_VaultProbeZeroResult`).
    ///      - The share token decimals do not match the reserve decimals.
    ///      - The vault, its share token, or its reserve token is OHM, the vault or the
    ///        share token equals the reserve, or any of the three collides with the
    ///        vault, the share token, or the reserve of a registered asset.
    ///      - A probe of the vault with one whole share or one whole reserve unit
    ///        (`previewRedeem`, `previewWithdraw`, and `previewDeposit`; for a vault with
    ///        asynchronous redemption `convertToAssets`, `convertToShares`, and
    ///        `previewDeposit`) reverts, returns less than one word, or returns zero.
    ///      - `initialConversionRate` exceeds the vault's conversion rate
    ///        (`IYieldRepurchaseFacilityV2_InitialConversionRateTooHigh`).
    ///      - The `PRICE.getPriceIn(OHM, reserve)` probe reverts or returns zero.
    ///      - `setAsBackingVault` is set while a backing vault is already designated.
    ///      - `setAsBackingVault` is set for a vault that advertises asynchronous
    ///        redemption (`IYieldRepurchaseFacilityV2_BackingVaultRequiresSyncRedeem`),
    ///        whether or not `sellShares` is set.
    /// @param registry_ The facility's asset registry storage.
    /// @param context_ The dependencies of the facility: the PRICE module is used for the
    ///        reserve price probe and the OHM token for the pool conflict checks.
    /// @param params_ The registration inputs.
    function addAsset(
        Registry storage registry_,
        IYieldRepurchaseFacilityV2.Context memory context_,
        IYieldRepurchaseFacilityV2.AddAssetParams calldata params_
    ) external {
        address vault_ = params_.vault;
        if (vault_ == address(0))
            revert IYieldRepurchaseFacilityV2.IYieldRepurchaseFacilityV2_ZeroAddress();
        YieldRepurchaseFacilityV2ValidationLib.requireValidYieldBuybackShare(
            params_.yieldBuybackShare
        );
        YieldRepurchaseFacilityV2ValidationLib.requireNonzeroWeeklyYieldCap(params_.weeklyYieldCap);
        if (params_.initialConversionRate == 0)
            revert IYieldRepurchaseFacilityV2.IYieldRepurchaseFacilityV2_ZeroConversionRate(vault_);
        if (registry_.configs[vault_].vault != address(0))
            revert IYieldRepurchaseFacilityV2.IYieldRepurchaseFacilityV2_AssetAlreadyRegistered();

        address reserve_ = IERC4626(vault_).asset();
        if (reserve_ == address(0))
            revert IYieldRepurchaseFacilityV2.IYieldRepurchaseFacilityV2_VaultProbeZeroResult(
                vault_,
                IERC4626.asset.selector
            );

        uint8 reserveDecimals = _readDecimals(reserve_);
        if (reserveDecimals > YieldRepurchaseFacilityV2Constants.MAX_RESERVE_DECIMALS)
            revert IYieldRepurchaseFacilityV2.IYieldRepurchaseFacilityV2_UnsupportedDecimals();

        // No registered vault is the zero address, so no asset is left out of the pool
        // conflict comparison
        (address shareToken_, bool asyncRedeem_) = _validateVault(
            registry_,
            context_.ohm,
            address(0),
            vault_,
            reserve_,
            reserveDecimals,
            params_.setAsBackingVault,
            params_.sellShares
        );

        _requireRateSnapshotWithinRate(
            vault_,
            asyncRedeem_,
            reserveDecimals,
            params_.initialConversionRate
        );

        // The daily cycles price the vault's markets by the OHM price denominated in the
        // reserve, so the pair must resolve at registration; a PRICE revert (for example
        // an unregistered reserve) bubbles up.
        if (PRICEv2(context_.price).getPriceIn(context_.ohm, reserve_) == 0)
            revert IYieldRepurchaseFacilityV2.IYieldRepurchaseFacilityV2_ReserveNotPriceable(
                reserve_
            );

        registry_.configs[vault_] = IYieldRepurchaseFacilityV2.ReserveAsset({
            vault: vault_,
            shareToken: shareToken_,
            reserve: reserve_,
            reserveDecimals: reserveDecimals,
            sellShares: params_.sellShares,
            isAssetEnabled: true,
            asyncRedeem: asyncRedeem_,
            yieldBuybackShare: params_.yieldBuybackShare,
            clearinghouseYieldCap: 0,
            weeklyYieldCap: params_.weeklyYieldCap,
            lastReserveBalance: params_.initialReserveBalance,
            lastConversionRate: params_.initialConversionRate,
            nextYield: params_.nextYield,
            unfundedYield: 0
        });
        registry_.vaults.push(vault_);
        registry_.reserveVaults[reserve_] = vault_;

        emit IYieldRepurchaseFacilityV2.AssetAdded(
            vault_,
            reserve_,
            shareToken_,
            params_.yieldBuybackShare,
            params_.sellShares,
            asyncRedeem_
        );
        emit IYieldRepurchaseFacilityV2.NextYieldSet(reserve_, params_.nextYield);
        emit IYieldRepurchaseFacilityV2.WeeklyYieldCapSet(vault_, params_.weeklyYieldCap);

        if (params_.setAsBackingVault) {
            if (registry_.backingVault != address(0))
                revert IYieldRepurchaseFacilityV2
                    .IYieldRepurchaseFacilityV2_BackingVaultAlreadySet();
            // The conditions of `setBackingVault` hold: the asset is registered enabled,
            // `_resolveVaultClass` rejects an asynchronous vault for this role, and
            // `_probeVaultConversions` probed the two redemption previews.
            _storeBackingVault(registry_, vault_);
        }
    }

    /// @notice Replaces the vault of a registered asset by another vault of the same reserve:
    ///         validates the new vault, moves the configuration and the accounting of the asset
    ///         to it, keeps its position in the vault list, and points the reserve lookup and
    ///         the backing vault designation at it.
    /// @dev The new vault passes the checks of a registration that concern the vault
    ///      (`_validateVault`), with the sell-shares mode of the asset and with the backing
    ///      vault designation when the replaced vault holds it: the replacement hands both to
    ///      the new vault. Its tokens are compared with OHM, with the reserve, and with every
    ///      registered asset but the replaced one, so a new vault whose share token is the
    ///      share token or the address of the replaced vault passes.
    ///
    ///      The share token and the redemption class are read from the new vault. The other members
    ///      of the asset are kept: the reserve and its decimals, the sell-shares mode, the enabled
    ///      state, the yield buyback share, the Clearinghouse yield cap, and the weekly yield cap.
    ///      The stored next yield and the unfunded yield are kept as well, unless the conversion
    ///      rate of the replaced vault is below the rate snapshot of the asset or cannot be read
    ///      (`_replacedVaultRateBelowSnapshot`): both are then set to zero, and the amounts they
    ///      stood for stay in the treasury. The weekly reset keeps the two amounts of a vault at
    ///      such a rate for the reset at which the rate has recovered
    ///      (`YieldRepurchaseFacilityV2YieldLib.beginWeeklyReset`); a replaced vault has no further
    ///      reset. The yield snapshots stored here are those of the replaced vault: the caller
    ///      takes the snapshots of the new vault after this call, and closes the tracked bond
    ///      market of the replaced vault.
    ///
    ///      Nothing is transferred. The replaced vault is called once, for its conversion rate,
    ///      after the checks of the new vault and before the record moves: a static call with a
    ///      gas limit, whose failure is not propagated, so a replaced vault that reverts or
    ///      consumes the gas it is handed does not stop the replacement. The share token of the
    ///      replaced vault is not called here, unless it is that vault itself or the share
    ///      token of the new vault, whose decimals `_validateVault` reads. That share token is
    ///      left without a registered asset, unless the new vault has the same one, and
    ///      whatever the facility holds of it is rescuable (`rescuableAmount`). The enabled
    ///      state of the asset is not read, the reserve is not probed in the PRICE module, and
    ///      neither the Clearinghouse calculator nor the CHREG module is called. Emits
    ///      `AssetReplaced` for the facility, then `NextYieldSet` with a zero value when the two
    ///      stored amounts are set to zero, and `BackingVaultSet` when the replaced vault is the
    ///      backing vault.
    ///
    ///      Reverts if:
    ///      - `newVault_` is the zero address (`IYieldRepurchaseFacilityV2_ZeroAddress`).
    ///      - `vault_` is not registered (`IYieldRepurchaseFacilityV2_AssetNotRegistered`).
    ///      - `newVault_` is registered, which includes `newVault_` equal to `vault_`
    ///        (`IYieldRepurchaseFacilityV2_AssetAlreadyRegistered`).
    ///      - The `asset()` call of `newVault_` reverts.
    ///      - `newVault_` reports another underlying asset than the reserve of the asset, the
    ///        zero address included (`IYieldRepurchaseFacilityV2_ReserveMismatch`).
    ///      - `newVault_` advertises asynchronous deposits (`IERC7540Deposit`), or asynchronous
    ///        redemption (`IERC7540Redeem`) without ERC7575, through ERC165
    ///        (`IYieldRepurchaseFacilityV2_InvalidVaultCapabilities`).
    ///      - `newVault_` advertises asynchronous redemption while `vault_` is the backing vault
    ///        (`IYieldRepurchaseFacilityV2_BackingVaultRequiresSyncRedeem`), whether or not the
    ///        asset sells shares.
    ///      - `newVault_` advertises asynchronous redemption while the asset does not sell
    ///        shares (`IYieldRepurchaseFacilityV2_AsyncRedeemRequiresSellShares`).
    ///      - `newVault_` advertises ERC7575 and reports the zero address as its `share()`
    ///        (`IYieldRepurchaseFacilityV2_VaultProbeZeroResult`).
    ///      - The `decimals()` read of the share token fails
    ///        (`IYieldRepurchaseFacilityV2_DecimalsUnreadable`), or its decimals do not match
    ///        the reserve decimals (`IYieldRepurchaseFacilityV2_VaultDecimalsMismatch`).
    ///      - `newVault_` or its share token is OHM, equals the reserve, or is the vault, the
    ///        share token, or the reserve of a registered asset other than the replaced one
    ///        (`IYieldRepurchaseFacilityV2_TokenPoolConflict`).
    ///      - A probe of `newVault_` with one whole share or one whole reserve unit
    ///        (`previewRedeem`, `previewWithdraw`, and `previewDeposit`; for a vault with
    ///        asynchronous redemption `convertToAssets`, `convertToShares`, and
    ///        `previewDeposit`) reverts, returns less than one word, or returns zero.
    ///      - The remaining gas does not cover the read of the conversion rate of `vault_`
    ///        (`IYieldRepurchaseFacilityV2_InsufficientVaultReadGas`).
    /// @param registry_ The facility's asset registry storage.
    /// @param ohm_ The OHM token address, for the pool conflict checks.
    /// @param vault_ The registered vault to replace.
    /// @param newVault_ The vault to put in its place.
    function replace(
        Registry storage registry_,
        address ohm_,
        address vault_,
        address newVault_
    ) external {
        (address shareToken_, bool asyncRedeem_) = _validateReplace(
            registry_,
            ohm_,
            vault_,
            newVault_
        );

        // Read before the record moves: the rate is that of the replaced vault, compared with
        // the rate snapshot taken from it
        bool dropsStoredYield = _replacedVaultRateBelowSnapshot(registry_.configs[vault_]);

        IYieldRepurchaseFacilityV2.ReserveAsset storage config = registry_.configs[newVault_];
        registry_.configs[newVault_] = registry_.configs[vault_];
        config.vault = newVault_;
        config.shareToken = shareToken_;
        config.asyncRedeem = asyncRedeem_;
        if (dropsStoredYield) {
            config.nextYield = 0;
            config.unfundedYield = 0;
        }
        delete registry_.configs[vault_];

        {
            address[] storage vaults_ = registry_.vaults;
            uint256 vaultsLength = vaults_.length;
            for (uint256 i; i < vaultsLength; ++i) {
                if (vaults_[i] == vault_) {
                    vaults_[i] = newVault_;
                    break;
                }
            }
        }

        address reserve_ = config.reserve;
        registry_.reserveVaults[reserve_] = newVault_;

        emit IYieldRepurchaseFacilityV2.AssetReplaced(
            vault_,
            newVault_,
            reserve_,
            shareToken_,
            asyncRedeem_
        );
        if (dropsStoredYield) emit IYieldRepurchaseFacilityV2.NextYieldSet(reserve_, 0);

        // The conditions of `setBackingVault` hold for the new vault: the backing vault is
        // enabled (`disable` rejects it) and the enabled state is kept, and `_validateReplace`
        // rejects an asynchronous vault for this role and probes the two redemption previews.
        if (registry_.backingVault == vault_) _storeBackingVault(registry_, newVault_);
    }

    /// @notice De-registers a vault: removes it from the vault list and deletes its
    ///         reserve lookup and configuration.
    /// @dev The caller validates the removal (see `validateRemove`) and returns the vault's
    ///      balances to the treasury before the configuration is deleted. Emits `AssetRemoved`
    ///      for the facility.
    /// @param registry_ The facility's asset registry storage.
    /// @param vault_ The vault to de-register.
    function remove(Registry storage registry_, address vault_) external {
        address[] storage vaults_ = registry_.vaults;
        uint256 vaultsLength = vaults_.length;
        for (uint256 i; i < vaultsLength; ++i) {
            if (vaults_[i] == vault_) {
                vaults_[i] = vaults_[vaultsLength - 1];
                vaults_.pop();
                break;
            }
        }

        delete registry_.reserveVaults[registry_.configs[vault_].reserve];
        delete registry_.configs[vault_];

        emit IYieldRepurchaseFacilityV2.AssetRemoved(vault_);
    }

    /// @notice Validates the de-registration of a vault.
    /// @dev A vault with a non-zero Clearinghouse yield cap is credited the interest of the
    ///      Clearinghouses the calculator counts for its reserve, so the calculator is asked for
    ///      that count, with the static call and the gas limit of the weekly reset
    ///      (`YieldRepurchaseFacilityV2ClearinghouseReadLib.readWeeklyReserveInterest`). The
    ///      calculator is not called when the cap is zero or no calculator is set: no interest
    ///      is credited to the vault then.
    ///
    ///      Reverts if:
    ///      - The vault is not registered (`IYieldRepurchaseFacilityV2_AssetNotRegistered`).
    ///      - The asset is enabled (`IYieldRepurchaseFacilityV2_AssetEnabled`).
    ///      - The vault is the backing vault (`IYieldRepurchaseFacilityV2_VaultIsBackingVault`).
    ///      - The Clearinghouse yield cap of the vault is not zero, a calculator is set, and the
    ///        calculator counts at least one Clearinghouse for the reserve of the vault or its
    ///        call fails (`IYieldRepurchaseFacilityV2_ClearinghouseYieldCapNotZero`, with a
    ///        zero count for a failed call).
    /// @param registry_ The facility's asset registry storage.
    /// @param vault_ The vault to de-register.
    /// @param calculator_ The Clearinghouse calculator, or the zero address when none is set.
    /// @param chreg_ The CHREG module whose registry the calculator walks.
    function validateRemove(
        Registry storage registry_,
        address vault_,
        address calculator_,
        address chreg_
    ) external view {
        IYieldRepurchaseFacilityV2.ReserveAsset storage config = _requireRegistered(
            registry_,
            vault_
        );
        YieldRepurchaseFacilityV2ValidationLib.requireAssetDisabled(config.isAssetEnabled);
        YieldRepurchaseFacilityV2ValidationLib.requireNotBackingVault(
            vault_,
            registry_.backingVault
        );

        if (config.clearinghouseYieldCap == 0 || calculator_ == address(0)) return;

        // The interest and the registry length are not used; a failed call reports a zero count
        (bool success, , uint256 counted, , ) = YieldRepurchaseFacilityV2ClearinghouseReadLib
            .readWeeklyReserveInterest(calculator_, address(this), chreg_, config.reserve);
        if (!success || counted != 0)
            revert IYieldRepurchaseFacilityV2
                .IYieldRepurchaseFacilityV2_ClearinghouseYieldCapNotZero(vault_, counted);
    }

    /// @notice Disables an enabled registered vault.
    /// @dev Only the enabled flag is written: the caller closes the vault's tracked bond
    ///      market and emits `AssetDisabled` afterwards. The buyback pool and the
    ///      accounting of the asset stay in place.
    ///
    ///      Reverts if:
    ///      - The vault is not registered (`IYieldRepurchaseFacilityV2_AssetNotRegistered`).
    ///      - The asset is disabled (`IYieldRepurchaseFacilityV2_AssetDisabled`).
    ///      - The vault is the backing vault (`IYieldRepurchaseFacilityV2_VaultIsBackingVault`).
    /// @param registry_ The facility's asset registry storage.
    /// @param vault_ The vault to disable.
    function disable(Registry storage registry_, address vault_) external {
        IYieldRepurchaseFacilityV2.ReserveAsset storage config = _requireRegistered(
            registry_,
            vault_
        );
        YieldRepurchaseFacilityV2ValidationLib.requireAssetEnabled(config.isAssetEnabled);
        YieldRepurchaseFacilityV2ValidationLib.requireNotBackingVault(
            vault_,
            registry_.backingVault
        );

        config.isAssetEnabled = false;
    }

    /// @notice Stores the sell-shares mode of a vault.
    /// @dev The change is validated by `validateSellShares` before the caller closes the
    ///      vault's tracked bond market; no check is repeated here. Emits `SellSharesSet`
    ///      for the facility.
    /// @param registry_ The facility's asset registry storage.
    /// @param vault_ The registered vault.
    /// @param sellShares_ The new mode.
    function setSellShares(Registry storage registry_, address vault_, bool sellShares_) external {
        registry_.configs[vault_].sellShares = sellShares_;
        emit IYieldRepurchaseFacilityV2.SellSharesSet(vault_, sellShares_);
    }

    /// @notice Sets the yield buyback share of a registered vault.
    /// @dev Emits `YieldBuybackShareSet` for the facility.
    ///
    ///      Reverts if:
    ///      - The vault is not registered (`IYieldRepurchaseFacilityV2_AssetNotRegistered`).
    ///      - The share exceeds 100% (`1e18`)
    ///        (`IYieldRepurchaseFacilityV2_YieldBuybackShareTooHigh`).
    /// @param registry_ The facility's asset registry storage.
    /// @param vault_ The registered vault.
    /// @param newShare_ The new share (`1e18` = 100%).
    function setYieldBuybackShare(
        Registry storage registry_,
        address vault_,
        uint256 newShare_
    ) external {
        IYieldRepurchaseFacilityV2.ReserveAsset storage config = _requireRegistered(
            registry_,
            vault_
        );
        YieldRepurchaseFacilityV2ValidationLib.requireValidYieldBuybackShare(newShare_);

        config.yieldBuybackShare = newShare_;
        emit IYieldRepurchaseFacilityV2.YieldBuybackShareSet(vault_, newShare_);
    }

    /// @notice Sets the weekly Clearinghouse yield cap of a registered vault.
    /// @dev Emits `ClearinghouseYieldCapSet` for the facility.
    ///
    ///      Reverts if:
    ///      - The vault is not registered (`IYieldRepurchaseFacilityV2_AssetNotRegistered`).
    /// @param registry_ The facility's asset registry storage.
    /// @param vault_ The registered vault.
    /// @param newCap_ The new cap, in reserve units per weekly reset; zero credits no
    ///        Clearinghouse interest to the vault.
    function setClearinghouseYieldCap(
        Registry storage registry_,
        address vault_,
        uint128 newCap_
    ) external {
        _requireRegistered(registry_, vault_).clearinghouseYieldCap = newCap_;
        emit IYieldRepurchaseFacilityV2.ClearinghouseYieldCapSet(vault_, newCap_);
    }

    /// @notice Sets the weekly yield cap of a registered vault.
    /// @dev The stored next yield and the unfunded yield are not written: the next weekly reset
    ///      applies the cap to their sum. Emits `WeeklyYieldCapSet` for the facility.
    ///
    ///      Reverts if:
    ///      - The vault is not registered (`IYieldRepurchaseFacilityV2_AssetNotRegistered`).
    ///      - The cap is zero (`IYieldRepurchaseFacilityV2_ZeroWeeklyYieldCap`).
    /// @param registry_ The facility's asset registry storage.
    /// @param vault_ The registered vault.
    /// @param newCap_ The new cap, in reserve units per weekly reset.
    function setWeeklyYieldCap(
        Registry storage registry_,
        address vault_,
        uint128 newCap_
    ) external {
        IYieldRepurchaseFacilityV2.ReserveAsset storage config = _requireRegistered(
            registry_,
            vault_
        );
        YieldRepurchaseFacilityV2ValidationLib.requireNonzeroWeeklyYieldCap(newCap_);

        config.weeklyYieldCap = newCap_;
        emit IYieldRepurchaseFacilityV2.WeeklyYieldCapSet(vault_, newCap_);
    }

    /// @notice Validates a change of the sell-shares mode of a registered vault.
    /// @dev The backing vault changes its mode under the same conditions as any other vault.
    ///
    ///      Reverts if:
    ///      - The vault is not registered (`IYieldRepurchaseFacilityV2_AssetNotRegistered`).
    ///      - The stored mode already equals `sellShares_`
    ///        (`IYieldRepurchaseFacilityV2_SellSharesUnchanged`).
    ///      - `sellShares_` is unset while the asset is flagged `asyncRedeem`
    ///        (`IYieldRepurchaseFacilityV2_AsyncRedeemRequiresSellShares`): the reserve
    ///        mode redeems the held shares synchronously.
    /// @param registry_ The facility's asset registry storage.
    /// @param vault_ The registered vault.
    /// @param sellShares_ The proposed mode.
    function validateSellShares(
        Registry storage registry_,
        address vault_,
        bool sellShares_
    ) external view {
        IYieldRepurchaseFacilityV2.ReserveAsset storage config = _requireRegistered(
            registry_,
            vault_
        );
        YieldRepurchaseFacilityV2ValidationLib.requireSellSharesChange(
            config.sellShares,
            sellShares_,
            config.asyncRedeem
        );
    }

    /// @notice Re-reads the asynchronous-redemption flag of a registered vault from the
    ///         vault's ERC165 advertisement of `IERC7540Redeem`.
    /// @dev A vault that does not implement ERC165 reads as synchronous. The stored share
    ///      token is not written. Raising the flag compares it with the `share()` of a vault
    ///      that advertises ERC7575; a vault that does not advertise ERC7575 is not compared.
    ///      `addAsset` is stricter: it rejects a vault with asynchronous redemption that does
    ///      not advertise ERC7575. Unsetting the flag reads nothing but the advertisement of
    ///      the redemption mode. Emits `AsyncRedeemSet` for the facility.
    ///
    ///      Reverts if:
    ///      - The vault is not registered (`IYieldRepurchaseFacilityV2_AssetNotRegistered`).
    ///      - The mode the vault advertises equals the stored flag
    ///        (`IYieldRepurchaseFacilityV2_AsyncRedeemUnchanged`).
    ///      - The vault advertises asynchronous redemption while it is the backing vault
    ///        (`IYieldRepurchaseFacilityV2_BackingVaultRequiresSyncRedeem`), whether or not
    ///        the asset sells shares.
    ///      - The vault advertises asynchronous redemption while the asset does not sell
    ///        shares (`IYieldRepurchaseFacilityV2_AsyncRedeemRequiresSellShares`).
    ///      - The vault advertises asynchronous redemption and ERC7575, and its `share()`
    ///        cannot be read (`IYieldRepurchaseFacilityV2_VaultProbeFailed`) or is not the
    ///        stored share token (`IYieldRepurchaseFacilityV2_ShareTokenMismatch`).
    /// @param registry_ The facility's asset registry storage.
    /// @param vault_ The registered vault.
    function refreshAsyncRedeem(Registry storage registry_, address vault_) external {
        IYieldRepurchaseFacilityV2.ReserveAsset storage config = _requireRegistered(
            registry_,
            vault_
        );

        bool asyncRedeem = YieldRepurchaseFacilityV2VaultLib.isAsyncRedeem(vault_);
        if (asyncRedeem == config.asyncRedeem)
            revert IYieldRepurchaseFacilityV2.IYieldRepurchaseFacilityV2_AsyncRedeemUnchanged();
        if (asyncRedeem) {
            _requireAsyncRedeemAllowed(vault_, vault_ == registry_.backingVault, config.sellShares);
            _requireShareTokenUnchanged(vault_, config.shareToken);
        }

        config.asyncRedeem = asyncRedeem;
        emit IYieldRepurchaseFacilityV2.AsyncRedeemSet(vault_, asyncRedeem);
    }

    /// @notice Designates a registered vault as the backing vault.
    /// @dev The processing of the purchased OHM values the shares of the backing vault by the
    ///      redemption class of the asset, and transfers them without redeeming them. The class
    ///      of the backing vault is synchronous: this function and the other writers of the
    ///      designation reject an asynchronous vault, and `refreshAsyncRedeem` does not raise
    ///      the flag of the backing vault. The vault is therefore required to serve
    ///      `previewWithdraw` and `previewRedeem`, and the sell-shares mode of the asset is not
    ///      read.
    ///
    ///      The redemption class is checked both as stored and as the vault advertises it:
    ///      the stored flag is read from the advertisement when the vault is registered or
    ///      takes the place of another one (`addAsset`, `replace`) and by `refreshAsyncRedeem`,
    ///      so it can differ from the advertisement. The previews are probed because a vault can
    ///      stop serving them after its registration without a change of the advertisement.
    ///      Emits `BackingVaultSet` for the facility.
    ///
    ///      Reverts if:
    ///      - The vault is not registered (`IYieldRepurchaseFacilityV2_AssetNotRegistered`).
    ///      - The asset is disabled (`IYieldRepurchaseFacilityV2_AssetDisabled`).
    ///      - The asset is flagged `asyncRedeem`, or the vault advertises asynchronous
    ///        redemption (`IYieldRepurchaseFacilityV2_BackingVaultRequiresSyncRedeem`).
    ///      - `previewWithdraw` or `previewRedeem` of the vault fails
    ///        (`IYieldRepurchaseFacilityV2_VaultProbeFailed`) or returns zero
    ///        (`IYieldRepurchaseFacilityV2_VaultProbeZeroResult`) for one whole unit.
    /// @param registry_ The facility's asset registry storage.
    /// @param vault_ The vault to designate.
    function setBackingVault(Registry storage registry_, address vault_) external {
        IYieldRepurchaseFacilityV2.ReserveAsset storage config = _requireRegistered(
            registry_,
            vault_
        );
        YieldRepurchaseFacilityV2ValidationLib.requireAssetEnabled(config.isAssetEnabled);
        if (config.asyncRedeem || YieldRepurchaseFacilityV2VaultLib.isAsyncRedeem(vault_))
            revert IYieldRepurchaseFacilityV2
                .IYieldRepurchaseFacilityV2_BackingVaultRequiresSyncRedeem(vault_);
        // The share decimals equal the reserve decimals (`_validateVault`), so one unit is both
        // one whole share and one whole reserve token.
        _probeRedemptionPreviews(
            vault_,
            YieldRepurchaseFacilityV2Constants.DECIMAL_BASE ** config.reserveDecimals
        );

        _storeBackingVault(registry_, vault_);
    }

    /// @notice Returns the amount of `token_` the facility can rescue to the treasury.
    /// @dev Only the OHM excess above the purchased accumulator and the full balance of
    ///      unregistered tokens are rescuable; the share and reserve tokens of the
    ///      registered assets are their buyback pools and are rejected, together with
    ///      the vault addresses.
    ///
    ///      Reverts if `token_` is the vault, the share token, or the reserve token of
    ///      a registered asset.
    /// @param registry_ The facility's asset registry storage.
    /// @param token_ The token to rescue.
    /// @param ohm_ The OHM token address.
    /// @param ohmPurchased_ The purchased-OHM accumulator backing the burn accounting.
    /// @return rescuable The rescuable amount.
    function rescuableAmount(
        Registry storage registry_,
        address token_,
        address ohm_,
        uint256 ohmPurchased_
    ) external view returns (uint256 rescuable) {
        uint256 balance = IERC20(token_).balanceOf(address(this));
        if (token_ == ohm_) {
            // The purchased OHM backs the burn accounting and must stay on the facility
            return balance > ohmPurchased_ ? balance - ohmPurchased_ : 0;
        }

        address[] storage vaults_ = registry_.vaults;
        uint256 vaultsLength = vaults_.length;
        // A token of a registered asset must reject the rescue
        // forge-lint: disable-start(require-revert-in-loop)
        for (uint256 i; i < vaultsLength; ++i) {
            if (_isPoolToken(registry_.configs[vaults_[i]], token_))
                revert IYieldRepurchaseFacilityV2.IYieldRepurchaseFacilityV2_TokenNotRescuable(
                    token_
                );
        }
        // forge-lint: disable-end(require-revert-in-loop)
        return balance;
    }

    /// @notice Validates the replacement of the vault of a registered asset by another vault of
    ///         the same reserve, and resolves the share token and the redemption class of the
    ///         new vault.
    /// @dev The checks run in this order: `newVault_` is not the zero address, `vault_` is
    ///      registered, `newVault_` is not, `asset()` of `newVault_` is the reserve of the asset,
    ///      and the checks of `_validateVault` with the sell-shares mode of the asset, with the
    ///      backing vault designation when `vault_` holds it, and without the asset of `vault_`
    ///      in the pool conflict comparison. `replace` lists the reverts.
    /// @return shareToken_ The ERC20 token representing the shares of the new vault.
    /// @return asyncRedeem_ Whether the new vault advertises asynchronous redemption.
    function _validateReplace(
        Registry storage registry_,
        address ohm_,
        address vault_,
        address newVault_
    ) private view returns (address shareToken_, bool asyncRedeem_) {
        if (newVault_ == address(0))
            revert IYieldRepurchaseFacilityV2.IYieldRepurchaseFacilityV2_ZeroAddress();
        IYieldRepurchaseFacilityV2.ReserveAsset storage config = _requireRegistered(
            registry_,
            vault_
        );
        if (registry_.configs[newVault_].vault != address(0))
            revert IYieldRepurchaseFacilityV2.IYieldRepurchaseFacilityV2_AssetAlreadyRegistered();

        address reserve_ = config.reserve;
        address reportedReserve = IERC4626(newVault_).asset();
        if (reportedReserve != reserve_)
            revert IYieldRepurchaseFacilityV2.IYieldRepurchaseFacilityV2_ReserveMismatch(
                newVault_,
                reserve_,
                reportedReserve
            );

        return
            _validateVault(
                registry_,
                ohm_,
                vault_,
                newVault_,
                reserve_,
                config.reserveDecimals,
                vault_ == registry_.backingVault,
                config.sellShares
            );
    }

    /// @notice Returns whether the conversion rate of a vault that is being replaced is below
    ///         the rate snapshot of its asset, or cannot be read: the condition on which
    ///         `replace` drops the stored next yield and the unfunded yield of the asset.
    /// @dev The rate is the reserve value of one whole share by the stored redemption class of
    ///      the asset, as `YieldRepurchaseFacilityV2VaultLib.conversionRate` reads it:
    ///      `previewRedeem`, or `convertToAssets` for an asset flagged `asyncRedeem`. The call is
    ///      static, is handed `REPLACED_VAULT_RATE_GAS_LIMIT` gas, and its failure is not
    ///      propagated (`BoundedStaticCall.readUint256`): a vault that reverts, holds no code,
    ///      consumes the gas it is handed, or does not return exactly one ABI word reads as
    ///      unreadable. A rate equal to the snapshot is not below it.
    ///
    ///      The read follows a gas requirement, so it is handed its whole limit: a caller that
    ///      supplies too little gas reverts the replacement and does not make a vault read as
    ///      unreadable.
    ///
    ///      Reverts if the remaining gas is below `REPLACED_VAULT_RATE_GAS_REQUIREMENT`
    ///      (`IYieldRepurchaseFacilityV2_InsufficientVaultReadGas`).
    /// @param config_ The configuration storage of the asset, still naming the replaced vault.
    /// @return Whether the rate is below the rate snapshot or unreadable.
    function _replacedVaultRateBelowSnapshot(
        IYieldRepurchaseFacilityV2.ReserveAsset storage config_
    ) private view returns (bool) {
        address vault_ = config_.vault;
        uint256 lastRate = config_.lastConversionRate;
        // The share decimals equal the reserve decimals (`_validateVault`), so the amount is one
        // whole share.
        bytes memory callData = abi.encodeWithSelector(
            config_.asyncRedeem
                ? IERC4626.convertToAssets.selector
                : IERC4626.previewRedeem.selector,
            YieldRepurchaseFacilityV2Constants.DECIMAL_BASE ** config_.reserveDecimals
        );

        uint256 available = gasleft();
        if (available < REPLACED_VAULT_RATE_GAS_REQUIREMENT)
            revert IYieldRepurchaseFacilityV2.IYieldRepurchaseFacilityV2_InsufficientVaultReadGas(
                REPLACED_VAULT_RATE_GAS_REQUIREMENT,
                available
            );

        // A failed read reports a zero rate, which its flag tells apart from a rate of zero
        (bool success, uint256 rate, ) = BoundedStaticCall.readUint256(
            vault_,
            REPLACED_VAULT_RATE_GAS_LIMIT,
            callData
        );
        return !success || rate < lastRate;
    }

    /// @notice Validates a vault for an asset over a known reserve and resolves its share token
    ///         and its redemption class: the checks a registration and a replacement share.
    /// @dev The checks run in this order: the vault class and the share token
    ///      (`_resolveVaultClass`), the share token decimals, the pool conflicts
    ///      (`_requireNoPoolConflict`), and the conversion probes (`_probeVaultConversions`).
    ///
    ///      Reverts if:
    ///      - `_resolveVaultClass` rejects the class of the vault for `asBackingVault_` and
    ///        `sellShares_`, or the vault reports the zero address as its `share()`.
    ///      - The `decimals()` read of the share token fails
    ///        (`IYieldRepurchaseFacilityV2_DecimalsUnreadable`).
    ///      - The share token decimals do not match `reserveDecimals_`
    ///        (`IYieldRepurchaseFacilityV2_VaultDecimalsMismatch`).
    ///      - The vault, the share token, or the reserve conflicts with a balance pool
    ///        (`IYieldRepurchaseFacilityV2_TokenPoolConflict`).
    ///      - A conversion probe fails or returns zero (see `_probeVault`).
    /// @param registry_ The facility's asset registry storage.
    /// @param ohm_ The OHM token address.
    /// @param replacedVault_ The registered vault that `vault_` replaces, whose asset is left
    ///        out of the pool conflict comparison, or the zero address for a registration.
    /// @param vault_ The vault to validate.
    /// @param reserve_ The reserve of the asset: the `asset()` of `vault_`, read by the caller.
    /// @param reserveDecimals_ The decimals of the reserve.
    /// @param asBackingVault_ Whether the vault becomes the backing vault.
    /// @param sellShares_ The sell-shares mode of the asset.
    /// @return shareToken_ The ERC20 token representing the vault shares.
    /// @return asyncRedeem_ Whether the vault advertises asynchronous redemption.
    function _validateVault(
        Registry storage registry_,
        address ohm_,
        address replacedVault_,
        address vault_,
        address reserve_,
        uint8 reserveDecimals_,
        bool asBackingVault_,
        bool sellShares_
    ) private view returns (address shareToken_, bool asyncRedeem_) {
        (shareToken_, asyncRedeem_) = _resolveVaultClass(vault_, asBackingVault_, sellShares_);

        // The conversion rate probe and the sell-shares market pricing both treat
        // `10 ** reserveDecimals_` as one whole share.
        if (_readDecimals(shareToken_) != reserveDecimals_)
            revert IYieldRepurchaseFacilityV2.IYieldRepurchaseFacilityV2_VaultDecimalsMismatch();

        _requireNoPoolConflict(registry_, ohm_, replacedVault_, vault_, shareToken_, reserve_);

        // The share decimals equal the reserve decimals, so one unit is both one whole
        // share and one whole reserve token.
        _probeVaultConversions(
            vault_,
            YieldRepurchaseFacilityV2Constants.DECIMAL_BASE ** reserveDecimals_,
            asyncRedeem_
        );
    }

    /// @notice Recognizes the class of a vault through ERC165 and resolves its share
    ///         token.
    /// @dev ERC165 is consulted only to recognize a vault class: an ERC4626 vault is
    ///      not required to implement it, and a vault that does not is its own share
    ///      token with synchronous redemption. An ERC7575 vault names its share token
    ///      through `share()`, and the token may live in a separate contract.
    ///
    ///      Reverts if:
    ///      - The vault advertises asynchronous deposits (`IERC7540Deposit`): the idle
    ///        reserve of a sell-shares asset is wrapped through `previewDeposit` and
    ///        `deposit`, which such a vault does not serve.
    ///      - The vault advertises asynchronous redemption (`IERC7540Redeem`) without
    ///        ERC7575, which ERC7540 requires for the discovery of the share token.
    ///      - The vault advertises asynchronous redemption while `asBackingVault_` is set or
    ///        `sellShares_` is unset (see `_requireAsyncRedeemAllowed`).
    ///      - The vault advertises ERC7575 and reports the zero address as its
    ///        `share()` (`IYieldRepurchaseFacilityV2_VaultProbeZeroResult`).
    /// @param vault_ The vault being registered, or put in the place of a registered one.
    /// @param asBackingVault_ Whether the vault becomes the backing vault: by the designation
    ///        of its registration, or in the place of the backing vault.
    /// @param sellShares_ The sell-shares mode of the asset.
    /// @return shareToken_ The ERC20 token representing the vault shares.
    /// @return asyncRedeem_ Whether the vault advertises asynchronous redemption.
    function _resolveVaultClass(
        address vault_,
        bool asBackingVault_,
        bool sellShares_
    ) private view returns (address shareToken_, bool asyncRedeem_) {
        if (ERC165Checker.supportsInterface(vault_, type(IERC7540Deposit).interfaceId))
            revert IYieldRepurchaseFacilityV2.IYieldRepurchaseFacilityV2_InvalidVaultCapabilities(
                vault_
            );

        bool supportsERC7575 = ERC165Checker.supportsInterface(vault_, _ERC7575_VAULT_INTERFACE_ID);

        asyncRedeem_ = YieldRepurchaseFacilityV2VaultLib.isAsyncRedeem(vault_);
        if (asyncRedeem_) {
            if (!supportsERC7575)
                revert IYieldRepurchaseFacilityV2
                    .IYieldRepurchaseFacilityV2_InvalidVaultCapabilities(vault_);
            _requireAsyncRedeemAllowed(vault_, asBackingVault_, sellShares_);
        }

        shareToken_ = vault_;
        if (supportsERC7575) {
            shareToken_ = IERC7575(vault_).share();
            if (shareToken_ == address(0))
                revert IYieldRepurchaseFacilityV2.IYieldRepurchaseFacilityV2_VaultProbeZeroResult(
                    vault_,
                    IERC7575.share.selector
                );
        }
    }

    /// @notice Reverts when an asset whose vault redeems asynchronously has a role or a
    ///         payout mode that requires synchronous redemption.
    /// @dev The role is checked first: the sell-shares mode does not make such a vault
    ///      acceptable as the backing vault.
    ///
    ///      Reverts if:
    ///      - The vault is, or is being designated as, the backing vault
    ///        (`IYieldRepurchaseFacilityV2_BackingVaultRequiresSyncRedeem`): the processing
    ///        of the purchased OHM calls the redemption previews.
    ///      - `sellShares_` is unset
    ///        (`IYieldRepurchaseFacilityV2_AsyncRedeemRequiresSellShares`): the reserve mode
    ///        redeems the held shares synchronously.
    function _requireAsyncRedeemAllowed(
        address vault_,
        bool isBackingVault_,
        bool sellShares_
    ) private pure {
        if (isBackingVault_)
            revert IYieldRepurchaseFacilityV2
                .IYieldRepurchaseFacilityV2_BackingVaultRequiresSyncRedeem(vault_);
        if (!sellShares_)
            revert IYieldRepurchaseFacilityV2
                .IYieldRepurchaseFacilityV2_AsyncRedeemRequiresSellShares();
    }

    /// @notice Reverts when a vault that advertises ERC7575 names another share token than
    ///         the one stored with its asset.
    /// @dev The pool, the treasury balance and the payouts of the asset are balances of the
    ///      stored share token, while the conversions of the vault value the token it names.
    ///      A vault that does not advertise ERC7575 names no share token, and passes.
    ///
    ///      Reverts if:
    ///      - The `share()` call reverts or does not return one word holding an address
    ///        (`IYieldRepurchaseFacilityV2_VaultProbeFailed`).
    ///      - `share()` returns another address than `shareToken_`
    ///        (`IYieldRepurchaseFacilityV2_ShareTokenMismatch`).
    function _requireShareTokenUnchanged(address vault_, address shareToken_) private view {
        if (!ERC165Checker.supportsInterface(vault_, _ERC7575_VAULT_INTERFACE_ID)) return;

        (bool success, address reported) = SafeCallDecoder.safeReadAddress(
            vault_,
            IERC7575.share.selector
        );
        if (!success)
            revert IYieldRepurchaseFacilityV2.IYieldRepurchaseFacilityV2_VaultProbeFailed(
                vault_,
                IERC7575.share.selector
            );
        if (reported != shareToken_)
            revert IYieldRepurchaseFacilityV2.IYieldRepurchaseFacilityV2_ShareTokenMismatch(
                vault_,
                shareToken_,
                reported
            );
    }

    /// @notice Reverts when a token of the asset being registered, or of the vault put in the
    ///         place of a registered one, already belongs to a balance pool.
    /// @dev Every token balance held by the facility belongs to exactly one pool: the OHM
    ///      balance backs the purchased-OHM counter, and the share token and reserve
    ///      balances of each registered asset back that asset. The vault address is
    ///      reserved together with them, so any collision between the three addresses of
    ///      the asset, OHM, and the addresses of the registered assets is rejected. Vaults
    ///      that share one share token therefore cannot be registered together.
    ///
    ///      The asset of `replacedVault_` is left out of the comparison: the vault put in its
    ///      place takes over its pool, and shares its reserve. The comparison with OHM and of
    ///      the vault and the share token with the reserve applies to it as to a registration.
    ///
    ///      Reverts with `IYieldRepurchaseFacilityV2_TokenPoolConflict` if:
    ///      - The vault, the share token, or the reserve is OHM.
    ///      - The vault or the share token equals the reserve.
    ///      - The reserve, the share token, or the vault is the vault, the share token,
    ///        or the reserve of a registered asset other than that of `replacedVault_`.
    /// @param registry_ The facility's asset registry storage.
    /// @param ohm_ The OHM token address.
    /// @param replacedVault_ The registered vault whose asset is not compared, or the zero
    ///        address, which no registered vault is, to compare every registered asset.
    /// @param vault_ The vault of the asset.
    /// @param shareToken_ The share token of the vault.
    /// @param reserve_ The reserve of the asset.
    function _requireNoPoolConflict(
        Registry storage registry_,
        address ohm_,
        address replacedVault_,
        address vault_,
        address shareToken_,
        address reserve_
    ) private view {
        if (vault_ == ohm_ || shareToken_ == ohm_ || reserve_ == ohm_)
            revert IYieldRepurchaseFacilityV2.IYieldRepurchaseFacilityV2_TokenPoolConflict(ohm_);
        if (vault_ == reserve_ || shareToken_ == reserve_)
            revert IYieldRepurchaseFacilityV2.IYieldRepurchaseFacilityV2_TokenPoolConflict(
                reserve_
            );

        address[] storage vaults_ = registry_.vaults;
        uint256 vaultsLength = vaults_.length;
        // A pool collision with any registered asset must reject the registration
        // forge-lint: disable-start(require-revert-in-loop)
        for (uint256 i; i < vaultsLength; ++i) {
            address registeredVault = vaults_[i];
            if (registeredVault == replacedVault_) continue;

            IYieldRepurchaseFacilityV2.ReserveAsset storage registered = registry_.configs[
                registeredVault
            ];
            if (_isPoolToken(registered, reserve_))
                revert IYieldRepurchaseFacilityV2.IYieldRepurchaseFacilityV2_TokenPoolConflict(
                    reserve_
                );
            if (_isPoolToken(registered, shareToken_))
                revert IYieldRepurchaseFacilityV2.IYieldRepurchaseFacilityV2_TokenPoolConflict(
                    shareToken_
                );
            if (_isPoolToken(registered, vault_))
                revert IYieldRepurchaseFacilityV2.IYieldRepurchaseFacilityV2_TokenPoolConflict(
                    vault_
                );
        }
        // forge-lint: disable-end(require-revert-in-loop)
    }

    /// @notice Probes the conversion functions the facility calls on a vault of the given
    ///         redemption class, so an address that does not serve them is rejected at
    ///         registration.
    /// @dev A synchronous vault is valued through `previewRedeem` and its withdrawals are
    ///      sized through `previewWithdraw`; a vault with asynchronous redemption reverts
    ///      on both, and is valued through `convertToAssets` and `convertToShares`. The
    ///      idle reserve is wrapped through `previewDeposit` for either class.
    ///
    ///      Reverts if a probe fails or returns zero (see `_probeVault`).
    /// @param vault_ The vault to probe.
    /// @param oneUnit_ One whole share, which is also one whole reserve unit.
    /// @param asyncRedeem_ Whether the vault advertises asynchronous redemption.
    function _probeVaultConversions(
        address vault_,
        uint256 oneUnit_,
        bool asyncRedeem_
    ) private view {
        if (asyncRedeem_) {
            _probeVault(vault_, IERC4626.convertToAssets.selector, oneUnit_);
            _probeVault(vault_, IERC4626.convertToShares.selector, oneUnit_);
        } else {
            _probeRedemptionPreviews(vault_, oneUnit_);
        }
        _probeVault(vault_, IERC4626.previewDeposit.selector, oneUnit_);
    }

    /// @notice Probes `previewRedeem` and `previewWithdraw` of a vault.
    /// @dev Reverts if a probe fails or returns zero (see `_probeVault`).
    /// @param vault_ The vault to probe.
    /// @param oneUnit_ One whole share, which is also one whole reserve unit.
    function _probeRedemptionPreviews(address vault_, uint256 oneUnit_) private view {
        _probeVault(vault_, IERC4626.previewRedeem.selector, oneUnit_);
        _probeVault(vault_, IERC4626.previewWithdraw.selector, oneUnit_);
    }

    /// @notice Reverts when the initial rate snapshot of a registration is above the
    ///         vault's conversion rate. `addAsset` rejects a zero snapshot before.
    /// @dev The weekly reset defers the week of a vault whose rate is below its rate
    ///      snapshot, so a snapshot above the rate would defer the weekly resets of the
    ///      vault until the rate reaches it. The rate is the one the weekly reset reads
    ///      (`YieldRepurchaseFacilityV2VaultLib.conversionRate`), by the redemption class
    ///      the registration resolved. A snapshot equal to the rate passes.
    ///
    ///      Reverts with `IYieldRepurchaseFacilityV2_InitialConversionRateTooHigh` if
    ///      `initialConversionRate_` exceeds the rate.
    /// @param vault_ The vault being registered.
    /// @param asyncRedeem_ Whether the vault advertises asynchronous redemption.
    /// @param reserveDecimals_ The reserve decimals, equal to the share decimals.
    /// @param initialConversionRate_ The supplied rate snapshot, in reserve units per
    ///        whole share.
    function _requireRateSnapshotWithinRate(
        address vault_,
        bool asyncRedeem_,
        uint8 reserveDecimals_,
        uint256 initialConversionRate_
    ) private view {
        uint256 conversionRate = YieldRepurchaseFacilityV2VaultLib.conversionRate(
            vault_,
            asyncRedeem_,
            reserveDecimals_
        );
        if (initialConversionRate_ > conversionRate)
            revert IYieldRepurchaseFacilityV2
                .IYieldRepurchaseFacilityV2_InitialConversionRateTooHigh(
                    vault_,
                    initialConversionRate_,
                    conversionRate
                );
    }

    /// @notice Reads the decimals of a token.
    /// @dev The read returns at most one word into scratch memory, so a token cannot inflate
    ///      the memory cost of the registration.
    ///
    ///      Reverts with `IYieldRepurchaseFacilityV2_DecimalsUnreadable` if the call
    ///      reverts, the address holds no code, or the returned word is missing or exceeds
    ///      `uint8`.
    function _readDecimals(address token_) private view returns (uint8 decimals_) {
        bool success;
        (success, decimals_) = SafeERC20.tryGetDecimals(IERC20(token_));
        if (!success)
            revert IYieldRepurchaseFacilityV2.IYieldRepurchaseFacilityV2_DecimalsUnreadable(token_);
    }

    /// @notice Probes a conversion function of a vault with a single amount argument.
    /// @dev The call is static and its returndata capture is capped at one word, so a
    ///      probed address cannot inflate the memory cost of the registration.
    ///
    ///      Reverts if:
    ///      - The call reverts, the address holds no code, or the returned data is
    ///        shorter than one word (`IYieldRepurchaseFacilityV2_VaultProbeFailed`).
    ///      - The returned value is zero
    ///        (`IYieldRepurchaseFacilityV2_VaultProbeZeroResult`).
    function _probeVault(address vault_, bytes4 selector_, uint256 amount_) private view {
        (bool success, bytes memory data) = SafeCall.safeStaticCall(
            vault_,
            gasleft(),
            _PROBE_RETURN_LENGTH,
            abi.encodeWithSelector(selector_, amount_)
        );
        if (!success || data.length < _PROBE_RETURN_LENGTH)
            revert IYieldRepurchaseFacilityV2.IYieldRepurchaseFacilityV2_VaultProbeFailed(
                vault_,
                selector_
            );
        if (abi.decode(data, (uint256)) == 0)
            revert IYieldRepurchaseFacilityV2.IYieldRepurchaseFacilityV2_VaultProbeZeroResult(
                vault_,
                selector_
            );
    }

    /// @notice Stores the backing vault and emits `BackingVaultSet` for the facility.
    /// @dev The callers check the conditions of the designation.
    function _storeBackingVault(Registry storage registry_, address vault_) private {
        registry_.backingVault = vault_;
        emit IYieldRepurchaseFacilityV2.BackingVaultSet(vault_);
    }

    /// @notice Returns the config of a registered vault, reverting with
    ///         `IYieldRepurchaseFacilityV2_AssetNotRegistered` for an unregistered one.
    function _requireRegistered(
        Registry storage registry_,
        address vault_
    ) private view returns (IYieldRepurchaseFacilityV2.ReserveAsset storage config_) {
        config_ = registry_.configs[vault_];
        if (config_.vault == address(0))
            revert IYieldRepurchaseFacilityV2.IYieldRepurchaseFacilityV2_AssetNotRegistered(vault_);
    }

    /// @notice Returns whether `token_` is the vault, the share token, or the reserve
    ///         token of a registered asset.
    function _isPoolToken(
        IYieldRepurchaseFacilityV2.ReserveAsset storage asset_,
        address token_
    ) private view returns (bool) {
        return token_ == asset_.vault || token_ == asset_.shareToken || token_ == asset_.reserve;
    }
}
