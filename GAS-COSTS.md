# Staging gas costs

Both routes have completed a deployment → operation → real-pool fill in local Foundry forks. **Katana: 231 KAT into avKAT. Coinage: 2,426 COINAGE through Aerodrome.** Nothing was broadcast.

The original 100 KAT target cannot fill this donation recipe: its 99.99 KAT donation is below avKAT’s 230 KAT minimum deposit. The approved 231 KAT target donates 230.9769 KAT after the fee. Coinage retains the smaller, faster clip.

## Suggested starting balances — at least 72 hours

At the saved price snapshot, budget for about **69 Katana fills** and **160 Coinage fills** over 72 hours. Fund gas reserves for **100 Katana fills** and **200 Coinage fills**, with a further **30% cost margin**, rounded up to 0.00001 ETH. These replace the earlier ten-fill starting allowances.

| Wallet role | Katana ETH | Coinage / Base ETH |
| --- | ---: | ---: |
| Deployer: complete deployment + USDC funding | 0.00310 | 0.00023 |
| Operator: twenty transactions | 0.00042 | 0.00003 |
| Solver: 100 Katana / 200 Coinage fills | 0.02284 | 0.00173 |
| **Total starting ETH** | **0.02636** | **0.00199** |

Put **50 USDC in each DAO** (raw amount `50000000`). Each stream accrues 100 USDC/week, or approximately **42.86 USDC over 72 hours** from a fresh checkpoint. Fifty USDC covers 84 hours of accrual; it does not increase the configured spending rate. The gas reserves cover more fills than expected during 72 hours; the USDC allocation is for the duration, not necessarily every fill in that reserve.

The external funding source pays three native transfers separately: approximately **0.00000703 ETH** on Katana or **0.000000528 ETH** on Base. No ETH is needed in the DAO merely to hold and spend USDC through these calls. Buyback USDC is additional; the transfer gas below assumes one funding transfer into the DAO.

Operator allowance uses twenty transactions at the most expensive measured single operator call (sync). Checkpoint + unpause consumes two transactions. Solver allowance repeats the measured first-fill cost; later fills may differ. Failed submitted transactions also consume gas. These are workload allowances at the saved snapshot rates, not a guarantee against fee spikes, faster fills following price drops, or service interruptions. The existing unattended-recovery work remains separate from funding this supervised run. Arithmetic is saved under `funding.seventyTwoHours` in [fee-inputs.json](evidence/fee-inputs.json).

### Funding from the deployer

`just <client> fund --broadcast` tops up operator and solver balances from the deployer, retaining its deployment reserve. With empty recipients, deposit **0.02637 ETH into the Katana deployer** or **0.00200 ETH into the Base deployer**; this includes the script's 0.00001 ETH transfer allowance. The external transfer into the deployer has its own fee. Targets live in each `config/<client>.json` under `funding`; excess remains in the deployer. Fee recipients are now the solver wallets; saved fork gas figures used the deployer as a temporary fee recipient, covered by the estimation margin.

## Direct installation update

Staging now skips PluginRepo publication and applies setup permissions directly through the DAO multisig. The following detailed cost table is the **earlier repository-based estimate**, retained as a conservative funding baseline; the 72-hour wallet targets are unchanged. New direct fork measurements are saved in [Coinage evidence](evidence/gas-direct-coinage.json) and [Katana evidence](evidence/gas-direct-katana.json). Direct measured fill gas is 825,672 on Base and 1,559,487 on Katana; publication is absent and permission application is cheaper. Those measurements deployed all ten component templates. New preparation deploys only five per recipe (seven top-level creations including registry/setup); existing deployments and funding targets are retained. Full updated all-in deployment pricing can be refreshed when needed; these raw figures do not include the separate creation-calldata correction/L1 fee calculation.

## Per-stage costs — historical repository route

Gas includes transaction intrinsic costs and the component creation-data correction described below. ETH includes execution, operator and L1 data fees, **before** the 30% funding buffer.

| Stage | Katana gas | Katana ETH | Coinage gas | Coinage ETH |
| --- | ---: | ---: | ---: | ---: |
| Create DAO + multisig | 1,693,734 | 0.000188098 | 1,944,749 | 0.000014990 |
| Component implementations + registry + setup (12 tx) | 13,108,877 | 0.001457813 | 13,108,865 | 0.000104089 |
| Create plugin repository/version | 880,523 | 0.000097832 | 999,206 | 0.000007768 |
| Prepare installation | 1,542,235 | 0.000171926 | 1,506,637 | 0.000012580 |
| Install + pause through multisig | 2,894,683 | 0.000321487 | 2,906,523 | 0.000022458 |
| Deploy GenericFillSolver | 631,830 | 0.000070274 | 631,830 | 0.000005030 |
| Replace public trigger permission with solver | 580,763 | 0.000064515 | 579,395 | 0.000004499 |
| Transfer USDC to DAO | 86,143 | 0.000009576 | 87,225 | 0.000000686 |
| Operator: sync | 142,878 | 0.000015870 | 142,232 | 0.000001102 |
| Operator: checkpoint + initial unpause (2 tx) | 177,256 | 0.000019697 | 176,244 | 0.000001378 |
| Operator: pause | 117,729 | 0.000013079 | 117,341 | 0.000000912 |
| Operator: checkpoint + unpause (2 tx) | 160,156 | 0.000017799 | 159,144 | 0.000001247 |
| Operator: checkpoint only | 124,971 | 0.000013883 | 124,325 | 0.000000965 |
| One successful fill | 1,581,387 | 0.000175652 | 847,572 | 0.000006650 |

## Fee inputs

Snapshot: 4 December 2026. Katana block **49,637,631**; Base block **65,950,336**. All ETH is native ETH on the named chain.

| Fee | Katana | Base / Coinage |
| --- | ---: | ---: |
| Execution gas price | 0.051 gwei | 0.007638232 gwei |
| Additional operator fee per gas | 0.06 gwei | 0 |
| Execution + operator cost per 1,000,000 gas | 0.000111 ETH | 0.000007638232 ETH |
| L1 data fee upper bound for a 1,000-byte transaction | 0.000000047554325767 ETH | 0.000000069039957909 ETH |
| Native ETH transfer, 21,000 gas + 200-byte L1 bound | 0.000002341733898880 ETH | 0.000000175986479062 ETH |

Katana’s operator fee is significant: gas used × RPC gas price alone understates the bill. Both chains expose `getOperatorFee(gasUsed)` and `getL1FeeUpperBound(transactionBytes)` at `0x420000000000000000000000000000000000000F`. Recorded operator fees are linear at the sampled gas amounts, with zero fixed fee. Public RPC values, compiled bytecode lengths, stage costs and buffer arithmetic are saved in [evidence/fee-inputs.json](evidence/fee-inputs.json).

The total is `gas × execution gas price + operator fee + L1 data fee bound`. [Base’s fee documentation](https://docs.base.org/specifications/transactions/network-fees) describes these separate charges. [Katana’s network documentation](https://docs.katana.network/katana/technical-reference/network-information/) confirms its CDK OP Stack and EIP-4844 data availability; the Katana oracle reads establish the fee values used here.

## Measurement limits

The Foundry harness calls the existing deployment helpers, production operator runner and production TS fill encoder against actual factory/token/pool/vault contracts on local forks. It is not a broadcast or a receipt. [Raw Katana gas](evidence/gas-katana.json) and [raw Coinage gas](evidence/gas-coinage.json) are saved copies of the successful local run artifacts.

Component publication creates ten templates, registry and setup: **12 transactions**. Setup’s internally created plugin implementation is already included in execution. The harness’s twelve 21,000-gas bases omit creation calldata, so this calculation adds **875,264 gas once** for **56,468 bytes** of compiled initcode and ABI constructor arguments. Nonzero placeholder addresses and same-length metadata URIs make this an approximate upper estimate; actual zero bytes can lower it slightly.

For L1 fees, add 200 envelope/signature bytes per transaction. Direct calls use measured calldata lengths; helper calls use serialized-size allowances of 2,000 bytes for DAO/repository and 16,000 for installation preparation. The 12 component transactions’ total L1 upper bound is **0.000002727925413266 ETH** on Katana and **0.000003960435831526 ETH** on Base.

Helper-stage gas includes script preparation work and conservative intrinsic allowances (35,000 for DAO/repository; 80,000 for installation preparation). Local storage warmth/refunds and production addresses can also change mined gas. The stated 30% funding margin covers estimation uncertainty, not unlimited future fee increases.

## Runtime follow-up

The solver still estimates gas as `gas × gasPrice`. Affordability, low-gas warnings, estimated remaining fills, USD profitability and recorded cost need the additional chain fees. This is priority **W5** in [the roadmap](../solver-service/project-plan/ROADMAP.md). Disabling profit-after-gas for this supervised test does not remove the sender’s need to pay the full fee. The funding table above includes operator and L1 components.
