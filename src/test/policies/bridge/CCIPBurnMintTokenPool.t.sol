// SPDX-FileCopyrightText: Contributors to OlympusDAO
// SPDX-License-Identifier: Unlicense
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {ModuleTestFixtureGenerator} from "src/test/lib/ModuleTestFixtureGenerator.sol";
import {ModulePermissions} from "src/test/lib/generated/ModulePermissions.sol";

import {IEnabler} from "src/periphery/interfaces/IEnabler.sol";
import {PolicyAdmin} from "src/policies/utils/PolicyAdmin.sol";
import {ICCIPTokenPool} from "src/policies/interfaces/ICCIPTokenPool.sol";

import {Kernel, Actions} from "src/Kernel.sol";
import {OlympusMinter} from "src/modules/MINTR/OlympusMinter.sol";
import {OlympusRoles} from "src/modules/ROLES/OlympusRoles.sol";
import {CCIPBurnMintTokenPool} from "src/policies/bridge/CCIPBurnMintTokenPool.sol";
import {RolesAdmin} from "src/policies/RolesAdmin.sol";
import {ROLESv1} from "src/modules/ROLES/ROLES.v1.sol";
import {MINTRv1} from "src/modules/MINTR/MINTR.v1.sol";

import {MockOhm} from "src/test/mocks/MockOhm.sol";
import {MockCCIPRouter} from "src/test/policies/bridge/mocks/MockCCIPRouter.sol";
import {MockRMNProxy} from "src/test/policies/bridge/mocks/MockRMNProxy.sol";

import {Pool} from "@chainlink-ccip-1.6.0/ccip/libraries/Pool.sol";
import {RateLimiter} from "@chainlink-ccip-1.6.0/ccip/libraries/RateLimiter.sol";
import {TokenPool} from "@chainlink-ccip-1.6.0/ccip/pools/TokenPool.sol";

// Calls are made for their effect or their expected revert; a test reads only the returned
// values it asserts.
// forge-lint: disable-start(unused-return)

// solhint-disable max-states-count
contract CCIPBurnMintTokenPoolTest is Test {
    using ModuleTestFixtureGenerator for OlympusMinter;

    MockCCIPRouter public router;

    MockRMNProxy public RMNProxy;

    MockOhm public OHM;
    MockOhm public remoteOHM;
    OlympusMinter public MINTR;
    OlympusRoles public ROLES;
    Kernel public kernel;
    RolesAdmin public rolesAdmin;
    CCIPBurnMintTokenPool public tokenPool;

    address public SENDER;
    address public RECEIVER;
    address public ADMIN;
    address public ONRAMP;
    address public OFFRAMP;

    address public mintrGodmode;

    address public REMOTE_POOL;

    uint8 public constant OHM_DECIMALS = 9;
    uint256 public constant AMOUNT = 1e9;
    uint64 public constant REMOTE_CHAIN = 111;

    event Burned(address indexed sender, uint256 amount);
    event Minted(address indexed sender, address indexed recipient, uint256 amount);

    function setUp() public {
        // Addresses
        SENDER = makeAddr("SENDER");
        RECEIVER = makeAddr("RECEIVER");
        ADMIN = makeAddr("ADMIN");
        ONRAMP = makeAddr("ONRAMP");
        OFFRAMP = makeAddr("OFFRAMP");
        REMOTE_POOL = makeAddr("REMOTE_POOL");

        // Ensure the chain id is set to mainnet
        vm.chainId(1);

        // Create the OHM token
        OHM = new MockOhm("Olympus", "OHM", OHM_DECIMALS);
        remoteOHM = new MockOhm("OlympusRemote", "OHMR", OHM_DECIMALS);

        // Create the stack
        _createStack();
    }

    function _createStack() internal {
        router = new MockCCIPRouter();
        RMNProxy = new MockRMNProxy();

        router.setOffRamp(OFFRAMP);
        router.setOnRamp(ONRAMP);
        RMNProxy.setIsCursed(bytes16(uint128(REMOTE_CHAIN)), false);

        kernel = new Kernel();
        MINTR = new OlympusMinter(kernel, address(OHM));
        ROLES = new OlympusRoles(kernel);
        rolesAdmin = new RolesAdmin(kernel);
        mintrGodmode = MINTR.generateMultiFunctionFixture(ModulePermissions.olympusMinter());

        // Install into kernel
        kernel.executeAction(Actions.InstallModule, address(MINTR));
        kernel.executeAction(Actions.InstallModule, address(ROLES));
        kernel.executeAction(Actions.ActivatePolicy, address(rolesAdmin));
        kernel.executeAction(Actions.ActivatePolicy, mintrGodmode);

        // Grant admin role
        rolesAdmin.grantRole("admin", ADMIN);
    }

    // ========= HELPERS ========= //

    function _createTokenPool() internal {
        tokenPool = new CCIPBurnMintTokenPool(
            address(kernel),
            address(OHM),
            address(RMNProxy),
            address(router)
        );
    }

    function _installTokenPool() internal {
        kernel.executeAction(Actions.ActivatePolicy, address(tokenPool));
    }

    function _uninstallTokenPool() internal {
        kernel.executeAction(Actions.DeactivatePolicy, address(tokenPool));
    }

    modifier givenTokenPoolIsInstalled() {
        _createTokenPool();
        _installTokenPool();
        _;
    }

    modifier givenTokenPoolIsUninstalled() {
        _uninstallTokenPool();
        _;
    }

    // Kept as a modifier so that the precondition reads as a `given*` step of the test signature
    // forge-lint: disable-next-item(modifier-used-only-once)
    modifier givenChainIsNotMainnet() {
        vm.chainId(2);
        _;
    }

    modifier givenIsEnabled() {
        vm.prank(ADMIN);
        tokenPool.enable("");
        _;
    }

    modifier givenIsDisabled() {
        vm.prank(ADMIN);
        tokenPool.disable("");
        _;
    }

    modifier givenPolicyIsDeactivated() {
        kernel.executeAction(Actions.DeactivatePolicy, address(tokenPool));
        _;
    }

    modifier givenRemoteChainIsSupported(
        uint64 remoteChainSelector_,
        address remotePool_,
        address remoteTokenAddress_
    ) {
        bytes[] memory remotePoolAddresses = new bytes[](1);
        remotePoolAddresses[0] = abi.encode(remotePool_);

        RateLimiter.Config memory outboundRateLimiterConfig = RateLimiter.Config({
            isEnabled: false,
            capacity: 0,
            rate: 0
        });
        RateLimiter.Config memory inboundRateLimiterConfig = RateLimiter.Config({
            isEnabled: false,
            capacity: 0,
            rate: 0
        });

        TokenPool.ChainUpdate[] memory chainUpdates = new TokenPool.ChainUpdate[](1);
        chainUpdates[0] = TokenPool.ChainUpdate({
            remoteChainSelector: remoteChainSelector_,
            remotePoolAddresses: remotePoolAddresses,
            remoteTokenAddress: abi.encode(remoteTokenAddress_),
            outboundRateLimiterConfig: outboundRateLimiterConfig,
            inboundRateLimiterConfig: inboundRateLimiterConfig
        });

        tokenPool.applyChainUpdates(new uint64[](0), chainUpdates);
        _;
    }

    modifier givenTokenPoolHasOHM(uint256 amount_) {
        // Mint OHM to the sender
        vm.startPrank(mintrGodmode);
        MINTR.increaseMintApproval(mintrGodmode, amount_);
        MINTR.mintOhm(address(tokenPool), amount_);
        vm.stopPrank();
        _;
    }

    modifier givenBridgedOut(uint256 amount_) {
        vm.prank(ONRAMP);
        tokenPool.lockOrBurn(_getLockOrBurnParams(amount_));
        _;
    }

    function _increaseMinterApproval(uint256 amount) internal {
        vm.prank(mintrGodmode);
        MINTR.increaseMintApproval(address(tokenPool), amount);
    }

    function _assertBridgedSupply(uint256 expected) internal view {
        assertEq(tokenPool.getBridgedSupply(), expected, "bridgedSupply");
    }

    function _assertMinterApproval(uint256 expected) internal view {
        assertEq(MINTR.mintApproval(address(tokenPool)), expected, "mintApproval");
    }

    function _assertIsEnabled(bool expected) internal view {
        assertEq(tokenPool.isEnabled(), expected, "isEnabled");
    }

    function _assertIsPolicyActive(bool expected) internal view {
        assertEq(tokenPool.isActive(), expected, "isActive");
    }

    function _expectRevertNotEnabled() internal {
        vm.expectRevert(abi.encodeWithSelector(IEnabler.NotEnabled.selector));
    }

    function _expectRevertNotDisabled() internal {
        vm.expectRevert(abi.encodeWithSelector(IEnabler.NotDisabled.selector));
    }

    function _expectRevertNotAdmin() internal {
        vm.expectRevert(
            // casting to 'bytes32' is safe because the role name is a 5-byte string literal
            // forge-lint: disable-next-line(unsafe-typecast)
            abi.encodeWithSelector(ROLESv1.ROLES_RequireRole.selector, bytes32("admin"))
        );
    }

    function _assertTokenPoolOhmBalance(uint256 expected_) internal view {
        assertEq(OHM.balanceOf(address(tokenPool)), expected_, "token pool ohm balance");
    }

    function _assertReceiverOhmBalance(uint256 expected_) internal view {
        assertEq(OHM.balanceOf(RECEIVER), expected_, "receiver ohm balance");
    }

    // =========  TESTS ========= //

    // constructor
    // [X] the owner is the deployer
    // [X] the contract is disabled

    function test_constructor() public {
        _createTokenPool();

        // Assert
        assertEq(tokenPool.owner(), address(this), "owner");
        _assertIsEnabled(false);
        _assertBridgedSupply(0);
    }

    // enable
    // given the contract is enabled
    //  [X] it reverts
    // given the caller does not have the admin role
    //  [X] it reverts
    // [X] bridgedSupply remains 0
    // [X] bridgedSupplyInitialized is false
    // [X] the MINTR approval remains 0
    // [X] it enables the contract

    function test_enable_givenEnabled_reverts() public givenTokenPoolIsInstalled givenIsEnabled {
        // Expect revert
        _expectRevertNotDisabled();

        // Call function
        vm.prank(ADMIN);
        tokenPool.enable("");
    }

    function test_enable_callerNotAdmin_reverts(address caller_) public givenTokenPoolIsInstalled {
        vm.assume(caller_ != ADMIN);

        // Expect revert
        _expectRevertNotAdmin();

        // Call function
        vm.prank(caller_);
        tokenPool.enable("");
    }

    function test_enable() public givenTokenPoolIsInstalled {
        // Call function
        vm.prank(ADMIN);
        tokenPool.enable("");

        // Assert
        _assertBridgedSupply(0);
        _assertMinterApproval(0);
        _assertIsEnabled(true);
    }

    // disable
    // given the policy is disabled
    //  [X] it reverts
    // given the caller does not have the admin role
    //  [X] it reverts
    // [X] it disables the policy

    function test_disable_givenDisabled_reverts() public givenTokenPoolIsInstalled {
        // Expect revert
        _expectRevertNotEnabled();

        // Call function
        vm.prank(ADMIN);
        tokenPool.disable("");
    }

    function test_disable_callerNotAdmin_reverts(
        address caller_
    ) public givenTokenPoolIsInstalled givenIsEnabled {
        vm.assume(caller_ != ADMIN);

        // Expect revert
        vm.expectRevert(abi.encodeWithSelector(PolicyAdmin.NotAuthorised.selector));

        // Call function
        vm.prank(caller_);
        tokenPool.disable("");
    }

    function test_disable() public givenTokenPoolIsInstalled givenIsEnabled {
        // Call function
        vm.prank(ADMIN);
        tokenPool.disable("");

        // Assert
        _assertIsEnabled(false);
    }

    // configureDependencies
    // given the provided token is not the OHM registered in the MINTR module
    //  [X] it reverts
    // [X] the bridgedSupply is unchanged
    // [X] the MINTR approval is unchanged
    // [X] it activates the policy

    function test_configureDependencies_differentToken_reverts() public {
        // Create a new OHM token that will be different to OHM in MINTR
        address oldOHM = address(OHM);
        OHM = new MockOhm("Olympus", "OHM", OHM_DECIMALS);

        _createTokenPool();

        // Expect revert
        vm.expectRevert(
            abi.encodeWithSelector(
                ICCIPTokenPool.TokenPool_InvalidToken.selector,
                oldOHM,
                address(OHM)
            )
        );

        // Call function
        _installTokenPool();
    }

    function test_configureDependencies() public givenChainIsNotMainnet {
        // Call function
        _createTokenPool();
        _installTokenPool();

        // Assert
        _assertBridgedSupply(0);
        _assertMinterApproval(0);
        _assertIsEnabled(false);
        _assertIsPolicyActive(true);
    }

    // lockOrBurn
    // given the policy is disabled
    //  [X] it reverts
    // given the provided token is not the configured token of the token pool
    //  [X] it reverts
    // given the destination chain is not supported
    //  [X] it reverts
    // given the destination chain is cursed by the RMN
    //  [X] it reverts
    // given the caller is not the configured OnRamp for the destination chain
    //  [X] it reverts
    // given the router has sent an insufficient balance of OHM tokens
    //  [X] it reverts
    // given the amount of tokens to be bridged is 0
    //  [X] it reverts
    // [X] the bridgedSupply is not incremented
    // [X] the MINTR approval is not incremented
    // [X] the OHM tokens are burned from the token pool
    // [X] a Burned event is emitted
    // [X] it returns the destination token address
    // [X] it returns the pool data as encoded local decimals

    function _getLockOrBurnParams(
        uint256 amount_
    ) internal view returns (Pool.LockOrBurnInV1 memory) {
        return
            Pool.LockOrBurnInV1({
                receiver: abi.encode(RECEIVER),
                remoteChainSelector: REMOTE_CHAIN,
                originalSender: SENDER,
                amount: amount_,
                localToken: address(OHM)
            });
    }

    function test_lockOrBurn_givenDisabled_reverts()
        public
        givenTokenPoolIsInstalled
        givenRemoteChainIsSupported(REMOTE_CHAIN, REMOTE_POOL, address(remoteOHM))
    {
        // Expect revert
        _expectRevertNotEnabled();

        // Call function
        vm.prank(ONRAMP);
        tokenPool.lockOrBurn(_getLockOrBurnParams(AMOUNT));
    }

    function test_lockOrBurn_givenDifferentToken_reverts()
        public
        givenTokenPoolIsInstalled
        givenIsEnabled
        givenRemoteChainIsSupported(REMOTE_CHAIN, REMOTE_POOL, address(remoteOHM))
    {
        // Create a new OHM token that will be passed to lockOrBurn
        MockOhm newOhm = new MockOhm("Olympus2", "OHM2", OHM_DECIMALS);

        // Expect revert
        vm.expectRevert(abi.encodeWithSelector(TokenPool.InvalidToken.selector, address(newOhm)));

        // Call function
        vm.prank(ONRAMP);
        tokenPool.lockOrBurn(
            Pool.LockOrBurnInV1({
                receiver: abi.encode(RECEIVER),
                remoteChainSelector: REMOTE_CHAIN,
                originalSender: SENDER,
                amount: AMOUNT,
                localToken: address(newOhm)
            })
        );
    }

    function test_lockOrBurn_givenUnsupportedRemoteChain_reverts()
        public
        givenTokenPoolIsInstalled
        givenIsEnabled
    {
        // Expect revert
        vm.expectRevert(abi.encodeWithSelector(TokenPool.ChainNotAllowed.selector, REMOTE_CHAIN));

        // Call function
        vm.prank(ONRAMP);
        tokenPool.lockOrBurn(_getLockOrBurnParams(AMOUNT));
    }

    function test_lockOrBurn_remoteChainCursed_reverts()
        public
        givenTokenPoolIsInstalled
        givenIsEnabled
        givenRemoteChainIsSupported(REMOTE_CHAIN, REMOTE_POOL, address(remoteOHM))
    {
        // Mark the remote chain as cursed
        RMNProxy.setIsCursed(bytes16(uint128(REMOTE_CHAIN)), true);

        // Expect revert
        vm.expectRevert(abi.encodeWithSelector(TokenPool.CursedByRMN.selector));

        // Call function
        vm.prank(ONRAMP);
        tokenPool.lockOrBurn(_getLockOrBurnParams(AMOUNT));
    }

    function test_lockOrBurn_callerNotOnRamp_reverts()
        public
        givenTokenPoolIsInstalled
        givenIsEnabled
        givenRemoteChainIsSupported(REMOTE_CHAIN, REMOTE_POOL, address(remoteOHM))
    {
        // Expect revert
        vm.expectRevert(
            abi.encodeWithSelector(TokenPool.CallerIsNotARampOnRouter.selector, SENDER)
        );

        // Call function
        vm.prank(SENDER);
        tokenPool.lockOrBurn(_getLockOrBurnParams(AMOUNT));
    }

    function test_lockOrBurn_insufficientBalance_reverts()
        public
        givenTokenPoolIsInstalled
        givenIsEnabled
        givenRemoteChainIsSupported(REMOTE_CHAIN, REMOTE_POOL, address(remoteOHM))
        givenTokenPoolHasOHM(AMOUNT - 1)
    {
        // Expect revert
        vm.expectRevert("ERC20: burn amount exceeds balance");

        // Call function
        vm.prank(ONRAMP);
        tokenPool.lockOrBurn(_getLockOrBurnParams(AMOUNT));
    }

    function test_lockOrBurn_zeroAmount_reverts()
        public
        givenTokenPoolIsInstalled
        givenIsEnabled
        givenRemoteChainIsSupported(REMOTE_CHAIN, REMOTE_POOL, address(remoteOHM))
        givenTokenPoolHasOHM(AMOUNT - 1)
    {
        // Expect revert
        vm.expectRevert(abi.encodeWithSelector(MINTRv1.MINTR_ZeroAmount.selector));

        // Call function
        vm.prank(ONRAMP);
        tokenPool.lockOrBurn(_getLockOrBurnParams(0));
    }

    function test_lockOrBurn()
        public
        givenTokenPoolIsInstalled
        givenIsEnabled
        givenRemoteChainIsSupported(REMOTE_CHAIN, REMOTE_POOL, address(remoteOHM))
        givenTokenPoolHasOHM(AMOUNT)
    {
        // Expect event
        vm.expectEmit();
        emit Burned(ONRAMP, AMOUNT);

        // Call function
        vm.prank(ONRAMP);
        Pool.LockOrBurnOutV1 memory result = tokenPool.lockOrBurn(_getLockOrBurnParams(AMOUNT));

        // Assert
        _assertBridgedSupply(0);
        _assertMinterApproval(0);
        _assertTokenPoolOhmBalance(0); // Burned
        _assertReceiverOhmBalance(0);
        assertEq(result.destTokenAddress, abi.encode(address(remoteOHM)), "destTokenAddress");
        assertEq(result.destPoolData, abi.encode(OHM_DECIMALS), "destPoolData");
    }

    // releaseOrMint
    // given the policy is disabled
    //  [X] it reverts
    // given the provided token is not the configured token of the token pool
    //  [X] it reverts
    // given the source chain is not supported
    //  [X] it reverts
    // given the source chain is cursed by the RMN
    //  [X] it reverts
    // given the caller is not the configured OffRamp for the source chain
    //  [X] it reverts
    // given the amount of tokens to be bridged is 0
    //  [X] it reverts
    // [X] the bridgedSupply is not decremented
    // [X] the MINTR approval is not decremented
    // [X] the OHM tokens are minted to the recipient
    // [X] a Minted event is emitted
    // [X] it returns the amount of tokens minted

    function _getReleaseOrMintParams(
        uint256 amount_
    ) internal view returns (Pool.ReleaseOrMintInV1 memory) {
        return
            Pool.ReleaseOrMintInV1({
                originalSender: abi.encode(SENDER),
                remoteChainSelector: REMOTE_CHAIN,
                receiver: RECEIVER,
                amount: amount_,
                localToken: address(OHM),
                sourcePoolAddress: abi.encode(REMOTE_POOL),
                sourcePoolData: abi.encode(OHM_DECIMALS),
                offchainTokenData: ""
            });
    }

    function test_releaseOrMint_givenDisabled_reverts()
        public
        givenTokenPoolIsInstalled
        givenRemoteChainIsSupported(REMOTE_CHAIN, REMOTE_POOL, address(remoteOHM))
    {
        // Expect revert
        _expectRevertNotEnabled();

        // Call function
        vm.prank(OFFRAMP);
        tokenPool.releaseOrMint(_getReleaseOrMintParams(AMOUNT));
    }

    function test_releaseOrMint_givenDifferentToken_reverts()
        public
        givenTokenPoolIsInstalled
        givenIsEnabled
        givenRemoteChainIsSupported(REMOTE_CHAIN, REMOTE_POOL, address(remoteOHM))
    {
        // Create a new OHM token that will be passed to releaseOrMint
        MockOhm newOhm = new MockOhm("Olympus2", "OHM2", OHM_DECIMALS);

        // Expect revert
        vm.expectRevert(abi.encodeWithSelector(TokenPool.InvalidToken.selector, address(newOhm)));

        // Call function
        vm.prank(OFFRAMP);
        tokenPool.releaseOrMint(
            Pool.ReleaseOrMintInV1({
                originalSender: abi.encode(SENDER),
                remoteChainSelector: REMOTE_CHAIN,
                receiver: RECEIVER,
                amount: AMOUNT,
                localToken: address(newOhm),
                sourcePoolAddress: abi.encode(REMOTE_POOL),
                sourcePoolData: abi.encode(OHM_DECIMALS),
                offchainTokenData: ""
            })
        );
    }

    function test_releaseOrMint_givenUnsupportedRemoteChain_reverts()
        public
        givenTokenPoolIsInstalled
        givenIsEnabled
    {
        // Expect revert
        vm.expectRevert(abi.encodeWithSelector(TokenPool.ChainNotAllowed.selector, REMOTE_CHAIN));

        // Call function
        vm.prank(OFFRAMP);
        tokenPool.releaseOrMint(_getReleaseOrMintParams(AMOUNT));
    }

    function test_releaseOrMint_sourceChainCursed_reverts()
        public
        givenTokenPoolIsInstalled
        givenIsEnabled
        givenRemoteChainIsSupported(REMOTE_CHAIN, REMOTE_POOL, address(remoteOHM))
    {
        // Mark the remote chain as cursed
        RMNProxy.setIsCursed(bytes16(uint128(REMOTE_CHAIN)), true);

        // Expect revert
        vm.expectRevert(abi.encodeWithSelector(TokenPool.CursedByRMN.selector));

        // Call function
        vm.prank(OFFRAMP);
        tokenPool.releaseOrMint(_getReleaseOrMintParams(AMOUNT));
    }

    function test_releaseOrMint_callerNotOffRamp_reverts()
        public
        givenTokenPoolIsInstalled
        givenIsEnabled
        givenRemoteChainIsSupported(REMOTE_CHAIN, REMOTE_POOL, address(remoteOHM))
    {
        // Expect revert
        vm.expectRevert(
            abi.encodeWithSelector(TokenPool.CallerIsNotARampOnRouter.selector, SENDER)
        );

        // Call function
        vm.prank(SENDER);
        tokenPool.releaseOrMint(_getReleaseOrMintParams(AMOUNT));
    }

    function test_releaseOrMint_zeroAmount_reverts()
        public
        givenTokenPoolIsInstalled
        givenIsEnabled
        givenRemoteChainIsSupported(REMOTE_CHAIN, REMOTE_POOL, address(remoteOHM))
    {
        // Expect revert
        vm.expectRevert(abi.encodeWithSelector(MINTRv1.MINTR_ZeroAmount.selector));

        // Call function
        vm.prank(OFFRAMP);
        tokenPool.releaseOrMint(_getReleaseOrMintParams(0));
    }

    function test_releaseOrMint_originalSenderNotEVM()
        public
        givenTokenPoolIsInstalled
        givenIsEnabled
        givenRemoteChainIsSupported(REMOTE_CHAIN, REMOTE_POOL, address(remoteOHM))
    {
        // Expect event
        vm.expectEmit();
        emit Minted(OFFRAMP, RECEIVER, AMOUNT);

        // Call function
        vm.prank(OFFRAMP);
        Pool.ReleaseOrMintOutV1 memory result = tokenPool.releaseOrMint(
            Pool.ReleaseOrMintInV1({
                // casting to 'bytes32' is safe because the string literal is exactly 32 bytes long
                // forge-lint: disable-next-line(unsafe-typecast)
                originalSender: abi.encode(bytes32("11111111111111111111111111111111")), // Mimic an SVM address
                remoteChainSelector: REMOTE_CHAIN,
                receiver: RECEIVER,
                amount: AMOUNT,
                localToken: address(OHM),
                sourcePoolAddress: abi.encode(REMOTE_POOL),
                sourcePoolData: abi.encode(OHM_DECIMALS),
                offchainTokenData: ""
            })
        );

        // Assert
        _assertBridgedSupply(0); // No change
        _assertMinterApproval(0); // No change
        _assertTokenPoolOhmBalance(0);
        _assertReceiverOhmBalance(AMOUNT);
        assertEq(result.destinationAmount, AMOUNT, "destinationAmount");
    }

    function test_releaseOrMint()
        public
        givenTokenPoolIsInstalled
        givenIsEnabled
        givenRemoteChainIsSupported(REMOTE_CHAIN, REMOTE_POOL, address(remoteOHM))
    {
        // Expect event
        vm.expectEmit();
        emit Minted(OFFRAMP, RECEIVER, AMOUNT);

        // Call function
        vm.prank(OFFRAMP);
        Pool.ReleaseOrMintOutV1 memory result = tokenPool.releaseOrMint(
            _getReleaseOrMintParams(AMOUNT)
        );

        // Assert
        _assertBridgedSupply(0); // No change
        _assertMinterApproval(0); // No change
        _assertTokenPoolOhmBalance(0);
        _assertReceiverOhmBalance(AMOUNT);
        assertEq(result.destinationAmount, AMOUNT, "destinationAmount");
    }
}

// forge-lint: disable-end(unused-return)
