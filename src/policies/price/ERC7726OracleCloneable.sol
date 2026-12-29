// SPDX-License-Identifier: AGPL-3.0-only
/// forge-lint: disable-start(mixed-case-function,mixed-case-variable)
pragma solidity ^0.8.15;

// Interfaces
import {IERC165} from "@openzeppelin-5.7.0/utils/introspection/IERC165.sol";
import {IPriceCache} from "src/interfaces/IPriceCache.sol";
import {IERC7726Oracle} from "src/policies/interfaces/price/IERC7726Oracle.sol";
import {IERC7726OracleFactory} from "src/policies/interfaces/price/IERC7726OracleFactory.sol";
import {IERC7726OraclePriceCache} from "src/policies/interfaces/price/IERC7726OraclePriceCache.sol";
import {IPriceOracle} from "src/policies/interfaces/price/IPriceOracle.sol";

// Libraries
import {SafeCast} from "@openzeppelin-5.7.0/utils/math/SafeCast.sol";
import {FullMath} from "src/libraries/FullMath.sol";
import {String} from "src/libraries/String.sol";

// Contracts
import {Clone} from "@clones-with-immutable-args-1.1.2/Clone.sol";

/// @title  ERC7726OracleCloneable
/// @author OlympusDAO
/// @notice Cloneable ERC7726 oracle that quotes any base/quote pair from cached pair snapshots
contract ERC7726OracleCloneable is IERC7726Oracle, IERC7726OraclePriceCache, Clone, IERC165 {
    using FullMath for uint256;

    uint256 internal constant _DECIMAL_BASE = 10;

    // ========== IMMUTABLE ARGS LAYOUT ========== //

    // 0x00: factory address (20 bytes)
    // 0x14: max age (8 bytes, stored as uint64)
    // 0x1C: name (32 bytes)

    /// @notice The factory address
    /// @dev    Does not revert.
    function factory() public pure returns (IERC7726OracleFactory) {
        return IERC7726OracleFactory(_getArgAddress(0x00));
    }

    /// @notice The maximum allowed age for cached prices
    /// @dev Reverts if:
    ///      - Malformed immutable data exceeds uint48.
    ///
    /// @dev Factory-created clones store a uint48 in the eight-byte slot.
    function maxAge() public pure override returns (uint48) {
        return SafeCast.toUint48(_getArgUint64(0x14));
    }

    /// @inheritdoc IPriceOracle
    /// @dev        Does not revert.
    function name() external pure override returns (string memory) {
        return String.bytes32ToString(bytes32(_getArgUint256(0x1C)));
    }

    /// @notice Returns the enabled price cache policy for this oracle.
    /// @dev Reverts if:
    ///      - The returned factory context is disabled (ERC7726Oracle_NotEnabled).
    ///      - The factory context lookup fails.
    ///
    /// @dev Reads oracle liveness and the configured cache through factory().getOracleContext(address(this)).
    ///      Assumes the factory returns a valid IPriceCache address.
    ///
    /// @return priceCache_ The enabled price cache policy for this oracle.
    function _getEnabledPriceCache() internal view returns (IPriceCache priceCache_) {
        (bool enabled, address priceCacheAddress) = factory().getOracleContext(address(this));
        if (!enabled) {
            revert ERC7726Oracle_NotEnabled();
        }

        priceCache_ = IPriceCache(priceCacheAddress);
    }

    /// @inheritdoc IPriceOracle
    /// @dev        Uses cached pair snapshots only.
    ///
    ///             Reverts if:
    ///             - The oracle is disabled in the factory or the factory is deactivated in Kernel
    ///             - The `IPriceCache.getCachedPrice()` call reverts because the cache policy is
    ///               deactivated in Kernel or the cache contract is disabled
    ///             - The base/quote pair is invalid for the configured cache policy
    ///             - The shared cached timestamp is stale
    ///             - Base/quote cached prices are zero
    ///             - The price cache cannot resolve amount decimals for either asset
    ///
    ///             If callers encounter a feed-state revert, they should cache prices then retry.
    ///             A caller can alternatively call `isStale()`, call `cachePrice()` (if the result is true), and then this function.
    function getQuote(
        uint256 inAmount,
        address base,
        address quote
    ) external view override returns (uint256 outAmount) {
        return _getQuoteInternal(inAmount, base, quote);
    }

    function _getQuoteInternal(
        uint256 inAmount_,
        address base_,
        address quote_
    ) internal view returns (uint256 outAmount_) {
        IPriceCache priceCache = _getEnabledPriceCache();
        IPriceCache.CachedPrice memory cachedPrice = priceCache.getCachedPrice(base_, quote_);
        uint48 pairTimestamp = cachedPrice.updatedAt;

        // Check for staleness
        uint48 maxAge_ = maxAge();
        if (
            cachedPrice.assetPriceUsd == 0 ||
            cachedPrice.quotePriceUsd == 0 ||
            _isStaleFromTimestamp(pairTimestamp, maxAge_)
        ) {
            revert ERC7726Oracle_Stale(pairTimestamp, _latestPermissibleTimestamp(maxAge_));
        }

        // Use powers of ten to convert between token decimal scales.
        uint256 quoteTokenScale = _DECIMAL_BASE ** priceCache.assetDecimals(quote_);
        uint256 baseTokenScale = _DECIMAL_BASE ** priceCache.assetDecimals(base_);

        outAmount_ = inAmount_.mulDiv(cachedPrice.assetPriceUsd, baseTokenScale).mulDiv(
            quoteTokenScale,
            cachedPrice.quotePriceUsd
        );
    }

    /// @inheritdoc IPriceOracle
    /// @dev        Returns symmetric bid/ask using the same quote value.
    ///             Reverts if:
    ///             - The oracle is disabled in the factory or the factory is deactivated in Kernel
    ///             - The cache policy is deactivated in Kernel or the cache contract is disabled
    ///             - The base/quote pair is invalid for the configured cache policy
    ///             - The shared cached timestamp is stale
    ///             - Base/quote cached prices are zero
    ///             - The price cache cannot resolve amount decimals for either asset
    function getQuotes(
        uint256 inAmount,
        address base,
        address quote
    ) external view override returns (uint256 bidOutAmount, uint256 askOutAmount) {
        uint256 outAmount = _getQuoteInternal(inAmount, base, quote);
        return (outAmount, outAmount);
    }

    /// @inheritdoc IERC7726OraclePriceCache
    /// @dev        Reverts if:
    ///             - The factory is disabled
    ///             - This contract is not a deployed oracle from the factory
    ///             - This contract is not enabled in the factory
    ///             - The active price cache rejects the pair
    function cachePrice(address base_, address quote_) external override {
        factory().cachePrice(base_, quote_);
    }

    /// @inheritdoc IERC7726OraclePriceCache
    /// @dev        Reverts if:
    ///             - The factory is disabled
    ///             - This contract is not a deployed oracle from the factory
    ///             - This contract is not enabled in the factory
    ///             - The active price cache rejects the pair
    ///             - The active price cache reverts while evaluating staleness or caching
    function cachePriceIfNecessary(address base_, address quote_) external override {
        factory().cachePriceIfNecessary(base_, quote_);
    }

    function _isStaleFromTimestamp(uint48 timestamp_, uint48 maxAge_) internal view returns (bool) {
        if (timestamp_ == 0) return true;
        unchecked {
            // Chain time defines this maturity/freshness boundary; its equality behavior is intentional.
            // forge-lint: disable-next-line(block-timestamp)
            return block.timestamp > uint256(timestamp_) + uint256(maxAge_);
        }
    }

    /// @notice Computes the oldest timestamp that is still permissible for freshness checks.
    /// @dev    Returns 0 when `block.timestamp <= maxAge_`; otherwise returns
    ///         `block.timestamp - uint256(maxAge_)`.
    /// @dev    Does not revert.
    /// @dev    A zero return value means every non-zero timestamp is permissible at the current
    ///         block timestamp. Callers can use this value in stale revert payloads to report the
    ///         lower freshness bound without implying that timestamp 0 is valid cached data.
    ///
    /// @param maxAge_             Maximum acceptable age, in seconds.
    /// @return latestPermissible_ Oldest acceptable timestamp, or 0 if no positive lower bound exists.
    function _latestPermissibleTimestamp(uint48 maxAge_) internal view returns (uint256) {
        // Chain time defines this maturity/freshness boundary; its equality behavior is intentional.
        // forge-lint: disable-next-line(block-timestamp)
        if (block.timestamp <= uint256(maxAge_)) return 0;
        unchecked {
            return block.timestamp - uint256(maxAge_);
        }
    }

    /// @inheritdoc IERC7726Oracle
    /// @dev        Reverts if:
    ///             - The oracle is disabled in the factory or the factory is deactivated in Kernel
    ///             - The `IPriceCache.isStale()` call reverts because the cache policy is
    ///               deactivated in Kernel or the cache contract is disabled
    ///             - The active cache policy rejects `(base, quote)`
    function isStale(address base, address quote) external view override returns (bool) {
        return _getEnabledPriceCache().isStale(base, quote, maxAge());
    }

    /// @inheritdoc IERC7726Oracle
    /// @dev        Returns 0 if the pair price has not been cached.
    ///             Reverts if:
    ///             - The oracle is disabled in the factory or the factory is deactivated in Kernel
    ///             - The cache policy is deactivated in Kernel or the cache contract is disabled
    ///             - The active cache policy rejects `(base, quote)`
    function timestamp(address base, address quote) external view override returns (uint48) {
        IPriceCache.CachedPrice memory cachedPrice = _getEnabledPriceCache().getCachedPrice(
            base,
            quote
        );
        return cachedPrice.updatedAt;
    }

    /// @inheritdoc IERC165
    function supportsInterface(bytes4 interfaceId_) public pure override returns (bool) {
        return
            interfaceId_ == type(IPriceOracle).interfaceId ||
            interfaceId_ == type(IERC7726Oracle).interfaceId ||
            interfaceId_ == type(IERC7726OraclePriceCache).interfaceId ||
            interfaceId_ == type(IERC165).interfaceId;
    }
}
/// forge-lint: disable-end(mixed-case-function,mixed-case-variable)
