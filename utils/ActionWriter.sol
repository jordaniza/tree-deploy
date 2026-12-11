// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {stdJson} from "forge-std/StdJson.sol";
import {Script} from "forge-std/Script.sol";
import {Action} from "@aragon/osx-commons-contracts/src/executors/IExecutor.sol";

/// Plain Aragon action arrays, shared by installation, operations and signer authorization.
contract ActionWriter is Script {
    using stdJson for string;

    /// Read the same plain action array without a separate proposal-execution script.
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

    /// Preserve action order, decimal wei values and literal calldata for proposal import.
    function writeActions(Action[] memory actions, string memory path) public {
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
}
