# Digital Peculium V2.3 protocol

The staged protocol is in `src/DPProtocolV23.sol`. The previously published `DPManagerV2.sol` and its results retain their original scope. Both research implementations use synthetic native ETH on a local EVM.

## Phase A checkpoint

Foundry 1.5.1 and Solidity 0.8.24 compiled and deployed the Phase A Buy account, vault, governance and settlement contracts on Shanghai with the normal size limits. The V2.3 source uses the IR compiler and optimizer runs 1. The legacy configuration retains optimizer runs 200 without IR.

Seven Phase A tests passed. They exercise atomic explicit activation at exact backing and cap, separate preservation holds and review, a finite OptOut window, the six-mode instant reference cases, and verified deferred price delivery with a funded-versus-unsecured comparison. The initial monolithic draft exceeded the runtime size limit. The single source file now compiles independent deployed components with fixed identities and normal external calls.

```sh
cd research-v2
forge build --sizes --skip test
forge test --match-contract PhaseABuyTest -vvv
```

## Phase B checkpoint

Fourteen Phase A/B tests passed after splitting performance from settlement to meet the runtime code-size limit. The tests add bounded invoice allocation, milestone verification, explicit settlement and preserved approval history, late disputes, price revisions and dedicated atomic exchange. The mock exchange is an in-EVM entitlement transfer followed by credit allocation in the same transaction.

```sh
forge test --match-contract 'Phase(A|B)' -vvv
```

## Phase C checkpoint

Twenty-one Phase A–C tests passed under the normal compiler and EVM configuration. The added tests cover fixed-epoch funding, buyer escrow refunds, seller warranty security, reinvested revenue and principal lot receipt, preserved approvals following recovery, and stacked lot holds. Compilation used separate fixed factories for the custodian, governance, settlement, performance and amendment components. The five component addresses are bound in the protocol constructor.

```sh
forge test --match-contract 'Phase(A|B|C)' -vvv
```

## Reproduction

Use Foundry 1.5.1 (commit `b0a9dd9ceda36f63e2326ce530c10e6916f4b8a2`), including Forge, Anvil and Cast, and native Solidity `0.8.24+commit.e11b9ed9`. Run these commands in `research-v2/`. If Forge cannot obtain solc, set `FOUNDRY_SOLC` to the absolute path of that compiler.

```sh
forge build
forge build --sizes --skip test
forge test -vvv
forge test --match-contract 'DPProtocol(Final|Priority)V23Test' -vvv
forge test --match-contract 'PhaseD(ApprovalMatrix|MatrixValidator)' -vvvv
forge test --match-contract PhaseDProtocolInvariantTest --fuzz-seed 0x42 -vvv
python3 script/deploy_v23_local.py
```

The local deployment script starts its own loopback-only Shanghai Anvil process, deploys six factories and the protocol with the agreed-schedule profile, and checks deployed code sizes, constructor input sizes, custody and an 8 wei transfer. It reports transaction gas and closes the process. All state in that run belongs to synthetic VM accounts. Native ETH is a fixed-unit research asset.

| Document | Contents |
|---|---|
| [DESIGN_V23.md](DESIGN_V23.md) | State, authority, accounting, comparison assumptions and limitations |
| [API_V23.md](API_V23.md) | ABI, operations, caller roles and events |
| [REMIX_V23.md](REMIX_V23.md) | Manual setup and two reproducible transactions |
| [EXPECTED_RESULTS_V23.md](EXPECTED_RESULTS_V23.md) | Predictions and boundary conditions |
| [RESULTS_V23.md](RESULTS_V23.md) | Measured outcomes, coverage and commands |
| [results/v23-coverage.json](results/v23-coverage.json) | Test-to-case and 28-item traceability |
| [results/v23-local-deployment.json](results/v23-local-deployment.json) | Local deploy sizes, gas and receipt evidence |
| [results/v23-final-coverage.json](results/v23-final-coverage.json) | Final clarification tests, comparison scope and tested commit |
| [results/v23-final-local-deployment.json](results/v23-final-local-deployment.json) | Final Shanghai deployment and transfer measurements |
