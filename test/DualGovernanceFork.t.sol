// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {Test} from "forge-std/Test.sol";
import {stdJson} from "forge-std/StdJson.sol";
import {DAO} from "@aragon/osx/core/dao/DAO.sol";
import {Action} from "@aragon/osx-commons-contracts/src/executors/IExecutor.sol";
import {IPluginSetup} from "@aragon/osx-commons-contracts/src/plugin/setup/IPluginSetup.sol";
import {CapitalTreePlugin} from "capital-tree/src/CapitalTreePlugin.sol";
import {CapitalTreePluginSetup as Setup} from "capital-tree/src/setup/CapitalTreePluginSetup.sol";
import {StreamBudget} from "capital-tree/src/budgets/StreamBudget.sol";
import {DeployDao} from "../script/DeployDao.s.sol";
import {PrepareInstallation} from "../script/PrepareInstallation.s.sol";
import {ReleaseConfig} from "../utils/ReleaseConfig.sol";
import {BootstrapGovernance, IBootstrapMultisig} from "../utils/BootstrapGovernance.sol";
import {HandoverGovernance} from "../script/HandoverGovernance.s.sol";
import {DeploymentPermissions as Permissions} from "../utils/DeploymentPermissions.sol";

interface IApproveMultisig {
    function approve(uint256 id, bool tryExecution) external;
}

/// Actual pinned OSx factory/setup/plugin on both networks. Fork-only, never broadcasts.
contract DualGovernanceForkTest is Test {
    using stdJson for string;

    function testForkDualCoinage() public {
        vm.skip(!vm.envOr("RUN_RELEASE_FORKS", false));
        vm.createSelectFork("https://base-rpc.publicnode.com");
        rehearse("coinage");
    }

    function testForkDualKatana() public {
        vm.skip(!vm.envOr("RUN_RELEASE_FORKS", false));
        vm.createSelectFork("https://rpc.katana.network");
        rehearse("katana");
    }

    function rehearse(string memory client) internal {
        string memory config = vm.readFile(string.concat("config/releases/", client, "-staging-v2.json"));
        vm.serializeJson("dual-test-config", config);
        config = vm.serializeAddress("dual-test-config", "deployer", address(this));
        DeployDao runner = new DeployDao();
        runner.validateRelease(config);
        DeployDao.DualDao memory d = runner.createDualDao(config);
        new HandoverGovernance().checkProposalHistory(d.aragonMultisig, block.number);
        DAO dao = DAO(payable(d.dao));
        BootstrapGovernance.check(d.aragonMultisig, d.dao, address(this), d.executor);
        BootstrapGovernance.check(d.protocolMultisig, d.dao, address(this), d.executor);
        assertFalse(dao.hasPermission(d.dao, address(this), dao.ROOT_PERMISSION_ID(), ""));
        assertFalse(dao.hasPermission(d.dao, address(this), dao.EXECUTE_PERMISSION_ID(), ""));
        assertTrue(dao.hasPermission(d.dao, d.dao, dao.ROOT_PERMISSION_ID(), ""));
        assertFalse(dao.hasPermission(d.dao, config.readAddress(".daoFactory"), dao.ROOT_PERMISSION_ID(), ""));
        vm.serializeString("dual-test-record", "governanceModel", "dual-plugin");
        vm.serializeUint("dual-test-record", "chainId", block.chainid);
        vm.serializeAddress("dual-test-record", "dao", d.dao);
        vm.serializeAddress("dual-test-record", "deployer", address(this));
        vm.serializeAddress("dual-test-record", "aragonMultisig", d.aragonMultisig);
        string memory record = vm.serializeAddress("dual-test-record", "protocolMultisig", d.protocolMultisig);
        config = runner.resolveGovernance(config, record);
        ReleaseConfig.Roles memory roles = runner.validateRelease(config);
        assertEq(roles.controller, d.aragonMultisig);
        PrepareInstallation prep = new PrepareInstallation();
        Setup setup = prep.deployComponents(roles.managementDao, config.readString(".recipe.kind"));
        (address p, IPluginSetup.PreparedSetupData memory prepared) = prep.prepare(config, d.dao, setup);
        CapitalTreePlugin tree = CapitalTreePlugin(p);
        StreamBudget budget = StreamBudget(address(tree.budget()));
        Action[] memory install = prep.releaseInstallationActions(d.dao, p, prepared, roles);
        install = Permissions.withDeployerRevocation(install, d.dao, address(this));
        // OSx uses previous-block membership snapshots.
        vm.roll(block.number + 1);
        uint256 installedId =
            BootstrapGovernance.submit(d.aragonMultisig, BootstrapGovernance.throughDao(d.dao, install));
        assertTrue(tree.paused());
        assertEq(budget.baseTimestamp(), 0);
        assertTrue(dao.hasPermission(d.dao, p, dao.EXECUTE_PERMISSION_ID(), ""));
        address[15] memory identities = Permissions.installationIdentities(roles, d.dao, p);
        Permissions.Change[] memory plan = Permissions.changes();
        for (uint256 i; i < plan.length; ++i) {
            Permissions.Change memory change = plan[i];
            if (change.stage != Permissions.Stage.Installation) continue;
            assertTrue(
                dao.hasPermission(
                    identities[uint256(change.target)],
                    identities[uint256(change.holder)],
                    Permissions.permissionId(change),
                    ""
                )
            );
        }
        assertFalse(dao.hasPermission(p, d.aragonMultisig, keccak256("TRIGGER_PERMISSION"), ""));
        assertFalse(dao.hasPermission(p, d.protocolMultisig, keccak256("TRIGGER_PERMISSION"), ""));
        assertFalse(dao.hasPermission(p, address(type(uint160).max), keccak256("TRIGGER_PERMISSION"), ""));

        // Prove the direct call originates at each plugin: DAO itself temporarily loses SET_RATE.
        Action[] memory revokeRate = new Action[](1);
        revokeRate[0] =
            Action(d.dao, 0, abi.encodeCall(dao.revoke, (address(budget), d.dao, keccak256("SET_RATE_PERMISSION"))));
        BootstrapGovernance.submit(d.aragonMultisig, BootstrapGovernance.throughDao(d.dao, revokeRate));
        for (uint256 i; i < 2; ++i) {
            Action[] memory rate = new Action[](1);
            rate[0] = Action(
                address(budget), 0, abi.encodeCall(StreamBudget.setRate, (uint256(33_330_000 + i), uint256(86400)))
            );
            BootstrapGovernance.submit(i == 0 ? d.aragonMultisig : d.protocolMultisig, rate);
            assertEq(budget.amountPerEpoch(), 33_330_000 + i);
        }
        testHandover(d, installedId, budget);
    }

    function testHandover(DeployDao.DualDao memory d, uint256 installedId, StreamBudget budget) internal {
        HandoverGovernance handover = new HandoverGovernance();
        handover.checkClosed(d.aragonMultisig, installedId);
        address[] memory members = new address[](2);
        members[0] = makeAddr("final-member-one");
        members[1] = makeAddr("final-member-two");
        HandoverGovernance.Team memory team = HandoverGovernance.Team(members, 2);
        Action[] memory rate = new Action[](1);
        rate[0] = Action(address(budget), 0, abi.encodeCall(StreamBudget.setRate, (uint256(1), uint256(86400))));
        // Even unapproved or future-starting old proposals retain deployer snapshot voting power.
        uint256 pending = IBootstrapMultisig(d.protocolMultisig)
            .createProposal(
                "pending",
                rate,
                0,
                false,
                false,
                uint64(vm.getBlockTimestamp() + 1 hours),
                uint64(vm.getBlockTimestamp() + 2 hours)
            );
        vm.expectRevert(bytes("Outstanding bootstrap proposal; execute or let expire"));
        handover.checkClosed(d.protocolMultisig, pending);
        vm.warp(vm.getBlockTimestamp() + 2 hours + 1);
        handover.checkClosed(d.protocolMultisig, pending);
        Action[] memory actions =
            handover.buildActions(d.dao, d.aragonMultisig, d.protocolMultisig, address(this), team, team);
        // Failure in the last action must roll back membership changes on BOTH plugins.
        Action memory last = actions[actions.length - 1];
        actions[actions.length - 1] = Action(address(budget), 0, hex"ffffffff");
        vm.expectRevert();
        this.submit(d.aragonMultisig, BootstrapGovernance.throughDao(d.dao, actions));
        BootstrapGovernance.check(d.aragonMultisig, d.dao, address(this), d.executor);
        BootstrapGovernance.check(d.protocolMultisig, d.dao, address(this), d.executor);
        actions[actions.length - 1] = last;
        this.submit(d.aragonMultisig, BootstrapGovernance.throughDao(d.dao, actions));
        handover.checkFinal(d.aragonMultisig, address(this), team);
        handover.checkFinal(d.protocolMultisig, address(this), team);
        DAO dao = DAO(payable(d.dao));
        assertFalse(dao.hasPermission(d.dao, address(this), dao.EXECUTE_PERMISSION_ID(), ""));
        assertFalse(dao.hasPermission(d.dao, address(this), dao.ROOT_PERMISSION_ID(), ""));
        vm.roll(block.number + 1);
        vm.expectRevert();
        IBootstrapMultisig(d.aragonMultisig)
            .createProposal("", rate, 0, true, true, 0, uint64(vm.getBlockTimestamp() + 1 hours));
        vm.expectRevert();
        IApproveMultisig(d.protocolMultisig).approve(pending, true);
        // After handover, each team's two real approvals can still use its direct permission.
        for (uint256 i; i < 2; ++i) {
            address plugin = i == 0 ? d.aragonMultisig : d.protocolMultisig;
            vm.prank(members[0]);
            uint256 id = IBootstrapMultisig(plugin)
                .createProposal("", rate, 0, true, true, 0, uint64(vm.getBlockTimestamp() + 1 hours));
            (bool executed,,,,,) = IBootstrapMultisig(plugin).getProposal(id);
            assertFalse(executed);
            vm.prank(members[1]);
            IApproveMultisig(plugin).approve(id, true);
            (executed,,,,,) = IBootstrapMultisig(plugin).getProposal(id);
            assertTrue(executed);
        }
    }

    function submit(address plugin, Action[] memory actions) external {
        BootstrapGovernance.submit(plugin, actions);
    }
}
