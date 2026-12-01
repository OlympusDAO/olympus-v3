<!-- SPDX-FileCopyrightText: Olympus Association -->
<!-- SPDX-License-Identifier: Unlicense -->

# Burner Loans lifecycle after governance

The actual OCG proposal runs in the shared mainnet fixture before each case. These tests exercise
real vault custody, deposits, borrowing, extension, repayment, withdrawal, default/liquidation,
inventory funding and yield distribution with the unmodified OCG launch configuration. OHM uses 9 decimals;
collateral assets use 18 decimals. External feed timestamps are adapted across governance.

| ID | Initial state / caller | Execution and authoritative effects | Test |
| --- | --- | --- | --- |
| BLPF-P03 | Launched USDe market; borrower | Deposit, borrow, extend, partial and full repay, and withdraw underlying USDe. Verify previews, token deltas and FLOAN/Core/Inventory/custody liabilities. | Covered: [test][test_givenLaunchedUsde_whenBorrowerServicesLoan] |
| BLPF-P13 | Mainnet block 26,504,282; real vault cooldown is zero; borrower | Deposit USDe into real sUSDe custody and withdraw the credited collateral immediately; check the actual USDe received and clear custody liabilities | Covered: [test][test_givenZeroCooldown_whenBorrowerDepositsAndWithdrawsUsde] |
| BLPF-P04 | Empty inventory; DAO provider authorized by OCG | Provider supplies OHM, borrower uses idle liquidity plus minted shortfall; repay restores provider claim and burns only minted excess | Covered: [test][test_givenProviderSuppliedOhm_whenBorrowerUsesMintedShortfall] |
| BLPF-P05 | Expired USDe debt; keeper | Liquidate the position; actual output-token allocations reach keeper and Treasury, principal and custody liabilities close | Covered: [test][test_givenExpiredLoan_whenKeeperLiquidates] |
| BLPF-P06 | Real vault deposits; Heart | Zero-yield and controlled positive-yield task runs preserve liabilities and route actual output through RevenueDistributor to Treasury; full Heart beat retains prior tasks/order | Covered: [test][test_givenVaultYield_whenHeartTasksRun] |
| BLPF-P08 | Expired USDe debt; Heart calls LiquidatorTask | Actual task defaults the position, clears Inventory principal and routes collateral to Treasury without a keeper reward | Covered: [test][test_givenExpiredPosition_whenHeartLiquidatorTaskRuns] |
| BLPF-P09 | Empty OHM/USDe cache; PriceCacherTask added at the front of Heart in the fork; 2,500,000 task gas and 1,200,000 gas per pair | The pair advances from round zero to one and Heart finishes the beat | Covered: [test][test_givenLaunchedMarket_whenPriceCacherRunsInHeart_thenRefreshesPair] |
| BLPF-T02 | OHM/USDe pair; 1,000,000 task gas and 400,000 gas per pair | The task emits `PairCacheFailed` with a zero selector. The cache round stays at zero and Heart finishes the beat | Covered: [test][test_whenPairGasIsTooLow_thenHeartCompletesWithoutRefreshing] |

The shared fixture pins mainnet block 26,504,282 and checks that the real sUSDe vault reports
zero cooldown before running the proposal. The immediate-withdrawal case also checks the vault
after governance executes.

The PriceCacherTask cases use the inherited proposal fixture's feed timestamp adapters. The
deployment-profile snapshot records 2,201,440 gas for the full Heart beat with one configured
price pair.

[test_givenLaunchedUsde_whenBorrowerServicesLoan]: ./lifecycleFork.t.sol#L28
[test_givenZeroCooldown_whenBorrowerDepositsAndWithdrawsUsde]: ./lifecycleFork.t.sol#L516
[test_givenProviderSuppliedOhm_whenBorrowerUsesMintedShortfall]: ./lifecycleFork.t.sol#L33
[test_givenExpiredLoan_whenKeeperLiquidates]: ./lifecycleFork.t.sol#L90
[test_givenVaultYield_whenHeartTasksRun]: ./lifecycleFork.t.sol#L100
[test_givenExpiredPosition_whenHeartLiquidatorTaskRuns]: ./lifecycleFork.t.sol#L157
[test_givenLaunchedMarket_whenPriceCacherRunsInHeart_thenRefreshesPair]: ./priceCacherFork.t.sol#L16
[test_whenPairGasIsTooLow_thenHeartCompletesWithoutRefreshing]: ./priceCacherFork.t.sol#L32
