// SPDX-FileCopyrightText: Olympus Association
// SPDX-License-Identifier: Unlicense
pragma solidity ^0.8.24;

import {DeployV3} from "src/scripts/deploy/DeployV3.s.sol";
import {ChainUtils} from "src/scripts/ops/lib/ChainUtils.sol";
import {console2} from "@forge-std-1.16.2/console2.sol";
import {Kernel} from "src/Kernel.sol";
import {SafeCast} from "src/libraries/SafeCast.sol";
import {LZCrossChainBridge} from "src/deprecated/periphery/bridge/LZCrossChainBridge.sol";
import {LZEndpointDelegate} from "src/deprecated/policies/bridge/LZEndpointDelegate.sol";
import {LZBridgeGateway} from "src/deprecated/policies/bridge/LZBridgeGateway.sol";
import {LZBridgeAndDelegateConfig} from "src/deprecated/policies/bridge/LZBridgeAndDelegateConfig.sol";
import {LZBridgeActivator} from "src/deprecated/proposals/helpers/LZBridgeActivator.sol";

contract DeployLZV2 is DeployV3 {
    // ===== LZ BRIDGE CONTRACTS ===== //

    function deployLZBridgeGateway() public returns (address, string memory) {
        // Dependencies
        console2.log("Checking dependencies");
        address kernel = _getAddressNotZero("olympus.Kernel");
        address lzEndpoint = _envAddressNotZero("external.layerzero-v2.endpoint");
        bool isCanonical = ChainUtils._isCanonicalChain(chain);
        uint32 grace = SafeCast.encodeUInt32(
            _readDeploymentArgUint256("LZBridgeGateway", "graceSeconds")
        );

        // Log parameters
        console2.log("LZBridgeGateway parameters:");
        console2.log("  kernel", kernel);
        console2.log("  lzEndpoint", lzEndpoint);
        console2.log("  isCanonical", isCanonical);
        console2.log("  graceSeconds", grace);

        // Deploy
        vm.broadcast();
        LZBridgeGateway lzBridgeGateway = new LZBridgeGateway(
            Kernel(kernel),
            lzEndpoint,
            isCanonical,
            grace
        );

        return (address(lzBridgeGateway), "olympus.policies");
    }

    function deployLZEndpointDelegate() public returns (address, string memory) {
        // Dependencies
        console2.log("Checking dependencies");
        address kernel = _getAddressNotZero("olympus.Kernel");
        address gateway = _getAddressNotZero("olympus.policies.LZBridgeGateway");

        // Log parameters
        console2.log("LZEndpointDelegate parameters:");
        console2.log("  kernel", kernel);
        console2.log("  gateway", gateway);

        // Deploy
        vm.broadcast();
        LZEndpointDelegate lzEndpointDelegate = new LZEndpointDelegate(Kernel(kernel), gateway);

        return (address(lzEndpointDelegate), "olympus.policies");
    }

    function deployLZBridgeActivator() public returns (address, string memory) {
        // Dependencies
        console2.log("Checking dependencies");
        address timelock = _getAddressNotZero("olympus.governance.Timelock");
        address gateway = _getAddressNotZero("olympus.policies.LZBridgeGateway");
        address delegate = _getAddressNotZero("olympus.policies.LZEndpointDelegate");
        address lzEndpoint = _envAddressNotZero("external.layerzero-v2.endpoint");
        address arbGateway = _envAddressNotZero("arbitrum", "olympus.policies.LZBridgeGateway");
        address optGateway = _envAddressNotZero("optimism", "olympus.policies.LZBridgeGateway");
        address baseGateway = _envAddressNotZero("base", "olympus.policies.LZBridgeGateway");
        address beraGateway = _envAddressNotZero("berachain", "olympus.policies.LZBridgeGateway");

        // Log parameters
        console2.log("LZBridgeActivator parameters:");
        console2.log("  timelock", timelock);
        console2.log("  gateway", gateway);
        console2.log("  delegate", delegate);
        console2.log("  lzEndpoint", lzEndpoint);
        console2.log("  arbGateway", arbGateway);
        console2.log("  optGateway", optGateway);
        console2.log("  baseGateway", baseGateway);
        console2.log("  beraGateway", beraGateway);

        // Deploy
        vm.broadcast();
        LZBridgeActivator activator = new LZBridgeActivator(
            timelock,
            gateway,
            delegate,
            lzEndpoint,
            arbGateway,
            optGateway,
            baseGateway,
            beraGateway
        );

        return (address(activator), "olympus.periphery");
    }

    function deployLZCrossChainBridge() public returns (address, string memory) {
        // Dependencies
        console2.log("Checking dependencies");
        address ohm = _getAddressNotZero("olympus.legacy.OHM");
        address owner = _getAddressNotZero("olympus.multisig.dao");
        address gateway = _getAddressNotZero("olympus.policies.LZBridgeGateway");
        // The DAO MS is also used as the re-enabler so it can recover the bridge after
        // a disable, mirroring its role on the gateway via the manager role.
        address reEnabler = _getAddressNotZero("olympus.multisig.dao");
        uint32 grace = SafeCast.encodeUInt32(
            _readDeploymentArgUint256("LZCrossChainBridge", "graceSeconds")
        );

        // Log parameters
        console2.log("LZCrossChainBridge parameters:");
        console2.log("  ohm", ohm);
        console2.log("  owner", owner);
        console2.log("  gateway", gateway);
        console2.log("  reEnabler", reEnabler);
        console2.log("  graceSeconds", grace);

        // Deploy
        vm.broadcast();
        LZCrossChainBridge lzCrossChainBridge = new LZCrossChainBridge(
            ohm,
            owner,
            gateway,
            reEnabler,
            grace
        );

        return (address(lzCrossChainBridge), "olympus.periphery");
    }

    function deployLZBridgeAndDelegateConfig() public returns (address, string memory) {
        // Dependencies
        console2.log("Checking dependencies");
        address kernel = _getAddressNotZero("olympus.Kernel");
        address gateway = _getAddressNotZero("olympus.policies.LZBridgeGateway");
        address delegate = _getAddressNotZero("olympus.policies.LZEndpointDelegate");
        address facilitator = _getAddressNotZero("olympus.periphery.LZCrossChainBridge");
        uint48 initialDelay = SafeCast.encodeUInt48(
            _readDeploymentArgUint256("LZBridgeAndDelegateConfig", "initialTimelockDelay")
        );

        // Log parameters
        console2.log("LZBridgeAndDelegateConfig parameters:");
        console2.log("  kernel", kernel);
        console2.log("  gateway", gateway);
        console2.log("  delegate", delegate);
        console2.log("  facilitator", facilitator);
        console2.log("  initialTimelockDelay", initialDelay);

        // Deploy
        vm.broadcast();
        LZBridgeAndDelegateConfig lzBridgeAndDelegateConfig = new LZBridgeAndDelegateConfig(
            Kernel(kernel),
            gateway,
            delegate,
            facilitator,
            initialDelay
        );

        return (address(lzBridgeAndDelegateConfig), "olympus.policies");
    }
}
