// SPDX-License-Identifier: Unlicense
// solhint-disable custom-errors
pragma solidity ^0.8.24;

// Script code, run off-chain by forge: calls in loops are simulated rather than paid for
// on-chain, and a failed `require` is meant to abort the whole run with its message.
// forge-lint: disable-start(calls-loop,require-revert-in-loop)

// Scripting
import {VmSafe} from "@forge-std-1.16.2/Vm.sol";
import {stdJson} from "@forge-std-1.16.2/StdJson.sol";

// Interfaces
import {IYieldRepurchaseFacilityV2} from "src/policies/interfaces/yield-repurchase-facility/IYieldRepurchaseFacilityV2.sol";

// Libraries
import {SafeCast} from "src/libraries/SafeCast.sol";
import {YieldRepurchaseFacilityV2Constants} from "src/policies/yield-repurchase-facility/libraries/YieldRepurchaseFacilityV2Constants.sol";

/// @title YieldRepurchaseFacilityV2ConfigLib
/// @notice Reads the desired state of the YieldRepurchaseFacilityV2 stack (the facility, its
///         configuration policy and its config timelock) from `env.json` for the desired-state
///         tooling.
/// @dev The desired state of a chain lives under
///      `current.<chain>.olympus.config.YieldRepurchaseFacilityV2`:
///      - `gracePeriod` (seconds) is the re-enable grace window of the facility, of the
///        configuration policy and of the config timelock;
///      - `stepGasLimit` (gas units) is the gas limit of one isolated step of the facility;
///      - `taskGasReserve` (gas units) is the gas the Heart task keeps from the facility for the
///        rest of the beat; not zero, although the task accepts a zero: without a reserve a
///        facility that consumes its gas reverts the beat also after the skip delay;
///      - `taskSkipDelay` (seconds) is how late a beat has to be for a shortage of gas or a
///        nested beat to skip the facility instead of reverting the beat; zero skips the
///        facility at once, and a missing key is an error and not a zero;
///      - `initialDiscount` and `maxPricePremium` (`1e18` = 100%) are the bond market
///        parameters;
///      - `assets.<name>` declares one registered vault with `clearinghouseYieldCap` (reserve
///        units per weekly reset; zero accepts no Clearinghouse interest), `enabled`,
///        `sellShares`, `weeklyYieldCap` (reserve units per weekly reset; not zero) and
///        `yieldBuybackShare` (`1e18` = 100%); the vault address is
///        `current.<chain>.external.tokens.<name>`;
///      - `backingVault` names the asset that is the backing vault;
///      - `clearinghouses` is an array with one `{address, offset, status}` entry per
///        Clearinghouse of the CHREG registry: `offset` in the units of the receivables, and
///        `status` the status of the Clearinghouse in the facility, one of `default` (counted
///        for the reserve its `reserve()` names), `included` (counted for the reserve the entry
///        names) and `excluded` (not counted). An `included` entry carries `reserve` as well,
///        the name of the reserve token, whose address is
///        `current.<chain>.external.tokens.<reserve>`; an entry with another status carries no
///        `reserve` key.
///
///      Every read fails closed with a message naming the key: a missing key, a zero address,
///      a value outside the bound that the contracts enforce, a zero `taskGasReserve`, an asset
///      name or a reserve name without an address under `external.tokens`, two asset names with
///      one vault address, a Clearinghouse listed twice, a `status` outside the three names, an
///      `included` entry without a `reserve`, an entry of another status with one, a
///      `backingVault` that names no declared asset, and a backing vault declared with
///      `enabled: false`, which the facility rejects for the backing vault. A backing vault may
///      be declared with either value of `sellShares`. The library reads `env.json` only: the
///      comparison with the live state belongs to the batches. The redemption class of a vault,
///      which the facility requires to be synchronous for the backing vault, is not read.
///      Neither are the reserve of a vault and the reserve a Clearinghouse names: the facility
///      rejects the inclusion of a Clearinghouse to a token that is the reserve of no registered
///      vault, and of a Clearinghouse that names a reserve.
///
///      The bounds are the constants of `YieldRepurchaseFacilityV2Constants` and the comparisons
///      of `YieldRepurchaseFacilityV2ValidationLib`.
library YieldRepurchaseFacilityV2ConfigLib {
    using stdJson for string;

    // ========== CONSTANTS ========== //

    VmSafe internal constant _VM = VmSafe(address(uint160(uint256(keccak256("hevm cheat code")))));

    string internal constant CONFIG_KEY = "olympus.config.YieldRepurchaseFacilityV2";
    string internal constant TOKENS_KEY = "external.tokens";

    /// @notice The `status` values of a Clearinghouse entry, one per status of the facility.
    string internal constant STATUS_DEFAULT = "default";
    string internal constant STATUS_INCLUDED = "included";
    string internal constant STATUS_EXCLUDED = "excluded";

    // ========== DATA STRUCTURES ========== //

    /// @notice A vault declared under `assets` in `env.json`.
    /// @param name The key of the asset, which is also its key under `external.tokens`.
    /// @param vault The vault address.
    /// @param enabled Whether the asset participates in the weekly and daily cycles.
    /// @param sellShares Whether the bond markets of the vault pay out the vault shares.
    /// @param yieldBuybackShare The share of the projected yield routed to buybacks
    ///        (`1e18` = 100%).
    /// @param clearinghouseYieldCap The largest Clearinghouse interest one weekly reset credits
    ///        to the vault, in reserve units; zero accepts none.
    /// @param weeklyYieldCap The largest yield one weekly reset withdraws from the treasury for
    ///        the vault, in reserve units; not zero.
    struct DesiredAsset {
        string name;
        address vault;
        bool enabled;
        bool sellShares;
        uint256 yieldBuybackShare;
        uint128 clearinghouseYieldCap;
        uint128 weeklyYieldCap;
    }

    /// @notice A Clearinghouse declared under `clearinghouses` in `env.json`.
    /// @param clearinghouse The Clearinghouse address.
    /// @param status The status of the Clearinghouse in the facility.
    /// @param reserveName The key under `external.tokens` of the reserve token an `Included`
    ///        Clearinghouse is included to; empty for the two other statuses.
    /// @param reserve The reserve token an `Included` Clearinghouse is included to; the zero
    ///        address for the two other statuses.
    /// @param offset The cumulative receivables offset, in the units of the receivables.
    struct DesiredClearinghouse {
        address clearinghouse;
        IYieldRepurchaseFacilityV2.ClearinghouseStatus status;
        string reserveName;
        address reserve;
        uint256 offset;
    }

    /// @notice The desired scalar parameters of the facility stack.
    /// @param gracePeriod The re-enable grace window of the three policies, in seconds.
    /// @param stepGasLimit The gas limit of one isolated step, in gas units.
    /// @param taskGasReserve The gas the Heart task keeps from the facility for the rest of the
    ///        beat, in gas units; not zero.
    /// @param taskSkipDelay How late a beat has to be for a shortage of gas or a nested beat to
    ///        skip the facility, in seconds; zero skips the facility at once.
    /// @param initialDiscount The discount applied to the oracle price when a bond market
    ///        opens (`1e18` = 100%).
    /// @param maxPricePremium The premium over the oracle price at which the minimum price of
    ///        a bond market is placed (`1e18` = 100%).
    struct DesiredParameters {
        uint32 gracePeriod;
        uint32 stepGasLimit;
        uint32 taskGasReserve;
        uint32 taskSkipDelay;
        uint256 initialDiscount;
        uint256 maxPricePremium;
    }

    /// @notice The desired state of the facility stack.
    /// @param parameters The scalar parameters.
    /// @param backingVault The vault of the asset named by `backingVault`.
    /// @param assets The declared assets, sorted by name.
    /// @param clearinghouses The declared Clearinghouses, in the order of `env.json`.
    struct DesiredConfig {
        DesiredParameters parameters;
        address backingVault;
        DesiredAsset[] assets;
        DesiredClearinghouse[] clearinghouses;
    }

    // ========== DESIRED STATE ========== //

    /// @notice Reads the desired state of the facility stack of a chain: the scalar parameters,
    ///         the assets with the backing vault, and the Clearinghouses.
    /// @dev Reverts if `desiredParameters`, `desiredAssets` or `desiredClearinghouses` reverts.
    /// @param env_ The content of `env.json`.
    /// @param chain_ The `env.json` name of the chain.
    /// @return config The desired state.
    function desiredConfig(
        string memory env_,
        string memory chain_
    ) internal view returns (DesiredConfig memory config) {
        config.parameters = desiredParameters(env_, chain_);
        (config.assets, config.backingVault) = desiredAssets(env_, chain_);
        config.clearinghouses = desiredClearinghouses(env_, chain_);
    }

    /// @notice Reads the desired scalar parameters of the facility stack of a chain.
    /// @dev Reverts with a message naming the key if:
    ///      - A key is missing.
    ///      - `gracePeriod` is zero or not below `MAX_GRACE_PERIOD` (7 days).
    ///      - `stepGasLimit` is outside `[MIN_STEP_GAS_LIMIT, MAX_STEP_GAS_LIMIT]`.
    ///      - `taskGasReserve` is zero or above `MAX_TASK_GAS_RESERVE`.
    ///      - `taskSkipDelay` is above `MAX_TASK_SKIP_DELAY` (one hour). A zero is accepted.
    ///      - `initialDiscount` is not below 100%.
    ///      - `maxPricePremium` is above `MAX_PRICE_PREMIUM_LIMIT` (1,000%).
    /// @param env_ The content of `env.json`.
    /// @param chain_ The `env.json` name of the chain.
    /// @return parameters The desired scalar parameters.
    function desiredParameters(
        string memory env_,
        string memory chain_
    ) internal view returns (DesiredParameters memory parameters) {
        string memory base = _path(chain_, CONFIG_KEY);

        parameters.gracePeriod = _readGracePeriod(env_, string.concat(base, ".gracePeriod"));
        parameters.stepGasLimit = _readStepGasLimit(env_, string.concat(base, ".stepGasLimit"));
        parameters.taskGasReserve = _readTaskGasReserve(
            env_,
            string.concat(base, ".taskGasReserve")
        );
        parameters.taskSkipDelay = _readTaskSkipDelay(env_, string.concat(base, ".taskSkipDelay"));
        parameters.initialDiscount = _readInitialDiscount(
            env_,
            string.concat(base, ".initialDiscount")
        );
        parameters.maxPricePremium = _readMaxPricePremium(
            env_,
            string.concat(base, ".maxPricePremium")
        );
    }

    /// @notice Reads the desired assets of a chain, sorted by name, and the backing vault.
    /// @dev Reverts with a message naming the key if:
    ///      - `assets` or `backingVault` is missing, or an asset lacks a field.
    ///      - The `yieldBuybackShare` of an asset is above 100%, its `clearinghouseYieldCap`
    ///        does not fit into `uint128`, or its `weeklyYieldCap` is zero or does not fit into
    ///        `uint128`.
    ///      - An asset has no non-zero address under `external.tokens`, or shares its vault
    ///        address with another asset.
    ///      - `backingVault` names no declared asset, or an asset declared with
    ///        `enabled: false`.
    /// @param env_ The content of `env.json`.
    /// @param chain_ The `env.json` name of the chain.
    /// @return assets The declared assets, sorted by name.
    /// @return backingVault The vault of the asset named by `backingVault`.
    function desiredAssets(
        string memory env_,
        string memory chain_
    ) internal view returns (DesiredAsset[] memory assets, address backingVault) {
        string memory base = _path(chain_, CONFIG_KEY);
        string memory assetsPath = string.concat(base, ".assets");

        assets = _readAssets(env_, chain_, assetsPath);
        backingVault = _readBackingVault(
            env_,
            string.concat(base, ".backingVault"),
            assetsPath,
            assets
        );
    }

    /// @notice Reads the desired Clearinghouses of a chain, in the order of `env.json`.
    /// @dev Reverts with a message naming the key if:
    ///      - `clearinghouses` is missing or is an object.
    ///      - An entry lacks `address`, `offset` or `status`, carries the zero address or
    ///        repeats the address of an earlier entry.
    ///      - The `status` of an entry is not `default`, `included` or `excluded`.
    ///      - An `included` entry lacks `reserve`, or its `reserve` is empty or has no non-zero
    ///        address under `external.tokens`.
    ///      - An entry of another status carries a `reserve` key.
    /// @param env_ The content of `env.json`.
    /// @param chain_ The `env.json` name of the chain.
    /// @return clearinghouses The declared Clearinghouses.
    function desiredClearinghouses(
        string memory env_,
        string memory chain_
    ) internal view returns (DesiredClearinghouse[] memory clearinghouses) {
        return
            _readClearinghouses(
                env_,
                chain_,
                string.concat(_path(chain_, CONFIG_KEY), ".clearinghouses")
            );
    }

    // ========== LOOKUPS ========== //

    /// @notice Returns the declared asset of a vault.
    /// @param assets_ The declared assets.
    /// @param vault_ The vault address.
    /// @return declared Whether an asset is declared for the vault.
    /// @return asset The declared asset; empty when `declared` is false.
    function findAsset(
        DesiredAsset[] memory assets_,
        address vault_
    ) internal pure returns (bool declared, DesiredAsset memory asset) {
        for (uint256 i = 0; i < assets_.length; ++i) {
            if (assets_[i].vault != vault_) continue;
            asset = assets_[i];
            declared = true;
            break;
        }
    }

    /// @notice Returns the declared asset of a name.
    /// @param assets_ The declared assets.
    /// @param name_ The asset name.
    /// @return declared Whether an asset is declared under the name.
    /// @return asset The declared asset; empty when `declared` is false.
    function findAssetByName(
        DesiredAsset[] memory assets_,
        string memory name_
    ) internal pure returns (bool declared, DesiredAsset memory asset) {
        uint256 index;
        (declared, index) = _indexOfName(assets_, name_);
        if (declared) asset = assets_[index];
    }

    /// @notice Returns the declared entry of a Clearinghouse.
    /// @param clearinghouses_ The declared Clearinghouses.
    /// @param clearinghouse_ The Clearinghouse address.
    /// @return declared Whether the Clearinghouse is declared.
    /// @return entry The declared entry; empty when `declared` is false.
    function findClearinghouse(
        DesiredClearinghouse[] memory clearinghouses_,
        address clearinghouse_
    ) internal pure returns (bool declared, DesiredClearinghouse memory entry) {
        for (uint256 i = 0; i < clearinghouses_.length; ++i) {
            if (clearinghouses_[i].clearinghouse != clearinghouse_) continue;
            entry = clearinghouses_[i];
            declared = true;
            break;
        }
    }

    /// @notice Returns the `status` value of `env.json` for a status of the facility.
    /// @param status_ The status of a Clearinghouse in the facility.
    /// @return name `default`, `included` or `excluded`.
    function statusName(
        IYieldRepurchaseFacilityV2.ClearinghouseStatus status_
    ) internal pure returns (string memory name) {
        if (status_ == IYieldRepurchaseFacilityV2.ClearinghouseStatus.Included)
            return STATUS_INCLUDED;
        if (status_ == IYieldRepurchaseFacilityV2.ClearinghouseStatus.Excluded)
            return STATUS_EXCLUDED;
        return STATUS_DEFAULT;
    }

    // ========== INTERNAL: SCALARS ========== //

    /// @dev The facility, the configuration policy and the config timelock reject a zero
    ///      window (`GracePeriod_ZeroPeriod`) and a window at or above `MAX_GRACE_PERIOD`.
    function _readGracePeriod(
        string memory env_,
        string memory key_
    ) private view returns (uint32 gracePeriod) {
        uint256 value = _readUint(env_, key_);
        require(
            value != 0 && value < YieldRepurchaseFacilityV2Constants.MAX_GRACE_PERIOD,
            _outOfBound(
                key_,
                value,
                string.concat(
                    "a grace period is non-zero and below ",
                    _VM.toString(uint256(YieldRepurchaseFacilityV2Constants.MAX_GRACE_PERIOD)),
                    " seconds"
                )
            )
        );
        return SafeCast.encodeUInt32(value);
    }

    function _readStepGasLimit(
        string memory env_,
        string memory key_
    ) private view returns (uint32 stepGasLimit) {
        uint256 value = _readUint(env_, key_);
        require(
            value >= YieldRepurchaseFacilityV2Constants.MIN_STEP_GAS_LIMIT &&
                value <= YieldRepurchaseFacilityV2Constants.MAX_STEP_GAS_LIMIT,
            _outOfBound(
                key_,
                value,
                string.concat(
                    "the step gas limit lies within [",
                    _VM.toString(uint256(YieldRepurchaseFacilityV2Constants.MIN_STEP_GAS_LIMIT)),
                    ", ",
                    _VM.toString(uint256(YieldRepurchaseFacilityV2Constants.MAX_STEP_GAS_LIMIT)),
                    "]"
                )
            )
        );
        return SafeCast.encodeUInt32(value);
    }

    /// @dev The task accepts a zero reserve; the desired state does not. The facility could then
    ///      consume the gas of the whole beat, which would revert also once the beat is late by
    ///      the skip delay.
    function _readTaskGasReserve(
        string memory env_,
        string memory key_
    ) private view returns (uint32 taskGasReserve) {
        uint256 value = _readUint(env_, key_);
        require(
            value != 0 && value <= YieldRepurchaseFacilityV2Constants.MAX_TASK_GAS_RESERVE,
            _outOfBound(
                key_,
                value,
                string.concat(
                    "the gas reserve of the task is non-zero and at most ",
                    _VM.toString(uint256(YieldRepurchaseFacilityV2Constants.MAX_TASK_GAS_RESERVE))
                )
            )
        );
        return SafeCast.encodeUInt32(value);
    }

    function _readTaskSkipDelay(
        string memory env_,
        string memory key_
    ) private view returns (uint32 taskSkipDelay) {
        uint256 value = _readUint(env_, key_);
        require(
            value <= YieldRepurchaseFacilityV2Constants.MAX_TASK_SKIP_DELAY,
            _outOfBound(
                key_,
                value,
                string.concat(
                    "the skip delay of the task is at most ",
                    _VM.toString(uint256(YieldRepurchaseFacilityV2Constants.MAX_TASK_SKIP_DELAY)),
                    " seconds"
                )
            )
        );
        return SafeCast.encodeUInt32(value);
    }

    function _readInitialDiscount(
        string memory env_,
        string memory key_
    ) private view returns (uint256 initialDiscount) {
        initialDiscount = _readUint(env_, key_);
        require(
            initialDiscount < YieldRepurchaseFacilityV2Constants.ONE_HUNDRED_PERCENT,
            _outOfBound(
                key_,
                initialDiscount,
                string.concat(
                    "the initial discount is below ",
                    _VM.toString(YieldRepurchaseFacilityV2Constants.ONE_HUNDRED_PERCENT),
                    " (100%)"
                )
            )
        );
    }

    function _readMaxPricePremium(
        string memory env_,
        string memory key_
    ) private view returns (uint256 maxPricePremium) {
        maxPricePremium = _readUint(env_, key_);
        require(
            maxPricePremium <= YieldRepurchaseFacilityV2Constants.MAX_PRICE_PREMIUM_LIMIT,
            _outOfBound(
                key_,
                maxPricePremium,
                string.concat(
                    "the max price premium is at most ",
                    _VM.toString(YieldRepurchaseFacilityV2Constants.MAX_PRICE_PREMIUM_LIMIT),
                    " (1,000%)"
                )
            )
        );
    }

    // ========== INTERNAL: ASSETS ========== //

    function _readAssets(
        string memory env_,
        string memory chain_,
        string memory assetsPath_
    ) private view returns (DesiredAsset[] memory assets) {
        _requireKey(env_, assetsPath_);
        string[] memory names = _VM.parseJsonKeys(env_, assetsPath_);
        _sort(names);

        assets = new DesiredAsset[](names.length);
        for (uint256 i = 0; i < names.length; ++i) {
            assets[i] = _readAsset(env_, chain_, assetsPath_, names[i]);
            for (uint256 j = 0; j < i; ++j) {
                require(
                    assets[j].vault != assets[i].vault,
                    string.concat(
                        "YieldRepurchaseFacilityV2ConfigLib: assets ",
                        assets[j].name,
                        " and ",
                        assets[i].name,
                        " of ",
                        assetsPath_,
                        " resolve to one vault address ",
                        _VM.toString(assets[i].vault)
                    )
                );
            }
        }
    }

    function _readAsset(
        string memory env_,
        string memory chain_,
        string memory assetsPath_,
        string memory name_
    ) private view returns (DesiredAsset memory asset) {
        string memory base = string.concat(assetsPath_, ".", name_);
        asset.name = name_;
        asset.enabled = _readBool(env_, string.concat(base, ".enabled"));
        asset.sellShares = _readBool(env_, string.concat(base, ".sellShares"));

        string memory shareKey = string.concat(base, ".yieldBuybackShare");
        asset.yieldBuybackShare = _readUint(env_, shareKey);
        require(
            asset.yieldBuybackShare <= YieldRepurchaseFacilityV2Constants.ONE_HUNDRED_PERCENT,
            _outOfBound(
                shareKey,
                asset.yieldBuybackShare,
                string.concat(
                    "a yield buyback share is at most ",
                    _VM.toString(YieldRepurchaseFacilityV2Constants.ONE_HUNDRED_PERCENT),
                    " (100%)"
                )
            )
        );

        asset.clearinghouseYieldCap = _readCap(
            env_,
            string.concat(base, ".clearinghouseYieldCap"),
            "a Clearinghouse yield cap"
        );

        string memory weeklyCapKey = string.concat(base, ".weeklyYieldCap");
        asset.weeklyYieldCap = _readCap(env_, weeklyCapKey, "a weekly yield cap");
        require(
            asset.weeklyYieldCap != 0,
            _outOfBound(weeklyCapKey, 0, "a weekly yield cap is above zero")
        );

        asset.vault = _readToken(
            env_,
            chain_,
            name_,
            string.concat("asset ", name_, " of ", assetsPath_, " has no vault address")
        );
    }

    /// @notice Reads a yield cap of an asset, which the facility stores in 128 bits.
    /// @param capName_ The name of the cap in the message of a value that does not fit.
    function _readCap(
        string memory env_,
        string memory key_,
        string memory capName_
    ) private view returns (uint128) {
        uint256 cap = _readUint(env_, key_);
        require(
            cap <= type(uint128).max,
            _outOfBound(
                key_,
                cap,
                string.concat(
                    capName_,
                    " is at most ",
                    _VM.toString(uint256(type(uint128).max)),
                    " (uint128)"
                )
            )
        );
        return SafeCast.encodeUInt128(cap);
    }

    /// @dev The facility designates only an enabled vault (`setBackingVault`), and afterwards
    ///      rejects `disableAsset` for it.
    function _readBackingVault(
        string memory env_,
        string memory key_,
        string memory assetsPath_,
        DesiredAsset[] memory assets_
    ) private view returns (address backingVault) {
        _requireKey(env_, key_);
        string memory name = env_.readString(key_);
        (bool declared, uint256 index) = _indexOfName(assets_, name);
        require(
            declared,
            string.concat(
                "YieldRepurchaseFacilityV2ConfigLib: ",
                key_,
                " names ",
                name,
                ", which is not declared under ",
                assetsPath_
            )
        );
        require(
            assets_[index].enabled,
            string.concat(
                "YieldRepurchaseFacilityV2ConfigLib: the backing vault ",
                name,
                " (",
                key_,
                ") is declared with enabled: false under ",
                assetsPath_,
                "; the facility cannot disable the backing vault"
            )
        );
        return assets_[index].vault;
    }

    // ========== INTERNAL: CLEARINGHOUSES ========== //

    /// @dev The array is read by index, one key at a time: a wildcard read
    ///      (`clearinghouses[*].offset`) leaves out an entry that lacks the field without an
    ///      error, which would shift the values of the following entries.
    function _readClearinghouses(
        string memory env_,
        string memory chain_,
        string memory arrayPath_
    ) private view returns (DesiredClearinghouse[] memory clearinghouses) {
        _requireKey(env_, arrayPath_);
        require(
            !_isObject(env_, arrayPath_),
            string.concat(
                "YieldRepurchaseFacilityV2ConfigLib: ",
                arrayPath_,
                " is an object, expected an array of {address, offset, status} entries"
            )
        );

        uint256 count = 0;
        while (_VM.keyExistsJson(env_, _indexed(arrayPath_, count))) ++count;

        clearinghouses = new DesiredClearinghouse[](count);
        for (uint256 i = 0; i < count; ++i) {
            string memory base = _indexed(arrayPath_, i);
            clearinghouses[i] = _readClearinghouse(env_, chain_, base);
            for (uint256 j = 0; j < i; ++j) {
                require(
                    clearinghouses[j].clearinghouse != clearinghouses[i].clearinghouse,
                    string.concat(
                        "YieldRepurchaseFacilityV2ConfigLib: ",
                        base,
                        " repeats the Clearinghouse ",
                        _VM.toString(clearinghouses[i].clearinghouse),
                        " of ",
                        _indexed(arrayPath_, j)
                    )
                );
            }
        }
    }

    function _readClearinghouse(
        string memory env_,
        string memory chain_,
        string memory base_
    ) private view returns (DesiredClearinghouse memory entry) {
        entry.clearinghouse = _readAddress(env_, string.concat(base_, ".address"));
        entry.offset = _readUint(env_, string.concat(base_, ".offset"));
        entry.status = _readStatus(env_, string.concat(base_, ".status"));

        string memory reserveKey = string.concat(base_, ".reserve");
        if (entry.status != IYieldRepurchaseFacilityV2.ClearinghouseStatus.Included) {
            // The facility stores a reserve with the `Included` status alone
            require(
                !_VM.keyExistsJson(env_, reserveKey),
                string.concat(
                    "YieldRepurchaseFacilityV2ConfigLib: ",
                    reserveKey,
                    " is declared for a Clearinghouse whose status is ",
                    statusName(entry.status),
                    "; only an included Clearinghouse carries a reserve"
                )
            );
            return entry;
        }

        _requireKey(env_, reserveKey);
        entry.reserveName = env_.readString(reserveKey);
        require(
            bytes(entry.reserveName).length != 0,
            string.concat(
                "YieldRepurchaseFacilityV2ConfigLib: ",
                reserveKey,
                " is empty; an included Clearinghouse names its reserve token"
            )
        );
        entry.reserve = _readToken(
            env_,
            chain_,
            entry.reserveName,
            string.concat("the reserve ", entry.reserveName, " of ", base_, " has no token address")
        );
    }

    /// @notice Reads the status of a Clearinghouse entry: `default`, `included` or `excluded`.
    function _readStatus(
        string memory env_,
        string memory key_
    ) private view returns (IYieldRepurchaseFacilityV2.ClearinghouseStatus status) {
        _requireKey(env_, key_);
        string memory name = env_.readString(key_);
        bytes32 nameHash = keccak256(bytes(name));
        if (nameHash == keccak256(bytes(STATUS_DEFAULT)))
            return IYieldRepurchaseFacilityV2.ClearinghouseStatus.Default;
        if (nameHash == keccak256(bytes(STATUS_INCLUDED)))
            return IYieldRepurchaseFacilityV2.ClearinghouseStatus.Included;
        if (nameHash == keccak256(bytes(STATUS_EXCLUDED)))
            return IYieldRepurchaseFacilityV2.ClearinghouseStatus.Excluded;
        revert(
            string.concat(
                "YieldRepurchaseFacilityV2ConfigLib: the value of ",
                key_,
                " is ",
                name,
                "; a Clearinghouse status is default, included or excluded"
            )
        );
    }

    /// @notice Returns whether the value at a path is a JSON object.
    /// @dev `parseJsonKeys` succeeds for an object and reverts for any other value.
    function _isObject(
        string memory env_,
        string memory path_
    ) private pure returns (bool isObject) {
        try _VM.parseJsonKeys(env_, path_) returns (string[] memory) {
            return true;
        } catch {
            return false;
        }
    }

    // ========== INTERNAL: READERS ========== //

    function _readUint(
        string memory env_,
        string memory key_
    ) private view returns (uint256 value) {
        _requireKey(env_, key_);
        return env_.readUint(key_);
    }

    function _readBool(string memory env_, string memory key_) private view returns (bool value) {
        _requireKey(env_, key_);
        return env_.readBool(key_);
    }

    function _readAddress(
        string memory env_,
        string memory key_
    ) private view returns (address value) {
        _requireKey(env_, key_);
        value = env_.readAddress(key_);
        require(
            value != address(0),
            string.concat("YieldRepurchaseFacilityV2ConfigLib: zero address for ", key_)
        );
    }

    /// @notice Reads the address of a token from `external.tokens` by its name.
    /// @param missing_ The part of the message that says which declaration lacks the address.
    function _readToken(
        string memory env_,
        string memory chain_,
        string memory name_,
        string memory missing_
    ) private view returns (address token) {
        string memory tokenKey = string.concat(_path(chain_, TOKENS_KEY), ".", name_);
        require(
            _VM.keyExistsJson(env_, tokenKey),
            string.concat(
                "YieldRepurchaseFacilityV2ConfigLib: ",
                missing_,
                ": missing env.json key ",
                tokenKey
            )
        );
        token = env_.readAddress(tokenKey);
        require(
            token != address(0),
            string.concat(
                "YieldRepurchaseFacilityV2ConfigLib: ",
                missing_,
                ": zero address for ",
                tokenKey
            )
        );
    }

    function _requireKey(string memory env_, string memory key_) private view {
        require(
            _VM.keyExistsJson(env_, key_),
            string.concat("YieldRepurchaseFacilityV2ConfigLib: missing env.json key ", key_)
        );
    }

    function _outOfBound(
        string memory key_,
        uint256 value_,
        string memory bound_
    ) private pure returns (string memory message) {
        return
            string.concat(
                "YieldRepurchaseFacilityV2ConfigLib: the value of ",
                key_,
                " is ",
                _VM.toString(value_),
                "; ",
                bound_
            );
    }

    function _path(
        string memory chain_,
        string memory key_
    ) private pure returns (string memory path) {
        return string.concat(".current.", chain_, ".", key_);
    }

    function _indexed(
        string memory arrayPath_,
        uint256 index_
    ) private pure returns (string memory path) {
        return string.concat(arrayPath_, "[", _VM.toString(index_), "]");
    }

    function _indexOfName(
        DesiredAsset[] memory assets_,
        string memory name_
    ) private pure returns (bool found, uint256 index) {
        bytes32 nameHash = keccak256(bytes(name_));
        for (uint256 i = 0; i < assets_.length; ++i) {
            if (keccak256(bytes(assets_[i].name)) != nameHash) continue;
            index = i;
            found = true;
            break;
        }
    }

    /// @dev Insertion sort by byte-wise comparison, for a deterministic asset order.
    function _sort(string[] memory values_) private pure {
        for (uint256 i = 1; i < values_.length; ++i) {
            string memory current = values_[i];
            uint256 j = i;
            while (j > 0 && _lessThan(current, values_[j - 1])) {
                values_[j] = values_[j - 1];
                --j;
            }
            values_[j] = current;
        }
    }

    function _lessThan(string memory a_, string memory b_) private pure returns (bool less) {
        bytes memory a = bytes(a_);
        bytes memory b = bytes(b_);
        uint256 length = a.length < b.length ? a.length : b.length;
        for (uint256 i = 0; i < length; ++i) {
            if (a[i] != b[i]) return a[i] < b[i];
        }
        return a.length < b.length;
    }
}

// forge-lint: disable-end(calls-loop,require-revert-in-loop)
