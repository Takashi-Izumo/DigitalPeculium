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
