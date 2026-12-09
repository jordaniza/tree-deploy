#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

# Cast owns password prompts. Record public results only and continue after a failed unlock.
case "${1:-all}" in
  all) networks=(katana coinage) ;;
  katana|coinage) networks=("$1") ;;
  *) echo 'Usage: wallet-check [katana|coinage|all]' >&2; exit 2 ;;
esac
command -v cast >/dev/null
command -v jq >/dev/null
mkdir -p deployments
report="deployments/wallet-check-$(date -u +%Y%m%dT%H%M%SZ)-$$.jsonl"
failed=0
trap 'echo "Interrupted; completed results remain in $report" >&2; exit 130' INT
for network in "${networks[@]}"; do
  for role in deployer operator solver; do
    account="$network-staging-$role"
    path="${KEYSTORE_DIR:-$HOME/.foundry/keystores}/$account"
    case "$role" in
      deployer) field=deployer ;;
      operator) field=trustedController ;;
      solver) field=solverSigner ;;
    esac
    expected=$(jq -r --arg field "$field" '.[$field]' "config/$network.json")
    actual=
    printf '\n%s\nKeystore: %s\nExpected: %s\n' "$account" "$path" "$expected"
    if [[ ! -f "$path" ]]; then
      status=missing
      echo "Missing keystore; restore this wallet from your backup. Do not replace a funded key."
    elif actual=$(env -u ETH_PASSWORD cast wallet address --keystore "$path"); then
      if [[ "${actual,,}" == "${expected,,}" ]]; then status=ok; else status=address_mismatch; fi
    else
      status=unlock_failed
    fi
    [[ "$status" == ok ]] || failed=$((failed + 1))
    jq -cn --arg account "$account" --arg path "$path" --arg expected "$expected" \
      --arg actual "$actual" --arg status "$status" \
      '{account: $account, path: $path, expected: $expected, actual: $actual, status: $status}' >> "$report"
    printf 'Result: %s\n' "$status"
  done
done
printf '\n%s failed checks. Public results: %s\n' "$failed" "$report"
[[ "$failed" -eq 0 ]]
