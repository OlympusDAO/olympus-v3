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
import {TickMath} from "@uniswap-v3-core-1.0.1/libraries/TickMath.sol";

// Contracts
import {BatchScriptV2} from "src/scripts/ops/lib/BatchScriptV2.sol";

/// @notice Propose ordered Uniswap v3 position operations through the DAO Safe.
contract UniswapV3PositionBatch is BatchScriptV2 {
    using SafeCast for int256;
    using SafeCast for uint256;

    uint256 internal constant _BPS = 10_000;

    // Canonical pool init code hash from the Uniswap v3 SDK.
    bytes32 internal constant _POOL_INIT_CODE_HASH =
        0xe34f199b19b2b4f47f68442619d555527d244f78a3297ea89325f843f87b8b54;

    struct PoolKey {
        address token0;
        address token1;
        uint24 fee;
    }

    struct Amounts {
        uint256 desired0;
        uint256 desired1;
        uint256 minimum0;
        uint256 minimum1;
    }

    mapping(address pool => bool initializes) private _initializesPool;

    error DaoSafeRequired();
    error InvalidBatch();
    error UnknownOperation(string operation);
    error InvalidLiquidityTerms();
    error InvalidPosition(uint256 tokenId);
    error InvalidPool(address expected, address actual);
    error PoolNotCreated(address pool);
    error PoolNotInitialized(address pool);
    error PoolBalanceBelowMinimum(address pool, address token, uint256 balance, uint256 minimum);

    /// @notice Propose the reviewed operations in one atomic DAO Safe batch.
    /// @dev Reverts on an empty batch, an expired deadline or an invalid operation.
    ///      Mint, add-liquidity and remove-liquidity operations require a deadline.
    /// @param useDaoMS_ Whether to select the DAO Safe
    /// @param argsFile_ Path to the ordered operations and any deadline
    /// @param ledgerDerivationPath_ Ledger signer path
    function configure(
        bool useDaoMS_,
        string calldata argsFile_,
        string calldata ledgerDerivationPath_
    ) external setUp(useDaoMS_, argsFile_, ledgerDerivationPath_) {
        if (!useDaoMS_ || !_isMultiSig) revert DaoSafeRequired();
        if (!vm.keyExistsJson(_argsFile, ".steps[0]")) revert InvalidBatch();
        uint256 deadline;
        if (vm.keyExistsJson(_argsFile, ".deadline")) {
            deadline = _uint("", ".deadline");
            if (deadline <= vm.getBlockTimestamp()) revert InvalidBatch();
        }

        INonfungiblePositionManager manager = INonfungiblePositionManager(
            _envAddressNotZero("external.uniswap.UniswapV3NonfungiblePositionManager")
        );
        _appendSteps(manager, IUniswapV3Factory(manager.factory()), deadline);
        proposeBatch();
    }

    // These off-chain reads and validation errors build the reviewed list of Safe calls.
    // forge-lint: disable-start(calls-loop,require-revert-in-loop)
    /// @dev Decode named arguments in array order and append each operation.
    function _appendSteps(
        INonfungiblePositionManager manager_,
        IUniswapV3Factory factory_,
        uint256 deadline_
    ) private {
        for (uint256 i; ; ++i) {
            string memory step = string.concat(".steps[", vm.toString(i), "]");
            if (!vm.keyExistsJson(_argsFile, step)) break;
            string memory operation = vm.parseJsonString(
                _argsFile,
                string.concat(step, ".function")
            );
            string memory args = string.concat(step, ".args");
            bytes32 name = keccak256(bytes(operation));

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
        addToBatch(
            address(manager_),
            abi.encodeCall(
                IPoolInitializer.createAndInitializePoolIfNecessary,
                (key.token0, key.token1, key.fee, TickMath.getSqrtRatioAtTick(tick))
            )
        );
        _initializesPool[pool] = true;
    }

    /// @dev Verify pool initialization and check both token balances in base units.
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
    function _assertTokenBalance(address pool_, address token_, uint256 minimum_) private view {
        uint256 balance = IERC20(token_).balanceOf(pool_);
        if (balance < minimum_) revert PoolBalanceBelowMinimum(pool_, token_, balance, minimum_);
        console2.log("Pool token balance (token, balance, minimum)", token_, balance, minimum_);
    }

    /// @dev Append an observation target increase for a live pool or after its initialization.
    function _appendObservationCardinality(string memory args_) private {
        address pool = _address(args_, ".pool");
        uint16 cardinality = _uint(args_, ".cardinality").toUint16();
        if (cardinality == 0) revert InvalidLiquidityTerms();
        if (_initializesPool[pool]) {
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
    function _appendMint(
        INonfungiblePositionManager manager_,
        IUniswapV3Factory factory_,
        string memory args_,
        uint256 deadline_
    ) private {
        PoolKey memory key = _readPoolKey(args_);
        _requirePool(factory_, key, args_, true);
        Amounts memory amounts = _readAmounts(args_);
        int24 lower = vm.parseJsonInt(_argsFile, string.concat(args_, ".tickLower")).toInt24();
        int24 upper = vm.parseJsonInt(_argsFile, string.concat(args_, ".tickUpper")).toInt24();
        if (lower >= upper) revert InvalidLiquidityTerms();
        INonfungiblePositionManager.MintParams memory position = INonfungiblePositionManager
            .MintParams({
                token0: key.token0,
                token1: key.token1,
                fee: key.fee,
                tickLower: lower,
                tickUpper: upper,
                amount0Desired: amounts.desired0,
                amount1Desired: amounts.desired1,
                amount0Min: amounts.minimum0,
                amount1Min: amounts.minimum1,
                recipient: _owner,
                deadline: deadline_
            });
        _appendLiquidityCall(
            address(manager_),
            key,
            amounts,
            abi.encodeCall(manager_.mint, (position))
        );
    }

    /// @dev Increase liquidity on an existing DAO position with bounded token spends.
    function _appendIncrease(
        INonfungiblePositionManager manager_,
        IUniswapV3Factory factory_,
        string memory args_,
        uint256 deadline_
    ) private {
        uint256 tokenId = _uint(args_, ".tokenId");
        (PoolKey memory key, ) = _readPosition(manager_, factory_, args_, tokenId);
        Amounts memory amounts = _readAmounts(args_);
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
            key,
            amounts,
            abi.encodeCall(manager_.increaseLiquidity, (position))
        );
    }

    /// @dev Encode a fixed withdrawal amount after checking the current position.
    function _appendDecrease(
        INonfungiblePositionManager manager_,
        IUniswapV3Factory factory_,
        string memory args_,
        uint256 deadline_
    ) private {
        uint256 tokenId = _uint(args_, ".tokenId");
        (, uint128 available) = _readPosition(manager_, factory_, args_, tokenId);
        uint128 liquidity = _readLiquidityToWithdraw(args_, available);
        uint256 minimum0 = _uint(args_, ".amount0Min");
        uint256 minimum1 = _uint(args_, ".amount1Min");
        if (liquidity == 0 || liquidity > available || (minimum0 == 0 && minimum1 == 0))
            revert InvalidLiquidityTerms();
        console2.log("Withdrawing liquidity from NFT", tokenId);
        console2.log("Uniswap liquidity to withdraw", liquidity);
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

    /// @dev Accept one absolute amount or a share in basis points. Round the share down.
    function _readLiquidityToWithdraw(
        string memory args_,
        uint128 available_
    ) private view returns (uint128) {
        bool hasAmount = vm.keyExistsJson(_argsFile, string.concat(args_, ".liquidity"));
        bool hasPercent = vm.keyExistsJson(_argsFile, string.concat(args_, ".liquidityPercent"));
        if (hasAmount == hasPercent) revert InvalidLiquidityTerms();
        if (hasAmount) return _uint(args_, ".liquidity").toUint128();

        uint256 bps = _uint(args_, ".liquidityPercent");
        if (bps == 0 || bps > _BPS) revert InvalidLiquidityTerms();

        // Uniswap liquidity uses integer units. The product fits in uint256 for any uint128 liquidity.
        return ((uint256(available_) * bps) / _BPS).toUint128();
    }

    /// @dev Collect all owed tokens to the DAO Safe.
    function _appendCollect(
        INonfungiblePositionManager manager_,
        IUniswapV3Factory factory_,
        string memory args_
    ) private {
        uint256 tokenId = _uint(args_, ".tokenId");
        _readPosition(manager_, factory_, args_, tokenId);
        addToBatch(
            address(manager_),
            abi.encodeCall(
                manager_.collect,
                (
                    INonfungiblePositionManager.CollectParams({
                        tokenId: tokenId,
                        recipient: _owner,
                        amount0Max: type(uint128).max,
                        amount1Max: type(uint128).max
                    })
                )
            )
        );
    }

    /// @dev Read a pool key and enforce canonical Uniswap token order.
    function _readPoolKey(string memory args_) private view returns (PoolKey memory key_) {
        key_.token0 = _address(args_, ".token0");
        key_.token1 = _address(args_, ".token1");
        key_.fee = _uint(args_, ".fee").toUint24();
        if (key_.token0 == address(0) || key_.token0 >= key_.token1) revert InvalidLiquidityTerms();
    }

    /// @dev Bind an existing NFT to DAO ownership and the reviewed pool.
    function _readPosition(
        INonfungiblePositionManager manager_,
        IUniswapV3Factory factory_,
        string memory args_,
        uint256 tokenId_
    ) private view returns (PoolKey memory key_, uint128 liquidity_) {
        if (manager_.ownerOf(tokenId_) != _owner) revert InvalidPosition(tokenId_);
        // The other return fields are unrelated to the NFT's pool and liquidity.
        // forge-lint: disable-start(unused-return)
        (, , key_.token0, key_.token1, key_.fee, , , liquidity_, , , , ) = manager_.positions(
            tokenId_
        );
        // forge-lint: disable-end(unused-return)
        _requirePool(factory_, key_, args_, false);
    }

    /// @dev Match the reviewed address against the factory or its deterministic address.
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

    /// @dev Read maximum spends and minimum use in token base units.
    function _readAmounts(string memory args_) private view returns (Amounts memory amounts_) {
        amounts_.desired0 = _uint(args_, ".amount0Desired");
        amounts_.desired1 = _uint(args_, ".amount1Desired");
        amounts_.minimum0 = _uint(args_, ".amount0Min");
        amounts_.minimum1 = _uint(args_, ".amount1Min");
        if (
            (amounts_.minimum0 == 0 && amounts_.minimum1 == 0) ||
            amounts_.minimum0 > amounts_.desired0 ||
            amounts_.minimum1 > amounts_.desired1
        ) revert InvalidLiquidityTerms();
    }

    /// @dev Append the liquidity call between temporary allowances and restoration.
    function _appendLiquidityCall(
        address manager_,
        PoolKey memory key_,
        Amounts memory amounts_,
        bytes memory data_
    ) private {
        uint256 previous0 = IERC20(key_.token0).allowance(_owner, manager_);
        uint256 previous1 = IERC20(key_.token1).allowance(_owner, manager_);
        _approve(key_.token0, manager_, amounts_.desired0);
        _approve(key_.token1, manager_, amounts_.desired1);
        addToBatch(manager_, data_);
        _approve(key_.token0, manager_, previous0);
        _approve(key_.token1, manager_, previous1);
    }

    /// @dev Append an allowance change from the Safe.
    function _approve(address token_, address spender_, uint256 amount_) private {
        addToBatch(token_, abi.encodeCall(IERC20.approve, (spender_, amount_)));
    }

    /// @dev Require the deadline validated by configure for a liquidity operation.
    function _requireDeadline(uint256 deadline_) private pure returns (uint256) {
        if (deadline_ == 0) revert InvalidBatch();
        return deadline_;
    }

    /// @dev Decode an unsigned amount from an operation's arguments.
    function _uint(string memory args_, string memory field_) private view returns (uint256) {
        return vm.parseJsonUint(_argsFile, string.concat(args_, field_));
    }

    /// @dev Decode an address from an operation's arguments.
    function _address(string memory args_, string memory field_) private view returns (address) {
        return vm.parseJsonAddress(_argsFile, string.concat(args_, field_));
    }
    // forge-lint: disable-end(calls-loop,require-revert-in-loop)
}
