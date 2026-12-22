<!-- SPDX-FileCopyrightText: Olympus Association -->
<!-- SPDX-License-Identifier: Unlicense -->

# Archived tests

See the [source archive](../README.md) for the default exclusions. Use
`pnpm run test:deprecated --match-contract <contract>` to run an archived suite.
Fork suites need the original network and may need the original deployment revision or block.

The LayerZero V1 `CrossChainBridgeFork` suite has a known historical failure. The V1 endpoint
now routes through the V2 ULN, which rejects the empty adapter parameters with
`LZ_ULN_InvalidWorkerOptions`.
