---
name: lint-fix
description: Guide for addressing Forge lint notes and Solc compiler warnings in Olympus V3. Run this after every coding task.
---

<!-- SPDX-FileCopyrightText: Olympus Association -->
<!-- SPDX-License-Identifier: Unlicense -->

# Linter Note Resolution Guide

This guide covers Forge lint notes and Solc compiler warnings in the Olympus V3 codebase.

## Important: Run After Every Coding Task

After completing any code changes (writing new code, refactoring, fixing bugs), ALWAYS run linting and address any notes before considering the task complete.

```bash
# Check for linting issues
pnpm run lint:check

# Or run full lint which will auto-fix some issues
pnpm run lint
```

## Solc Compiler Warnings

Read compiler diagnostics even when the command succeeds. The default profile uses Solar for
ordinary checks. The `deploy` profile uses the pinned Solc release and can emit warnings that
`forge lint` and Solar leave unreported. To reproduce a Solc warning, build the affected file,
including a test file if that is where the diagnostic appeared.

```bash
forge build --profile deploy --no-cache path/to/File.sol
```

Treat warning 6335 as a request to rename an identifier before a future compiler reserves the name.
For example, rename `bytes memory error` and its references to `expectedRevert` in a revert
assertion. Keep custom error declarations such as `error RegistrationFailed();`. Rebuild the same
file with Solc to verify that the warning is gone. Flag any rename that would change an external
interface for review before applying it. Forge lint suppression comments apply only to Forge lint
rules.

## Scope: Focus on Current Work

When analyzing linting output:

1. **Only address notes in files you're actively working on** - Don't modify files outside your current task scope unless explicitly asked
2. **Explicitly list out-of-scope files** - When providing analysis, clearly categorize files as:
   - **In scope** - Files being modified in the current task
   - **Deployed/Out of scope** - Files that should be suppressed but not touched

### Reporting Format

When providing linting analysis, organize findings as:

```text
## In-Scope Files (Fix Required)
- src/path/File.sol: Fix the issue directly

## Deployed/Out-of-Scope Files (Ignored - Would Require Suppression)
- src/external/Contract.sol: Deployed - suppress with justification
- src/modules/Deployed.sol: Deployed - suppress with justification
```

This makes it explicit what was skipped and why.

## Two-Tier Approach

The approach to fixing linter notes depends on whether the contract is deployed to production:

| Contract Status | Approach |
|-----------------|----------|
| **IN DEVELOPMENT** (current branch/PR) | Fix linter notes by refactoring code |
| **DEPLOYED** to production | Suppress with justification comment |

### Determining Deployment Status

1. **Check if the contract is deployed:**
   - Search the contract name in `src/scripts/deploy/savedDeployments/`
   - Check `src/scripts/env.json` for deployed addresses
   - Ask the user if unsure

2. **In-development contracts:**
   - New contracts being written for the first time
   - Contracts undergoing significant refactoring
   - Contracts not yet deployed to any chain

3. **Deployed contracts:**
   - Contracts with live deployments on mainnet/testnet
   - Contracts where changing code would require a governance proposal

## In-Development Contracts: Fix the Code

For contracts still in development, fix the linter note in code whenever a behavior-preserving
improvement exists. Do not suppress a defect or replace a useful check with a weaker one.

Use a narrowly scoped, documented exception when the flagged operation is intentional and a
refactor would only obscure or alter its required behavior. Examples include inclusive grant
deadlines compared against `block.timestamp`, deliberately reading one element of a tuple,
bounded fuzz casts, and ignoring a return value when a test asserts an exact revert or authoritative
state instead. Controlled callback tests may also need the external call/effect ordering they test.

Before adding an exception, check the actual rule, call path and existing tests. State the reason
beside the directive and disable only the relevant rule over the smallest useful scope. Do not use
global configuration changes, dummy assignments, redundant assertions or a new abstraction merely
to silence a note. Existing justified exceptions should be preserved during formatting or fixture
moves; ordinary accidental warnings still require a code fix.

### Common Fixes

**Shadowing variable names:**

```solidity
// BAD - Shadowing
uint256 amount = 100;
{
    uint256 amount = 200; // Linter note: shadowing
}

// GOOD - Use distinct names
uint256 amount = 100;
{
    uint256 newAmount = 200;
}
```

**Unnecessary variables:**

```solidity
// BAD - Unused variable
uint256 calculatedValue = _calculate();
return true;

// GOOD - Remove or use
uint256 calculatedValue = _calculate();
return calculatedValue > 0;
```

**Explicit conversions:**

```solidity
// BAD - Unsafe typecast
address contractAddress = address(uint160(tokenContract));

// GOOD - Use safe conversion pattern
address contractAddress = address(tokenContract);
```

**Modifier logic:**

```solidity
// BAD - Unwrapped modifier logic
modifier onlyAdmin() {
    if(msg.sender != admin) revert("Unauthorized");
    _;
}

// GOOD - Wrap in function
function _onlyAdmin() internal {
    if(msg.sender != admin) revert("Unauthorized");
}

modifier onlyAdmin() {
    _onlyAdmin();
    _;
}
```

## Deployed Contracts: Suppress with Justification

For deployed contracts, suppression is acceptable since changing the code would require a governance proposal.

### Suppression Template

```solidity
/// Reason: Deployed contract - changing would require governance proposal
/// forge-lint: disable-next-line(rule-name)
```

### Examples

```solidity
// Example 1: Shadowing in deployed contract
/// Reason: Deployed contract - variable naming matches existing interface
/// forge-lint: disable-next-line(var-name-mixedcase)
uint256 depositAmount = _getDeposit();

// Example 2: External constraint
/// Reason: Required for compatibility with external contract interface
/// forge-lint: disable-next-line(avoid-low-level-calls)
_callExternalTarget(target, data);

// Example 3: Legitimate exception
/// Reason: Empty block intentionally left for future upgrade path
/// forge-lint: disable-next-line(no-empty-blocks)
function upgradeV2() external { }
```

## Internal State Variable Naming

**Internal state variables MUST use underscore prefix:**

```solidity
// GOOD - Internal state with underscore
uint256 internal _counter;
mapping(address => uint256) internal _balances;

// BAD - Missing underscore
uint256 internal counter;
mapping(address => uint256) internal balances;
```

This convention distinguishes internal state from:

- Public state variables (no underscore): `uint256 public totalSupply;`
- Local variables (no underscore): `uint256 amount = 100;`
- Function parameters (no underscore): `function mint(uint256 amount)`

## Running Linting

### Quick Check (No Auto-Fix)

```bash
pnpm run lint:check
```

This runs:

- `prettier:check` - Check formatting
- `forge-lint:check` - Check Solidity linting
- `markdownlint:check` - Check Markdown files

### Full Lint (With Auto-Fix)

```bash
pnpm run lint
```

This runs:

- `prettier` - Auto-formats code
- `forge-lint` - Check Solidity linting
- `markdownlint` - Auto-fixes Markdown issues

The Prettier scripts use a content-based cache, so repeated runs only process changed files.
Generated `audit/**/solidity-metrics.html` reports are excluded from formatting.

### Individual Tools

```bash
# Format code only (fastest)
pnpm run prettier

# Check Solidity linting only
pnpm run forge-lint:check

# Run Solidity linting only
pnpm run forge-lint
```

## Common Forge-Lint Rules

| Rule | Description | Fix Strategy |
|------|-------------|--------------|
| `mixed-case-variable` | Variable uses mixedCase | Ensure variable uses mixedCase or suppress |
| `mixed-case-function` | Function uses mixedCase | Rename or suppress if external interface |
| `const-name-snakecase` | Constant uses snakeCase | Rename to SCREAMING_SNAKE_CASE or suppress |
| `unchecked-call` | Uses `call`/`delegatecall` | Refactor or suppress if required |
| `no-empty-blocks` | Empty code block | Remove or add comment |
| `unwrapped-modifier-logic` | Logic after `_;` in modifier | Move logic to function |
| `unsafe-typecast` | Direct address typecast | Use safe conversion or suppress |
| `screaming-snake-case-immutable` | Immutable uses UPPER_CASE | Suppress (acceptable pattern) |
| `reason-string` | Revert uses string message | Use custom error instead |
| `unaliased-plain-import` | Global import used | Use specific imports |
| `func-visibility` | Function lacks visibility | Add `public`/`external`/`internal` |
| `max-line-length` | Line exceeds 80 chars | Break line or suppress |

## Auto-Fixable Issues

Many linting issues can be auto-fixed by running:

```bash
pnpm run prettier  # Auto-formats code
pnpm run forge-lint # Checks Solidity lint rules
```

Run formatting first, then address any remaining Forge lint notes manually.

## Workflow Summary

1. **Complete code changes** - Write or modify code
2. **Run linting** - `pnpm run lint:check`
3. **Address notes for in-development contracts** - Refactor code to fix
4. **Suppress notes for deployed contracts** - Add justification comments
5. **Re-run linting** - Verify all issues resolved
6. **Mark task complete** - Only when linting passes

## Quick Reference

| Goal | Command |
|------|---------|
| Check linting | `pnpm run lint:check` |
| Auto-fix and format | `pnpm run lint` |
| Format only | `pnpm run prettier` |
| Check Solidity only | `pnpm run forge-lint:check` |
| Fix specific file | `pnpm run prettier -- src/Contract.sol` |
