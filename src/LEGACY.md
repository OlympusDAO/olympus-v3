<!-- SPDX-FileCopyrightText: Olympus Association -->
<!-- SPDX-License-Identifier: Unlicense -->

# Legacy compiler pragmas

Every file listed below declared an exact `pragma solidity 0.8.15` (or `=0.8.15`) until commit `623777ebbdaf3ae66c32cc964efcc373fe04a6a1` relaxed it to `>=0.8.15` and pinned the whole project to one compiler through `solc_version` in `foundry.toml`.

The list is a historical record. Contracts deployed before that commit were built with 0.8.15, and their on-chain bytecode is no longer reproducible from the current sources, so this file is what ties a deployment to the compiler it was verified with. Nothing reads the list at build time and it is not expected to grow: new code uses the pinned compiler.

The paths below are the historical paths. See the [source archive](deprecated/README.md) for
retired code moved since then.

```text
src/external/ClaimTransfer.sol
src/external/governance/abstracts/GovernorBravoStorage.sol
src/external/governance/GovernorBravoDelegate.sol
src/external/governance/GovernorBravoDelegator.sol
src/external/governance/interfaces/IGovernorBravoEvents.sol
src/external/governance/lib/ContractUtils.sol
src/external/governance/Timelock.sol
src/interfaces/IEasyAuction.sol
src/modules/BLREG/BLREG.v1.sol
src/modules/BLREG/OlympusBoostedLiquidityRegistry.sol
src/modules/DLGTE/DLGTE.v1.sol
src/modules/DLGTE/OlympusGovDelegation.sol
src/modules/INSTR/INSTR.v1.sol
src/modules/INSTR/OlympusInstructions.sol
src/modules/RANGE/RANGE.v1.sol
src/modules/RGSTY/OlympusContractRegistry.sol
src/modules/RGSTY/RGSTY.v1.sol
src/modules/VOTES/OlympusVotes.sol
src/modules/VOTES/VOTES.v1.sol
src/policies/BondCallback.sol
src/policies/BondManager.sol
src/policies/BoostedLiquidity/BLVaultLido.sol
src/policies/BoostedLiquidity/BLVaultLusd.sol
src/policies/BoostedLiquidity/BLVaultManagerLido.sol
src/policies/BoostedLiquidity/BLVaultManagerLusd.sol
src/policies/ContractRegistryAdmin.sol
src/policies/CrossChainBridge.sol
src/policies/Distributor/Distributor.sol
src/policies/Emergency.sol
src/policies/LegacyBurner.sol
src/policies/Minter.sol
src/policies/Operator.sol
src/policies/Parthenon.sol
src/policies/pOLY.sol
src/policies/ReserveMigrator.sol
src/policies/TreasuryCustodian.sol
src/policies/VohmVault.sol
src/scripts/deploy/DeployUsdsMocks.sol
src/scripts/deploy/DeployV2.sol
src/scripts/deploy/GovernanceDeploy.sol
src/scripts/deploy/L2Deploy.s.sol
src/scripts/deploy/LegacyBurnerDeps.s.sol
src/scripts/ops/batches/ContractRegistryInstall.sol
src/scripts/ops/batches/CoolerV2Periphery.sol
src/scripts/ops/batches/CoolerV2.sol
src/scripts/ops/batches/CoolerV2Tweaks.sol
src/scripts/ops/batches/L2TreasuryEmergencyInstall.sol
src/scripts/ops/batches/LoanConsolidatorInstall.sol
src/scripts/ops/batches/OCGPermissions.sol
src/scripts/ops/batches/PullRolesAdmin.sol
src/scripts/ops/batches/TrustBerachainBridge.sol
src/scripts/ops/batches/USDSMigration.sol
src/scripts/ops/batches/YieldRepoInstall.sol
src/scripts/ops/Bridge.s.sol
src/scripts/ops/ClaimTransfer.s.sol
src/scripts/ops/Kernel.s.sol
src/scripts/ops/LoanConsolidator.s.sol
src/scripts/ops/Minter.s.sol
src/scripts/ops/ReplaceStaking.s.sol
src/scripts/ops/Roles.s.sol
src/scripts/ops/SetCoolerTreasuryBorrower.s.sol
src/scripts/ops/StakeOhm.s.sol
src/scripts/WithLayerZeroConstants.sol
src/test/external/ClaimTransfer.t.sol
src/test/external/cooler/DelegateEscrowFactory.t.sol
src/test/external/governance/GovernorBravoDelegate.t.sol
src/test/Kernel.t.sol
src/test/libraries/ComputeAddress.sol
src/test/libraries/UniswapV3/Oracle.t.sol
src/test/lib/UniswapV3/SwapRouter.sol
src/test/mocks/Faucet.sol
src/test/mocks/KernelTestMocks.sol
src/test/mocks/MockAggregator.sol
src/test/mocks/MockBalancerPool.sol
src/test/mocks/MockBalancerVault.sol
src/test/mocks/MockContractRegistryPolicy.sol
src/test/mocks/MockEasyAuction.sol
src/test/mocks/MockFixedExpirySDA.sol
src/test/mocks/MockFixedExpiryTeller.sol
src/test/mocks/MockGenesisClaim.sol
src/test/mocks/MockInvalidModule.sol
src/test/mocks/MockModuleWriter.sol
src/test/mocks/MockOperator.sol
src/test/mocks/MockStakingForZD.sol
src/test/mocks/MockUniswapV2Pool.sol
src/test/mocks/MockUniV2Pair.sol
src/test/mocks/MockUniV3Pair.sol
src/test/mocks/MockValidModule.sol
src/test/mocks/MockValidUpgradedModule.sol
src/test/mocks/OlympusMocks.sol
src/test/modules/BLREG.t.sol
src/test/modules/CHREG.t.sol
src/test/modules/DLGTE.t.sol
src/test/modules/MINTR.t.sol
src/test/modules/RGSTY.t.sol
src/test/modules/ROLES.t.sol
src/test/modules/TRSRY.t.sol
src/test/periphery/CoolerComposites.t.sol
src/test/policies/BondManager.t.sol
src/test/policies/BoostedLiquidity/BLVaultLidoFork.t.sol
src/test/policies/BoostedLiquidity/BLVaultLidoMocks.t.sol
src/test/policies/BoostedLiquidity/BLVaultLusdFork.t.sol
src/test/policies/BoostedLiquidity/BLVaultLusdMocks.t.sol
src/test/policies/BoostedLiquidity/BLVaultManagerLidoFork.t.sol
src/test/policies/BoostedLiquidity/BLVaultManagerLidoMocks.t.sol
src/test/policies/BoostedLiquidity/BLVaultManagerLusdFork.t.sol
src/test/policies/BoostedLiquidity/BLVaultManagerLusdMocks.t.sol
src/test/policies/ContractRegistryAdmin.t.sol
src/test/policies/Distributor.t.sol
src/test/policies/LegacyBurner.t.sol
src/test/policies/pOLY.t.sol
```

## Deleted since

Removed in commit `d81a2e597c59a92ee47e1a5f4e4ac259f93862ce` as test helpers that nothing referenced:

```text
src/test/lib/UniswapV3/SwapRouter.sol
src/test/libraries/ComputeAddress.sol
src/test/mocks/Faucet.sol
```
