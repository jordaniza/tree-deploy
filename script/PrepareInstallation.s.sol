// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {VmSafe} from "forge-std/Script.sol";
import {stdJson} from "forge-std/StdJson.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {PermissionManager} from "@aragon/osx/core/permission/PermissionManager.sol";
import {ComponentRegistry} from "capital-tree/src/registry/ComponentRegistry.sol";
import {StreamBudget} from "capital-tree/src/budgets/StreamBudget.sol";
import {OpenFillAction} from "capital-tree/src/actions/OpenFillAction.sol";
import {TransferAction} from "capital-tree/src/actions/TransferAction.sol";
import {KeepAction} from "capital-tree/src/actions/KeepAction.sol";
import {VaultDonateAction} from "capital-tree/src/actions/VaultDonateAction.sol";
import {WeightSplitter} from "capital-tree/src/splitters/WeightSplitter.sol";
import {Deploy} from "capital-tree/script/Deploy.s.sol";
import {IDAO} from "@aragon/osx-commons-contracts/src/dao/IDAO.sol";
import {IPluginSetup} from "@aragon/osx-commons-contracts/src/plugin/setup/IPluginSetup.sol";
import {Action} from "@aragon/osx-commons-contracts/src/executors/IExecutor.sol";
import {CapitalTreePlugin} from "capital-tree/src/CapitalTreePlugin.sol";
import {CapitalTreePluginSetup as Setup} from "capital-tree/src/setup/CapitalTreePluginSetup.sol";
import {IDonationVault} from "capital-tree/src/interfaces/IDonationVault.sol";
import {Recipes} from "capital-tree/script/Recipes.sol";
import {PAUSE_PERMISSION_ID, CHECKPOINT_PERMISSION_ID, SYNC_PERMISSION_ID} from "capital-tree/src/lib/constants.sol";

/// Prepare a recipe against existing assets; the multisig executes the exported installation actions.
contract PrepareInstallation is Deploy {
    using stdJson for string;

    struct RecipeSettings {
        string kind;
        Recipes.Stream stream;
        Recipes.Swap swap;
        IDonationVault vault;
        address feeRecipient;
        uint256 feeBps;
        bool publicTrigger;
        address trustedController;
    }

    /// Deploy the prepared plugin/helpers, then export addresses and the install-and-pause proposal.
    function run(string memory configPath, string memory daoRecordPath, string memory outputDirectory) external {
        string memory config = vm.readFile(configPath);
        string memory daoRecord = vm.readFile(daoRecordPath);
        require(
            block.chainid == config.readUint(".chainId") && block.chainid == daoRecord.readUint(".chainId"),
            "Wrong chain"
        );
        address dao = daoRecord.readAddress(".dao");
        require(dao.code.length > 0, "DAO is not deployed");
        vm.startBroadcast();
        Setup setup = deployComponents(dao, config.readString(".recipe.kind"));
        (address plugin, IPluginSetup.PreparedSetupData memory prepared) = prepare(config, dao, setup);
        vm.stopBroadcast();
        Action[] memory actions = installationActions(dao, plugin, prepared);
        if (vm.isContext(VmSafe.ForgeContext.ScriptBroadcast)) {
            writeActions(actions, string.concat(outputDirectory, "/installation.actions.json"));
            writeDeployment(config, dao, plugin, setup, outputDirectory);
        } else {
            // Review dry-run calldata without replacing records from a broadcast run.
            writeActions(actions, string.concat(outputDirectory, "/installation.preview.actions.json"));
        }
    }

    /// Deploy four shared components and the recipe's leaf; reuse upstream metadata registration.
    function deployComponents(address dao, string memory kind) public returns (Setup setup) {
        bool keep = keccak256(bytes(kind)) == keccak256("keep");
        require(keep || keccak256(bytes(kind)) == keccak256("donate"), "Unknown recipe");
        string memory metadata = vm.readFile("config/component-metadata.json");
        ComponentRegistry.Registration[] memory components = new ComponentRegistry.Registration[](5);
        components[0] = _registration(Recipes.STREAM_BUDGET, "StreamBudget", address(new StreamBudget()), metadata);
        components[1] = _registration(Recipes.OPEN_FILL, "OpenFillAction", address(new OpenFillAction()), metadata);
        components[2] =
            _registration(Recipes.WEIGHT_SPLITTER, "WeightSplitter", address(new WeightSplitter()), metadata);
        components[3] = _registration(Recipes.TRANSFER, "TransferAction", address(new TransferAction()), metadata);
        if (keep) {
            components[4] = _registration(Recipes.KEEP, "KeepAction", address(new KeepAction()), metadata);
        } else {
            components[4] =
                _registration(Recipes.VAULT_DONATE, "VaultDonateAction", address(new VaultDonateAction()), metadata);
        }
        ComponentRegistry registry = new ComponentRegistry(IDAO(dao), components);
        return new Setup(registry);
    }

    /// Let the existing setup build the recipe and return its exact permission list directly.
    function prepare(string memory config, address dao, Setup setup)
        public
        returns (address plugin, IPluginSetup.PreparedSetupData memory prepared)
    {
        RecipeSettings memory settings = readRecipe(config);
        validateRecipe(settings);
        Setup.InstallParams memory recipe = buildRecipe(settings, dao);
        return setup.prepareInstallation(dao, abi.encode(recipe));
    }

    /// Read raw-unit recipe settings once; Keep does not need a vault address.
    function readRecipe(string memory config) public pure returns (RecipeSettings memory settings) {
        settings.kind = config.readString(".recipe.kind");
        settings.stream = Recipes.Stream(
            IERC20(config.readAddress(".recipe.offeredToken")),
            vm.parseUint(config.readString(".recipe.amountPerEpoch")),
            vm.parseUint(config.readString(".recipe.maxBudget")),
            config.readUint(".recipe.epochSeconds")
        );
        settings.swap = Recipes.Swap(
            IERC20(config.readAddress(".recipe.demandedToken")),
            vm.parseUint(config.readString(".recipe.demandPerFill"))
        );
        settings.feeBps = config.readUint(".recipe.feeBps");
        settings.feeRecipient = config.readAddress(".recipe.feeRecipient");
        settings.publicTrigger = config.readBool(".recipe.publicTrigger");
        settings.trustedController = config.readAddress(".trustedController");
        if (keccak256(bytes(settings.kind)) == keccak256("donate")) {
            settings.vault = IDonationVault(config.readAddress(".recipe.vault"));
        }
    }

    /// Check common fee terms and that donations go to a vault holding the demanded token.
    function validateRecipe(RecipeSettings memory settings) public view {
        require(settings.trustedController != address(0), "Set trusted controller address");
        require(settings.feeBps > 0 && settings.feeBps < 10_000, "Invalid fee rate");
        require(settings.feeRecipient != address(0), "Set fee recipient address");
        if (keccak256(bytes(settings.kind)) == keccak256("donate")) {
            require(address(settings.vault).code.length > 0, "Vault is not deployed");
            require(
                settings.vault.asset() == address(settings.swap.demandedToken),
                "Vault asset differs from demanded token"
            );
        }
    }

    /// Build the upstream recipe from validated settings; the DAO controls settings and pausing.
    function buildRecipe(RecipeSettings memory settings, address dao)
        public
        pure
        returns (Setup.InstallParams memory recipe)
    {
        if (keccak256(bytes(settings.kind)) == keccak256("donate")) {
            recipe = Recipes.buybackAndDonate(
                dao, dao, settings.stream, settings.swap, settings.vault, settings.feeRecipient, settings.feeBps
            );
        } else if (keccak256(bytes(settings.kind)) == keccak256("keep")) {
            recipe = Recipes.buyback(
                dao, dao, settings.stream, settings.swap, settings.feeRecipient, uint32(settings.feeBps * 100)
            );
            recipe.nodes[1].action.id = Recipes.KEEP;
        } else {
            revert("Unknown recipe");
        }
        if (!settings.publicTrigger) {
            // Upstream puts ANY_ADDR trigger first and the DAO's pause permission second.
            Setup.Grant memory pausePermission = recipe.pluginPermissions[1];
            recipe.pluginPermissions = new Setup.Grant[](1);
            recipe.pluginPermissions[0] = pausePermission;
        }
        // The controller can pause/unpause, reset accrual and sync the DAO balance.
        recipe.pluginPermissions =
            appendGrant(recipe.pluginPermissions, Setup.Grant(settings.trustedController, PAUSE_PERMISSION_ID));
        recipe.budget.permissions =
            appendGrant(recipe.budget.permissions, Setup.Grant(settings.trustedController, CHECKPOINT_PERMISSION_ID));
        recipe.budget.permissions =
            appendGrant(recipe.budget.permissions, Setup.Grant(settings.trustedController, SYNC_PERMISSION_ID));
    }

    /// Add a controller permission without replacing the recipe's existing DAO grants.
    function appendGrant(Setup.Grant[] memory existing, Setup.Grant memory extra)
        internal
        pure
        returns (Setup.Grant[] memory grants)
    {
        grants = new Setup.Grant[](existing.length + 1);
        for (uint256 i; i < existing.length; ++i) {
            grants[i] = existing[i];
        }
        grants[existing.length] = extra;
    }

    /// The DAO applies the setup's permissions and pauses the plugin in one multisig execution.
    function installationActions(address dao, address plugin, IPluginSetup.PreparedSetupData memory prepared)
        public
        pure
        returns (Action[] memory actions)
    {
        actions = new Action[](2);
        actions[0] =
            Action(dao, 0, abi.encodeCall(PermissionManager.applyMultiTargetPermissions, (prepared.permissions)));
        actions[1] = Action(plugin, 0, abi.encodeCall(CapitalTreePlugin.pause, ()));
    }

    /// Aragon Upload accepts a bare array of to/value/data, with value as a decimal wei string.
    function writeActions(Action[] memory actions, string memory path) internal {
        string memory json = "[";
        for (uint256 i; i < actions.length; ++i) {
            if (i > 0) json = string.concat(json, ",");
            json = string.concat(
                json,
                '{"to":"',
                vm.toString(actions[i].to),
                '","value":"',
                vm.toString(actions[i].value),
                '","data":"',
                vm.toString(actions[i].data),
                '"}'
            );
        }
        vm.writeJson(string.concat(json, "]"), path);
    }

    /// Record the prepared addresses; the proposal and broadcast receipts still need checking.
    function writeDeployment(string memory config, address dao, address plugin, Setup setup, string memory directory)
        internal
    {
        // These calls accumulate fields in one in-memory "installation" object; the last returns all fields.
        vm.serializeString("installation", "status", "prepared-check-foundry-receipts-and-execute-proposal");
        vm.serializeUint("installation", "chainId", block.chainid);
        vm.serializeString("installation", "installationMode", "direct-setup");
        vm.serializeAddress("installation", "setup", address(setup));
        vm.serializeAddress("installation", "registry", address(setup.registry()));
        vm.serializeAddress("installation", "dao", dao);
        vm.serializeAddress("installation", "plugin", plugin);
        vm.serializeAddress("installation", "trustedController", config.readAddress(".trustedController"));
        vm.serializeAddress("installation", "budget", address(CapitalTreePlugin(plugin).budget()));
        // Both supported recipes place OpenFill at the root (node 0).
        vm.serializeAddress("installation", "openFillAction", address(CapitalTreePlugin(plugin).nodes()[0].action));
        vm.serializeAddress("installation", "offeredToken", config.readAddress(".recipe.offeredToken"));
        string memory record =
            vm.serializeAddress("installation", "demandedToken", config.readAddress(".recipe.demandedToken"));
        // Only writeJson touches the filesystem; run() calls this helper only with --broadcast.
        vm.writeJson(record, string.concat(directory, "/installation.json"));
    }
}
