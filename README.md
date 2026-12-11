# Capital Tree deployment

Fresh staging deploys for Coinage on Base and Katana. One Capital Tree DAO hosts **two OSx Multisig 1.3 plugins**: Aragon team and protocol team. Each initially has the throwaway deployer as its only member, with one approval required. Final members and thresholds will be supplied later.

Both plugins have DAO EXECUTE and direct Capital Tree administrative permissions. They use the upstream OSx Executor through delegatecall, so direct actions originate at the plugin address. DAO permission changes are wrapped in DAO.execute. The deployer receives no direct ROOT grant; its temporary authority is its multisig membership.

[Addresses and parameters](DEPLOYMENT-REVIEW.md) · [Permission table source](utils/DeploymentPermissions.sol) · [Visual and grid](output/staging-permissions-browser.html)

The four deployment entry points are at the top of `script/`. Shared helpers live in `utils/`; optional tools are under `script/maintenance/` and `script/funding/`.

## Four deployment steps

Run from this directory. Each command simulates unless `--broadcast` is explicitly added. Check the preceding broadcast receipts before proceeding; files alone do not prove successful transactions.

```sh
just coinage release-dao config/releases/coinage-staging-v2.json deployments/coinage-staging-2026-12-11-v2 capital-tree-coinage-base-deployer-2026-12
just coinage release-prepare config/releases/coinage-staging-v2.json deployments/coinage-staging-2026-12-11-v2 capital-tree-coinage-base-deployer-2026-12
just coinage release-complete config/releases/coinage-staging-v2.json deployments/coinage-staging-2026-12-11-v2 capital-tree-coinage-base-deployer-2026-12
# Later, after filling governance.aragon / governance.protocol members and minApprovals:
just coinage release-handover config/releases/coinage-staging-v2.json deployments/coinage-staging-2026-12-11-v2 capital-tree-coinage-base-deployer-2026-12
```

For Katana, use the `just katana` prefix, `katana-staging-v2.json`, `deployments/katana-staging-2026-12-11-v2`, and account `capital-tree-katana-deployer-2026-12`.

- **DAO:** deploys the standard executor and creates the DAO with both governance plugins. Their addresses are saved in `dao.json` and resolved automatically during preparation.
- **Prepare:** deploys the Capital Tree components and exports `permissions.json`, `installation.actions.json`, and the separate `registry-authorization.actions.json`.
- **Complete:** the deployer submits and executes the installation through the Aragon plugin. Permissions and pause are atomic; any direct deployer EXECUTE is revoked. The plugin remains paused and stream accrual has not started.
- **Handover:** adds each team's final members, sets its threshold, removes the deployer from both, and revokes direct deployer EXECUTE in one atomic proposal. Empty lists, duplicates, zero addresses and retaining the deployer are rejected. Both memberships and thresholds are checked afterward.

OSx proposals preserve their membership snapshots. Handover scans both plugins' mined proposal history and refuses any unexecuted, unexpired proposal, even if unapproved. Do not submit parallel bootstrap transactions during handover. Removing a member alone does not cancel old proposals.

Registry authorization is a separate proposal through the network management DAO. Neither governance plugin can bypass that authority. Import its exported array there with all actions required to succeed.

Use a fresh directory for this restart. Existing Base deployment `deployments/coinage-staging-2026-12-11` is historical and must not be resumed into the new architecture. For an interrupted **new** broadcast, check the journal and on-chain state before using Foundry `--resume`; do not delete records to retry.

## Optional operations

`release-solver` delegates deployment to the sibling solver-service contract script. `release-authorize` exports the DAO proposal granting the executor TRIGGER and revoking public/retired executors. KMS onboarding can wait; no team plugin receives initial TRIGGER. The solver's signer is immutable, so signer rotation requires a replacement executor.

`release-operate` exports pause, sync, checkpoint, unpause, set-rate, set-fill and set-cap actions. Unpause checkpoints first in the same batch. Direct component actions can be executed by either team plugin; permission-management actions must go through DAO.execute.

`fund-staging` optionally funds the configured KMS address; it is not a deployment prerequisite. `scripts/create-verified-keystore.sh` and `scripts/check-keystore-password.sh` remain available for local wallet checks. Keys stay outside this repository.

`just permission-review` regenerates the visual and permission grid. It lists custom release changes; upstream standard DAO/setup grants remain in their own source and the complete setup export.

## Build and verify

Capital Tree is pinned to `4c30a4ddd45e342f2117a2d553f4fede24bac814`. Use `just install` on a fresh checkout, then:

```sh
just test
RUN_RELEASE_FORKS=true forge test --match-contract DualGovernanceForkTest -vv
```

The fork rehearsal uses the real pinned factory/setup on both networks and tests installation, direct plugin calls, atomic handover, old-proposal checks and post-handover approvals. Unit tests cover permissions, settlement, solver rotation and funding. Tests never broadcast.

Just reads RPC/explorer credentials from the ignored `.env`: `ALCHEMY_KEY`, `ETHERSCAN_API_KEY`, or the public RPC defaults. Verification failure is separate from transaction failure; retain successful deployment records and retry verification rather than redeploying.

Production templates retain their separate deployers but are not ready to deploy: the registered Capital Tree PluginRepo/SetupProcessor path and production governance inputs remain pending. Staging uses direct setup.

Live deployment records, Foundry journals and mined receipt evidence are retained. Obsolete configs are preserved under `deployments/config-snapshots/pre-v2`; the old EOA/nested-governance runners and stale gas/quote snapshots have been removed.
