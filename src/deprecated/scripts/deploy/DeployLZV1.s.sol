// SPDX-FileCopyrightText: Olympus Association
// SPDX-License-Identifier: Unlicense
pragma solidity ^0.8.24;

import {L2Deploy} from "src/scripts/deploy/L2Deploy.s.sol";
import {console2} from "forge-std/console2.sol";
import {Actions, Kernel} from "src/Kernel.sol";
import {OlympusAuthority} from "src/external/OlympusAuthority.sol";
import {OlympusERC20Token} from "src/external/OlympusERC20.sol";
import {OlympusMinter} from "src/modules/MINTR/OlympusMinter.sol";
import {OlympusRoles} from "src/modules/ROLES/OlympusRoles.sol";
import {RolesAdmin} from "src/policies/RolesAdmin.sol";
import {WithLayerZeroConstants} from "src/deprecated/scripts/WithLayerZeroConstants.sol";
import {CrossChainBridge} from "src/deprecated/policies/CrossChainBridge.sol";

contract DeployLZV1 is L2Deploy, WithLayerZeroConstants {
    /// @notice Compare two bytes arrays for equality
    /// @param a_ First bytes array
    /// @param b_ Second bytes array
    /// @return bool True if the arrays are equal, false otherwise
    function _bytesEqual(bytes memory a_, bytes memory b_) internal pure returns (bool) {
        // Check lengths first
        if (a_.length != b_.length) {
            return false;
        }

        // Compare each byte
        for (uint256 i = 0; i < a_.length; i++) {
            if (a_[i] != b_[i]) {
                return false;
            }
        }

        return true;
    }

    /// @notice Deploys a new CrossChainBridge
    function deployBridge(string calldata chain_) public {
        _loadEnv(chain_);

        address kernel = _envAddressNotZero("olympus.Kernel");
        address lzEndpoint = _envAddressNotZero("external.layerzero.endpoint");

        console2.log("Deploying bridge to", chain_);
        console2.log("Kernel:", kernel);
        console2.log("LZ Endpoint:", lzEndpoint);

        vm.startBroadcast();
        CrossChainBridge bridge = new CrossChainBridge(Kernel(kernel), lzEndpoint);
        vm.stopBroadcast();
        console2.log("Bridge deployed at:", address(bridge));
    }

    /// @notice Installs a deployed CrossChainbridge in the Kernel and grants the "bridge_admin" role to the caller.
    /// @dev    The caller must be the kernel executor
    function installBridge(string calldata chain_) public {
        _loadEnv(chain_);

        address kernel = _envAddressNotZero("olympus.Kernel");
        address rolesAdmin = _envAddressNotZero("olympus.policies.RolesAdmin");
        address crossChainBridge = _envAddressNotZero("olympus.policies.CrossChainBridge");

        console2.log("Installing bridge in Kernel");
        console2.log("Kernel:", kernel);
        console2.log("RolesAdmin:", rolesAdmin);
        console2.log("CrossChainBridge:", crossChainBridge);

        vm.startBroadcast();
        Kernel(kernel).executeAction(Actions.ActivatePolicy, address(crossChainBridge));
        RolesAdmin(rolesAdmin).grantRole("bridge_admin", msg.sender);
        vm.stopBroadcast();

        console2.log("Bridge installed in Kernel");
    }

    /// @notice Configures a CrossChainBridge to trust messages from another bridge
    /// @dev    The caller must have the "bridge_admin" role
    ///
    ///         This should be run on the CrossChainBridge that will receive messages from the remote bridge
    function setupBridge(string calldata localChain_, string calldata remoteChain_) public {
        _loadEnv(localChain_);

        address localBridge = _envAddressNotZero("olympus.policies.CrossChainBridge");
        address remoteBridge = _envAddressNotZero(
            remoteChain_,
            "olympus.policies.CrossChainBridge"
        );
        uint16 remoteLzChainId = _getRemoteEndpointId(remoteChain_);

        console2.log("Setting up bridge on chain", localChain_);
        console2.log("Remote chain:", remoteChain_);
        console2.log("Local bridge:", localBridge);
        console2.log("Remote bridge:", remoteBridge);
        console2.log("Remote LZ chain ID:", remoteLzChainId);

        vm.startBroadcast();
        CrossChainBridge(localBridge).setTrustedRemoteAddress(
            remoteLzChainId,
            abi.encodePacked(remoteBridge)
        );
        vm.stopBroadcast();

        console2.log("Bridge setup complete");
    }

    /// @notice Grants the "bridge_admin" role to an address
    /// @dev    The caller must be the role admin
    ///         This is unlikely to be needed, as deploy/installBridge will grant the role to the deployer and handOffToMultisig will grant it to the multisig
    function grantBridgeAdminRole(address rolesAdmin_, address to_) public {
        vm.startBroadcast();
        RolesAdmin(rolesAdmin_).grantRole("bridge_admin", to_);
        vm.stopBroadcast();
    }

    function verifyBerachain(string calldata chain_) public {
        _loadEnv(chain_);

        OlympusERC20Token ohm = OlympusERC20Token(_envAddressNotZero("olympus.legacy.OHM"));
        OlympusAuthority olympusAuthority = OlympusAuthority(
            _envAddressNotZero("olympus.legacy.OlympusAuthority")
        );
        Kernel kernel = Kernel(_envAddressNotZero("olympus.Kernel"));
        OlympusMinter MINTR = OlympusMinter(_envAddressNotZero("olympus.modules.OlympusMinter"));
        OlympusRoles ROLES = OlympusRoles(_envAddressNotZero("olympus.modules.OlympusRoles"));
        RolesAdmin rolesAdmin = RolesAdmin(_envAddressNotZero("olympus.policies.RolesAdmin"));
        CrossChainBridge berachainBridge = CrossChainBridge(
            _envAddressNotZero("olympus.policies.CrossChainBridge")
        );
        CrossChainBridge mainnetBridge = CrossChainBridge(
            _envAddressNotZero("mainnet", "olympus.policies.CrossChainBridge")
        );

        console2.log("Verifying ownership of contracts");

        {
            console2.log("Verifying OHM and OlympusAuthority");
            require(
                address(ohm.authority()) == address(olympusAuthority),
                "OHM authority should be the OlympusAuthority"
            );
            require(
                olympusAuthority.governor() == _getDaoMultisig(),
                "OlympusAuthority governor should be the DAO multisig"
            );
            require(
                olympusAuthority.guardian() == _getDaoMultisig(),
                "OlympusAuthority guardian should be the DAO multisig"
            );
            require(
                olympusAuthority.policy() == _getDaoMultisig(),
                "OlympusAuthority policy should be the DAO multisig"
            );
            require(
                olympusAuthority.vault() == address(MINTR),
                "OlympusAuthority vault should be MINTR"
            );
        }

        {
            console2.log("Verifying Kernel");
            require(
                kernel.executor() == _getDaoMultisig(),
                "Kernel executor should be the DAO multisig"
            );
        }

        {
            console2.log("Verifying roles");
            require(
                rolesAdmin.admin() == _getDaoMultisig(),
                "RolesAdmin admin should be the DAO multisig"
            );
            require(
                ROLES.hasRole(_getEmergencyMultisig(), "emergency_shutdown") == true,
                "emergency_shutdown role should be granted to the emergency multisig"
            );
            require(
                ROLES.hasRole(_getEmergencyMultisig(), "emergency_restart") == true,
                "emergency_restart role should be granted to the emergency multisig"
            );
            require(
                ROLES.hasRole(_getDaoMultisig(), "custodian") == true,
                "custodian role should be granted to the DAO multisig"
            );
            require(
                ROLES.hasRole(_getDaoMultisig(), "bridge_admin") == true,
                "bridge_admin role should be granted to the DAO multisig"
            );
            require(
                ROLES.hasRole(0x1A5309F208f161a393E8b5A253de8Ab894A67188, "bridge_admin") == false,
                "bridge_admin role should not be granted to the Olympus deployer (0x1A5309F208f161a393E8b5A253de8Ab894A67188)"
            );
        }

        {
            console2.log("Verifying CrossChainBridge");
            require(
                _bytesEqual(
                    berachainBridge.getTrustedRemoteAddress(101),
                    abi.encodePacked(address(mainnetBridge))
                ),
                "Berachain CrossChainBridge should trust messages from the mainnet CrossChainBridge"
            );
        }
    }

    function verifyMainnet(string calldata chain_) public {
        _loadEnv(chain_);

        CrossChainBridge mainnetBridge = CrossChainBridge(
            _envAddressNotZero("mainnet", "olympus.policies.CrossChainBridge")
        );
        CrossChainBridge berachainBridge = CrossChainBridge(
            _envAddressNotZero("berachain", "olympus.policies.CrossChainBridge")
        );

        require(
            _bytesEqual(
                mainnetBridge.getTrustedRemoteAddress(362),
                abi.encodePacked(address(berachainBridge))
            ),
            "Mainnet CrossChainBridge should trust messages from the Berachain CrossChainBridge"
        );
    }
}
