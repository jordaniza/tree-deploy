// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {Fixture} from "capital-tree/test/helpers/Fixture.sol";
import {CapitalTreePlugin} from "capital-tree/src/CapitalTreePlugin.sol";
import {StreamBudget} from "capital-tree/src/budgets/StreamBudget.sol";
import {GenericFillSolver} from "capital-tree/src/solvers/GenericFillSolver.sol";
import {
    PAUSE_PERMISSION_ID,
    CHECKPOINT_PERMISSION_ID,
    SYNC_PERMISSION_ID,
    TRIGGER_PERMISSION_ID
} from "capital-tree/src/lib/constants.sol";
import {Operate} from "../script/Operate.s.sol";
import {DeploySolver} from "solver-contracts/DeploySolver.s.sol";

/// Reuse the upstream local DAO fixture; no RPC, deployed funds or live signatures.
contract OperationsTest is Fixture {
    /// Check actual contract state changes, including sync retaining accrual and checkpoint clearing it.
    function testOperatorCommandsRespectPermissionsAndUpdateState() public {
        StreamBudget budget = _deployBudget(RATE, STREAM_CAP);
        CapitalTreePlugin plugin = _deployPlugin(budget, _one(keep));
        Operate operations = new Operate();
        vm.expectRevert();
        operations.execute(plugin, budget, "pause");
        vm.expectRevert();
        operations.execute(plugin, budget, "sync");
        vm.expectRevert();
        operations.execute(plugin, budget, "checkpoint");

        dao.grant(address(plugin), address(operations), PAUSE_PERMISSION_ID);
        dao.grant(address(budget), address(operations), SYNC_PERMISSION_ID);
        dao.grant(address(budget), address(operations), CHECKPOINT_PERMISSION_ID);
        operations.execute(plugin, budget, "pause");
        assertTrue(plugin.paused());
        vm.warp(block.timestamp + EPOCH / 2);
        uint256 accrued = _available(budget);
        tokenA.mint(address(dao), 1 ether);
        operations.execute(plugin, budget, "sync");
        assertEq(budget.lastSeenBalance(), tokenA.balanceOf(address(dao)));
        assertEq(_available(budget), accrued);
        operations.execute(plugin, budget, "checkpoint");
        assertEq(_available(budget), 0);
        vm.warp(block.timestamp + EPOCH / 2);
        assertGt(_available(budget), 0);
        operations.execute(plugin, budget, "unpause");
        assertFalse(plugin.paused());
        assertEq(_available(budget), 0, "unpause must discard the old accrued offer");
        vm.expectRevert(bytes("Use pause, sync, checkpoint or unpause"));
        operations.execute(plugin, budget, "typo");
    }

    /// Apply the exported authorization calldata: public callers lose access, the executor gains it.
    function testSolverProposalGrantsExecutorNotSigningWallet() public {
        StreamBudget budget = _deployBudget(RATE, STREAM_CAP);
        CapitalTreePlugin plugin = _deployPlugin(budget, _one(keep));
        GenericFillSolver solver = new GenericFillSolver(alice, plugin);
        DeploySolver deployment = new DeploySolver();
        string memory actions = deployment.authorizationActions(address(dao), address(plugin), address(solver));
        assertEq(vm.parseJsonAddress(actions, ".[0].to"), address(dao));
        assertEq(vm.parseJsonAddress(actions, ".[1].to"), address(dao));
        (bool revoked,) = address(dao).call(vm.parseJsonBytes(actions, ".[0].data"));
        assertTrue(revoked);
        (bool granted,) = address(dao).call(vm.parseJsonBytes(actions, ".[1].data"));
        assertTrue(granted);
        assertFalse(dao.hasPermission(address(plugin), ANY_ADDR, TRIGGER_PERMISSION_ID, ""));
        assertFalse(dao.hasPermission(address(plugin), alice, TRIGGER_PERMISSION_ID, ""));
        assertTrue(dao.hasPermission(address(plugin), address(solver), TRIGGER_PERMISSION_ID, ""));
        assertEq(solver.authorized(), alice);
        assertEq(address(solver.plugin()), address(plugin));
    }
}
