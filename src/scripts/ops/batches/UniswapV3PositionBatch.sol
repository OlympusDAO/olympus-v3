// SPDX-License-Identifier: Unlicense
pragma solidity ^0.8.24;

// Interfaces
import {IERC20} from "@openzeppelin-5.7.0/token/ERC20/IERC20.sol";
import {IUniswapV3Factory} from "@uniswap-v3-core-1.0.1/interfaces/IUniswapV3Factory.sol";
import {IUniswapV3Pool} from "@uniswap-v3-core-1.0.1/interfaces/IUniswapV3Pool.sol";
import {IUniswapV3PoolActions} from "@uniswap-v3-core-1.0.1/interfaces/pool/IUniswapV3PoolActions.sol";
import {INonfungiblePositionManager} from "@uniswap-v3-periphery-1.4.2/interfaces/INonfungiblePositionManager.sol";
import {IPoolInitializer} from "@uniswap-v3-periphery-1.4.2/interfaces/IPoolInitializer.sol";

// Libraries
import {console2} from "@forge-std-1.16.2/console2.sol";
import {SafeCast} from "@openzeppelin-5.7.0/utils/math/SafeCast.sol";
import {SqrtPriceMath} from "@uniswap-v3-core-1.0.1/libraries/SqrtPriceMath.sol";
import {TickMath} from "@uniswap-v3-core-1.0.1/libraries/TickMath.sol";
import {LiquidityAmounts} from "@uniswap-v3-periphery-1.4.2/libraries/LiquidityAmounts.sol";
import {FullMath} from "src/libraries/FullMath.sol";

// Contracts
import {MultipleActionBatchScript} from "src/scripts/ops/lib/MultipleActionBatchScript.sol";

/// @notice Propose ordered Uniswap v3 position operations through the DAO Safe.
contract UniswapV3PositionBatch is MultipleActionBatchScript {
    using SafeCast for int256;
    using SafeCast for uint256;

    uint256 internal constant _BPS = 10_000;
    string private constant _ACTION_ARGS = ".functions[?(@.name == 'sendActions')].args";

    // Canonical pool init code hash from the Uniswap v3 SDK.
    bytes32 internal constant _POOL_INIT_CODE_HASH =
        0xe34f199b19b2b4f47f68442619d555527d244f78a3297ea89325f843f87b8b54;

    /// @notice Canonical Uniswap v3 pool identity.
    ///
    /// @param token0 Lower-address token
    /// @param token1 Higher-address token
    /// @param fee    Pool fee tier in hundredths of a basis point
    struct PoolKey {
        address token0;
        address token1;
        uint24 fee;
    }

    /// @notice Token spending caps and minimum accepted amounts for a liquidity addition.
    ///
    /// @param desired0 Maximum token0 spend in base units
    /// @param desired1 Maximum token1 spend in base units
    /// @param minimum0 Minimum token0 usage in base units
    /// @param minimum1 Minimum token1 usage in base units
    struct Amounts {
        uint256 desired0;
        uint256 desired1;
        uint256 minimum0;
        uint256 minimum1;
    }

    /// @notice Pool and tick range used for liquidity operations.
    ///
    /// @param key       Canonical pool key
    /// @param pool      Reviewed pool address
    /// @param tickLower Lower tick of the position
    /// @param tickUpper Upper tick of the position
    /// @param liquidity Current integer liquidity of the position
    struct Position {
        PoolKey key;
        address pool;
        int24 tickLower;
        int24 tickUpper;
        uint128 liquidity;
    }

    mapping(address pool => uint160 sqrtPriceX96) private _initialPrice;
    mapping(uint256 tokenId => uint128 liquidity) private _plannedWithdrawals;

    error DaoSafeRequired();
    error InvalidBatch();
    error UnknownOperation(string operation);
    error InvalidLiquidityTerms();
    error InvalidPosition(uint256 tokenId);
    error InvalidPool(address expected, address actual);
    error PoolNotCreated(address pool);
    error PoolNotInitialized(address pool);
    error PoolBalanceBelowMinimum(address pool, address token, uint256 balance, uint256 minimum);

    /// @inheritdoc MultipleActionBatchScript
    /// @dev        Requires the DAO Safe and validates the deadline for liquidity actions.
    function _buildActions() internal override {
        _buildBatch(false);
    }

    /// @notice Quote liquidity operations using the current fork state without proposing transactions.
    /// @dev    Reverts if the DAO Safe is not selected or any operation fails validation.
    ///
    /// @param useDaoMS_ Whether to select the DAO Safe
    /// @param argsFile_ Path to the ordered operations
    /// @param ledgerDerivationPath_ Ledger signer path (unused for proposals in quote mode)
    function quote(
        bool useDaoMS_,
        string calldata argsFile_,
        string calldata ledgerDerivationPath_
    ) external setUp(useDaoMS_, argsFile_, ledgerDerivationPath_) {
        if (!useDaoMS_) revert DaoSafeRequired();
        _buildBatch(true);
        console2.log("Quote complete");
    }

    /// @dev Build the fixed calldata and log its quotes. Only sendActions requires a fresh deadline.
    ///
    /// @param quoteOnly_ Whether to accept an unset or expired deadline for a quote
    function _buildBatch(bool quoteOnly_) private {
        if (!_isMultiSig || _owner != _envAddressNotZero("olympus.multisig.dao"))
            revert DaoSafeRequired();
        uint256 deadline;
        if (vm.keyExistsJson(_argsFile, string.concat(_ACTION_ARGS, ".deadline"))) {
            deadline = _uint(_ACTION_ARGS, ".deadline");
            if (!quoteOnly_ && deadline <= vm.getBlockTimestamp()) revert InvalidBatch();
        }
        if (quoteOnly_) deadline = vm.getBlockTimestamp();
        console2.log("Uniswap v3 quote block", block.number);
        if (!quoteOnly_ && deadline != 0) console2.log("Batch deadline", deadline);

        INonfungiblePositionManager manager = INonfungiblePositionManager(
            _envAddressNotZero("external.uniswap.UniswapV3NonfungiblePositionManager")
        );
        _appendActions(manager, IUniswapV3Factory(manager.factory()), deadline);
    }

    // These off-chain reads and validation errors build the reviewed list of Safe calls.
    // forge-lint: disable-start(calls-loop,require-revert-in-loop)
    /// @dev Decode named arguments in array order and append each operation.
    ///
    /// @param manager_  Uniswap v3 NFT position manager
    /// @param factory_  Uniswap v3 pool factory
    /// @param deadline_ Unix timestamp in seconds for liquidity actions
    function _appendActions(
        INonfungiblePositionManager manager_,
        IUniswapV3Factory factory_,
        uint256 deadline_
    ) private {
        NamedAction[] memory actions = abi.decode(
            _readActions("NamedAction(string action)"),
            (NamedAction[])
        );
        if (actions.length == 0) revert InvalidBatch();
        for (uint256 i; i < actions.length; ++i) {
            string memory args = string.concat(_ACTION_ARGS, ".actions[", vm.toString(i), "]");
            string memory operation = actions[i].action;
            bytes32 name = keccak256(bytes(operation));

            console2.log("Action", i + 1, operation);
            if (name == keccak256("createPool")) {
                _appendCreatePool(manager_, factory_, args);
            } else if (name == keccak256("assertPoolBalance")) {
                _assertPoolBalance(args);
            } else if (name == keccak256("increaseObservationCardinalityNext")) {
                _appendObservationCardinality(args);
            } else if (name == keccak256("mint")) {
                _appendMint(manager_, factory_, args, _requireDeadline(deadline_));
            } else if (name == keccak256("increaseLiquidity")) {
                _appendIncrease(manager_, factory_, args, _requireDeadline(deadline_));
            } else if (name == keccak256("decreaseLiquidity")) {
                _appendDecrease(manager_, factory_, args, _requireDeadline(deadline_));
            } else if (name == keccak256("collect")) {
                _appendCollect(manager_, factory_, args);
            } else {
                revert UnknownOperation(operation);
            }
        }
    }

    /// @dev Create and initialize the reviewed canonical pool if needed.
    ///
    /// @param manager_ Uniswap v3 NFT position manager
    /// @param factory_ Uniswap v3 pool factory
    /// @param args_    JSON path to the pool creation arguments
    function _appendCreatePool(
        INonfungiblePositionManager manager_,
        IUniswapV3Factory factory_,
        string memory args_
    ) private {
        PoolKey memory key = _readPoolKey(args_);
        address pool = _requirePool(factory_, key, args_, true);
        if (pool.code.length != 0) {
            // forge-lint: disable-next-line(unused-return)
            (uint160 sqrtPriceX96, , , , , , ) = IUniswapV3Pool(pool).slot0();
            if (sqrtPriceX96 != 0) {
                console2.log("Skipping initialized pool", pool);
                return;
            }
        }
        int24 tick = vm.parseJsonInt(_argsFile, string.concat(args_, ".initialTick")).toInt24();
        uint160 sqrtPriceX96 = TickMath.getSqrtRatioAtTick(tick);
        if (_initialPrice[pool] != 0) {
            if (_initialPrice[pool] != sqrtPriceX96) revert InvalidLiquidityTerms();
            console2.log("Skipping pool already planned for initialization", pool);
            return;
        }
        console2.log("  Creating pool", pool);
        console2.log("  Initial tick");
        console2.logInt(tick);
        addToBatch(
            address(manager_),
            abi.encodeCall(
                IPoolInitializer.createAndInitializePoolIfNecessary,
                (key.token0, key.token1, key.fee, sqrtPriceX96)
            )
        );
        _initialPrice[pool] = sqrtPriceX96;
    }

    /// @dev Verify pool initialization and check both token balances in base units.
    ///
    /// @param args_ JSON path to the pool and balance floors
    function _assertPoolBalance(string memory args_) private view {
        IUniswapV3Pool pool = IUniswapV3Pool(_address(args_, ".pool"));
        if (address(pool).code.length == 0) revert PoolNotCreated(address(pool));
        // forge-lint: disable-next-line(unused-return)
        (uint160 sqrtPriceX96, , , , , , ) = pool.slot0();
        if (sqrtPriceX96 == 0) revert PoolNotInitialized(address(pool));

        address token0 = _address(args_, ".token0");
        address token1 = _address(args_, ".token1");
        if (token0 != pool.token0() || token1 != pool.token1()) revert InvalidLiquidityTerms();

        console2.log("Checking balances for initialized pool", address(pool));
        _assertTokenBalance(address(pool), token0, _uint(args_, ".minimumBalance0"));
        _assertTokenBalance(address(pool), token1, _uint(args_, ".minimumBalance1"));
    }

    /// @dev Check a token's pool balance when building the proposal.
    ///
    /// @param pool_    Pool holding the token
    /// @param token_   Token to check
    /// @param minimum_ Minimum balance in token base units
    function _assertTokenBalance(address pool_, address token_, uint256 minimum_) private view {
        uint256 balance = IERC20(token_).balanceOf(pool_);
        console2.log("Pool token balance (token, balance, minimum)", token_, balance, minimum_);
        if (balance < minimum_) revert PoolBalanceBelowMinimum(pool_, token_, balance, minimum_);
    }

    /// @dev Append an observation target increase for a live pool or after its initialization.
    ///
    /// @param args_ JSON path to the pool and requested cardinality
    function _appendObservationCardinality(string memory args_) private {
        address pool = _address(args_, ".pool");
        uint16 cardinality = _uint(args_, ".cardinality").toUint16();
        if (cardinality == 0) revert InvalidLiquidityTerms();
        if (_initialPrice[pool] != 0) {
            console2.log(
                "Adding observation cardinality target after pool initialization (pool, target)",
                pool,
                cardinality
            );
        } else {
            if (pool.code.length == 0) revert PoolNotCreated(pool);
            // forge-lint: disable-next-line(unused-return)
            (uint160 sqrtPriceX96, , , , uint16 next, , ) = IUniswapV3Pool(pool).slot0();
            if (sqrtPriceX96 == 0) revert PoolNotInitialized(pool);
            if (next >= cardinality) {
                console2.log(
                    "Skipping observation cardinality increase (pool, current target, requested target)",
                    pool,
                    next,
                    cardinality
                );
                return;
            }
            console2.log(
                "Adding observation cardinality increase (pool, current target, requested target)",
                pool,
                next,
                cardinality
            );
        }
        addToBatch(
            pool,
            abi.encodeCall(IUniswapV3PoolActions.increaseObservationCardinalityNext, (cardinality))
        );
    }

    /// @dev Mint a position to the DAO Safe with bounded token spends.
    ///
    /// @param manager_  Uniswap v3 NFT position manager
    /// @param factory_  Uniswap v3 pool factory
    /// @param args_     JSON path to the mint arguments
    /// @param deadline_ Unix timestamp in seconds after which the mint reverts
    function _appendMint(
        INonfungiblePositionManager manager_,
        IUniswapV3Factory factory_,
        string memory args_,
        uint256 deadline_
    ) private {
        Position memory target;
        target.key = _readPoolKey(args_);
        target.pool = _requirePool(factory_, target.key, args_, true);
        target.tickLower = vm.parseJsonInt(_argsFile, string.concat(args_, ".tickLower")).toInt24();
        target.tickUpper = vm.parseJsonInt(_argsFile, string.concat(args_, ".tickUpper")).toInt24();
        int24 spacing = target.pool.code.length == 0
            ? factory_.feeAmountTickSpacing(target.key.fee)
            : IUniswapV3Pool(target.pool).tickSpacing();
        if (
            spacing <= 0 ||
            target.tickLower >= target.tickUpper ||
            target.tickLower % spacing != 0 ||
            target.tickUpper % spacing != 0
        ) revert InvalidLiquidityTerms();
        _logPosition(target);
        Amounts memory amounts = _readAmounts(args_, target);
        _logAmounts(target.key, amounts);
        INonfungiblePositionManager.MintParams memory position = INonfungiblePositionManager
            .MintParams({
                token0: target.key.token0,
                token1: target.key.token1,
                fee: target.key.fee,
                tickLower: target.tickLower,
                tickUpper: target.tickUpper,
                amount0Desired: amounts.desired0,
                amount1Desired: amounts.desired1,
                amount0Min: amounts.minimum0,
                amount1Min: amounts.minimum1,
                recipient: _owner,
                deadline: deadline_
            });
        _appendLiquidityCall(
            address(manager_),
            target.key,
            amounts,
            abi.encodeCall(manager_.mint, (position))
        );
    }

    /// @dev Increase liquidity on an existing DAO position with bounded token spends.
    ///
    /// @param manager_  Uniswap v3 NFT position manager
    /// @param factory_  Uniswap v3 pool factory
    /// @param args_     JSON path to the increase arguments
    /// @param deadline_ Unix timestamp in seconds after which the increase reverts
    function _appendIncrease(
        INonfungiblePositionManager manager_,
        IUniswapV3Factory factory_,
        string memory args_,
        uint256 deadline_
    ) private {
        uint256 tokenId = _uint(args_, ".tokenId");
        Position memory target = _readPosition(manager_, factory_, args_, tokenId);
        _logPosition(target);
        Amounts memory amounts = _readAmounts(args_, target);
        _logAmounts(target.key, amounts);
        INonfungiblePositionManager.IncreaseLiquidityParams
            memory position = INonfungiblePositionManager.IncreaseLiquidityParams({
                tokenId: tokenId,
                amount0Desired: amounts.desired0,
                amount1Desired: amounts.desired1,
                amount0Min: amounts.minimum0,
                amount1Min: amounts.minimum1,
                deadline: deadline_
            });
        _appendLiquidityCall(
            address(manager_),
            target.key,
            amounts,
            abi.encodeCall(manager_.increaseLiquidity, (position))
        );
    }

    /// @dev Encode a fixed withdrawal amount after checking the current position.
    ///
    /// @param manager_  Uniswap v3 NFT position manager
    /// @param factory_  Uniswap v3 pool factory
    /// @param args_     JSON path to the decrease arguments
    /// @param deadline_ Unix timestamp in seconds after which the decrease reverts
    function _appendDecrease(
        INonfungiblePositionManager manager_,
        IUniswapV3Factory factory_,
        string memory args_,
        uint256 deadline_
    ) private {
        uint256 tokenId = _uint(args_, ".tokenId");
        Position memory target = _readPosition(manager_, factory_, args_, tokenId);
        uint128 liquidity = _readLiquidity(args_, target.liquidity, false);
        uint128 remaining = target.liquidity - _plannedWithdrawals[tokenId];
        if (liquidity == 0 || liquidity > remaining) revert InvalidLiquidityTerms();
        _plannedWithdrawals[tokenId] += liquidity;
        _logPosition(target);
        console2.log("  Liquidity to withdraw", liquidity);
        console2.log("  Remaining liquidity after planned withdrawals", remaining - liquidity);
        (uint256 amount0, uint256 amount1) = _quoteAmounts(target, liquidity, false);
        (uint256 minimum0, uint256 minimum1) = _readMinimums(args_, amount0, amount1);
        console2.log("  Token0 principal (quote, minimum)", amount0, minimum0);
        console2.log("  Token1 principal (quote, minimum)", amount1, minimum1);
        addToBatch(
            address(manager_),
            abi.encodeCall(
                manager_.decreaseLiquidity,
                (
                    INonfungiblePositionManager.DecreaseLiquidityParams({
                        tokenId: tokenId,
                        liquidity: liquidity,
                        amount0Min: minimum0,
                        amount1Min: minimum1,
                        deadline: deadline_
                    })
                )
            )
        );
    }

    /// @dev Accept one absolute liquidity amount or a share in basis points, rounded down.
    ///
    /// @param args_       JSON path to the sizing arguments
    /// @param available_ Current position liquidity used as the percentage base
    /// @param increasing_ Whether liquidity is being added, allowing percentages above 100%
    /// @return uint128 Integer liquidity amount
    function _readLiquidity(
        string memory args_,
        uint128 available_,
        bool increasing_
    ) private view returns (uint128) {
        bool hasAmount = vm.keyExistsJson(_argsFile, string.concat(args_, ".liquidity"));
        bool hasPercent = vm.keyExistsJson(_argsFile, string.concat(args_, ".liquidityPercent"));
        if (hasAmount == hasPercent) revert InvalidLiquidityTerms();
        if (hasAmount) return _uint(args_, ".liquidity").toUint128();

        uint256 bps = _uint(args_, ".liquidityPercent");
        if (bps == 0 || (!increasing_ && bps > _BPS)) revert InvalidLiquidityTerms();
        console2.log("  Liquidity percentage (bps)", bps);
        // Uniswap liquidity is an integer; floor the percentage before casting to uint128.
        return FullMath.mulDiv(available_, bps, _BPS).toUint128();
    }

    /// @dev Collect all owed tokens to the DAO Safe.
    ///
    /// @param manager_ Uniswap v3 NFT position manager
    /// @param factory_ Uniswap v3 pool factory
    /// @param args_    JSON path to the collect arguments
    function _appendCollect(
        INonfungiblePositionManager manager_,
        IUniswapV3Factory factory_,
        string memory args_
    ) private {
        uint256 tokenId = _uint(args_, ".tokenId");
        Position memory target = _readPosition(manager_, factory_, args_, tokenId);
        _logPosition(target);
        console2.log("  Collect all owed tokens to Safe", _owner);
        INonfungiblePositionManager.CollectParams memory params = INonfungiblePositionManager
            .CollectParams({
                tokenId: tokenId,
                recipient: _owner,
                amount0Max: type(uint128).max,
                amount1Max: type(uint128).max
            });
        // Collect on a rollback snapshot to include fees accrued since the last NFT update.
        uint256 snapshot = vm.snapshotState();
        vm.prank(_owner);
        (uint256 owed0, uint256 owed1) = manager_.collect(params);
        if (!vm.revertToStateAndDelete(snapshot)) revert InvalidBatch();
        console2.log("  Already collectible before batch (token0, token1)", owed0, owed1);
        addToBatch(address(manager_), abi.encodeCall(manager_.collect, (params)));
    }

    /// @dev Read a pool key and enforce canonical Uniswap token order.
    ///
    /// @param args_ JSON path to the pool identifiers
    /// @return key_ Canonical pool key
    function _readPoolKey(string memory args_) private view returns (PoolKey memory key_) {
        key_.token0 = _address(args_, ".token0");
        key_.token1 = _address(args_, ".token1");
        key_.fee = _uint(args_, ".fee").toUint24();
        if (key_.token0 == address(0) || key_.token0 >= key_.token1) revert InvalidLiquidityTerms();
    }

    /// @dev Bind an existing NFT to DAO ownership and the reviewed pool.
    ///
    /// @param manager_ Uniswap v3 NFT position manager
    /// @param factory_ Uniswap v3 pool factory
    /// @param args_    JSON path containing the reviewed pool address
    /// @param tokenId_ NFT identifier
    /// @return position_ Verified position details
    function _readPosition(
        INonfungiblePositionManager manager_,
        IUniswapV3Factory factory_,
        string memory args_,
        uint256 tokenId_
    ) private view returns (Position memory position_) {
        if (manager_.ownerOf(tokenId_) != _owner) revert InvalidPosition(tokenId_);
        // The other return fields are unrelated to the NFT's pool and liquidity.
        // forge-lint: disable-start(unused-return)
        (
            ,
            ,
            position_.key.token0,
            position_.key.token1,
            position_.key.fee,
            position_.tickLower,
            position_.tickUpper,
            position_.liquidity,
            ,
            ,
            ,

        ) = manager_.positions(tokenId_);
        // forge-lint: disable-end(unused-return)
        position_.pool = _requirePool(factory_, position_.key, args_, false);
        console2.log("  Position NFT", tokenId_);
    }

    /// @dev Match the reviewed address against the factory or its deterministic address.
    ///
    /// @param factory_     Uniswap v3 pool factory
    /// @param key_         Canonical pool key
    /// @param args_        JSON path containing the reviewed pool address
    /// @param allowCreate_ Whether a not-yet-created pool is permitted
    /// @return pool_ Verified pool address
    function _requirePool(
        IUniswapV3Factory factory_,
        PoolKey memory key_,
        string memory args_,
        bool allowCreate_
    ) private view returns (address pool_) {
        pool_ = factory_.getPool(key_.token0, key_.token1, key_.fee);
        if (pool_ == address(0) && allowCreate_) {
            bytes32 salt = keccak256(abi.encode(key_.token0, key_.token1, key_.fee));
            // CREATE2 uses the low 160 bits of the deployment hash.
            bytes32 poolHash = keccak256(
                abi.encodePacked(hex"ff", address(factory_), salt, _POOL_INIT_CODE_HASH)
            );
            pool_ = address(uint160(uint256(poolHash)));
        }
        address expected = _address(args_, ".pool");
        if (expected == address(0) || expected != pool_) revert InvalidPool(expected, pool_);
    }

    /// @dev Use explicit token amounts or quote the desired liquidity change at the current tick.
    ///
    /// @param args_   JSON path to the sizing and minimum arguments
    /// @param target_ Position and pool to quote
    /// @return amounts_ Token caps and minima in base units
    function _readAmounts(
        string memory args_,
        Position memory target_
    ) private view returns (Amounts memory amounts_) {
        bool hasDesired0 = vm.keyExistsJson(_argsFile, string.concat(args_, ".amount0Desired"));
        bool hasDesired1 = vm.keyExistsJson(_argsFile, string.concat(args_, ".amount1Desired"));
        bool hasLiquidity = vm.keyExistsJson(_argsFile, string.concat(args_, ".liquidity")) ||
            vm.keyExistsJson(_argsFile, string.concat(args_, ".liquidityPercent"));
        if (hasDesired0 != hasDesired1 || hasDesired0 == hasLiquidity)
            revert InvalidLiquidityTerms();

        if (hasLiquidity) {
            uint128 liquidity = _readLiquidity(args_, target_.liquidity, true);
            if (liquidity == 0 || liquidity > type(uint128).max - target_.liquidity)
                revert InvalidLiquidityTerms();
            console2.log("  Target liquidity increase", liquidity);
            (amounts_.desired0, amounts_.desired1) = _quoteAmounts(target_, liquidity, true);
        } else {
            amounts_.desired0 = _uint(args_, ".amount0Desired");
            amounts_.desired1 = _uint(args_, ".amount1Desired");
        }

        // The NFT manager derives liquidity from the actual token caps at execution.
        uint128 quotedLiquidity = LiquidityAmounts.getLiquidityForAmounts(
            _sqrtPrice(target_.pool),
            TickMath.getSqrtRatioAtTick(target_.tickLower),
            TickMath.getSqrtRatioAtTick(target_.tickUpper),
            amounts_.desired0,
            amounts_.desired1
        );
        if (quotedLiquidity == 0 || quotedLiquidity > type(uint128).max - target_.liquidity)
            revert InvalidLiquidityTerms();
        console2.log("  Quoted liquidity increase", quotedLiquidity);
        (uint256 quoted0, uint256 quoted1) = _quoteAmounts(target_, quotedLiquidity, true);
        console2.log("  Quoted token use (token0, token1)", quoted0, quoted1);
        (amounts_.minimum0, amounts_.minimum1) = _readMinimums(args_, quoted0, quoted1);
        if (amounts_.minimum0 > amounts_.desired0 || amounts_.minimum1 > amounts_.desired1)
            revert InvalidLiquidityTerms();
    }

    /// @dev Convert integer liquidity and Q64.96 square-root prices to raw token units.
    /// @dev Round mint costs up and withdrawal proceeds down, matching the pool.
    ///
    /// @param target_    Position and pool to quote
    /// @param liquidity_ Integer liquidity amount
    /// @param roundUp_   Whether to round token amounts up
    /// @return amount0 Token0 amount in base units
    /// @return amount1 Token1 amount in base units
    function _quoteAmounts(
        Position memory target_,
        uint128 liquidity_,
        bool roundUp_
    ) private view returns (uint256 amount0, uint256 amount1) {
        uint160 current = _sqrtPrice(target_.pool);
        uint160 lower = TickMath.getSqrtRatioAtTick(target_.tickLower);
        uint160 upper = TickMath.getSqrtRatioAtTick(target_.tickUpper);
        if (current < upper) {
            amount0 = SqrtPriceMath.getAmount0Delta(
                current < lower ? lower : current,
                upper,
                liquidity_,
                roundUp_
            );
        }
        if (current > lower) {
            amount1 = SqrtPriceMath.getAmount1Delta(
                lower,
                current > upper ? upper : current,
                liquidity_,
                roundUp_
            );
        }
    }

    /// @dev Use the planned initialization price for pools initialized earlier in this batch.
    ///
    /// @param pool_ Pool to read
    /// @return sqrtPriceX96 Current or planned Q64.96 square-root price
    function _sqrtPrice(address pool_) private view returns (uint160 sqrtPriceX96) {
        sqrtPriceX96 = _initialPrice[pool_];
        if (sqrtPriceX96 != 0) return sqrtPriceX96;
        if (pool_.code.length == 0) revert PoolNotCreated(pool_);
        // forge-lint: disable-next-line(unused-return)
        (sqrtPriceX96, , , , , , ) = IUniswapV3Pool(pool_).slot0();
        if (sqrtPriceX96 == 0) revert PoolNotInitialized(pool_);
    }

    /// @dev Read both absolute minima or calculate floors from the quoted token base units.
    ///
    /// @param args_    JSON path to minimum amounts or slippage tolerance
    /// @param quoted0_ Quoted token0 amount in base units
    /// @param quoted1_ Quoted token1 amount in base units
    /// @return minimum0 Token0 minimum in base units
    /// @return minimum1 Token1 minimum in base units
    function _readMinimums(
        string memory args_,
        uint256 quoted0_,
        uint256 quoted1_
    ) private view returns (uint256 minimum0, uint256 minimum1) {
        bool hasMinimum0 = vm.keyExistsJson(_argsFile, string.concat(args_, ".amount0Min"));
        bool hasMinimum1 = vm.keyExistsJson(_argsFile, string.concat(args_, ".amount1Min"));
        bool hasSlippage = vm.keyExistsJson(_argsFile, string.concat(args_, ".slippageBps"));
        if (hasMinimum0 != hasMinimum1 || hasMinimum0 == hasSlippage)
            revert InvalidLiquidityTerms();
        if (hasSlippage) {
            uint256 bps = _uint(args_, ".slippageBps");
            if (bps >= _BPS) revert InvalidLiquidityTerms();
            // Token base units multiplied by the retained fraction; round down.
            minimum0 = FullMath.mulDiv(quoted0_, _BPS - bps, _BPS);
            minimum1 = FullMath.mulDiv(quoted1_, _BPS - bps, _BPS);
            console2.log("  Slippage tolerance (bps)", bps);
        } else {
            minimum0 = _uint(args_, ".amount0Min");
            minimum1 = _uint(args_, ".amount1Min");
        }
        if (minimum0 == 0 && minimum1 == 0) revert InvalidLiquidityTerms();
    }

    /// @dev Log the pool, NFT range and current liquidity used to build this quote.
    ///
    /// @param target_ Position to log
    function _logPosition(Position memory target_) private pure {
        console2.log("  Pool", target_.pool);
        console2.log("  Tick lower");
        console2.logInt(target_.tickLower);
        console2.log("  Tick upper");
        console2.logInt(target_.tickUpper);
        console2.log("  Current position liquidity", target_.liquidity);
    }

    /// @dev Log raw token caps and minima encoded in the Safe transaction.
    ///
    /// @param key_     Canonical pool key
    /// @param amounts_ Token caps and minima in base units
    function _logAmounts(PoolKey memory key_, Amounts memory amounts_) private view {
        console2.log(
            "  Token0 (address, desired, minimum)",
            key_.token0,
            amounts_.desired0,
            amounts_.minimum0
        );
        console2.log(
            "  Token1 (address, desired, minimum)",
            key_.token1,
            amounts_.desired1,
            amounts_.minimum1
        );
        console2.log(
            "  Safe token balances (token0, token1)",
            IERC20(key_.token0).balanceOf(_owner),
            IERC20(key_.token1).balanceOf(_owner)
        );
    }

    /// @dev Append the liquidity call between temporary approvals and their revocation.
    ///
    /// @param manager_ Position manager to approve and call
    /// @param key_     Canonical pool key
    /// @param amounts_ Token caps and minima in base units
    /// @param data_    Encoded liquidity call
    function _appendLiquidityCall(
        address manager_,
        PoolKey memory key_,
        Amounts memory amounts_,
        bytes memory data_
    ) private {
        _approve(key_.token0, manager_, amounts_.desired0);
        _approve(key_.token1, manager_, amounts_.desired1);
        console2.log("  Adding position manager liquidity call", manager_);
        addToBatch(manager_, data_);
        console2.log("  Revoking position manager allowances");
        _approve(key_.token0, manager_, 0);
        _approve(key_.token1, manager_, 0);
    }

    /// @dev Append an allowance change from the Safe.
    ///
    /// @param token_   Token to approve
    /// @param spender_ Address allowed to spend the tokens
    /// @param amount_  Allowance in token base units
    function _approve(address token_, address spender_, uint256 amount_) private {
        console2.log("  Set allowance (token, spender, amount)", token_, spender_, amount_);
        addToBatch(token_, abi.encodeCall(IERC20.approve, (spender_, amount_)));
    }

    /// @dev Require a nonzero deadline for a liquidity operation.
    ///
    /// @param deadline_ Validated Unix timestamp in seconds
    /// @return uint256 The validated deadline
    function _requireDeadline(uint256 deadline_) private pure returns (uint256) {
        if (deadline_ == 0) revert InvalidBatch();
        return deadline_;
    }

    /// @dev Decode an unsigned amount from an operation's arguments.
    ///
    /// @param args_  JSON path to the action
    /// @param field_ Relative JSON path to the unsigned field
    /// @return uint256 Decoded value
    function _uint(string memory args_, string memory field_) private view returns (uint256) {
        return vm.parseJsonUint(_argsFile, string.concat(args_, field_));
    }

    /// @dev Decode an address from an operation's arguments.
    ///
    /// @param args_  JSON path to the action
    /// @param field_ Relative JSON path to the address field
    /// @return address Resolved nonzero address
    function _address(string memory args_, string memory field_) private view returns (address) {
        return _resolveActionAddress(vm.parseJsonString(_argsFile, string.concat(args_, field_)));
    }
    // forge-lint: disable-end(calls-loop,require-revert-in-loop)
}
