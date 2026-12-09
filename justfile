set shell := ["bash", "-euc"]
set positional-arguments
set dotenv-load

network := "katana"
config := "config/" + network + ".json"
records := "deployments/" + network + "-staging"
deployer := network + "-staging-deployer"
operator := network + "-staging-operator"
alchemy_key := env("ALCHEMY_KEY", "")
alchemy_network := if network == "katana" { "katana-mainnet" } else { "base-mainnet" }
# Expand the URL in the shell, keeping credentials out of Just’s echoed commands.
export ETH_RPC_URL := if alchemy_key != "" { "https://" + alchemy_network + ".g.alchemy.com/v2/" + alchemy_key } else { env(uppercase(network) + "_RPC_URL", if network == "katana" { "https://rpc.katana.network" } else { "https://mainnet.base.org" }) }

# Show commands. Transactions simulate unless --broadcast is supplied.
default:
    @just --list

# Install the merged audit build and its dependencies on a fresh checkout.
install:
    forge install --no-git aragon/capital-tree@rev=44e400e126c8de06b18fc5622f85edb3c5ee5809

# Run a command with the Katana staging wallets.
katana +args:
    @just network=katana "$@"

# Run a command with the Coinage staging wallets (Base).
coinage +args:
    @just network=coinage "$@"

# Show the public wallets to fund; no unlock required.
wallets:
    @jq '{chainId, deployer, operator: .trustedController, solver: .solverSigner}' {{config}}

# Prompt with Cast for all six keystores; record failures and address mismatches.
wallet-check client="all":
    @bash scripts/wallet-check.sh "$1"

# Top up operator/solver to 72-hour targets, retaining the deployer's reserve.
fund *flags:
    forge script script/FundWallets.s.sol:FundWallets --sig 'run(string)' {{config}} --rpc-url "$ETH_RPC_URL" --sender "$(jq -r .deployer {{config}})" --account {{deployer}} --slow "$@"

# Create the DAO with the deployer as its sole multisig member.
dao *flags:
    mkdir -p {{records}}
    forge script script/DeployDao.s.sol:DeployDao --sig 'run(string,string)' {{config}} {{records}}/dao.json --rpc-url "$ETH_RPC_URL" --sender "$(jq -r .deployer {{config}})" --account {{deployer}} {{ if flags =~ "(^| )--broadcast( |$)" { "--verify --verify-external" } else { "" } }} "$@"

# Deploy components/setup directly and export permissions + pause for Aragon.
prepare *flags:
    forge script script/PrepareInstallation.s.sol:PrepareInstallation --sig 'run(string,string,string)' {{config}} {{records}}/dao.json {{records}} --rpc-url "$ETH_RPC_URL" --sender "$(jq -r .deployer {{config}})" --account {{deployer}} {{ if flags =~ "(^| )--broadcast( |$)" { "--verify" } else { "" } }} "$@"

# Execute saved installation or solver-authorization actions through the 1-of-1 multisig.
execute proposal *flags:
    @case "$1" in installation|solver-authorization) ;; *) echo 'Use installation or solver-authorization'; exit 1 ;; esac
    shift; forge script script/ExecuteProposal.s.sol:ExecuteProposal --sig 'run(string,string,string)' {{config}} {{records}}/dao.json '{{records}}/{{proposal}}.actions.json' --rpc-url "$ETH_RPC_URL" --sender "$(jq -r .deployer {{config}})" --account {{deployer}} "$@"

# Deploy the solver executor and export its trigger-authorization proposal.
solver *flags:
    forge script ../solver-service/contracts/DeploySolver.s.sol:DeploySolver --sig 'run(string,string,string)' {{config}} {{records}}/installation.json {{records}} --rpc-url "$ETH_RPC_URL" --sender "$(jq -r .deployer {{config}})" --account {{deployer}} {{ if flags =~ "(^| )--broadcast( |$)" { "--verify" } else { "" } }} "$@"

# Pause contract fills, using the operator wallet.
pause *flags:
    @just network={{network}} operate pause "$@"

# Record the DAO's current token balance without resetting accrued budget.
sync *flags:
    @just network={{network}} operate sync "$@"

# Start or reset budget accrual to zero.
checkpoint *flags:
    @just network={{network}} operate checkpoint "$@"

# Reset accrual, then unpause (two ordered operator transactions).
unpause *flags:
    @just network={{network}} operate unpause "$@"

[private]
operate action *flags:
    shift; forge script script/Operate.s.sol:Operate --sig 'run(string,string,string)' {{config}} {{records}}/installation.json '{{action}}' --rpc-url "$ETH_RPC_URL" --sender "$(jq -r .trustedController {{config}})" --account {{operator}} --slow "$@"

# Merge confirmed deployment records into the solver's separate staging config.
export-solver:
    bash scripts/export-solver.sh '{{network}}'

# Compile and run local deployment tests; never broadcasts.
test:
    forge fmt --check
    forge test
