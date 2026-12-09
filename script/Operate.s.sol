// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {Script} from "forge-std/Script.sol";
import {stdJson} from "forge-std/StdJson.sol";
import {CapitalTreePlugin} from "capital-tree/src/CapitalTreePlugin.sol";
import {StreamBudget} from "capital-tree/src/budgets/StreamBudget.sol";

/// Operator transactions use Foundry simulation, keystore signing and broadcast directly.
contract Operate is Script {
    using stdJson for string;

    /// Dispatch one operational command against the saved installation on the selected chain.
    function run(string memory configPath, string memory installationPath, string memory operation) external {
        string memory config = vm.readFile(configPath);
        string memory record = vm.readFile(installationPath);
        require(
            block.chainid == config.readUint(".chainId") && block.chainid == record.readUint(".chainId"), "Wrong chain"
        );
        CapitalTreePlugin plugin = CapitalTreePlugin(record.readAddress(".plugin"));
        StreamBudget budget = StreamBudget(record.readAddress(".budget"));
        require(address(plugin.budget()) == address(budget), "Budget differs from plugin");

        vm.startBroadcast(config.readAddress(".trustedController"));
        execute(plugin, budget, operation);
        vm.stopBroadcast();
    }

    /// Only these four operations are exposed; contract permissions enforce the caller's role.
    function execute(CapitalTreePlugin plugin, StreamBudget budget, string memory operation) public {
        bytes32 command = keccak256(bytes(operation));
        if (command == keccak256("pause")) {
            plugin.pause();
        } else if (command == keccak256("sync")) {
            budget.sync();
        } else if (command == keccak256("checkpoint")) {
            budget.writeCheckpoint();
        } else if (command == keccak256("unpause")) {
            // Reset the offer before resuming. An EOA broadcasts these as two ordered transactions.
            budget.writeCheckpoint();
            plugin.unpause();
        } else {
            revert("Use pause, sync, checkpoint or unpause");
        }
    }
}
