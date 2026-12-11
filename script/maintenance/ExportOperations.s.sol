// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {stdJson} from "forge-std/StdJson.sol";
import {ActionWriter} from "../../utils/ActionWriter.sol";
import {Action} from "@aragon/osx-commons-contracts/src/executors/IExecutor.sol";
import {CapitalTreePlugin} from "capital-tree/src/CapitalTreePlugin.sol";
import {StreamBudget} from "capital-tree/src/budgets/StreamBudget.sol";
import {OpenFillAction} from "capital-tree/src/actions/OpenFillAction.sol";

/// Export governance operations without unlocking a controller or broadcasting transactions.
contract ExportOperations is ActionWriter {
    using stdJson for string;

    /// Read desired settings and verify the saved installation before writing proposal calldata.
    function run(string memory configPath, string memory recordPath, string memory operation, string memory output)
        external
    {
        string memory config = vm.readFile(configPath);
        string memory record = vm.readFile(recordPath);
        require(
            block.chainid == config.readUint(".chainId") && block.chainid == record.readUint(".chainId"), "Wrong chain"
        );
        CapitalTreePlugin plugin = CapitalTreePlugin(record.readAddress(".plugin"));
        StreamBudget budget = StreamBudget(record.readAddress(".budget"));
        require(address(plugin.dao()) == record.readAddress(".dao"), "DAO differs from plugin");
        require(address(plugin.budget()) == address(budget), "Budget differs from plugin");
        require(
            address(plugin.nodes()[0].action) == record.readAddress(".openFillAction"), "OpenFill differs from plugin"
        );
        writeActions(buildActions(plugin, budget, operation, config), output);
    }

    /// Checkpoint and unpause are one ordered DAO batch; no partial activation is allowed.
    function buildActions(CapitalTreePlugin plugin, StreamBudget budget, string memory operation, string memory config)
        public
        view
        returns (Action[] memory actions)
    {
        bytes32 op = keccak256(bytes(operation));
        actions = new Action[](op == keccak256("unpause") ? 2 : 1);
        if (op == keccak256("unpause")) {
            actions[0] = Action(address(budget), 0, abi.encodeCall(StreamBudget.writeCheckpoint, ()));
            actions[1] = Action(address(plugin), 0, abi.encodeCall(CapitalTreePlugin.unpause, ()));
        } else if (op == keccak256("pause")) {
            actions[0] = Action(address(plugin), 0, abi.encodeCall(CapitalTreePlugin.pause, ()));
        } else if (op == keccak256("sync")) {
            actions[0] = Action(address(budget), 0, abi.encodeCall(StreamBudget.sync, ()));
        } else if (op == keccak256("checkpoint")) {
            actions[0] = Action(address(budget), 0, abi.encodeCall(StreamBudget.writeCheckpoint, ()));
        } else if (op == keccak256("set-rate")) {
            actions[0] = Action(
                address(budget),
                0,
                abi.encodeCall(
                    StreamBudget.setRate,
                    (vm.parseUint(config.readString(".recipe.amountPerEpoch")), config.readUint(".recipe.epochSeconds"))
                )
            );
        } else if (op == keccak256("set-cap")) {
            actions[0] = Action(
                address(budget),
                0,
                abi.encodeCall(StreamBudget.setMaxBudget, (vm.parseUint(config.readString(".recipe.maxBudget"))))
            );
        } else if (op == keccak256("set-fill")) {
            // Read the target from the installed tree, never from untrusted operation settings.
            actions[0] = Action(
                address(plugin.nodes()[0].action),
                0,
                abi.encodeCall(
                    OpenFillAction.setDemandPerFill, (vm.parseUint(config.readString(".recipe.demandPerFill")))
                )
            );
        } else {
            revert("Unknown operator action");
        }
    }
}
