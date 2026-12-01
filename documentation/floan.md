<!-- SPDX-FileCopyrightText: Olympus Association -->
<!-- SPDX-License-Identifier: Unlicense -->

# FLOAN Fixed-Term Loan Module

## Purpose

`FLOAN` is a dependency-free Default Framework module that stores fixed-term loan markets and
positions. It enforces ledger invariants; product policies supply custody, pricing, authorization,
health checks, repayment ordering, and default rules.

FLOAN stores fixed-term debt. It does not maintain interest indexes for continuously accruing, open-ended loans.

## Architecture

```mermaid
flowchart LR
    GOV["Kernel governance"] -->|"installs module and grants selectors"| FLOAN["FLOAN ledger"]
    MANAGER["Market manager"] -->|"configures market"| FLOAN
    FACILITY["Facility policy"] -->|"services positions"| FLOAN
    FACILITY --> CUSTODY["Product custody"]
    FACILITY --> ECONOMICS["Pricing, health, fees, and defaults"]
    READERS["Frontends and indexers"] -->|"read records and totals"| FLOAN
```

A facility is the policy assigned to service one or more markets; it is not a separate stored
object. A market manager controls configuration. Separating these roles lets an administration
policy configure markets without either policy depending on the other.

Burner Loans stores its Config as market manager and Core as facility. Config is constructor-bound to Core. Core records one canonical market ID per registered collateral asset, and actions use that record. Unregistered matching markets do not change the selected market or join a Config handoff.

Core also owns the external DepositManager operator namespace. Changing a FLOAN facility does not migrate that custody, receipts or authority. A Core replacement needs a separate migration or wind-down design.

| Layer           | Owns                                                        | Does not own                                     |
| --------------- | ----------------------------------------------------------- | ------------------------------------------------ |
| FLOAN           | Markets, positions, indexes, caps, and aggregate accounting | Tokens, prices, health, or user authorization    |
| Market manager  | Market creation and configuration                           | Position servicing or custody                    |
| Facility        | Position lifecycle and product rules                        | Kernel permissions or another facility's markets |
| Product custody | Collateral and debt-token movement                          | FLOAN records                                    |

FLOAN records token-denominated amounts but never transfers tokens. Each facility is responsible
for defining supported token behavior, using safe transfers, and protecting callback-capable token
interactions. Burner Loans, for example, admits only exact-transfer collateral and enforces receipt
through DepositManager, while [BurnerLoansInventory](./burner_loans_inventory.md) funds OHM without
reading FLOAN.

Every mutation requires the relevant Kernel selector permission. After creation, configuration
requires the current manager, except that `setMarketManager` also accepts the current facility so a
product can transfer configuration authority without cooperation from the outgoing manager.
Position servicing requires the current facility. Migration to a future module version is outside
FLOAN 1.0; v1 exposes the source ledger but does not import destination state.

## Markets

Each market defines one collateral token, one debt token, its authorities, and its fixed-term
parameters.

| Field group | Fields                                     | Meaning                                          |
| ----------- | ------------------------------------------ | ------------------------------------------------ |
| Identity    | `collateralToken`, `debtToken`, `configId` | Token pair and schema for product-specific data  |
| Authority   | `manager`, `facility`                      | Configuration and servicing authority            |
| Capacity    | `principalCap`                             | Maximum live principal in debt-token units       |
| Term        | `termLength`, `maxMaturityHorizon`         | Standard term and furthest permitted extension   |
| Risk        | `maxLtvBps`                                | Maximum debt value as a share of collateral      |
| Fee         | `baseFeeBps`                               | Generic fixed fee component; zero is fee-free    |
| Derived     | token decimals, `originationsEnabled`      | Cached scales and exposure-control state         |
| Extension   | `configData`                               | Product data interpreted according to `configId` |

`termLength` is always non-zero. `type(uint48).max` permits an unlimited maturity horizon. When
`maxMaturityHorizon` is below that sentinel, FLOAN enforces the finite horizon when a debt episode
starts and whenever maturity is extended. Principal and interest added during an active episode must
retain its stored maturity; they do not revalidate that maturity against a horizon reduced after the
episode began. FLOAN reads token decimals when a market is created rather than trusting
caller-supplied values.
`maxLtvBps` must be between one and 10,000 basis points. FLOAN stores the boundary but leaves price
selection, rounding, health, and liquidation behavior to the facility.

Market IDs are globally unique and sequential. The tuple
`(facility, collateralToken, debtToken)` is an index, not an identity: FLOAN permits multiple
matching markets with different terms or product configuration. `getMarketIds` returns all
matches, leaving products free to select one or enforce stricter cardinality.

### Origination State

`originationsEnabled` is an exposure-control flag, not a complete market pause.

| Action                                  | Enabled | Disabled |
| --------------------------------------- | ------- | -------- |
| Create position                         | Allowed | Allowed  |
| Add collateral                          | Allowed | Allowed  |
| Increase principal or deferred interest | Allowed | Reverts  |
| Extend maturity                         | Allowed | Reverts  |
| Remove collateral                       | Allowed | Allowed  |
| Decrease debt                           | Allowed | Allowed  |
| Default position                        | Allowed | Allowed  |
| Configure                               | Allowed | Allowed  |

This design freezes debt increases and maturity extensions while preserving collateral deposits,
repayment, withdrawal, and default paths. Creating an empty position does not originate debt. The
facility remains responsible for deciding whether a permitted action is safe.

### Accounting

| Aggregate           | Scope                 | Unit             | Purpose                              |
| ------------------- | --------------------- | ---------------- | ------------------------------------ |
| Collateral          | Market                | Collateral token | Custody reconciliation               |
| Principal due       | Market                | Debt token       | Market cap and utilization           |
| Interest due        | Market                | Debt token       | Deferred-interest reporting          |
| Principal defaulted | Market                | Debt token       | Historical loss reporting            |
| Principal due       | Facility + debt token | Debt token       | Product-wide exposure across markets |

The facility aggregate includes a debt-token dimension because amounts with different tokens or
decimal scales cannot be summed meaningfully. Product-wide caps remain in the facility when they
represent product policy rather than a single market rule.

Aggregate and collection getters return zero or an empty array for an unknown market. Direct
record getters revert for an unknown record. `getActiveBorrowerAt` reverts for an invalid index,
while `getPositionIdForMarketAndBorrowerAt` returns `(false, 0)`.

## Positions

Positions use globally unique, sequential IDs. FLOAN supports multiple positions for the same
borrower in the same market and indexes positions by borrower, market, and market/borrower pair.

| Field                         | Meaning                                          |
| ----------------------------- | ------------------------------------------------ |
| `borrower`, `marketId`        | Position identity and ownership context          |
| `collateral`                  | Current credited collateral                      |
| `principalDrawn`              | Cumulative principal in the current debt episode |
| `principalDue`                | Current outstanding principal                    |
| `interestDue`                 | Current deferred interest in the debt token      |
| `maturity`, `lastBorrowBlock` | Fixed-term lifecycle data                        |

`principalDrawn` does not decrease on partial repayment, which preserves origination and default
reporting for the current episode. Full repayment and default both clear the episode fields, so the
same position ID can start a later episode. Default also clears collateral. The closing events carry
the pre-clear snapshot for indexers; cumulative defaulted principal remains available per market.
An active episode may add interest without adding principal; a new episode must begin with non-zero
principal.

```mermaid
stateDiagram-v2
    [*] --> DebtFree: createPosition
    DebtFree --> Active: increaseDebt with principal
    Active --> Active: add or remove collateral / increase or decrease debt / extend
    Active --> DebtFree: full repayment or default
    DebtFree --> DebtFree: add or remove collateral
```

| Episode end    | Retained state               | History source                        | Reusable |
| -------------- | ---------------------------- | ------------------------------------- | -------- |
| Full repayment | Borrower, market, collateral | `PositionClosed` snapshot             | Yes      |
| Default        | Borrower and market          | `PositionDefaulted` snapshot + totals | Yes      |

FLOAN stores no persistent lifecycle status and no product-specific `Healthy`, `Matured`, or
`Liquidatable` status. Current activity is derived from outstanding principal or interest; facilities
derive product conditions from the ledger, prices, and their own rules. A borrower remains in a
market's active-borrower set while any position in that market has debt.

Individual balances and mutation inputs use `uint128`; facilities should widen values before
multiplication. Timestamps use `uint48`, and `lastBorrowBlock` uses `uint32`.

## Configuration And Export

| Operation                   | Authority                   | Important constraint                                      |
| --------------------------- | --------------------------- | --------------------------------------------------------- |
| Create market               | Kernel-permissioned creator | Standard configuration must be valid                      |
| Configure market            | Current manager             | Standard configuration must remain valid                  |
| Enable/disable originations | Current manager             | Controls exposure-increasing actions                      |
| Rotate manager              | Current manager or facility | Transfers configuration authority; new manager is nonzero |
| Rotate facility             | Current manager             | Transfers servicing authority and live facility principal |
| Create/mutate position      | Current facility            | Position must belong to its market                        |

Setting the market manager to its current address succeeds without storage writes or events.
This lets callers apply the desired manager directly, including across multiple markets, without
first reading and comparing each market's current manager. Kernel permission and manager-or-facility
authorization still apply to an unchanged value.

Generic `setMarketFacility` remains a module capability. It updates FLOAN's facility indexes and
principal aggregate, but does not transfer collateral, approvals, receipt tokens, or other external
custody. A product must coordinate those resources and authorities itself or first reduce exposure
to zero. A malicious manager can appoint a malicious facility, so both authorities are
governance-critical.

The manager-or-facility rule applies only to `setMarketManager`. Every caller still needs the
Kernel permission for that selector. All other market configuration setters, including
`setMarketFacility`, remain current-manager-only in addition to their selector permissions.

### Authoritative And Derived State

FLOAN 1.0 is an export-complete source ledger, not a destination importer.

```mermaid
flowchart LR
    V1["FLOAN 1.0 source ledger"] -->|"counts and canonical records"| READER["Migration reader"]
    V1 -->|"cumulative principal defaults"| READER
    V1 -->|"derived-state reconciliation"| READER
    READER -->|"destination-specific translation and import"| FUTURE["Future FLOAN version"]
```

| State category                | FLOAN 1.0 source                                                                            | Reconstruction or reconciliation rule                                                                 |
| ----------------------------- | ------------------------------------------------------------------------------------------- | ----------------------------------------------------------------------------------------------------- |
| Markets                       | Iterate IDs from zero to `getMarketCount() - 1`; read `getMarket` and `getMarketConfigData` | Treat every typed field and the opaque, `configId`-scoped bytes as authoritative                      |
| Current positions             | Iterate IDs from zero to `getPositionCount() - 1`; read `getPosition`                       | Include cleared reusable records; they remain part of the current ledger                              |
| Cumulative principal defaults | `getMarketPrincipalDefaulted`                                                               | Read directly because cleared and reused positions cannot reproduce this history                      |
| Market and position indexes   | Collection getters                                                                          | Rebuild from canonical records and compare IDs and membership, not array order                        |
| Active borrowers              | Active-borrower getters                                                                     | Derive membership from current debt; `EnumerableSet` order is unstable and is not an export guarantee |
| Live aggregates               | Market collateral, principal, interest, and facility/debt-token principal getters           | Recompute from current positions and market identities, then reconcile totals                         |
| Closed or defaulted episodes  | `PositionClosed` and `PositionDefaulted` logs                                               | Keep as historical event data, separate from the current-state export                                 |

An off-chain extractor must pin every call in a snapshot to one block. Sequential v1 reads are
multiple calls and are not atomic. Any future on-chain destination therefore owns the freeze and
reconciliation boundary, as well as import authorization, schema validation and translation,
batching, gas limits, failure recovery, and activation. External collection cursors must be reset
or reconciled against rebuilt membership instead of copied by index.

## Product Examples

| Product                           | How it can use FLOAN                                                                                       |
| --------------------------------- | ---------------------------------------------------------------------------------------------------------- |
| [Burner Loans](./burner_loans.md) | One product-selected position per borrower/market, with external custody, pricing, fees, and liquidation rules |
| Cooler V1-style loans             | Several fixed-term positions per borrower with deferred interest payable at repayment                      |
| Future Deposit Redemption Vault   | Fixed-term redemption advances while claim settlement and custody remain product-specific                  |

FLOAN implements ERC-165 discovery for `IFLOANv1`, `IERC165`, and `IVersioned`.
