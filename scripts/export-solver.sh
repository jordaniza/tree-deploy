#!/usr/bin/env bash
set -euo pipefail

# Merge public records only; leave policy and swap selection in the solver's config.
network=${1:?Use katana or coinage}
case "$network" in katana|coinage) ;; *) echo 'Use katana or coinage' >&2; exit 1 ;; esac
records="deployments/$network-staging"
target="../solver-service/examples/$network-staging.json"
temp=$(mktemp)
trap 'rm -f "$temp"' EXIT
jq --slurpfile dao "$records/dao.json" \
   --slurpfile installation "$records/installation.json" \
   --slurpfile solver "$records/solver.json" \
   --slurpfile config "config/$network.json" '
  if (.chainId != $dao[0].chainId or .chainId != $installation[0].chainId or
      .chainId != $solver[0].chainId or .chainId != $config[0].chainId or
      $dao[0].dao != $installation[0].dao or $dao[0].dao != $solver[0].dao or
      $installation[0].plugin != $solver[0].plugin or
      ($solver[0].signerAddress | ascii_downcase) != ($config[0].solverSigner | ascii_downcase))
  then error("Deployment records do not describe the same chain, DAO, plugin and signer") else . end |
  .signerAddress = $solver[0].signerAddress |
  .contracts = ($installation[0] | {dao, plugin, budget, openFillAction, offeredToken, demandedToken}) |
  .contracts.solver = $solver[0].solver
' "$target" > "$temp"
cat "$temp" > "$target"
env_file="../solver-service/.env.$network-staging"
if [ ! -e "$env_file" ]; then
  cp "../solver-service/contracts/$network-staging.env.example" "$env_file"
fi
echo "Updated $target. Confirm receipts and execute solver-authorization.actions.json before starting."
