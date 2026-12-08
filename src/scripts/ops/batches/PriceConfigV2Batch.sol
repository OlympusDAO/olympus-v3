// SPDX-License-Identifier: Unlicense
pragma solidity ^0.8.24;

// Interfaces
import {AggregatorV2V3Interface} from "src/interfaces/AggregatorV2V3Interface.sol";
import {IPRICEv2} from "src/modules/PRICE/IPRICE.v2.sol";
import {IPriceConfigv2} from "src/policies/interfaces/IPriceConfigv2.sol";

// Libraries
import {SafeCast} from "@openzeppelin-5.7.0/utils/math/SafeCast.sol";
import {fromSubKeycode, toSubKeycode} from "src/Submodules.sol";

// Contracts
import {console2} from "@forge-std-1.16.2/console2.sol";
import {ChainlinkPriceFeeds} from "src/modules/PRICE/submodules/feeds/ChainlinkPriceFeeds.sol";
import {MultipleActionBatchScript} from "src/scripts/ops/lib/MultipleActionBatchScript.sol";
import {TimelockBatchScript} from "src/scripts/ops/lib/TimelockBatchScript.sol";

/// @notice Add, update and remove PRICE assets through the existing PriceConfigv2 policy.
/// @dev Updates and removals use the policy's delayed queue.
contract PriceConfigV2Batch is TimelockBatchScript, MultipleActionBatchScript {
    using SafeCast for uint256;

    function _buildActions() internal override {
        _buildNamedActions(_buildAction);
    }

    function _buildAction(string memory action_, string memory path_) internal {
        bytes32 action = keccak256(bytes(action_));
        address target = _envAddressNotZero(_timelockKey());
        console2.log("PriceConfigV2", target);
        console2.log("Action:", action_);
        if (action == keccak256("addAsset")) {
            address asset = _readActionAddress(path_, "asset");
            IPRICEv2.Component[] memory feeds = new IPRICEv2.Component[](1);
            feeds[0] = IPRICEv2.Component({
                target: toSubKeycode("PRICE.CHAINLINK"),
                selector: ChainlinkPriceFeeds.getOneFeedPrice.selector,
                params: abi.encode(
                    ChainlinkPriceFeeds.OneFeedParams({
                        feed: AggregatorV2V3Interface(_readActionAddress(path_, "feed")),
                        updateThreshold: _readActionUint256(path_, "maximumAge").toUint48()
                    })
                )
            });
            IPRICEv2.Component memory strategy = IPRICEv2.Component({
                target: toSubKeycode(bytes20(0)),
                selector: bytes4(0),
                params: new bytes(0)
            });
            IPriceConfigv2.PriceFeedExpectation[]
                memory expectations = new IPriceConfigv2.PriceFeedExpectation[](1);
            expectations[0] = IPriceConfigv2.PriceFeedExpectation({
                expectedPrice: _readActionUint256(path_, "expectedPrice"),
                toleranceBps: _readActionUint256(path_, "toleranceBps").toUint16()
            });
            addToBatch(
                target,
                abi.encodeCall(
                    IPriceConfigv2.addAsset,
                    (asset, false, false, 0, 0, new uint256[](0), strategy, feeds, expectations)
                )
            );
        } else if (action == keccak256("queueUpdateAsset")) {
            address asset = _readActionAddress(path_, "asset");
            (
                IPRICEv2.UpdateAssetParams memory params,
                IPriceConfigv2.PriceFeedExpectation[] memory expectations
            ) = abi.decode(
                    vm.parseBytes(_readActionString(path_, "encodedUpdate")),
                    (IPRICEv2.UpdateAssetParams, IPriceConfigv2.PriceFeedExpectation[])
                );
            console2.log("Update feeds", params.updateFeeds);
            console2.log("Update strategy", params.updateStrategy);
            console2.log("Update moving average", params.updateMovingAverage);
            console2.log("Use moving average", params.useMovingAverage);
            console2.log("Store moving average", params.storeMovingAverage);
            console2.log("Moving average duration", params.movingAverageDuration);
            console2.log("Last observation time", params.lastObservationTime);
            console2.log("Observations", params.observations.length);
            for (uint256 i; i < params.observations.length; ++i)
                console2.log("  Observation", i + 1, params.observations[i]);
            console2.log("Strategy component");
            _logComponent(params.strategy);
            console2.log("Feed components", params.feeds.length);
            for (uint256 i; i < params.feeds.length; ++i) {
                console2.log("  Feed component", i + 1);
                _logComponent(params.feeds[i]);
            }
            console2.log("Feed expectations", expectations.length);
            for (uint256 i; i < expectations.length; ++i) {
                console2.log("  Feed expectation", i + 1);
                console2.log("  Expected price", expectations[i].expectedPrice);
                console2.log("  Tolerance (bps)", expectations[i].toleranceBps);
            }
            addToBatch(
                target,
                abi.encodeCall(IPriceConfigv2.queueUpdateAsset, (asset, params, expectations))
            );
        } else if (action == keccak256("queueRemoveAsset")) {
            addToBatch(
                target,
                abi.encodeCall(
                    IPriceConfigv2.queueRemoveAsset,
                    (_readActionAddress(path_, "asset"))
                )
            );
        } else {
            revert MultipleActionBatchScript_UnsupportedAction(action_);
        }
    }

    function _logComponent(IPRICEv2.Component memory component_) private pure {
        console2.log("    Submodule key");
        console2.logBytes20(fromSubKeycode(component_.target));
        console2.log("    Selector");
        console2.logBytes4(component_.selector);
        console2.log("    Parameters");
        console2.logBytes(component_.params);
    }

    function _timelockKey() internal pure override returns (string memory) {
        return "olympus.policies.OlympusPriceConfigV2";
    }

    /// @notice Cancel a PriceConfigV2 action through the Emergency multisig.
    /// @dev PriceConfigV2 requires EMERGENCY to cancel, including for actions the DAO proposed.
    ///      Keep the original entry point and args key on the Emergency Safe.
    function cancelQueuedAction(
        bool useDaoMS_,
        string calldata argsFile_,
        string calldata ledgerDerivationPath_
    ) external override setUpWithEmergencyMS(useDaoMS_, argsFile_, ledgerDerivationPath_) {
        _cancelQueuedAction("cancelQueuedAction");
    }
}
