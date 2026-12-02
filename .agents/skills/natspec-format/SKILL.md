---
name: natspec-format
description: Write and review NatSpec documentation, interface declaration ordering, and definition spacing in the Olympus V3 codebase.
---

<!-- SPDX-FileCopyrightText: Olympus Association -->
<!-- SPDX-License-Identifier: Unlicense -->

# NatSpec Formatting Guide

This guide covers the standards for writing and formatting NatSpec documentation in the Olympus V3 codebase.

## Overview

NatSpec (Ethereum Natural Language Specification) is the format for documenting Solidity code. Proper NatSpec documentation ensures code is self-documenting and improves developer experience.

**When to use this guide:**

- Writing new functions, structs, events, errors, or modifiers
- Reviewing code for documentation completeness
- Formatting existing NatSpec comments to match project standards
- Organizing Solidity interface declarations and the spacing between definitions

## Interface Declaration Order

Group declarations in this order, following existing interfaces such as `IOperator` and
`IDepositManager`:

1. Events
2. Errors
3. Enums, when present
4. Structs
5. Functions, with related functions grouped together

Use the existing `// ========== EVENTS ========== //` heading style and omit empty sections.
Move each declaration together with its NatSpec. Preserve parameter order, struct field order,
enum member order, signatures and inheritance when reorganizing declarations.

Keep deployed interfaces that must remain immutable unchanged, including formatting. Apply additions
and layout improvements to the appropriate versioned extension instead.

## Spacing Between Definitions

Leave one empty source line between definitions, including consecutive events. Put the empty line
after the previous definition's last line and before the next definition's NatSpec.
Keep each NatSpec block directly attached to its definition.

```solidity
/// @notice Emitted when the first action completes.
event EventA();

/// @notice Emitted when the second action completes.
event EventB();
```

## Revert Conditions

List distinct revert conditions in the concrete implementation's `@dev` documentation.
Use `Reverts if:` followed by one bullet per condition in guard order where that order matters.
Apply this to constructors and to external, public, internal, and private functions.
Include failures propagated by modifiers, dependency calls, and numeric conversions when
they affect the caller. If a function has no intentional revert path, state that in its
concrete documentation. Keep interface NatSpec focused on the external contract.

```solidity
/// @dev Reverts if:
///      - The owner is the zero address.
///      - The dependency lacks the required interface.
```

## NatSpec Format Standards

### Core Formatting Rules

1. **Blank line separator** - A `///` line between `@notice`/`@dev` and `@param`/`@return` tags
2. **Tag spacing** - Use one space after each tag and between a parameter or return name and
   its description. Leave the revert list indented as shown above.
3. **Parameter format** - Use `@param name description`.
4. **Return format** - Use `@return name-or-type description`.
    - If the Solidity return value is named, use that return name.
    - If the Solidity return value is unnamed, use the return type.
5. **Named interface returns** - Interface functions should name every return value. The interface NatSpec should document each return by name. Implementation contracts may omit return names when appropriate.
6. **All parameters documented** - Every parameter must have a `@param` entry
7. **Multi-line `@dev`** - Continue prose on separate `/// @dev` lines. In a revert list, indent
   the bullets under the initial `@dev` line as shown above.
8. **Trailing underscore** - Parameters with trailing underscore (e.g., `params_`)

### Target Format Example

```solidity
/// @notice Returns the average of prices that do not deviate from a benchmark
/// @dev Calculates benchmark (median for 3+ prices, average for 2), excludes
/// @dev outliers, and returns average of remaining prices.
///
/// @param prices_ Array of prices from multiple feeds
/// @param aLongerParam_ Encoded DeviationParams
/// @return uint256 The resolved price (average of non-deviating prices)
function resolvePrice(
    uint256[] memory prices_,
    bytes calldata aLongerParam_
) external pure returns (uint256) {
    // implementation
}
```

## Function Documentation

Document every new or changed function, including constructors, internal helpers and private
helpers. Cover every parameter and return value. For concrete overrides, `@inheritdoc`
supplies the API documentation. Add the concrete revert list even when the interface already
documents the function.

### Template

```solidity
/// @notice Brief description of what the function does
/// @dev Reverts if:
///      - The dependency is unavailable.
///
/// @param paramOne_ Description of first parameter
/// @param paramTwo_ Description of second parameter
/// @return bool Description of return value
function exampleFunction(uint256 paramOne_, address paramTwo_) external returns (bool) {
    // implementation
}
```

### Function Guidelines

- **`@notice`**: User-facing description. Keep it clear and concise. Describe what, not how.
- **`@dev`**: Implementation details, caveats, or technical notes. Use as many lines as needed.
- **Revert conditions**: In concrete implementations, use `@dev Reverts if:` followed by a bulleted list. Put each independent failure condition in its own item. Keep combined conditions together when the failure requires both, such as a position being healthy and unexpired. Keep normal behavior and recovery notes outside the failure list. Interface NatSpec describes API purpose and observable behavior. Specify revert conditions on an interface only when implementations must adhere to them as part of the API contract; list those mandatory conditions explicitly. Keep implementation-specific guard details on the concrete contract.
- **`@inheritdoc`**: Use when implementing functions from interfaces or parent contracts. Place as the first tag. This references the parent documentation and reduces duplication.
- **`@param`**: Required for every parameter. Describe what the parameter represents.
- **`@return`**: Required for non-void functions. Format: `@return name-or-type description`. Use the named return variable when present; otherwise use the return type.
- **Interface returns**: Interface functions should name return values and NatSpec should use those names. Implementation contracts may omit return names; if an implementation function has its own NatSpec and an unnamed return, document the return by type.
- **Removing implementation return names**: Update each explicit `@return` tag in the same change. Replace the removed name with the declared Solidity type, preserving the description and return order. Include qualified struct names and array dimensions; omit data locations such as `memory`. For example, `@return healthFactor Health ratio...` becomes `@return uint256 Health ratio...`. An `@inheritdoc`-only implementation needs no duplicate return tags.

### Interface Return Values

Interface return values are part of the integration surface and should be named. This makes generated docs and downstream integrations clearer.

```solidity
/// @notice Returns the Burner Loans policy.
///
/// @return burnerLoans_ The Burner Loans policy.
function burnerLoans() external view returns (IBurnerLoans burnerLoans_);
```

Implementation contracts may omit return names when the interface already documents the return value via `@inheritdoc`:

```solidity
/// @inheritdoc IBurnerLoansConfigTimelock
function burnerLoans() external view override returns (IBurnerLoans) {
    return _burnerLoans;
}
```

If an implementation does not use `@inheritdoc` and keeps an unnamed return, use the return type in NatSpec:

```solidity
/// @notice Returns the Burner Loans policy.
///
/// @return IBurnerLoans The Burner Loans policy.
function burnerLoans() external view returns (IBurnerLoans) {
    return _burnerLoans;
}
```

### Implementing Interface Functions

When implementing a function defined in an interface, use `@inheritdoc` to reference the parent documentation:

```solidity
/// @inheritdoc ISimplePriceFeedStrategy
/// @dev List here any particular details about the implementation
function getAveragePriceExcludingDeviations(
    uint256[] memory prices_,
    bytes memory params_
) public pure returns (uint256 price) {
    // implementation
}
```

**Benefits of `@inheritdoc`:**

- Reduces documentation duplication between interface and implementation
- Ensures consistency - changes to interface docs automatically propagate
- Keeps implementation NatSpec focused on implementation-specific details only
- Tools like Solidity doc generators will merge parent and child documentation

### Function Examples

**GOOD - Well-documented function:**

```solidity
/// @notice Transfers tokens from caller to recipient
/// @dev Caller must have sufficient allowance. Emits Transfer event.
///
/// @param to_ Address to receive tokens
/// @param amount_ Number of tokens to transfer
/// @return bool True if transfer succeeded
function transfer(address to_, uint256 amount_) external returns (bool) {
    // implementation
}
```

**BAD - Missing documentation:**

```solidity
/// @notice Transfers tokens
function transfer(address to_, uint256 amount_) external returns (bool) {
    // implementation
}
```

**BAD - No blank line separator:**

```solidity
/// @notice Transfers tokens from caller to recipient
/// @param to_ Address to receive tokens
/// @param amount_ Number of tokens to transfer
function transfer(address to_, uint256 amount_) external {
    // implementation
}
```

## Struct Documentation

Structs document their fields at the struct level using `@param` tags, not inline.

### Struct Template

```solidity
/// @notice Brief description of the struct
///
/// @param fieldOne Description of field one
/// @param fieldTwo Description of field two
struct ExampleStruct {
    uint256 fieldOne;
    address fieldTwo;
}
```

### Struct Examples

**GOOD - Struct with field documentation:**

```solidity
/// @notice Represents a position in the deposit facility
///
/// @param owner Address that owns the position
/// @param amount Deposit amount
/// @param conversionPrice Price at conversion
struct DepositPosition {
    address owner;
    uint256 amount;
    uint256 conversionPrice;
}
```

**BAD - Inline field comments:**

```solidity
/// @notice Represents a position in the deposit facility
struct DepositPosition {
    /// @notice Address that owns the position
    address owner;
    /// @notice Deposit amount
    uint256 amount;
}
```

## Event Documentation

Events document when and why they are emitted.

### Event Template

```solidity
/// @notice Description of when this event is emitted
///
/// @param paramOne_ Description of first indexed parameter
/// @param paramTwo_ Description of second parameter
event ExampleEvent(address indexed paramOne_, uint256 paramTwo_);
```

### Event Examples

**GOOD - Well-documented event:**

```solidity
/// @notice Emitted when a new position is created
///
/// @param owner Address that owns the new position
/// @param position ID of the newly created position
event PositionCreated(address indexed owner, uint256 position);
```

## Error Documentation

Custom errors document when and why they are thrown.

### Error Template

```solidity
/// @notice Description of when this error is thrown
///
/// @param contextParam Description of the context parameter
error ExampleError(address contextParam);
```

### Error Examples

**GOOD - Well-documented error:**

```solidity
/// @notice Thrown when an invalid price is provided
///
/// @param price_ The invalid price that caused the revert
error InvalidPrice(uint256 price_);
```

## Modifier Documentation

Modifiers document what they check or enforce.

### Modifier Template

```solidity
/// @notice Description of what the modifier checks
/// @dev Any important implementation details
///
/// @param param_ Description of modifier parameter
modifier exampleModifier(uint256 param_) {
    _;
}
```

### Modifier Examples

**GOOD - Well-documented modifier:**

```solidity
/// @notice Ensures the caller is the contract admin
/// @dev Uses the ROLES module for access control
///
modifier onlyAdmin() {
    _;
}
```

## Common Anti-Patterns

| Issue                     | BAD                                        | GOOD                                             |
| ------------------------- | ------------------------------------------ | ------------------------------------------------ |
| Missing blank line        | `/// @notice ...` followed by `/// @param` | Add `///` separator line                         |
| Inconsistent tag spacing | `/// @param<TAB>prices_<TAB>Array...` | `/// @param prices_ Array...` |
| Return format incomplete  | `/// @return The resolved price`           | `/// @return uint256 The resolved price` |
| Undocumented parameters   | No `@param` for some parameters            | All parameters documented                        |
| Struct fields inline      | Inline `/// @notice` on each field         | Document fields as `@param` at struct level      |
| Multi-line on single line | Very long `/// @notice` line               | Break across multiple `/// @notice` lines        |
| Missing @inheritdoc       | Duplicating interface docs                 | Use `/// @inheritdoc InterfaceName`              |

## GOOD vs BAD Examples

### Function Example

**GOOD:**

```solidity
/// @notice Calculates the average price from multiple feeds
/// @dev Excludes prices that deviate more than the threshold
/// @dev from the median. Returns 0 if no valid prices exist.
///
/// @param prices_ Array of prices from multiple feeds
/// @param deviationBps_ Maximum allowed deviation in basis points
/// @return uint256 The average of non-deviating prices
function getAveragePrice(
    uint256[] memory prices_,
    uint256 deviationBps_
) external pure returns (uint256) {
    // implementation
}
```

**BAD:**

```solidity
/// @notice Calculates the average price from multiple feeds. Excludes prices that deviate more than the threshold from the median. Returns 0 if no valid prices exist.
/// @param prices_ Array of prices from multiple feeds
/// @param deviationBps_ Maximum allowed deviation in basis points
/// @return The average of non-deviating prices
function getAveragePrice(
    uint256[] memory prices_,
    uint256 deviationBps_
) external pure returns (uint256) {
    // implementation
}
```

### Struct Example

**GOOD:**

```solidity
/// @notice Configuration for deviation-based price resolution
///
/// @param deviationBps Maximum deviation threshold in basis points
/// @param minSources Minimum number of price sources required
/// @param maxSources Maximum number of price sources to use
struct DeviationConfig {
    uint256 deviationBps;
    uint256 minSources;
    uint256 maxSources;
}
```

**BAD:**

```solidity
/// @notice Configuration for deviation-based price resolution
struct DeviationConfig {
    /// @notice Maximum deviation threshold in basis points
    uint256 deviationBps_;
    uint256 minSources_;
    // Missing field documentation
}
```

## Quick Reference

| Element                | Tag             | Required          | Format                                         |
| ---------------------- | --------------- | ----------------- | ---------------------------------------------- |
| Function description   | `@notice`       | Yes               | `/// @notice description`                  |
| Implementation details | `@dev`          | As needed         | `/// @dev description`                     |
| Parameters             | `@param`        | Yes (all)         | `/// @param paramName_ description`    |
| Return values          | `@return`       | Yes (if non-void) | `/// @return name-or-type description` |
| Events                 | (use `@notice`) | Yes               | `/// @notice when emitted`                 |
| Struct fields          | `@param`        | Yes (all)         | `/// @param fieldName description`     |
| Error params           | `@param`        | Yes (all)         | `/// @param paramName_ description`    |

## Checklist

When writing NatSpec documentation:

- [ ] Interface sections follow events, errors, enums, structs, functions; empty sections are omitted
- [ ] An empty source line separates definitions, including consecutive events
- [ ] Every new or changed concrete function lists its revert conditions in `@dev` or states that it has no intentional revert
- [ ] `@notice` tag present with clear user-facing description
- [ ] `@dev` tags for implementation details (if needed)
- [ ] Blank `///` line before `@param`/`@return` tags
- [ ] All parameters documented with `@param`
- [ ] Return values documented with `@return` (format: named return or unnamed type + description)
- [ ] Tags, parameter or return names, and descriptions use single spaces
- [ ] Parameter names use trailing underscore (e.g., `amount_`)
- [ ] Struct fields documented at struct level, not inline

## Running Formatter

After writing or updating NatSpec documentation, run the formatter:

```bash
# Format code (includes NatSpec comments)
pnpm run prettier
```

This uses the repository's content-based Prettier cache and ensures consistent formatting across
the codebase without reprocessing unchanged files.
