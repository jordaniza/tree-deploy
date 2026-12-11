set shell := ["bash", "-euc"]
set positional-arguments
set dotenv-load

network := "katana"
alchemy_key := env("ALCHEMY_KEY", "")
alchemy_network := if network == "katana" { "katana-mainnet" } else { "base-mainnet" }
# Expand the URL in the shell, keeping credentials out of Just’s echoed commands.
export ETH_RPC_URL := if alchemy_key != "" { "https://" + alchemy_network + ".g.alchemy.com/v2/" + alchemy_key } else { env(uppercase(network) + "_RPC_URL", if network == "katana" { "https://rpc.katana.network" } else { "https://mainnet.base.org" }) }

# Show commands. Transactions simulate unless --broadcast is supplied.
default:
    @just --list

# Regenerate our explicit permission-change grid; no RPC, signing or broadcasting.
permission-review:
    forge script script/maintenance/ExportPermissionManifest.s.sol:ExportPermissionManifest --sig 'run()'
    python3 scripts/sync-permission-diagram.py

# Install the merged audit build and its dependencies on a fresh checkout.
install:
    forge install --no-git aragon/capital-tree@rev=4c30a4ddd45e342f2117a2d553f4fede24bac814

# Run a command with the Katana staging wallets.
katana +args:
    @just network=katana "$@"

# Run a command with the Coinage staging wallets (Base).
coinage +args:
    @just network=coinage "$@"

# Compile and run local deployment tests; never broadcasts.
test:
    forge fmt --check script utils test
    forge test

# New staging wallets only: top up KMS from the deployer and retain deployment gas. Simulates by default.
fund-staging *flags:
    forge script script/funding/FundStaging.s.sol:{{ if network == "coinage" { "FundCoinageStaging" } else { "FundKatanaStaging" } }} --sig 'run()' --rpc-url "$ETH_RPC_URL" --account {{ if network == "coinage" { "capital-tree-coinage-base-deployer-2026-12" } else { "capital-tree-katana-deployer-2026-12" } }} --slow "$@"

# New release: explicit configuration, record directory and transaction account. Use coinage/katana prefix.
release-dao release_config directory account *flags:
    mkdir -p '{{directory}}'
    shift 3; forge script script/DeployDao.s.sol:DeployDao --sig 'run(string,string)' '{{release_config}}' '{{directory}}/dao.json' --rpc-url "$ETH_RPC_URL" --sender "$(jq -r .deployer '{{release_config}}')" --account '{{account}}' {{ if flags =~ "(^| )--broadcast( |$)" { "--verify --verify-external" } else { "" } }} "$@"

# Prepare a new staging installation and separate operational/registry DAO proposals.
release-prepare release_config directory account *flags:
    shift 3; forge script script/PrepareInstallation.s.sol:PrepareInstallation --sig 'run(string,string,string)' '{{release_config}}' '{{directory}}/dao.json' '{{directory}}' --rpc-url "$ETH_RPC_URL" --sender "$(jq -r .deployer '{{release_config}}')" --account '{{account}}' {{ if flags =~ "(^| )--broadcast( |$)" { "--verify" } else { "" } }} "$@"

# Install and pause through the bootstrap Aragon plugin; revoke any direct deployer EXECUTE.
release-complete release_config directory account *flags:
    shift 3; forge script script/CompleteInstallation.s.sol:CompleteInstallation --sig 'run(string,string)' '{{release_config}}' '{{directory}}' --rpc-url "$ETH_RPC_URL" --sender "$(jq -r .deployer '{{release_config}}')" --account '{{account}}' "$@"

# Replace both bootstrap memberships atomically. Refuses unset final signers or live old proposals.
release-handover release_config directory account *flags:
    shift 3; forge script script/HandoverGovernance.s.sol:HandoverGovernance --sig 'run(string,string)' '{{release_config}}' '{{directory}}' --rpc-url "$ETH_RPC_URL" --sender "$(jq -r .deployer '{{release_config}}')" --account '{{account}}' "$@"

# Onboard KMS now or later. Use a fresh solver directory for each immutable signing identity.
release-solver release_config installation solver_directory account *flags:
    test ! -e '{{solver_directory}}/solver.json' || { echo 'Use a fresh solver directory'; exit 1; }
    forge script utils/ReleaseConfig.sol:ReleaseConfig --sig 'run(string)' '{{release_config}}' --rpc-url "$ETH_RPC_URL"
    mkdir -p '{{solver_directory}}'
    shift 4; forge script ../solver-service/contracts/DeploySolver.s.sol:DeploySolver --sig 'run(string,string,string)' '{{release_config}}' '{{installation}}' '{{solver_directory}}' --rpc-url "$ETH_RPC_URL" --sender "$(jq -r .deployer '{{release_config}}')" --account '{{account}}' {{ if flags =~ "(^| )--broadcast( |$)" { "--verify" } else { "" } }} "$@"

# Read-only export: revoke public/retired executors, grant the new one; import into the operational DAO.
release-authorize release_config installation solver_record output retired="[]":
    forge script script/maintenance/AuthorizeSolver.s.sol:AuthorizeSolver --sig 'run(string,string,string,address[],string)' '{{release_config}}' '{{installation}}' '{{solver_record}}' '{{retired}}' '{{output}}' --rpc-url "$ETH_RPC_URL"

# Read-only export: pause/sync/checkpoint/unpause/set-rate/set-fill/set-cap from the reviewed config.
release-operate release_config installation operation output:
    forge script script/maintenance/ExportOperations.s.sol:ExportOperations --sig 'run(string,string,string,string)' '{{release_config}}' '{{installation}}' '{{operation}}' '{{output}}' --rpc-url "$ETH_RPC_URL"
