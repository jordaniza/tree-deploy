// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {Script, console2} from "forge-std/Script.sol";
import {stdJson} from "forge-std/StdJson.sol";
import {Action} from "@aragon/osx-commons-contracts/src/executors/IExecutor.sol";

interface IMultisigProposal {
    function createProposal(
        bytes calldata metadata,
        Action[] calldata actions,
        uint256 allowFailureMap,
        bool approve,
        bool tryExecution,
        uint64 startDate,
        uint64 endDate
    ) external returns (uint256);
}

/// Submit the same action JSON used by Aragon, approving and executing through the 1-of-1 multisig.
contract ExecuteProposal is Script {
    using stdJson for string;

    /// Foundry simulates by default; --broadcast signs with the configured deployer keystore.
    function run(string memory configPath, string memory daoRecordPath, string memory actionsPath) external {
        string memory config = vm.readFile(configPath);
        string memory record = vm.readFile(daoRecordPath);
        require(
            block.chainid == config.readUint(".chainId") && block.chainid == record.readUint(".chainId"), "Wrong chain"
        );
        require(config.readUint(".multisig.minApprovals") == 1, "Requires a 1-of-1 staging multisig");
        address multisig = record.readAddress(".multisig");
        Action[] memory actions = readActions(vm.readFile(actionsPath));
        vm.startBroadcast();
        uint256 proposalId =
            IMultisigProposal(multisig).createProposal("", actions, 0, true, true, 0, uint64(block.timestamp + 1 days));
        vm.stopBroadcast();
        console2.log("Multisig", multisig);
        console2.log("Proposal ID", proposalId);
    }

    /// Read Aragon's decimal-string values explicitly; preserve action order and calldata.
    function readActions(string memory json) public pure returns (Action[] memory actions) {
        actions = new Action[](vm.parseJsonArrayLength(json, "."));
        require(actions.length > 0, "No proposal actions");
        for (uint256 i; i < actions.length; ++i) {
            string memory path = string.concat(".[", vm.toString(i), "]");
            actions[i] = Action(
                json.readAddress(string.concat(path, ".to")),
                vm.parseUint(json.readString(string.concat(path, ".value"))),
                json.readBytes(string.concat(path, ".data"))
            );
        }
    }
}
