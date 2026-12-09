# Capital Tree deployment

Foundry scripts with thin `just` runners. Existing OSx DAOFactory/multisig infrastructure, tokens and donation vault are inputs. Capital Tree is installed directly for staging, without a PluginRepo or ENS publication. No pools, minting or worker startup. Solver onboarding is a separate command, with its source under `solver-service/contracts/`.

1. `DeployDao.s.sol`: DAOFactory creates the DAO with standard Multisig **1.3**.
2. `PrepareInstallation.s.sol`: deploys only the five components used by the recipe plus registry/setup, calls setup directly, and exports the two-action permissions-and-pause proposal.

Read each `run()` first. Recipe preparation follows `readRecipe` → `validateRecipe` → `buildRecipe`, passing one settings struct. Validation checks donation-vault assets before preparation. The Keep recipe retains bought tokens in the DAO; Donate sends them to the configured vault. Existing upstream implementations are reused, not copied.

## Dependency

Requires Foundry and Capital Tree's merged `main` at `44e400e126c8de06b18fc5622f85edb3c5ee5809`, including its submodules:

```sh
forge install --no-git aragon/capital-tree@rev=44e400e126c8de06b18fc5622f85edb3c5ee5809
forge build
```

Foundry installs Capital Tree directly into `lib/capital-tree`, including its pinned dependencies. Core DAO/plugin scripts have no filesystem dependency on the old orchestrator. The separate solver-onboarding script and optional gas-test encoder are read from the sibling solver-service package. On another machine use the install command above.

Staging uses direct setup, with no Capital Tree PluginRepo, repository name, release/build publication or SetupProcessor. Component metadata uses HTTPS links pinned to the same upstream commit in `config/component-metadata.json`; no IPFS upload is needed. The selected OSx factories were checked on both local forks.

**Before production:** restore the standard registered PluginRepo/SetupProcessor installation path, select production naming/metadata/ownership, and verify OSx discovery and managed removal. Direct staging installations are not recorded by SetupProcessor; their permissions remain controlled by the DAO multisig.

## RPC and explorer verification

Add these to this package's ignored `.env` (see `.env.example`):

```dotenv
ETHERSCAN_API_KEY=your_etherscan_v2_key
ALCHEMY_KEY=your_alchemy_key
```

`dao`, `prepare` and `solver` add `--verify` when `--broadcast` is supplied; Foundry requires broadcasting for verification, so ordinary previews omit it. DAO creation also enables Foundry's `--verify-external` for factory-created contracts. Etherscan V2 endpoints for Base and Katana are configured in `foundry.toml`. A successful deployment is separate from successful verification: inspect Foundry's verification result and the generated proxy/clone addresses after broadcasting. If verification fails, retain the existing receipts/addresses and retry verification rather than deploying again.

A nonempty `ALCHEMY_KEY` selects Base mainnet or Katana mainnet and overrides the corresponding RPC URL. Otherwise `COINAGE_RPC_URL`/`KATANA_RPC_URL` or the public defaults apply. Just exports `ETH_RPC_URL` for Foundry, so the key is not expanded into echoed command lines; the explorer key is also read from the environment. No password settings change.

## Staging commands

Run these from `capital-tree-deploy/`. Requires `just`, Foundry, Bash and `jq`. Use `just coinage ...` for Base mainnet or `just katana ...` for Katana. Keystore names are `<client>-staging-<role>`. Foundry prompts for passwords; no password files or env vars. Optional private RPC overrides are in `.env.example`.

```sh
just katana wallets                 # public addresses to fund
just katana dao                     # simulate; add --broadcast to send
just katana dao --broadcast
just katana prepare                 # simulate; add --broadcast after reviewing
just katana prepare --broadcast
just katana execute installation --broadcast
just katana solver                  # separate GenericFillSolver deployment, simulate first
just katana solver --broadcast
just katana execute solver-authorization --broadcast
just katana export-solver           # merge records into solver-service/examples/katana-staging.json
```

`execute` reads the saved action JSON and creates, approves and executes a proposal in one transaction, with all actions required to succeed. Omit `--broadcast` to simulate. Run each proposal once; for an interrupted broadcast use Foundry receipts and `--resume`, rather than creating another proposal. The same JSON can still be uploaded in Aragon.

The deployer is the only member of the 1-of-1 multisig. The DAO governs the installed plugin; the deployer governs through that multisig. The operator has PAUSE, CHECKPOINT and SYNC only. The solver wallet is `GenericFillSolver.authorized`; **the solver contract**, not the wallet, receives the plugin's TRIGGER permission. The authorization proposal revokes ANY_ADDR and grants that contract. There is no automatic funding or activation.

```sh
just katana pause --broadcast
just katana sync --broadcast
just katana checkpoint --broadcast
just katana unpause --broadcast     # checkpoint, then unpause; always starts fresh
```

Unpause uses two ordered EOA transactions with Foundry `--slow`. A failed second transaction leaves the plugin paused. It is not an atomic batch. For an interrupted broadcast use Foundry `--resume` and its retained journal. Omitting `--broadcast` simulates any of these commands.

Fund the deployer for deployments, operator for control calls, and solver for fills, with **native ETH on the corresponding network**. `just <client> wallets` prints the configured addresses. The fee recipient needs no ETH to receive fees. See [gas estimates and starting wallet balances](GAS-COSTS.md), including execution, operator and L1 data fees.

After deployment/configuration is complete, from `solver-service/`:

```sh
bun dev --instance katana-staging up
# Separate terminal:
bun run tui --instance katana-staging
```

Coinage uses `--instance coinage-staging`. These have separate Compose projects, databases, keys and ports (3050/3051), preserving the existing instances. First startup initializes policy paused. Export reads `dao.json`, `installation.json` and `solver.json`; it rejects mismatched chain/DAO/plugin/signer records and preserves swap/policy settings. `.env.<client>-staging` is created from its checked-in template only if absent; shared credentials still come from the solver's existing `.env`.

**Publication is not required for staging.** Coinage uses the direct [Aerodrome V1 volatile USDC/COINAGE pool](https://dexscreener.com/base/0x0f9c19e1aaf9c989617b6e7154df3e6bc5d143d2); the worker now has its quote adapter and swap encoder. Katana uses Sushi V3 USDC/KAT, fee 500. Both routes are populated in staging examples. New DAO/plugin/solver fields remain placeholders until deployment/export; these configs are not ready to start yet.

Known addresses: OSx infrastructure comes from pinned `lib/capital-tree/lib/just-foundry/networks/{katana,base}.env`. Katana assets/pool come from upstream `AvKatBuybackFork.t.sol`; pool token0/token1/factory were read on-chain on 4 Dec 2026. Base COINAGE is [0xf4d7…8896](https://base.blockscout.com/token/0xf4d7fd100b5b03e51261a2e6a673632ef2c68896), USDC `0x833589fCD6eDb6E08f4c7C32D4f71b54bdA02913`; symbol and the Aerodrome pair were checked on-chain on 4 Dec 2026. Both selected DAO factories and recipe installations have now executed inside pinned local forks. Katana donation also passed with the corrected 231 KAT clip; this does not prove a live deployment.

## Check and fund wallets

```sh
just wallet-check                    # check all six; Cast prompts separately for each wallet
just wallet-check katana             # or check one network
just katana fund                     # simulate operator/solver top-ups from the deployer
just katana fund --broadcast          # unlock deployer once and send with Foundry
just coinage fund --broadcast
```

`wallet-check` compares decrypted public addresses with the config, continues after failures, and exits nonzero if any check fails. It saves public `ok`, `unlock_failed`, `missing` or `address_mismatch` results in `deployments/wallet-check-*.jsonl`. Passwords are handled by Cast; none are saved or passed as command arguments. The default directory is `~/.foundry/keystores`; `KEYSTORE_DIR` can select a different directory. Missing funded keys must be restored, not replaced.

Send native ETH to each network's deployer. From empty operator/solver wallets, `fund` needs **0.02637 ETH on Katana** or **0.00200 ETH on Base**, including a 0.00001 ETH transfer-fee allowance. It tops up to the 72-hour funding targets, retaining the deployer reserve and any excess. Existing recipient balances reduce transfers. Insufficient funding prints the shortfall before sending; actual gas affordability remains Foundry/RPC's responsibility. The script never converts a dollar amount or sends USDC. For interrupted broadcasts use Foundry's `--resume`; a fresh completed-run repeat sends only current deficits.

After the DAO exists, fund it with **50 USDC** separately. Recipe fees currently go to the configured solver signing wallet on each network, as does operator surplus in the staging solver policy.

## Recipe settings

Start with `config/katana.json`. The agreed test is **1-of-1**, with a **1 bp fee**. The fee recipient is the solver signing wallet. Repository and SetupProcessor fields have been removed from both deployment configs. An empty `metadataUri` is allowed; an IPFS URI is passed as UTF-8 metadata.

`trustedController` receives PAUSE on the plugin (pause/unpause), CHECKPOINT on the budget (start/reset accrual) and SYNC on the budget (record the DAO balance). Sync is permissioned in this branch. The controller receives no settings or flow-management permissions; the DAO retains its existing authority. Grants are included in the installation proposal, and the plugin still installs paused.

Amounts are decimal strings in **raw token units**, so precision stays explicit and no custom amount parser is needed:

| Field            | Example                   | Meaning                                      |
| ---------------- | ------------------------- | -------------------------------------------- |
| `amountPerEpoch` | `"100000000"`             | 100 USDC with 6 decimals                     |
| `epochSeconds`   | `604800`                  | One week; accrual is continuous              |
| `maxBudget`      | `"1242920"`                | 1.242920 USDC cap at the sampled quote |
| `demandPerFill`  | `"231000000000000000000"` | 231 KAT with 18 decimals                     |
| `feeBps`         | `1`                       | 0.01% of the recipe's bought-token input     |
| `publicTrigger`  | `false`                   | Governance authorizes the solver contract    |

The cap is fixed, not an oracle-driven multiplier. It is twice the sampled cost of 231 KAT; refresh the quote before deployment. The old 100 KAT target reverts: its 99.99 KAT donation is below the escrow’s 230 KAT minimum. At 231 KAT, the 1 bp fee leaves 230.9769 KAT for donation. This minimum is mutable on-chain. Token/vault addresses come from the existing upstream real-token fork fixture; OSx infrastructure addresses come from the saved Katana installation and network config. Reconfirm the intended contracts before broadcast. The audit build is deployed directly by `prepare`.

For Keep, set `kind` to `keep` and omit `vault`. `config/coinage.json` targets Base mainnet with real COINAGE and USDC. Its clip is 2,426 COINAGE with a 0.538056 USDC cap. Both clients accrue 100 USDC/week: sampled market spend implies about 63 minutes per Katana fill and 27 minutes per Coinage fill, before slippage and market changes. Coinage deliberately retains the smaller clip for faster testing. Both configs disable public triggering until the solver authorization proposal is executed.

## Simulate first

Run from this directory, using an existing funded public deployer address. Set `RPC_URL` privately in your terminal. No key is required for simulation.

```sh
mkdir -p deployments/katana
forge script script/DeployDao.s.sol:DeployDao \
  --sig 'run(string,string)' config/katana.json deployments/katana/dao.json \
  --rpc-url "$RPC_URL" --sender "$DEPLOYER"
```

DAO dry runs do not write or overwrite `dao.json`. After reviewing the simulation, the same command with `--broadcast --account <cast-account>` creates the DAO and writes the address record. Foundry prompts for its password. The flag expresses broadcast intent, not confirmation: check receipts before continuing. A simulated DAO does not exist for a separate RPC run.

```sh
forge script script/PrepareInstallation.s.sol:PrepareInstallation \
  --sig 'run(string,string,string)' \
  config/katana.json deployments/katana/dao.json deployments/katana \
  --rpc-url "$RPC_URL" --sender "$DEPLOYER"
```

The dry run writes only `installation.preview.actions.json` for review. It does not write `installation.json` or overwrite the broadcast proposal. Add `--broadcast --account <cast-account>` to prepare the actual plugin/helpers and write `installation.json` plus `installation.actions.json`. Use a fresh deployment directory for a new installation. For an interrupted broadcast, use Foundry's matching `--resume` invocation and retained broadcast/cache files, not a fresh run with a new nonce. Saved JSON alone is not proof of mined deployment: confirm the preparation receipts before uploading the proposal.

An existing DAO can use a small input record containing `chainId` and `dao` instead of running DeployDao.

## Install through Aragon

After successful preparation receipts, upload `deployments/katana/installation.actions.json` in the multisig proposal action builder. It contains the [documented Aragon Upload format](https://app.aragon.org/help/application/actions/action-builder): an array of `to`, decimal-string `value`, and hex `data`.

The proposal calls the DAO’s `applyMultiTargetPermissions` with the exact permission list returned by setup, then pauses the plugin. Execute both actions together with failures disallowed. No temporary ROOT grant to an external processor is needed. The DAO owns recipe settings and pause permissions. **The stream is not checkpointed or started.** Funding, checkpoint-and-unpause and the later solver authorization flow are separate steps.

`publicTrigger: false` omits the public grant and leaves triggering unauthorized until governance grants a caller. To restrict an existing public installation, revoke ANY_ADDR and grant the solver contract in the same proposal. The worker wallet is authorized by GenericFillSolver; it is not the plugin permission recipient.

`installation.json` records the prepared plugin, budget, OpenFill, controller and tokens. It is an output for later review/onboarding, not a command to launch a worker. Solver-specific settings, including operator surplus and subsidized gas, belong in solver-service.

## Review evidence — 4 December 2026

- `forge build` and `forge fmt --check` pass. Warnings are from pinned upstream dependencies.
- Before the audit-branch update, DAOFactory/Multisig deployment (1-of-1) and Donate preparation both simulated successfully against Katana RPC, with temporary public member/fee addresses in ignored `deployments/review-config.json`. This is evidence for the old deployed build, not the new audit build. No broadcast flag, keys or passwords were used.
- Preparation used the existing test DAO because the newly simulated DAO does not exist on the remote chain. This is not an end-to-end live installation test.
- Before the controller addition, decoded the four exported actions: grant → applyInstallation → pause → revoke. DAO/plugin targets matched the preparation record; all native values were zero; the installation contained nine permission entries.
- On audit pin `44e400e`, both controller tests pass: exact PAUSE/CHECKPOINT/SYNC grants for Donate/Keep with public/private triggering, preserved DAO grants and rejection of an unset controller. Live preparation and installation remain pending; the full local fork now exercises the audit build.
- Staging runners: four Foundry tests pass, including real local-contract pause/sync/checkpoint/restart behavior and application of the solver authorization calldata. Both networks' seven transaction commands select the right sender/account and forward flags (mocked Forge, no broadcasts). Isolated export fixtures verify merging and mismatch rejection. Compose config resolves distinct projects, ports, manifests and signer keystores. Solver suite: 232 passed, 0 failed; external fork tests omitted.
- Foundry records are under `broadcast/*/747474/dry-run/`. Historical `deployments/installation.actions.json` is a simulation artifact, not a proposal to upload to a live DAO. New dry runs use `installation.preview.actions.json` and do not write deployment records.
- Wallets are populated. Fee recipients, the audit-build PluginRepo, Coinage demand/cap and a refreshed Katana cap are still needed. Multisig execution, activation and a real-money fill remain pending.

## Route and gas acceptance — 4 December 2026

The opt-in `test/EstimateGas.t.sol` creates the multisig DAO, deploys the pinned upstream components/setup directly, applies the recipe permissions through the multisig, deploys and authorizes GenericFillSolver, exercises operator commands, and executes a real-pool fill inside a local fork. It calls shared Foundry helpers and the actual TS swap/callback encoders via FFI. It does not sign or broadcast. Current direct-install tests use the configured solver fee recipients and pinned component metadata links.

```sh
RUN_GAS_ESTIMATE=true GAS_NETWORK=katana GAS_RPC_URL=https://rpc.katana.network GAS_BLOCK=49637631 \
  forge test --ffi --match-contract EstimateGasTest -vv
RUN_GAS_ESTIMATE=true GAS_NETWORK=coinage GAS_RPC_URL=https://mainnet.base.org GAS_BLOCK=65950336 \
  forge test --ffi --match-contract EstimateGasTest -vv
```

Both fills pass with the selected clips. Successful execution asserts a reset stream, an empty solver demanded-token balance and surplus delivered to the worker. Funding in the fixture is synthetic; swaps and donations execute the actual forked contracts. Gas measurements include conservative intrinsic allowances around shared script helpers and need a margin; they are estimates, not mined receipt costs. See [GAS-COSTS.md](GAS-COSTS.md) for assumptions, per-stage costs and wallet funding. Public evidence is in `evidence/`; ignored direct simulation outputs are in `deployments/gas-direct-*.json`. The actual Aerodrome QuoteAdapter was also checked read-only against the pinned Base pool.

Wallet tooling evidence: six local Foundry tests pass (including real runner top-ups for both configs, repeat without duplicate funding, wrong-chain rejection and insufficient-reserve rejection). Isolated mocked-Cast checks cover all six wallets, continuation after failed unlocks, missing files and address mismatch, plus single-network success and public JSONL reports. Just forwarding of network/account/slow/broadcast flags is checked. No real keystores unlocked and no live transfers sent by these tests.

Direct-install acceptance (4 December): six local Foundry tests pass, and full fresh deployment → multisig permissions/pause → authorization → operator commands → real-pool fill passes on both Base and Katana local forks. Actual solver callback encoders are shared with the runtime. No live broadcasts. Earlier repository-based gas/evidence files are retained as historical estimates; new direct-run gas is in `evidence/gas-direct-{coinage,katana}.json`.

Verification wiring checked: ten mocked network/command combinations confirm deploy-only verification, DAO factory verification, Alchemy precedence and RPC fallback without keys in echoed commands. Foundry configuration parses and local tests pass. Explorer verification itself awaits a supplied API key and deployed addresses.

Recipe-scoped preparation: each new registry contains StreamBudget, OpenFillAction, WeightSplitter, TransferAction and either KeepAction (Coinage) or VaultDonateAction (Katana). Existing deployments remain valid. Eight local Foundry tests pass, including the exact component sets for both recipes; the opt-in fork test was not rerun for this change.
