# Digital Peculium V2

For the staged V2.3 transaction protocol and its separate verification, see [Digital Peculium V2.3](PROTOCOL_V23.md). This page describes the previously published V2 demonstrator.

This Solidity research prototype compares purchase confirmation, a cumulative commitment cap, and beneficiary-specific backing. It models immediate and deferred payments from a single principal's funded account. The six modes use one contract and the same authentication, acceptance and settlement rules. The conventional protected account in M4 intentionally has the same operational rules as Digital Peculium in M2.

Run the experiments in Foundry's local EVM or a Remix VM with synthetic accounts and valueless wei. The source is self-contained and uses native ETH as a fixed settlement unit. The parent repository's V1 demonstrator and this package compile independently.

## Build and reproduce

Use [Foundry v1.5.1](https://github.com/foundry-rs/foundry/releases/tag/v1.5.1) (commit `b0a9dd9ceda36f63e2326ce530c10e6916f4b8a2`). From the parent repository or the directory containing the extracted package, run:

```sh
cd research-v2
forge --version
forge build
forge build --sizes
forge test -vvv
forge test --match-test '^testTrace' -vvvv
forge test --match-contract DPInvariantTest -vvv --fuzz-seed 0x42
forge fmt --check
```

`foundry.toml` pins Solidity 0.8.24, Shanghai, optimizer enabled with 200 runs, 256 bounded fuzz cases with seed `0x42`, and 128 stateful campaigns of depth 64. Forge can obtain the compiler automatically. With a local binary, run `solc --version` and export `FOUNDRY_SOLC=/absolute/path/to/solc-0.8.24` before building. Use Solidity `0.8.24+commit.e11b9ed9`. The Solidity source has no imports. The tests use a small, local interface for Foundry cheatcodes and require no libraries.

| File | Purpose |
|---|---|
| [src/DPManagerV2.sol](src/DPManagerV2.sol) | Standalone contract for all modes |
| [test/DPManagerV2.t.sol](test/DPManagerV2.t.sol) | Authentication, lifecycle, security, bounded fuzz and comparative traces |
| [test/DPManagerV2Invariant.t.sol](test/DPManagerV2Invariant.t.sol) | Stateful conservation and matched M2/M4 checks across multiple merchants |
| [DESIGN.md](DESIGN.md) | State, interface, events, propositions and assumptions |
| [REMIX.md](REMIX.md) | Manual reproduction in Remix VM |
| [EXPECTED_RESULTS.md](EXPECTED_RESULTS.md) | Analytical predictions |
| [RESULTS.md](RESULTS.md) | Local measurements and verification records |

The prototype supports a technical comparison under specified assumptions. Contract validity, legal asset partitioning, priority and recourse require separate evidence and legal analysis.
