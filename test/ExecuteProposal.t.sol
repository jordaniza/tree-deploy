// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {Test} from "forge-std/Test.sol";
import {ExecuteProposal} from "../script/ExecuteProposal.s.sol";
import {Action} from "@aragon/osx-commons-contracts/src/executors/IExecutor.sol";

contract ExecuteProposalTest is Test {
    /// Aragon JSON uses decimal strings for ETH values; keep order and calldata unchanged.
    function testReadAragonActions() public {
        ExecuteProposal runner = new ExecuteProposal();
        Action[] memory actions = runner.readActions(
            '[{"to":"0x0000000000000000000000000000000000000001","value":"123","data":"0x1234"},{"to":"0x0000000000000000000000000000000000000002","value":"0","data":"0xabcd"}]'
        );
        assertEq(actions.length, 2);
        assertEq(actions[0].to, address(1));
        assertEq(actions[0].value, 123);
        assertEq(actions[0].data, hex"1234");
        assertEq(actions[1].to, address(2));
        assertEq(actions[1].value, 0);
        assertEq(actions[1].data, hex"abcd");
        vm.expectRevert(bytes("No proposal actions"));
        runner.readActions("[]");
    }
}
