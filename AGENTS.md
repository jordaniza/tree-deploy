# Contract deployment

Keep this package Solidity + Foundry. Prefer short, explicit scripts over a deployment framework. Reuse upstream OSx factories and Capital Tree recipes; do not copy their implementation.

This package creates a multisig DAO and prepares its Capital Tree installation against existing tokens and vaults. No pools, token minting or worker lifecycle. Just delegates separate solver onboarding to `../solver-service/contracts/DeploySolver.s.sol`, using the same pinned Foundry dependency. Export plain Aragon action arrays. Leave installation paused; never broadcast as part of a build or test. Operator unpause must checkpoint first; with an EOA these are two ordered transactions, using Foundry --slow.

Keep keys outside the package. Preserve deployment and Foundry records. DAO/installation records are written only in Foundry's broadcast context; preparation dry runs export a separate preview proposal. Neither a broadcast flag nor a generated file proves mined execution: check Foundry receipts.

Staging uses direct CapitalTreePluginSetup preparation and a DAO multisig permission/pause proposal. Do not require PluginRepo/ENS/SetupProcessor fields in staging JSON. Standard registered OSx installation, metadata/ownership and lifecycle/discovery checks are a pre-production TODO.
