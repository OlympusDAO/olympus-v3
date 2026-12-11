// SPDX-License-Identifier: AGPL-3.0-only
/// forge-lint: disable-start(mixed-case-function,mixed-case-variable)
pragma solidity ^0.8.15;

// Interfaces
import {IOracleFactory} from "src/policies/interfaces/price/IOracleFactory.sol";
import {IPriceCache} from "src/interfaces/IPriceCache.sol";
import {IERC165} from "@openzeppelin-5.7.0/utils/introspection/IERC165.sol";
import {IVersioned} from "src/interfaces/IVersioned.sol";

// Bophades
import {Kernel, Policy, Keycode, toKeycode, Permissions} from "src/Kernel.sol";
import {PolicyEnabler} from "src/policies/utils/PolicyEnabler.sol";
import {ROLESv1} from "src/modules/ROLES/ROLES.v1.sol";
import {ORACLE_MANAGER_ROLE} from "src/policies/utils/RoleDefinitions.sol";

// Libraries
import {ReentrancyGuard} from "@openzeppelin-5.7.0/utils/ReentrancyGuard.sol";
import {ClonesWithImmutableArgs} from "clones/ClonesWithImmutableArgs.sol";
import {PolicyDependency} from "src/libraries/PolicyDependency.sol";
import {SafeCall} from "src/libraries/SafeCall.sol";

/// @title  BaseOracleFactory
/// @author OlympusDAO
/// @notice Abstract base contract for oracle factories with common functionality
/// @dev    Uses ClonesWithImmutableArgs for gas-efficient oracle deployment
abstract contract BaseOracleFactory is
    Policy,
    PolicyEnabler,
    IOracleFactory,
    IVersioned,
    ReentrancyGuard
{
    using ClonesWithImmutableArgs for address;

    // ========== STATE ========== //

    bytes5 internal constant _ROLES_KEYCODE = "ROLES";
    uint16 internal constant _ABI_WORD_BYTES = 32;

    /// @notice The pair cache policy
    IPriceCache public priceCache;

    /// @notice Mapping from base token to quote token to maxAge to oracle address
    mapping(address baseToken => mapping(address quoteToken => mapping(uint48 maxAge => address oracle)))
        internal _tokensToOracle;

    /// @notice Mapping from an ordered base/quote pair to the number of deployed oracle variants
    /// @dev    Updated when oracles are created. Factory-level re-enable uses this count to reject
    ///         unknown pairs before checking whether any deployed variant is enabled.
    mapping(bytes32 pairKey => uint256 variantCount) internal _oraclePairVariantCounts;

    /// @notice Mapping from an ordered base/quote pair to the number of enabled oracle variants
    /// @dev    Updated when oracles are created, enabled, or disabled. Factory-level re-enable
    ///         recaching uses this count to skip pairs that currently have no enabled oracle.
    mapping(bytes32 pairKey => uint256 variantCount) internal _enabledOraclePairVariantCounts;

    /// @notice Internal array of all deployed oracles
    address[] internal _oracles;

    /// @notice Mapping to validate deployed oracles
    mapping(address => bool) public isOracle;

    /// @notice Mapping from oracle to base token
    mapping(address oracle => address baseToken) internal _oracleToBaseToken;

    /// @notice Mapping from oracle to quote token
    mapping(address oracle => address quoteToken) internal _oracleToQuoteToken;

    /// @notice Mapping from oracle to maxAge
    mapping(address oracle => uint48 maxAge) internal _oracleToMaxAge;

    /// @notice Mapping to track if an oracle is enabled
    mapping(address => bool) internal _isOracleEnabled;

    /// @notice Whether new oracle creation is enabled
    bool public isCreationEnabled;

    // ========== CONSTRUCTOR ========== //

    /// @notice Constructs a new BaseOracleFactory
    /// @dev Reverts if:
    ///      - priceCache_ is not a valid IPriceCache policy for this Kernel.
    ///
    /// @param  kernel_ The Kernel address
    /// @param  priceCache_ The price cache policy address
    constructor(Kernel kernel_, address priceCache_) Policy(kernel_) {
        // Creation is enabled by default
        isCreationEnabled = true;

        _setPriceCache(priceCache_);

        // Disabled by default from PolicyEnabler
    }

    // ========== POLICY SETUP ========== //

    /// @inheritdoc Policy
    /// @dev Reverts if:
    ///      - The configured ROLES module major version is unsupported.
    function configureDependencies() external override returns (Keycode[] memory dependencies) {
        dependencies = new Keycode[](1);
        dependencies[0] = toKeycode(_ROLES_KEYCODE);

        // Set ROLES module (required by PolicyEnabler)
        ROLES = ROLESv1(getModuleAddress(dependencies[0]));

        // Ensure ROLES module is using the expected major version
        (uint8 rolesMajor, uint8 rolesMinor) = ROLES.VERSION();
        if (rolesMajor != 1)
            revert OracleFactory_UnsupportedModuleVersion(_ROLES_KEYCODE, rolesMajor, rolesMinor);
    }

    /// @inheritdoc Policy
    /// @dev        Does not revert.
    function requestPermissions() external pure override returns (Permissions[] memory requests) {
        requests = new Permissions[](0);
    }

    /// @inheritdoc IVersioned
    /// @dev        Does not revert.
    function VERSION() external pure virtual override returns (uint8 major, uint8 minor) {
        return (1, 0);
    }

    // ========== ACCESS CONTROL ========== //

    /// @notice Requires own Kernel activity.
    /// @dev Reverts if:
    ///      - This policy is not active in the Kernel.
    modifier onlyPolicyActive() {
        _onlyPolicyActive();
        _;
    }

    function _onlyPolicyActive() internal view {
        if (!kernel.isPolicyActive(this)) revert OracleFactory_PolicyNotActive();
    }

    /// @notice Checks if the caller has the oracle_manager or admin role
    function _onlyOracleManagerOrAdminRole() internal view {
        if (!ROLES.hasRole(msg.sender, ORACLE_MANAGER_ROLE) && !_isAdmin(msg.sender)) {
            revert NotAuthorised();
        }
    }

    /// @notice Checks if the caller has the oracle_manager, admin, or emergency role
    function _onlyOracleManagerOrAdminOrEmergencyRole() internal view {
        if (
            !ROLES.hasRole(msg.sender, ORACLE_MANAGER_ROLE) &&
            !_isAdmin(msg.sender) &&
            !_isEmergency(msg.sender)
        ) {
            revert NotAuthorised();
        }
    }

    /// @notice Requires oracle management or governance authority.
    /// @dev Reverts if:
    ///      - The caller holds neither oracle_manager nor admin.
    modifier onlyOracleManagerOrAdminRole() {
        _onlyOracleManagerOrAdminRole();
        _;
    }

    /// @notice Requires oracle management, governance or emergency authority.
    /// @dev Reverts if:
    ///      - The caller holds none of oracle_manager, admin or emergency.
    modifier onlyOracleManagerOrAdminOrEmergencyRole() {
        _onlyOracleManagerOrAdminOrEmergencyRole();
        _;
    }

    // ========== ABSTRACT METHODS ========== //

    /// @notice Returns the oracle implementation address for cloning
    ///
    /// @return address The address of the oracle implementation contract to be cloned
    function _getOracleImplementation() internal view virtual returns (address);

    /// @notice Encodes oracle-specific data for cloning
    /// @dev    This function should perform service-specific validation, calculate parameters,
    ///         and encode the immutable args for the clone
    ///
    /// @param  baseToken_     The base token address
    /// @param  quoteToken_    The quote token address
    /// @param  maxAge_        The maximum age (in seconds) of cached prices used by the oracle
    /// @param  customParams_  Service-specific custom parameters (can be empty)
    /// @return bytes          The encoded bytes for cloning
    function _encodeOracleData(
        address baseToken_,
        address quoteToken_,
        uint48 maxAge_,
        bytes calldata customParams_
    ) internal view virtual returns (bytes memory);

    // ========== FACTORY FUNCTIONS ========== //

    /// @inheritdoc IOracleFactory
    /// @dev        Creates an enabled oracle only after the initial cache write succeeds.
    ///
    /// @dev        Reverts if:
    ///             - The factory is disabled
    ///             - The caller is not admin or oracle manager
    ///             - Oracle creation is disabled
    ///             - An oracle for `(baseToken_, quoteToken_, maxAge_)` already exists
    ///             - Either token is the zero address or both tokens are the same
    ///             - Service-specific validation in `_encodeOracleData` fails
    ///             - Initial cache population fails in the configured price cache policy
    function createOracle(
        address baseToken_,
        address quoteToken_,
        uint48 maxAge_,
        bytes calldata customParams_
    )
        external
        override
        nonReentrant
        onlyPolicyActive
        onlyEnabled
        onlyOracleManagerOrAdminRole
        returns (address oracle)
    {
        // Check if creation is enabled
        if (!isCreationEnabled) {
            revert OracleFactory_CreationDisabled();
        }

        // Check if oracle already exists
        if (_tokensToOracle[baseToken_][quoteToken_][maxAge_] != address(0)) {
            revert OracleFactory_OracleAlreadyExists(baseToken_, quoteToken_);
        }

        // Validate base token
        if (baseToken_ == address(0)) {
            revert OracleFactory_InvalidToken(baseToken_);
        }

        // Validate quote token
        if (quoteToken_ == address(0)) {
            revert OracleFactory_InvalidToken(quoteToken_);
        }

        // Validate token pair
        if (baseToken_ == quoteToken_) {
            revert OracleFactory_InvalidTokenPair(baseToken_, quoteToken_);
        }

        // Get service-specific encoded data (includes validation, calculation, and encoding)
        bytes memory oracleData = _encodeOracleData(
            baseToken_,
            quoteToken_,
            maxAge_,
            customParams_
        );

        // Get oracle implementation
        address implementation = _getOracleImplementation();

        // Create clone with immutable args
        oracle = implementation.clone(oracleData);

        // Update storage
        _tokensToOracle[baseToken_][quoteToken_][maxAge_] = oracle;
        _oracles.push(oracle);
        isOracle[oracle] = true;
        _oracleToBaseToken[oracle] = baseToken_;
        _oracleToQuoteToken[oracle] = quoteToken_;
        _oracleToMaxAge[oracle] = maxAge_;

        // This will revert if the assets are not approved
        _cacheOraclePrices(oracle);

        bytes32 pairKey = _oraclePairKey(baseToken_, quoteToken_);

        _isOracleEnabled[oracle] = true;
        ++_oraclePairVariantCounts[pairKey];
        ++_enabledOraclePairVariantCounts[pairKey];

        // Emit events
        // Note: New oracles are enabled by default, so we emit OracleEnabled event
        emit OracleCreated(oracle, baseToken_, quoteToken_);
        emit OracleEnabled(oracle);

        // Return the oracle address
        return oracle;
    }

    /// @inheritdoc IOracleFactory
    /// @dev        Does not revert.
    function getOracle(
        address baseToken_,
        address quoteToken_,
        uint48 maxAge_
    ) external view override returns (address oracle) {
        oracle = _tokensToOracle[baseToken_][quoteToken_][maxAge_];
    }

    /// @inheritdoc IOracleFactory
    /// @dev        Does not revert.
    function getPriceCache() external view override returns (address) {
        return address(priceCache);
    }

    /// @inheritdoc IOracleFactory
    /// @dev        Does not revert.
    function getOracles() external view override returns (address[] memory) {
        return _oracles;
    }

    // ========== CREATION CONTROL ========== //

    /// @inheritdoc IOracleFactory
    /// @dev        Reverts if:
    ///             - The factory is disabled
    ///             - The caller is not admin or oracle manager
    ///             - Creation is already enabled
    function enableCreation()
        external
        override
        nonReentrant
        onlyPolicyActive
        onlyEnabled
        onlyOracleManagerOrAdminRole
    {
        if (isCreationEnabled) revert OracleFactory_CreationAlreadyEnabled();

        isCreationEnabled = true;
        emit CreationEnabled();
    }

    /// @inheritdoc IOracleFactory
    /// @dev        Reverts if:
    ///             - The factory is disabled
    ///             - The caller is not admin, oracle manager, or emergency
    ///             - Creation is already disabled
    function disableCreation()
        external
        override
        nonReentrant
        onlyPolicyActive
        onlyEnabled
        onlyOracleManagerOrAdminOrEmergencyRole
    {
        if (!isCreationEnabled) revert OracleFactory_CreationAlreadyDisabled();

        isCreationEnabled = false;
        emit CreationDisabled();
    }

    /// @inheritdoc IOracleFactory
    /// @dev        Reverts if:
    ///             - The factory is disabled
    ///             - The caller is not admin
    ///             - `policy_` is already the selected cache (UnchangedAddress)
    ///             - `policy_` is zero, not IPriceCache-compatible, or bound to a different Kernel
    function setPriceCache(
        address policy_
    ) external override nonReentrant onlyPolicyActive onlyEnabled onlyAdminRole {
        if (policy_ == address(priceCache)) revert OracleFactory_UnchangedAddress(policy_);
        // Intentionally does not check `IEnabler(policy_).isEnabled()`: this setter validates
        // compatibility/kernel only and allows admin-led cache policy rotations regardless of runtime state.
        _setPriceCache(policy_);
    }

    // ========== ORACLE STATE ========== //

    /// @inheritdoc IOracleFactory
    /// @dev        Refreshes the oracle pair cache if stale before marking the oracle enabled.
    ///
    /// @dev        Reverts if:
    ///             - The caller does not have the required role
    ///             - The contract is disabled
    ///             - The oracle is not created by the factory
    ///             - The oracle is already enabled
    function enableOracle(
        address oracle_
    ) external override nonReentrant onlyPolicyActive onlyEnabled onlyOracleManagerOrAdminRole {
        if (!isOracle[oracle_]) revert OracleFactory_InvalidOracle(oracle_);
        if (_isOracleEnabled[oracle_]) revert OracleFactory_OracleAlreadyEnabled(oracle_);

        _cachePriceIfNecessary(oracle_, _oracleToBaseToken[oracle_], _oracleToQuoteToken[oracle_]);

        _isOracleEnabled[oracle_] = true;
        ++_enabledOraclePairVariantCounts[
            _oraclePairKey(_oracleToBaseToken[oracle_], _oracleToQuoteToken[oracle_])
        ];
        emit OracleEnabled(oracle_);
    }

    /// @inheritdoc IOracleFactory
    /// @dev        Decrements the enabled variant count for the oracle pair so factory-level
    ///             re-enable skips the pair when no enabled variants remain.
    ///
    /// @dev        Reverts if:
    ///             - The caller does not have the required role
    ///             - The contract is disabled
    ///             - The oracle is not created by the factory
    ///             - The oracle is already disabled
    function disableOracle(
        address oracle_
    )
        external
        override
        nonReentrant
        onlyPolicyActive
        onlyEnabled
        onlyOracleManagerOrAdminOrEmergencyRole
    {
        if (!isOracle[oracle_]) revert OracleFactory_InvalidOracle(oracle_);
        if (!_isOracleEnabled[oracle_]) revert OracleFactory_OracleAlreadyDisabled(oracle_);

        _isOracleEnabled[oracle_] = false;
        --_enabledOraclePairVariantCounts[
            _oraclePairKey(_oracleToBaseToken[oracle_], _oracleToQuoteToken[oracle_])
        ];
        emit OracleDisabled(oracle_);
    }

    /// @inheritdoc IOracleFactory
    /// @dev        Reverts if:
    ///             - The policy is deactivated in Kernel
    ///
    ///             Determines if a given oracle is enabled, using the following logic:
    ///             - Factory must be enabled
    ///             - Oracle must be created by the factory
    ///             - Oracle must be enabled
    function isOracleEnabled(
        address oracle_
    ) external view override onlyPolicyActive returns (bool) {
        return
            isEnabled && // Factory enabled
            isOracle[oracle_] && // Oracle exists
            _isOracleEnabled[oracle_]; // Oracle enabled
    }

    /// @inheritdoc IOracleFactory
    /// @dev        Reverts if:
    ///             - The policy is deactivated in Kernel
    ///             - `oracle_` was not created by this factory
    function getOracleContext(
        address oracle_
    ) external view override onlyPolicyActive returns (bool enabled, address policy) {
        if (!isOracle[oracle_]) revert OracleFactory_InvalidOracle(oracle_);

        enabled = isEnabled && _isOracleEnabled[oracle_];
        policy = address(priceCache);
    }

    /// @inheritdoc IOracleFactory
    /// @dev        Reverts if:
    ///             - The policy is deactivated in Kernel
    ///             - The factory is disabled
    ///             - The caller is not a factory-created oracle
    ///             - The caller oracle is disabled
    ///             - `(baseToken_, quoteToken_)` does not match the caller oracle pair
    ///             - Underlying cache write fails
    function cachePrice(
        address baseToken_,
        address quoteToken_
    ) external override nonReentrant onlyPolicyActive onlyEnabled {
        _validateCachingCaller(msg.sender);
        _validateCachingPair(msg.sender, baseToken_, quoteToken_);
        priceCache.cachePrice(baseToken_, quoteToken_);
    }

    /// @inheritdoc IOracleFactory
    /// @dev        Reverts if:
    ///             - The policy is deactivated in Kernel
    ///             - The factory is disabled
    ///             - The caller is not a factory-created oracle
    ///             - The caller oracle is disabled
    ///             - `(baseToken_, quoteToken_)` does not match the caller oracle pair
    ///             - Underlying cache evaluation/write fails
    function cachePriceIfNecessary(
        address baseToken_,
        address quoteToken_
    ) external override nonReentrant onlyPolicyActive onlyEnabled {
        _validateCachingCaller(msg.sender);
        _validateCachingPair(msg.sender, baseToken_, quoteToken_);
        _cachePriceIfNecessary(msg.sender, baseToken_, quoteToken_);
    }

    /// @notice Caches prices for the configured oracle token pair
    ///
    /// @param  oracle_ The oracle whose base/quote tokens should be cached
    function _cacheOraclePrices(address oracle_) internal {
        address baseToken = _oracleToBaseToken[oracle_];
        address quoteToken = _oracleToQuoteToken[oracle_];

        priceCache.cachePrice(baseToken, quoteToken);
    }

    /// @notice Conditionally caches prices for the token pair based on direct pair staleness
    function _cachePriceIfNecessary(
        address oracle_,
        address baseToken_,
        address quoteToken_
    ) internal {
        uint48 configuredMaxAge = _oracleToMaxAge[oracle_];
        // Use the oracle's configured max age from factory storage.
        // This avoids any drift between caller-provided values and configured oracle policy.
        uint48 maxAge_ = configuredMaxAge;
        // The factory caller only needs the cache freshness side effect.
        // The external entry point holds nonReentrant across this call and subsequent state updates.
        // forge-lint: disable-next-line(reentrancy-no-eth,unused-return)
        priceCache.cachePriceIfNecessary(baseToken_, quoteToken_, maxAge_);
    }

    /// @inheritdoc PolicyEnabler
    /// @dev        `_enable` optionally re-caches caller-specified direct pairs from `enableData_`
    ///             before the factory-level `isEnabled` flag flips back to true. `enableData_` can
    ///             be empty for a no-op. Pairs with deployed variants are recached only when at
    ///             least one variant is currently enabled; disabled oracles validate and refresh
    ///             their own pair cache when individually re-enabled.
    ///
    ///             When `enableData_` is non-empty, it must encode:
    ///             `(address[] baseTokens, address[] quoteTokens)`.
    ///
    ///             Reverts if `enableData_` is non-empty and:
    ///             - `enableData_` cannot be decoded into `(address[] baseTokens, address[] quoteTokens)`
    ///             - The decoded base and quote token arrays have different lengths
    ///             - A requested pair has no deployed oracle variant for that exact ordering
    ///             - The price cache rejects a requested pair that has an enabled oracle variant
    function _enable(bytes calldata enableData_) internal virtual override {
        if (enableData_.length == 0) return;

        (address[] memory baseTokens, address[] memory quoteTokens) = abi.decode(
            enableData_,
            (address[], address[])
        );
        uint256 pairCount = baseTokens.length;
        if (pairCount != quoteTokens.length) {
            revert OracleFactory_InvalidEnableData(pairCount, quoteTokens.length);
        }

        for (uint256 i; i < pairCount; ) {
            address baseToken = baseTokens[i];
            address quoteToken = quoteTokens[i];
            bytes32 pairKey = _oraclePairKey(baseToken, quoteToken);

            if (!_hasOracleVariant(pairKey)) {
                // Every selected pair must be validated and recached; caller-sized batches revert atomically.
                // forge-lint: disable-next-line(require-revert-in-loop)
                revert OracleFactory_InvalidTokenPair(baseToken, quoteToken);
            }

            if (_hasEnabledOracleVariant(pairKey)) {
                // Every selected pair must be validated and recached; caller-sized batches revert atomically.
                // forge-lint: disable-next-line(calls-loop)
                priceCache.cachePrice(baseToken, quoteToken);
            }

            unchecked {
                ++i;
            }
        }
    }

    /// @notice Returns whether the factory has a deployed oracle for the provided pair.
    function _hasOracleVariant(bytes32 pairKey_) internal view returns (bool) {
        return _oraclePairVariantCounts[pairKey_] != 0;
    }

    /// @notice Returns whether the factory has an enabled oracle for the provided pair.
    function _hasEnabledOracleVariant(bytes32 pairKey_) internal view returns (bool) {
        return _enabledOraclePairVariantCounts[pairKey_] != 0;
    }

    /// @notice Returns the storage key for an ordered oracle base/quote pair.
    function _oraclePairKey(
        address baseToken_,
        address quoteToken_
    ) internal pure returns (bytes32) {
        /// forge-lint: disable-next-line(asm-keccak256)
        return keccak256(abi.encodePacked(baseToken_, quoteToken_));
    }

    function _setPriceCache(address policy_) internal {
        if (policy_ == address(0) || !_implementsIPriceCache(policy_))
            revert OracleFactory_InvalidPriceCache(policy_);
        PolicyDependency.requireSameKernel(policy_, address(kernel));
        priceCache = IPriceCache(policy_);
        emit PriceCacheSet(policy_);
    }

    function _implementsIPriceCache(address policy_) internal view returns (bool) {
        (bool success, bytes memory returnData) = SafeCall.safeStaticCall(
            policy_,
            gasleft(),
            _ABI_WORD_BYTES,
            abi.encodeCall(IERC165.supportsInterface, (type(IPriceCache).interfaceId))
        );

        return success && returnData.length == _ABI_WORD_BYTES && abi.decode(returnData, (bool));
    }

    function _validateCachingCaller(address caller_) internal view {
        if (!isOracle[caller_]) revert OracleFactory_InvalidOracle(caller_);
        if (!_isOracleEnabled[caller_]) revert OracleFactory_OracleDisabled(caller_);
    }

    function _validateCachingPair(
        address caller_,
        address baseToken_,
        address quoteToken_
    ) internal view {
        if (
            _oracleToBaseToken[caller_] != baseToken_ || _oracleToQuoteToken[caller_] != quoteToken_
        ) {
            revert OracleFactory_InvalidTokenPair(baseToken_, quoteToken_);
        }
    }

    // ========== ERC165 ========== //

    /// @notice Query if a contract implements an interface
    /// @dev    Does not revert.
    ///
    /// @param  interfaceId_    The interface identifier, as specified in ERC-165
    /// @return bool            True if the contract implements interfaceId_ and false otherwise
    function supportsInterface(bytes4 interfaceId_) public view virtual override returns (bool) {
        return
            interfaceId_ == type(IOracleFactory).interfaceId ||
            interfaceId_ == type(IERC165).interfaceId ||
            interfaceId_ == type(IVersioned).interfaceId ||
            super.supportsInterface(interfaceId_);
    }
}
/// forge-lint: disable-end(mixed-case-function,mixed-case-variable)
