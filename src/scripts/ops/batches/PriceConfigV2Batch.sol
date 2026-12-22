// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

// Interfaces
import {IUniswapV3Pool} from "@uniswap-v3-core-1.0.1/interfaces/IUniswapV3Pool.sol";
import {AggregatorV2V3Interface} from "src/interfaces/AggregatorV2V3Interface.sol";
import {IPRICEv2} from "src/modules/PRICE/IPRICE.v2.sol";
import {ISimplePriceFeedStrategy} from "src/modules/PRICE/submodules/strategies/ISimplePriceFeedStrategy.sol";
import {IPriceConfigv2} from "src/policies/interfaces/IPriceConfigv2.sol";
import {ITimelockQueue} from "src/policies/interfaces/utils/ITimelockQueue.sol";

// Libraries
import {SafeCast} from "@openzeppelin-5.7.0/utils/math/SafeCast.sol";
import {ModuleWithSubmodules, SubKeycode, Submodule, toSubKeycode} from "src/Submodules.sol";

// Contracts
import {console2} from "@forge-std-1.16.2/console2.sol";
import {PRICEv2} from "src/modules/PRICE/PRICE.v2.sol";
import {BalancerPoolTokenPrice} from "src/modules/PRICE/submodules/feeds/BalancerPoolTokenPrice.sol";
import {ChainlinkPriceFeeds} from "src/modules/PRICE/submodules/feeds/ChainlinkPriceFeeds.sol";
import {ERC4626Price} from "src/modules/PRICE/submodules/feeds/ERC4626Price.sol";
import {PythPriceFeeds} from "src/modules/PRICE/submodules/feeds/PythPriceFeeds.sol";
import {UniswapV2PoolTokenPrice} from "src/modules/PRICE/submodules/feeds/UniswapV2PoolTokenPrice.sol";
import {UniswapV3Price} from "src/modules/PRICE/submodules/feeds/UniswapV3Price.sol";
import {OlympusHeart} from "src/policies/Heart.sol";
import {PriceConfigv2} from "src/policies/price/PriceConfig.v2.sol";
import {BatchScriptV2} from "src/scripts/ops/lib/BatchScriptV2.sol";
import {MultipleActionBatchScript} from "src/scripts/ops/lib/MultipleActionBatchScript.sol";
import {TimelockBatchScript} from "src/scripts/ops/lib/TimelockBatchScript.sol";

// Utilities
import {stdJson} from "@forge-std-1.16.2/StdJson.sol";

/// @notice Add, update and remove PRICE assets through the existing PriceConfigv2 policy.
/// @dev Updates and removals use the policy's delayed queue.
contract PriceConfigV2Batch is TimelockBatchScript, MultipleActionBatchScript {
    using SafeCast for uint256;
    using stdJson for string;

    bytes32 internal constant _STRATEGY = keccak256("PRICE.SIMPLESTRATEGY");
    uint256 private constant _ADD_ASSET_FIELDS = 9;
    uint256 private constant _UPDATE_ASSET_FIELDS = 3;
    uint256 private constant _COMPONENT_FIELDS = 3;
    uint256 private constant _CHAINLINK_TWO_FEED_FIELDS = 4;
    uint256 private constant _PYTH_ONE_FEED_FIELDS = 4;
    uint256 private constant _PYTH_TWO_FEED_FIELDS = 9;

    struct AssetArgs {
        address asset;
        IPRICEv2.UpdateAssetParams params;
        IPriceConfigv2.PriceFeedExpectation[] expectations;
    }

    error EmptyConfiguration();
    error InvalidArguments(string path);
    error InvalidComponent(string path);
    error UnsupportedFunction(string submodule, string functionName);
    error InsufficientObservationCardinality(address pool, uint16 actual, uint16 minimum);
    error UniswapV3PriceSubmoduleMissing();

    uint64 internal _firstQueuedAction;

    /// @inheritdoc MultipleActionBatchScript
    /// @dev        Rejects an empty configuration before building the named actions.
    function _buildActions() internal override {
        string memory key = _functionArgs("sendActions");
        _requireFields(key, 1);
        if (_arrayLength(string.concat(key, ".actions")) == 0) revert EmptyConfiguration();
        _buildNamedActions(_appendAction);
    }

    /// @dev    Encode one named action and append it to the current Safe batch.
    ///
    /// @param  action_ Name of the action
    /// @param  path_ Relative JSON path to the action
    function _appendAction(string memory action_, string memory path_) internal {
        string memory args = string.concat(_functionArgs("sendActions"), ".", path_);
        bytes32 operationHash = keccak256(bytes(action_));

        if (operationHash == keccak256("installSubmodule")) {
            _requireFields(args, 2);
            address submodule = _readActionAddress(path_, "submodule");
            addToBatch(
                address(_priceConfig()),
                abi.encodeCall(IPriceConfigv2.installSubmodule, (submodule))
            );
        } else if (operationHash == keccak256("queueUpgradeSubmodule")) {
            _requireFields(args, 2);
            address submodule = _readActionAddress(path_, "submodule");
            _markQueueStart();
            addToBatch(
                address(_priceConfig()),
                abi.encodeCall(IPriceConfigv2.queueUpgradeSubmodule, (submodule))
            );
        } else if (operationHash == keccak256("addAsset")) {
            _requireFields(args, _ADD_ASSET_FIELDS + 1);
            _addAssetCall(_readAssetAdd(args));
        } else if (operationHash == keccak256("assertUniswapV3Twap")) {
            _appendUniswapV3TwapCheck(args);
        } else if (operationHash == keccak256("queueUpdateAsset")) {
            _requireFields(args, _UPDATE_ASSET_FIELDS + 1);
            _queueUpdateCall(_readAssetUpdate(args));
        } else if (operationHash == keccak256("queueRemoveAsset")) {
            _requireFields(args, 2);
            _queueRemoveCall(_readActionAddress(path_, "asset"));
        } else {
            revert MultipleActionBatchScript_UnsupportedAction(action_);
        }
    }

    /// @dev    Check active cardinality at proposal time and require the TWAP call to succeed in the Safe.
    ///
    /// @param  args_ JSON path to the pool and TWAP arguments
    function _appendUniswapV3TwapCheck(string memory args_) internal {
        _requireFields(args_, 5);
        address asset = _resolveActionAddress(
            vm.parseJsonString(_argsFile, string.concat(args_, ".asset"))
        );
        IUniswapV3Pool pool = IUniswapV3Pool(
            _resolveActionAddress(vm.parseJsonString(_argsFile, string.concat(args_, ".pool")))
        );
        uint16 minimum = vm
            .parseJsonUint(_argsFile, string.concat(args_, ".minimumObservationCardinality"))
            .toUint16();
        uint32 window = vm
            .parseJsonUint(_argsFile, string.concat(args_, ".observationWindowSeconds"))
            .toUint32();
        if (minimum == 0 || window == 0) revert InvalidArguments(args_);

        // Uniswap v3 active cardinality can only increase.
        // forge-lint: disable-next-line(unused-return)
        (, , , uint16 cardinality, , , ) = pool.slot0();

        console2.log("  Asset", asset);
        console2.log(
            "  Active observation cardinality (pool, actual, minimum)",
            address(pool),
            cardinality,
            minimum
        );
        console2.log("  TWAP lookback (seconds)", window);
        if (cardinality < minimum)
            revert InsufficientObservationCardinality(address(pool), cardinality, minimum);

        PRICEv2 price = _priceConfig().PRICE();
        address submodule = address(price.getSubmoduleForKeycode(toSubKeycode("PRICE.UNIV3")));
        if (submodule.code.length == 0) revert UniswapV3PriceSubmoduleMissing();

        UniswapV3Price.UniswapV3Params memory params = UniswapV3Price.UniswapV3Params({
            pool: pool,
            observationWindowSeconds: window
        });
        console2.log("  Checking TWAP through PRICE.UNIV3", submodule);
        addToBatch(
            submodule,
            abi.encodeCall(
                UniswapV3Price.getTokenTWAP,
                (asset, price.decimals(), abi.encode(params))
            )
        );
    }

    /// @notice Admit an asset from its full PRICE configuration.
    /// @dev    Requires the assetConfig object and one expectation per feed.
    ///
    /// @param  useDaoMS_             Use the DAO Safe when true
    /// @param  argsFile_             Path to the JSON arguments file
    /// @param  ledgerDerivationPath_ Ledger signer path used to propose the Safe transaction
    function addAsset(
        bool useDaoMS_,
        string calldata argsFile_,
        string calldata ledgerDerivationPath_
    ) external setUp(useDaoMS_, argsFile_, ledgerDerivationPath_) {
        console2.log("PriceConfigV2Batch: addAsset");
        string memory assetConfigKey = string.concat(_functionArgs("addAsset"), ".assetConfig");
        _requireFields(assetConfigKey, _ADD_ASSET_FIELDS);
        _addAssetCall(_readAssetAdd(assetConfigKey));
        proposeBatch();
    }

    /// @dev    Decode a complete asset admission and check the feed expectation count.
    ///
    /// @param  key_ JSON path to the admission
    /// @return asset_ Typed admission arguments
    function _readAssetAdd(string memory key_) internal view returns (AssetArgs memory asset_) {
        asset_ = _readAssetArgs(key_, key_);
        if (asset_.expectations.length != asset_.params.feeds.length)
            revert InvalidArguments(string.concat(key_, ".expectations"));
    }

    /// @dev    Read the fields shared by asset additions and updates.
    ///
    /// @param  key_       Path to the asset and its expectations
    /// @param  paramsKey_ Path to the feed, strategy and moving-average fields
    /// @return asset_ Typed policy arguments
    function _readAssetArgs(
        string memory key_,
        string memory paramsKey_
    ) internal view returns (AssetArgs memory asset_) {
        asset_.asset = _resolveActionAddress(
            vm.parseJsonString(_argsFile, string.concat(key_, ".asset"))
        );
        console2.log("  Asset", asset_.asset);
        asset_.expectations = _readExpectations(key_);

        IPRICEv2.UpdateAssetParams memory params;
        params.feeds = _readFeeds(string.concat(paramsKey_, ".feeds"));
        params.strategy = _readComponent(string.concat(paramsKey_, ".strategy"), true);
        params.useMovingAverage = vm.parseJsonBool(
            _argsFile,
            string.concat(paramsKey_, ".useMovingAverage")
        );
        params.storeMovingAverage = vm.parseJsonBool(
            _argsFile,
            string.concat(paramsKey_, ".storeMovingAverage")
        );
        params.movingAverageDuration = vm
            .parseJsonUint(_argsFile, string.concat(paramsKey_, ".movingAverageDuration"))
            .toUint32();
        params.lastObservationTime = vm
            .parseJsonUint(_argsFile, string.concat(paramsKey_, ".lastObservationTime"))
            .toUint48();
        params.observations = vm.parseJsonUintArray(
            _argsFile,
            string.concat(paramsKey_, ".observations")
        );
        console2.log("  Store moving average", params.storeMovingAverage);
        console2.log("  Use moving average", params.useMovingAverage);
        console2.log("  Moving average duration (seconds)", params.movingAverageDuration);
        asset_.params = params;
    }

    /// @dev    Append the immediate asset admission call.
    ///
    /// @param  asset_ Asset configuration and expected feed prices
    function _addAssetCall(AssetArgs memory asset_) internal {
        console2.log("  Adding asset immediately", asset_.asset);
        IPRICEv2.UpdateAssetParams memory params = asset_.params;
        addToBatch(
            address(_priceConfig()),
            abi.encodeCall(
                IPriceConfigv2.addAsset,
                (
                    asset_.asset,
                    params.storeMovingAverage,
                    params.useMovingAverage,
                    params.movingAverageDuration,
                    params.lastObservationTime,
                    params.observations,
                    params.strategy,
                    params.feeds,
                    asset_.expectations
                )
            )
        );
    }

    /// @notice Queue a PRICE asset update from typed arguments.
    /// @dev    Requires a params object and the expectations for any replacement feeds.
    ///
    /// @param  useDaoMS_             Use the DAO Safe when true
    /// @param  argsFile_             Path to the JSON arguments file
    /// @param  ledgerDerivationPath_ Ledger signer path used to propose the Safe transaction
    function queueUpdateAsset(
        bool useDaoMS_,
        string calldata argsFile_,
        string calldata ledgerDerivationPath_
    ) external setUp(useDaoMS_, argsFile_, ledgerDerivationPath_) {
        console2.log("PriceConfigV2Batch: queueUpdateAsset");
        string memory key = _functionArgs("queueUpdateAsset");
        _requireFields(key, _UPDATE_ASSET_FIELDS);
        _queueUpdateCall(_readAssetUpdate(key));
        proposeBatch();
    }

    /// @dev    Read the update flags, configuration and feed expectations.
    ///
    /// @param  key_ Path to the update arguments
    /// @return update_ Typed policy update
    function _readAssetUpdate(string memory key_) internal view returns (AssetArgs memory update_) {
        string memory paramsKey = string.concat(key_, ".params");
        _requireFields(paramsKey, 10);
        update_ = _readAssetArgs(key_, paramsKey);
        update_.params.updateFeeds = vm.parseJsonBool(
            _argsFile,
            string.concat(paramsKey, ".updateFeeds")
        );
        update_.params.updateStrategy = vm.parseJsonBool(
            _argsFile,
            string.concat(paramsKey, ".updateStrategy")
        );
        update_.params.updateMovingAverage = vm.parseJsonBool(
            _argsFile,
            string.concat(paramsKey, ".updateMovingAverage")
        );
        console2.log("  Update feeds", update_.params.updateFeeds);
        console2.log("  Update strategy", update_.params.updateStrategy);
        console2.log("  Update moving average", update_.params.updateMovingAverage);
        uint256 expectedCount = update_.params.updateFeeds ? update_.params.feeds.length : 0;
        if (update_.expectations.length != expectedCount)
            revert InvalidArguments(string.concat(key_, ".expectations"));
    }

    // forge-lint: disable-next-item(calls-loop)
    /// @dev    Read and validate the shape of each named feed expectation.
    ///
    /// @param  key_ Path to the asset arguments
    /// @return expectations_ Expected prices and tolerances in feed order
    function _readExpectations(
        string memory key_
    ) internal view returns (IPriceConfigv2.PriceFeedExpectation[] memory expectations_) {
        string memory path = string.concat(key_, ".expectations");
        uint256 count = _arrayLength(path);
        expectations_ = new IPriceConfigv2.PriceFeedExpectation[](count);
        for (uint256 i; i < count; ++i) {
            string memory item = _indexKey(path, i);
            _requireFields(item, 2);
            expectations_[i] = IPriceConfigv2.PriceFeedExpectation({
                expectedPrice: vm.parseJsonUint(_argsFile, string.concat(item, ".expectedPrice")),
                toleranceBps: vm
                    .parseJsonUint(_argsFile, string.concat(item, ".toleranceBps"))
                    .toUint16()
            });
            console2.log(
                "  Feed expectation (index, expected price, tolerance bps)",
                i + 1,
                expectations_[i].expectedPrice,
                expectations_[i].toleranceBps
            );
        }
    }

    /// @dev    Append a timelocked asset update.
    ///
    /// @param  update_ Asset, update parameters and expected feed prices
    function _queueUpdateCall(AssetArgs memory update_) internal {
        console2.log("  Queueing asset update", update_.asset);
        _markQueueStart();
        addToBatch(
            address(_priceConfig()),
            abi.encodeCall(
                IPriceConfigv2.queueUpdateAsset,
                (update_.asset, update_.params, update_.expectations)
            )
        );
    }

    /// @notice Queue removal of an asset from PRICE.
    /// @dev    The policy enforces its notice period and removal checks.
    ///
    /// @param  useDaoMS_             Use the DAO Safe when true
    /// @param  argsFile_             Path to the JSON arguments file
    /// @param  ledgerDerivationPath_ Ledger signer path used to propose the Safe transaction
    function queueRemoveAsset(
        bool useDaoMS_,
        string calldata argsFile_,
        string calldata ledgerDerivationPath_
    ) external setUp(useDaoMS_, argsFile_, ledgerDerivationPath_) {
        console2.log("PriceConfigV2Batch: queueRemoveAsset");
        _queueRemoveCall(_readBatchArgAddress("queueRemoveAsset", "asset"));
        proposeBatch();
    }

    /// @dev    Append a timelocked asset removal.
    ///
    /// @param  asset_ Asset to remove from PRICE
    function _queueRemoveCall(address asset_) internal {
        console2.log("  Queueing asset removal", asset_);
        _markQueueStart();
        addToBatch(
            address(_priceConfig()),
            abi.encodeCall(IPriceConfigv2.queueRemoveAsset, (asset_))
        );
    }

    /// @dev    Record the next action ID before simulating the first queued operation.
    function _markQueueStart() internal {
        if (_firstQueuedAction == 0) _firstQueuedAction = _priceConfig().nextActionId();
    }

    /// @inheritdoc TimelockBatchScript
    function _timelockKey() internal pure override returns (string memory) {
        return "olympus.policies.OlympusPriceConfigV2";
    }

    /// @inheritdoc TimelockBatchScript
    /// @dev        Selects the Emergency Safe. A cancellation leaves the active feeds intact.
    /// @dev        The proposal can be built while Heart is unavailable.
    function cancelQueuedAction(
        bool useDaoMS_,
        string calldata argsFile_,
        string calldata ledgerDerivationPath_
    ) external override setUpWithEmergencyMS(useDaoMS_, argsFile_, ledgerDerivationPath_) {
        _cancelQueuedAction("cancelQueuedAction");
    }

    /// @inheritdoc TimelockBatchScript
    /// @dev        Both cancellation entry points must work while Heart is unavailable.
    function _cancelQueuedAction(string memory functionName_) internal override {
        _skipHeartbeatValidation = true;
        super._cancelQueuedAction(functionName_);
    }

    /// @dev    Resolve the PriceConfig v2 policy for the selected chain.
    ///
    /// @return PriceConfigv2 The configured policy
    function _priceConfig() internal view returns (PriceConfigv2) {
        return PriceConfigv2(_envAddressNotZero(_timelockKey()));
    }

    /// @dev    Build the path to a standalone operation's arguments.
    ///
    /// @param  function_ Operation name in the functions array
    /// @return string JSON path to the operation arguments
    function _functionArgs(string memory function_) internal pure returns (string memory) {
        return string.concat(".functions[?(@.name == '", function_, "')].args");
    }

    /// @dev    Read the asset's feed components in their source order.
    ///
    /// @param  key_ JSON path to the feeds array
    /// @return feeds_ Encoded feed components
    function _readFeeds(
        string memory key_
    ) private view returns (IPRICEv2.Component[] memory feeds_) {
        uint256 count = _arrayLength(key_);
        feeds_ = new IPRICEv2.Component[](count);
        for (uint256 i; i < count; ++i) {
            feeds_[i] = _readComponent(_indexKey(key_, i), false);
        }
    }

    /// @dev    Count elements in a JSON array and reject other value types.
    ///
    /// @param  key_ JSON path to the array
    /// @return count_ Number of array elements
    function _arrayLength(string memory key_) private view returns (uint256 count_) {
        while (_argsFile.keyExists(_indexKey(key_, count_))) ++count_;
        if (count_ == 0 && vm.parseJsonAddressArray(_argsFile, key_).length != 0)
            revert InvalidArguments(key_);
    }

    // forge-lint: disable-next-item(calls-loop)
    /// @dev    Build the JSON path to an indexed array item.
    ///
    /// @param  key_   Path to the containing array
    /// @param  index_ Zero-based array index
    /// @return string JSON path to the item
    function _indexKey(string memory key_, uint256 index_) private pure returns (string memory) {
        return string.concat(key_, "[", vm.toString(index_), "]");
    }

    // Invalid feed entries must abort the Safe script before it proposes any transaction.
    // forge-lint: disable-start(calls-loop,require-revert-in-loop)
    /// @dev    Encode one named PRICE feed or strategy component.
    ///
    /// @param  key_        Path to the named component
    /// @param  isStrategy_ Whether the field accepts a strategy instead of a feed
    /// @return component_ Submodule key, selector and encoded parameters
    function _readComponent(
        string memory key_,
        bool isStrategy_
    ) private view returns (IPRICEv2.Component memory component_) {
        uint256 fields = vm.parseJsonKeys(_argsFile, key_).length;
        if (isStrategy_ && fields == 0) {
            console2.log("  No strategy specified");
            return
                IPRICEv2.Component({
                    target: toSubKeycode(bytes20(0)),
                    selector: bytes4(0),
                    params: new bytes(0)
                });
        }
        if (fields != _COMPONENT_FIELDS) revert InvalidComponent(key_);

        string memory submodule = vm.parseJsonString(_argsFile, string.concat(key_, ".submodule"));
        string memory functionName = vm.parseJsonString(
            _argsFile,
            string.concat(key_, ".function")
        );
        bytes32 moduleHash = keccak256(bytes(submodule));
        if ((moduleHash == _STRATEGY) != isStrategy_) revert InvalidComponent(key_);

        string memory paramsKey = string.concat(key_, ".params");
        (bytes4 selector, bytes memory params) = _encode(
            paramsKey,
            moduleHash,
            functionName,
            submodule
        );
        if (selector == bytes4(0)) revert UnsupportedFunction(submodule, functionName);
        console2.log(isStrategy_ ? "  Strategy" : "  Feed", submodule, functionName);

        // Every submodule in the selector table has a name of at most 20 bytes.
        // forge-lint: disable-next-line(unsafe-typecast)
        bytes20 subkeycode = bytes20(bytes(submodule));
        return
            IPRICEv2.Component({
                target: toSubKeycode(subkeycode),
                selector: selector,
                params: params
            });
    }

    /// @dev    Resolve a supported method and encode its typed parameters.
    ///
    /// @param  key_          Path to the component parameters
    /// @param  module_       Hash of the canonical submodule name
    /// @param  functionName_ Name of the feed or strategy function
    /// @param  submodule_    Canonical submodule name
    /// @return selector_ Registered method selector, or zero for an unsupported method
    /// @return params_ ABI-encoded component parameters
    function _encode(
        string memory key_,
        bytes32 module_,
        string memory functionName_,
        string memory submodule_
    ) private view returns (bytes4 selector_, bytes memory params_) {
        bytes32 functionHash = keccak256(bytes(functionName_));
        if (module_ == keccak256("PRICE.CHAINLINK")) return _chainlink(key_, functionHash);
        if (module_ == keccak256("PRICE.PYTH")) return _pyth(key_, functionHash);
        if (module_ == _STRATEGY) return _strategy(key_, functionHash);

        bytes32 method = keccak256(bytes(string.concat(submodule_, ":", functionName_)));
        if (method == keccak256("PRICE.UNIV3:getTokenTWAP")) {
            _requireFields(key_, 2);
            return (
                UniswapV3Price.getTokenTWAP.selector,
                abi.encode(
                    UniswapV3Price.UniswapV3Params({
                        pool: IUniswapV3Pool(
                            vm.parseJsonAddress(_argsFile, string.concat(key_, ".pool"))
                        ),
                        observationWindowSeconds: vm
                            .parseJsonUint(
                                _argsFile,
                                string.concat(key_, ".observationWindowSeconds")
                            )
                            .toUint32()
                    })
                )
            );
        }
        if (method == keccak256("PRICE.ERC4626:getPriceFromUnderlying")) {
            _requireFields(key_, 0);
            return (ERC4626Price.getPriceFromUnderlying.selector, new bytes(0));
        }

        selector_ = _poolSelector(method);
        if (selector_ != bytes4(0)) {
            // A static one-address struct and the address itself have identical ABI encodings.
            _requireFields(key_, 1);
            params_ = abi.encode(vm.parseJsonAddress(_argsFile, string.concat(key_, ".pool")));
        }
    }

    /// @dev    Resolve a feed method that takes one pool address.
    ///
    /// @param  method_ Hash of the submodule and method name
    /// @return bytes4 Registered selector, or zero for an unsupported method
    function _poolSelector(bytes32 method_) private pure returns (bytes4) {
        if (method_ == keccak256("PRICE.UNIV2:getPoolTokenPrice")) {
            return UniswapV2PoolTokenPrice.getPoolTokenPrice.selector;
        }
        if (method_ == keccak256("PRICE.UNIV2:getTokenPrice")) {
            return UniswapV2PoolTokenPrice.getTokenPrice.selector;
        }
        if (method_ == keccak256("PRICE.UNIV3:getTokenPrice")) {
            return UniswapV3Price.getTokenPrice.selector;
        }
        if (method_ == keccak256("PRICE.BPT:getWeightedPoolTokenPrice")) {
            return BalancerPoolTokenPrice.getWeightedPoolTokenPrice.selector;
        }
        if (method_ == keccak256("PRICE.BPT:getStablePoolTokenPrice")) {
            return BalancerPoolTokenPrice.getStablePoolTokenPrice.selector;
        }
        if (method_ == keccak256("PRICE.BPT:getTokenPriceFromWeightedPool")) {
            return BalancerPoolTokenPrice.getTokenPriceFromWeightedPool.selector;
        }
        if (method_ == keccak256("PRICE.BPT:getTokenPriceFromStablePool")) {
            return BalancerPoolTokenPrice.getTokenPriceFromStablePool.selector;
        }
        return bytes4(0);
    }

    /// @dev    Encode the named parameters for one or two Chainlink feeds.
    ///
    /// @param  key_      Path to the Chainlink parameters
    /// @param  function_ Hash of the Chainlink function name
    /// @return selector_ Chainlink selector, or zero for an unsupported function
    /// @return params_ Encoded Chainlink feed parameters
    function _chainlink(
        string memory key_,
        bytes32 function_
    ) private view returns (bytes4 selector_, bytes memory params_) {
        if (function_ == keccak256("getOneFeedPrice")) {
            _requireFields(key_, 2);
            return (
                ChainlinkPriceFeeds.getOneFeedPrice.selector,
                abi.encode(
                    ChainlinkPriceFeeds.OneFeedParams({
                        feed: AggregatorV2V3Interface(
                            _resolveActionAddress(
                                vm.parseJsonString(_argsFile, string.concat(key_, ".feed"))
                            )
                        ),
                        updateThreshold: vm
                            .parseJsonUint(_argsFile, string.concat(key_, ".updateThreshold"))
                            .toUint48()
                    })
                )
            );
        }
        if (function_ == keccak256("getTwoFeedPriceDiv")) {
            selector_ = ChainlinkPriceFeeds.getTwoFeedPriceDiv.selector;
        } else if (function_ == keccak256("getTwoFeedPriceMul")) {
            selector_ = ChainlinkPriceFeeds.getTwoFeedPriceMul.selector;
        } else {
            return (bytes4(0), new bytes(0));
        }

        _requireFields(key_, _CHAINLINK_TWO_FEED_FIELDS);
        params_ = abi.encode(
            ChainlinkPriceFeeds.TwoFeedParams({
                firstFeed: AggregatorV2V3Interface(
                    _resolveActionAddress(
                        vm.parseJsonString(_argsFile, string.concat(key_, ".firstFeed"))
                    )
                ),
                firstUpdateThreshold: vm
                    .parseJsonUint(_argsFile, string.concat(key_, ".firstUpdateThreshold"))
                    .toUint48(),
                secondFeed: AggregatorV2V3Interface(
                    _resolveActionAddress(
                        vm.parseJsonString(_argsFile, string.concat(key_, ".secondFeed"))
                    )
                ),
                secondUpdateThreshold: vm
                    .parseJsonUint(_argsFile, string.concat(key_, ".secondUpdateThreshold"))
                    .toUint48()
            })
        );
    }

    /// @dev    Encode the named parameters for one or two Pyth feeds.
    ///
    /// @param  key_      Path to the Pyth parameters
    /// @param  function_ Hash of the Pyth function name
    /// @return selector_ Pyth selector, or zero for an unsupported function
    /// @return params_ Encoded Pyth feed parameters
    function _pyth(
        string memory key_,
        bytes32 function_
    ) private view returns (bytes4 selector_, bytes memory params_) {
        if (function_ == keccak256("getOneFeedPrice")) {
            _requireFields(key_, _PYTH_ONE_FEED_FIELDS);
            return (
                PythPriceFeeds.getOneFeedPrice.selector,
                abi.encode(
                    PythPriceFeeds.OneFeedParams({
                        pyth: vm.parseJsonAddress(_argsFile, string.concat(key_, ".pyth")),
                        priceFeedId: vm.parseJsonBytes32(
                            _argsFile,
                            string.concat(key_, ".priceFeedId")
                        ),
                        updateThreshold: vm
                            .parseJsonUint(_argsFile, string.concat(key_, ".updateThreshold"))
                            .toUint48(),
                        maxConfidence: vm.parseJsonUint(
                            _argsFile,
                            string.concat(key_, ".maxConfidence")
                        )
                    })
                )
            );
        }
        if (function_ == keccak256("getTwoFeedPriceDiv")) {
            selector_ = PythPriceFeeds.getTwoFeedPriceDiv.selector;
        } else if (function_ == keccak256("getTwoFeedPriceMul")) {
            selector_ = PythPriceFeeds.getTwoFeedPriceMul.selector;
        } else {
            return (bytes4(0), new bytes(0));
        }

        _requireFields(key_, _PYTH_TWO_FEED_FIELDS);
        params_ = abi.encode(
            PythPriceFeeds.TwoFeedParams({
                firstPyth: vm.parseJsonAddress(_argsFile, string.concat(key_, ".firstPyth")),
                firstPriceFeedId: vm.parseJsonBytes32(
                    _argsFile,
                    string.concat(key_, ".firstPriceFeedId")
                ),
                firstUpdateThreshold: vm
                    .parseJsonUint(_argsFile, string.concat(key_, ".firstUpdateThreshold"))
                    .toUint48(),
                firstMaxConfidence: vm.parseJsonUint(
                    _argsFile,
                    string.concat(key_, ".firstMaxConfidence")
                ),
                secondPyth: vm.parseJsonAddress(_argsFile, string.concat(key_, ".secondPyth")),
                secondPriceFeedId: vm.parseJsonBytes32(
                    _argsFile,
                    string.concat(key_, ".secondPriceFeedId")
                ),
                secondUpdateThreshold: vm
                    .parseJsonUint(_argsFile, string.concat(key_, ".secondUpdateThreshold"))
                    .toUint48(),
                secondMaxConfidence: vm.parseJsonUint(
                    _argsFile,
                    string.concat(key_, ".secondMaxConfidence")
                ),
                outputMaxConfidence: vm.parseJsonUint(
                    _argsFile,
                    string.concat(key_, ".outputMaxConfidence")
                )
            })
        );
    }

    /// @dev    Encode the parameters for a simple price feed strategy.
    ///
    /// @param  key_      Path to the strategy parameters
    /// @param  function_ Hash of the strategy function name
    /// @return selector_ Strategy selector, or zero for an unsupported function
    /// @return params_ Encoded strategy parameters
    function _strategy(
        string memory key_,
        bytes32 function_
    ) private view returns (bytes4 selector_, bytes memory params_) {
        if (function_ == keccak256("getFirstNonZeroPrice")) {
            _requireFields(key_, 0);
            return (ISimplePriceFeedStrategy.getFirstNonZeroPrice.selector, new bytes(0));
        }

        if (function_ == keccak256("getAveragePrice")) {
            selector_ = ISimplePriceFeedStrategy.getAveragePrice.selector;
        } else if (function_ == keccak256("getMedianPrice")) {
            selector_ = ISimplePriceFeedStrategy.getMedianPrice.selector;
        }
        if (selector_ != bytes4(0)) {
            _requireFields(key_, 1);
            return (
                selector_,
                abi.encode(
                    vm.parseJsonBool(_argsFile, string.concat(key_, ".revertOnInsufficientCount"))
                )
            );
        }

        if (function_ == keccak256("getAveragePriceExcludingDeviations")) {
            selector_ = ISimplePriceFeedStrategy.getAveragePriceExcludingDeviations.selector;
        } else if (function_ == keccak256("getAveragePriceIfDeviation")) {
            selector_ = ISimplePriceFeedStrategy.getAveragePriceIfDeviation.selector;
        } else if (function_ == keccak256("getMedianPriceIfDeviation")) {
            selector_ = ISimplePriceFeedStrategy.getMedianPriceIfDeviation.selector;
        } else if (function_ == keccak256("getMedianPriceExcludingDeviations")) {
            selector_ = ISimplePriceFeedStrategy.getMedianPriceExcludingDeviations.selector;
        } else {
            return (bytes4(0), new bytes(0));
        }

        _requireFields(key_, 2);
        params_ = abi.encode(
            ISimplePriceFeedStrategy.DeviationParams({
                deviationBps: vm
                    .parseJsonUint(_argsFile, string.concat(key_, ".deviationBps"))
                    .toUint16(),
                revertOnInsufficientCount: vm.parseJsonBool(
                    _argsFile,
                    string.concat(key_, ".revertOnInsufficientCount")
                )
            })
        );
    }

    /// @dev    Require a JSON object with exactly the supported number of fields.
    ///
    /// @param  key_   Path to the object
    /// @param  count_ Required number of fields
    function _requireFields(string memory key_, uint256 count_) private view {
        if (vm.parseJsonKeys(_argsFile, key_).length != count_) revert InvalidArguments(key_);
    }

    // forge-lint: disable-end(calls-loop,require-revert-in-loop)

    /// forge-lint: disable-start(calls-loop,low-level-calls)
    // The script must read each configured feed using its own selector and preview each queued action.
    /// @inheritdoc BatchScriptV2
    /// @dev        Preview queued actions at maturity and verify three heartbeats in the enclosing snapshot.
    /// @dev        Replays off-chain oracle responses during the simulation.
    function _validateHeartBeat() internal virtual override {
        console2.log("Validating PRICE configuration and heartbeats on the simulation snapshot");
        PriceConfigv2 config = _priceConfig();
        PRICEv2 price = config.PRICE();
        uint8 decimals = price.decimals();
        uint256 originalTimestamp = vm.getBlockTimestamp();
        OlympusHeart heart = OlympusHeart(_envAddressNotZero("olympus.policies.OlympusHeart"));
        uint64 end = _firstQueuedAction == 0 ? 0 : config.nextActionId();
        address[] memory upgrades = _queuedUpgrades(config, end);
        address[] memory assets = price.getAssets();
        for (uint256 i; i < assets.length; ++i) {
            IPRICEv2.Component[] memory feeds = abi.decode(
                price.getAssetData(assets[i]).feeds,
                (IPRICEv2.Component[])
            );
            _replayAssetQuotes(price, decimals, assets[i], feeds, upgrades);
        }

        if (_firstQueuedAction != 0) {
            for (uint64 id = _firstQueuedAction; id < end; ++id) {
                ITimelockQueue.QueuedAction memory action = config.getQueuedAction(id);
                if (action.selector != IPRICEv2.updateAsset.selector) continue;
                (address asset, IPRICEv2.UpdateAssetParams memory params, ) = abi.decode(
                    action.payload,
                    (address, IPRICEv2.UpdateAssetParams, IPriceConfigv2.PriceFeedExpectation[])
                );
                if (params.updateFeeds)
                    _replayAssetQuotes(price, decimals, asset, params.feeds, upgrades);
            }
            // The supported queue calls all share the batch's timestamp and the policy's delay.
            uint256 executableAt = config.getQueuedAction(_firstQueuedAction).executableAt;
            uint256 nextBeat = uint256(heart.lastBeat()) + heart.frequency();
            // Rehearse scheduled heartbeats so stored moving averages remain fresh at maturity.
            while (nextBeat <= executableAt) {
                if (vm.getBlockTimestamp() < nextBeat) vm.warp(nextBeat);
                console2.log(
                    "  Rehearsing heartbeat before queued execution",
                    vm.getBlockTimestamp()
                );
                heart.beat();
                nextBeat = uint256(heart.lastBeat()) + heart.frequency();
            }
            vm.warp(executableAt);
            console2.log("  Timelock rehearsal timestamp", vm.getBlockTimestamp());
            for (uint64 id = _firstQueuedAction; id < end; ++id) {
                console2.log("  Simulating execution of queued action", id);
                config.executeQueuedAction(id);
            }
        }

        _executeHeartBeats(heart, heart.lastBeat(), heart.frequency());
        vm.clearMockedCalls();
        vm.warp(originalTimestamp);
    }

    /// @dev	Find the queued submodules before advancing to the time of the upgrade.
    ///
    /// @param	config_		Policy holding the queued actions
    /// @param	end_		Exclusive upper bound on the action IDs in the batch
    /// @return	upgrades_	Array of replacement submodule addresses, with zero addresses for other actions
    function _queuedUpgrades(
        PriceConfigv2 config_,
        uint64 end_
    ) internal view returns (address[] memory upgrades_) {
        upgrades_ = new address[](end_ - _firstQueuedAction);
        for (uint64 id = _firstQueuedAction; id < end_; ++id) {
            ITimelockQueue.QueuedAction memory action = config_.getQueuedAction(id);
            if (action.selector == ModuleWithSubmodules.upgradeSubmodule.selector)
                upgrades_[id - _firstQueuedAction] = abi.decode(action.payload, (address));
        }
    }

    /// @dev    Hold the observed off-chain submodule responses constant across a time warp.
    ///
    /// @param  price_    PRICE module used to resolve submodules
    /// @param  decimals_ PRICE output decimal scale
    /// @param  asset_    Asset whose feed responses are captured
    /// @param  feeds_    Feed components to read and replay
    /// @param  upgrades_ Submodules queued for upgrade in this batch
    function _replayAssetQuotes(
        PRICEv2 price_,
        uint8 decimals_,
        address asset_,
        IPRICEv2.Component[] memory feeds_,
        address[] memory upgrades_
    ) internal {
        for (uint256 i; i < feeds_.length; ++i) {
            IPRICEv2.Component memory feed = feeds_[i];
            bytes20 target = SubKeycode.unwrap(feed.target);
            if (target != "PRICE.CHAINLINK" && target != "PRICE.PYTH") continue;
            address submodule = address(price_.getSubmoduleForKeycode(feed.target));
            bytes memory data = abi.encodeWithSelector(
                feed.selector,
                asset_,
                decimals_,
                feed.params
            );
            _replayQuote(submodule, data);
            // Record the new submodule's quote now, before the delayed upgrade takes effect.
            for (uint256 j; j < upgrades_.length; ++j) {
                address replacement = upgrades_[j];
                if (
                    replacement != address(0) &&
                    SubKeycode.unwrap(Submodule(replacement).SUBKEYCODE()) == target
                ) _replayQuote(replacement, data);
            }
        }
    }

    /// @dev	Capture and replay the submodule call's return data or revert data.
    ///
    /// @param	submodule_	Submodule to query and mock
    /// @param	data_		Encoded calldata for the quote
    function _replayQuote(address submodule_, bytes memory data_) internal {
        (bool success, bytes memory result) = submodule_.staticcall(data_);
        if (success) vm.mockCall(submodule_, data_, result);
        else vm.mockCallRevert(submodule_, data_, result);
    }
    /// forge-lint: disable-end(calls-loop,low-level-calls)
}
