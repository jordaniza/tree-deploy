// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {Fixture} from "capital-tree/test/helpers/Fixture.sol";
import {DonationVaultMock} from "capital-tree/test/VaultDonateAction.t.sol";
import {MockFiller} from "capital-tree/test/mocks/MockFiller.sol";
import {Recipes} from "capital-tree/script/Recipes.sol";
import {CapitalTreePlugin} from "capital-tree/src/CapitalTreePlugin.sol";
import {CapitalTreePluginSetup as Setup} from "capital-tree/src/setup/CapitalTreePluginSetup.sol";
import {StreamBudget} from "capital-tree/src/budgets/StreamBudget.sol";
import {OpenFillAction} from "capital-tree/src/actions/OpenFillAction.sol";
import {IDonationVault} from "capital-tree/src/interfaces/IDonationVault.sol";
import {GenericFillSolver} from "capital-tree/src/solvers/GenericFillSolver.sol";
import {ComponentRegistry} from "capital-tree/src/registry/ComponentRegistry.sol";
import {DAO} from "@aragon/osx/core/dao/DAO.sol";
import {PermissionManager} from "@aragon/osx/core/permission/PermissionManager.sol";
import {ProxyLib} from "@aragon/osx-commons-contracts/src/utils/deployment/ProxyLib.sol";
import {DaoUnauthorized} from "@aragon/osx-commons-contracts/src/permission/auth/auth.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Action} from "@aragon/osx-commons-contracts/src/executors/IExecutor.sol";
import {IPluginSetup} from "@aragon/osx-commons-contracts/src/plugin/setup/IPluginSetup.sol";
import {PrepareInstallation} from "../script/PrepareInstallation.s.sol";
import {ReleaseConfig} from "../utils/ReleaseConfig.sol";
import {ExportOperations} from "../script/maintenance/ExportOperations.s.sol";
import {AuthorizeSolver} from "../script/maintenance/AuthorizeSolver.s.sol";
import {DeploymentPermissions as Permissions} from "../utils/DeploymentPermissions.sol";
import {
    PAUSE_PERMISSION_ID,
    CHECKPOINT_PERMISSION_ID,
    SYNC_PERMISSION_ID,
    SET_RATE_PERMISSION_ID,
    SET_FILL_PERMISSION_ID,
    SET_BUDGET_PERMISSION_ID,
    SET_SETTINGS_PERMISSION_ID,
    TRIGGER_PERMISSION_ID
} from "capital-tree/src/lib/constants.sol";

/// Exercise exported actions against real local DAO/setup contracts. Role identities here are
/// test principals; these tests do not attest to a future live multisig's membership or threshold.
contract ReleaseTest is Fixture {
    PrepareInstallation internal preparation;
    ExportOperations internal operations;
    ReleaseConfig.Roles internal roles;
    CapitalTreePlugin internal plugin;
    StreamBudget internal budget;
    DonationVaultMock internal vault;

    function setUp() public override {
        super.setUp();
        preparation = new PrepareInstallation();
        operations = new ExportOperations();
        roles = ReleaseConfig.Roles(alice, bob, carol, fee, address(dao), manager);
        dao.grant(address(dao), address(dao), dao.ROOT_PERMISSION_ID());
        dao.grant(address(dao), address(this), dao.EXECUTE_PERMISSION_ID());
        vault = new DonationVaultMock(address(tokenB));
    }

    function prepareFresh(string memory kind) internal returns (IPluginSetup.PreparedSetupData memory prepared) {
        PrepareInstallation.RecipeSettings memory s;
        s.kind = kind;
        s.stream = Recipes.Stream(tokenA, RATE, STREAM_CAP, EPOCH);
        s.swap = Recipes.Swap(tokenB, DEMAND);
        s.vault = IDonationVault(address(vault));
        s.feeRecipient = fee;
        s.feeBps = 1;
        s.trustedController = roles.controller;
        s.admins = preparation.adminPrincipals(roles);
        preparation.validateRecipe(s);
        Setup setup = preparation.deployComponents(roles.managementDao, kind);
        address p;
        (p, prepared) = setup.prepareInstallation(address(dao), abi.encode(preparation.buildRecipe(s, address(dao))));
        plugin = CapitalTreePlugin(p);
        budget = StreamBudget(address(plugin.budget()));
    }

    function install(string memory kind) internal returns (IPluginSetup.PreparedSetupData memory prepared) {
        prepared = prepareFresh(kind);
        address p = address(plugin);
        dao.execute("", preparation.releaseInstallationActions(address(dao), p, prepared, roles), 0);
        assertTrue(plugin.paused());
        assertEq(budget.baseTimestamp(), 0);
        assertFalse(dao.hasPermission(p, address(dao), TRIGGER_PERMISSION_ID, ""));
        assertFalse(dao.hasPermission(p, roles.aragon, TRIGGER_PERMISSION_ID, ""));
        assertFalse(dao.hasPermission(p, roles.coreTeam, TRIGGER_PERMISSION_ID, ""));
    }

    function testEveryCustomInstallationGrantMatchesManifest() public {
        for (uint256 recipe; recipe < 2; ++recipe) {
            install(recipe == 0 ? "burn" : "donate");
            address[15] memory identities = Permissions.installationIdentities(roles, address(dao), address(plugin));
            Permissions.Change[] memory changes = Permissions.changes();
            for (uint256 i; i < changes.length; ++i) {
                Permissions.Change memory c = changes[i];
                if (c.stage != Permissions.Stage.Installation) continue;
                assertTrue(
                    dao.hasPermission(
                        identities[uint256(c.target)], identities[uint256(c.holder)], Permissions.permissionId(c), ""
                    )
                );
            }
        }
    }

    function testDeployerCompletesAndRevokesExecuteWithoutRoot() public {
        IPluginSetup.PreparedSetupData memory prepared = prepareFresh("burn");
        address deployer = makeAddr("temporary-deployer");
        dao.grant(address(dao), deployer, dao.EXECUTE_PERMISSION_ID());
        assertFalse(dao.hasPermission(address(dao), deployer, dao.ROOT_PERMISSION_ID(), ""));
        Action[] memory actions = Permissions.withDeployerRevocation(
            preparation.releaseInstallationActions(address(dao), address(plugin), prepared, roles),
            address(dao),
            deployer
        );
        vm.prank(deployer);
        dao.execute("", actions, 0);
        assertTrue(plugin.paused());
        assertEq(budget.baseTimestamp(), 0);
        assertTrue(dao.hasPermission(address(dao), roles.aragon, dao.EXECUTE_PERMISSION_ID(), ""));
        assertTrue(dao.hasPermission(address(dao), roles.coreTeam, dao.EXECUTE_PERMISSION_ID(), ""));
        assertFalse(dao.hasPermission(address(dao), deployer, dao.EXECUTE_PERMISSION_ID(), ""));
        assertFalse(dao.hasPermission(address(dao), deployer, dao.ROOT_PERMISSION_ID(), ""));
    }

    function testFinalRevocationFailureRollsBackWholeInstallation() public {
        IPluginSetup.PreparedSetupData memory prepared = prepareFresh("burn");
        address deployer = makeAddr("temporary-deployer");
        dao.grant(address(dao), deployer, dao.EXECUTE_PERMISSION_ID());
        Action[] memory installation =
            preparation.releaseInstallationActions(address(dao), address(plugin), prepared, roles);
        // Force the final revoke to fail by removing the DAO's own ROOT just before it.
        Action[] memory broken = new Action[](installation.length + 1);
        for (uint256 i; i < installation.length; ++i) {
            broken[i] = installation[i];
        }
        broken[installation.length] = Action(
            address(dao),
            0,
            abi.encodeCall(PermissionManager.revoke, (address(dao), address(dao), dao.ROOT_PERMISSION_ID()))
        );
        Action[] memory actions = Permissions.withDeployerRevocation(broken, address(dao), deployer);
        vm.prank(deployer);
        vm.expectRevert();
        dao.execute("", actions, 0);
        assertFalse(plugin.paused());
        assertFalse(dao.hasPermission(address(dao), address(plugin), dao.EXECUTE_PERMISSION_ID(), ""));
        assertFalse(dao.hasPermission(address(dao), roles.aragon, dao.EXECUTE_PERMISSION_ID(), ""));
        assertTrue(dao.hasPermission(address(dao), address(dao), dao.ROOT_PERMISSION_ID(), ""));
        assertTrue(dao.hasPermission(address(dao), deployer, dao.EXECUTE_PERMISSION_ID(), ""));
    }

    function testMissingCustomGrantStopsProposalExport() public {
        IPluginSetup.PreparedSetupData memory prepared = install("burn");
        for (uint256 i; i < prepared.permissions.length; ++i) {
            if (
                prepared.permissions[i].who == roles.coreTeam
                    && prepared.permissions[i].permissionId == PAUSE_PERMISSION_ID
            ) {
                prepared.permissions[i].permissionId = bytes32(0);
            }
        }
        vm.expectRevert("Missing custom setup grant");
        preparation.releaseInstallationActions(address(dao), address(plugin), prepared, roles);
    }

    function testReleaseRolesAndScopedOperatorCalls() public {
        install("burn");
        for (uint256 i; i < 2; ++i) {
            address admin = i == 0 ? roles.coreTeam : roles.aragon;
            assertTrue(dao.hasPermission(address(dao), admin, dao.EXECUTE_PERMISSION_ID(), ""));
            assertTrue(dao.hasPermission(address(plugin), admin, PAUSE_PERMISSION_ID, ""));
            assertTrue(dao.hasPermission(address(budget), admin, SET_BUDGET_PERMISSION_ID, ""));
        }
        address fill = address(plugin.nodes()[0].action);
        assertFalse(dao.hasPermission(address(plugin), ANY_ADDR, TRIGGER_PERMISSION_ID, ""));
        assertFalse(dao.hasPermission(address(budget), carol, SET_BUDGET_PERMISSION_ID, ""));
        vm.startPrank(carol);
        budget.sync();
        budget.writeCheckpoint();
        budget.setRate(2 * RATE, EPOCH);
        OpenFillAction(fill).setDemandPerFill(2 * DEMAND);
        vm.expectRevert();
        budget.setMaxBudget(3 * STREAM_CAP);
        // Initial EXECUTE deliberately also permits operator actions through DAO authority.
        Action[] memory actions = new Action[](1);
        actions[0] = Action(address(budget), 0, abi.encodeCall(StreamBudget.setMaxBudget, (3 * STREAM_CAP)));
        dao.execute("", actions, 0);
        vm.stopPrank();
        assertEq(budget.amountPerEpoch(), 2 * RATE);
        assertEq(budget.maxBudget(), 3 * STREAM_CAP);
        vm.prank(makeAddr("outsider"));
        vm.expectRevert();
        budget.setRate(RATE, EPOCH);
    }

    function testControllerMayEqualAragon() public {
        roles.controller = roles.aragon;
        install("burn");
        assertTrue(dao.hasPermission(address(budget), roles.aragon, SET_RATE_PERMISSION_ID, ""));
        assertTrue(dao.hasPermission(address(budget), roles.aragon, SYNC_PERMISSION_ID, ""));
        assertTrue(dao.hasPermission(address(budget), roles.aragon, CHECKPOINT_PERMISSION_ID, ""));
        assertTrue(dao.hasPermission(address(plugin.nodes()[0].action), roles.aragon, SET_FILL_PERMISSION_ID, ""));
        assertTrue(dao.hasPermission(address(plugin), roles.aragon, PAUSE_PERMISSION_ID, ""));
        assertTrue(dao.hasPermission(address(budget), roles.aragon, SET_BUDGET_PERMISSION_ID, ""));
        assertTrue(dao.hasPermission(address(plugin.nodes()[0].splitter), roles.aragon, SET_SETTINGS_PERMISSION_ID, ""));
    }

    function testBothTeamsHaveDirectPermissionsWhenControllerIsSeparate() public {
        install("burn");
        assertTrue(dao.hasPermission(address(dao), roles.aragon, dao.EXECUTE_PERMISSION_ID(), ""));
        assertTrue(dao.hasPermission(address(plugin), roles.aragon, PAUSE_PERMISSION_ID, ""));
        assertTrue(dao.hasPermission(address(budget), roles.aragon, SYNC_PERMISSION_ID, ""));
        assertTrue(dao.hasPermission(address(budget), roles.aragon, CHECKPOINT_PERMISSION_ID, ""));
        assertTrue(dao.hasPermission(address(budget), roles.aragon, SET_RATE_PERMISSION_ID, ""));
        assertTrue(dao.hasPermission(address(budget), roles.aragon, SET_BUDGET_PERMISSION_ID, ""));
        assertTrue(dao.hasPermission(address(plugin.nodes()[0].action), roles.aragon, SET_FILL_PERMISSION_ID, ""));
        assertTrue(dao.hasPermission(address(plugin.nodes()[0].splitter), roles.aragon, SET_SETTINGS_PERMISSION_ID, ""));

        Action[] memory unpause = operations.buildActions(plugin, budget, "unpause", "");
        vm.prank(roles.aragon);
        dao.execute("", unpause, 0);
        assertFalse(plugin.paused());
        vm.prank(roles.aragon);
        plugin.pause();
        assertTrue(plugin.paused());
    }

    function testBurnAndDeadTransferAndDonationPreserveExistingBalance() public {
        for (uint256 i; i < 3; ++i) {
            install(i == 0 ? "burn" : i == 1 ? "transfer-dead" : "donate");
            MockFiller filler = new MockFiller(plugin);
            dao.grant(address(plugin), address(filler), TRIGGER_PERMISSION_ID);
            tokenB.mint(address(filler), DEMAND);
            uint256 supplyBefore = tokenB.totalSupply();
            uint256 feeBefore = tokenB.balanceOf(fee);
            dao.execute("", operations.buildActions(plugin, budget, "unpause", ""), 0);
            vm.warp(vm.getBlockTimestamp() + 10 * EPOCH);
            filler.fill("");
            assertEq(tokenA.balanceOf(address(filler)), STREAM_CAP);
            assertEq(tokenB.balanceOf(address(dao)), DAO_B);
            assertEq(tokenB.balanceOf(fee) - feeBefore, DEMAND / 10_000);
            uint256 net = DEMAND - DEMAND / 10_000;
            if (i == 0) {
                assertEq(supplyBefore - tokenB.totalSupply(), net);
            } else {
                assertEq(tokenB.totalSupply(), supplyBefore);
                if (i == 1) assertEq(tokenB.balanceOf(BURN), net);
                else assertEq(vault.totalAssets(), net);
            }
            assertEq(_available(budget), 0);
        }
    }

    function testSolverOnlyTriggerAndGovernancePause() public {
        for (uint256 recipeIndex; recipeIndex < 2; ++recipeIndex) {
            install(recipeIndex == 0 ? "burn" : "donate");
            address signer = makeAddr("solver-only-kms");
            GenericFillSolver solver = new GenericFillSolver(signer, plugin);
            assertFalse(dao.hasPermission(address(plugin), address(solver), TRIGGER_PERMISSION_ID, ""));
            dao.execute(
                "",
                new AuthorizeSolver().buildActions(address(dao), address(plugin), address(solver), new address[](0)),
                0
            );
            assertTrue(dao.hasPermission(address(plugin), address(solver), TRIGGER_PERMISSION_ID, ""));
            assertFalse(dao.hasPermission(address(plugin), ANY_ADDR, TRIGGER_PERMISSION_ID, ""));
            dao.execute("", operations.buildActions(plugin, budget, "unpause", ""), 0);

            address[6] memory denied =
                [address(dao), roles.aragon, roles.coreTeam, roles.controller, signer, makeAddr("outsider")];
            for (uint256 i; i < denied.length; ++i) {
                assertFalse(dao.hasPermission(address(plugin), denied[i], TRIGGER_PERMISSION_ID, ""));
                vm.prank(denied[i]);
                vm.expectRevert(
                    abi.encodeWithSelector(
                        DaoUnauthorized.selector, address(dao), address(plugin), denied[i], TRIGGER_PERMISSION_ID
                    )
                );
                plugin.trigger("", new bytes[](0));
            }
            vm.prank(roles.coreTeam);
            plugin.pause();
            assertTrue(plugin.paused());
            vm.prank(roles.coreTeam);
            plugin.unpause();
            assertFalse(plugin.paused());
            // Aragon retains equivalent governance authority through DAO execution.
            Action[] memory pauseActions = operations.buildActions(plugin, budget, "pause", "");
            vm.prank(roles.aragon);
            dao.execute("", pauseActions, 0);
            assertTrue(plugin.paused());
            Action[] memory unpauseActions = operations.buildActions(plugin, budget, "unpause", "");
            vm.prank(roles.aragon);
            dao.execute("", unpauseActions, 0);
            assertFalse(plugin.paused());
            for (uint256 i; i < 2; ++i) {
                vm.prank(i == 0 ? roles.aragon : roles.coreTeam);
                vm.expectRevert(GenericFillSolver.Unauthorized.selector);
                solver.trigger(new bytes[](0));
            }

            vm.warp(block.timestamp + 10 * EPOCH);
            tokenB.mint(address(solver), DEMAND);
            Action[] memory callback = new Action[](2);
            callback[0] = Action(
                address(tokenA), 0, abi.encodeCall(IERC20.transferFrom, (address(dao), address(solver), STREAM_CAP))
            );
            callback[1] = Action(address(tokenB), 0, abi.encodeCall(IERC20.transfer, (address(dao), DEMAND)));
            bytes[] memory data = new bytes[](plugin.nodes().length);
            data[0] = abi.encode(callback);
            vm.prank(signer);
            solver.trigger(data);
            assertEq(tokenA.balanceOf(address(solver)), STREAM_CAP);
            assertEq(_available(budget), 0);
        }
    }

    function testAtomicUnpauseRollsBackCheckpointOnFailure() public {
        install("burn");
        dao.revoke(address(plugin), address(dao), PAUSE_PERMISSION_ID);
        Action[] memory actions = operations.buildActions(plugin, budget, "unpause", "");
        vm.expectRevert();
        dao.execute("", actions, 0);
        assertTrue(plugin.paused());
        assertEq(budget.baseTimestamp(), 0);
        dao.grant(address(plugin), address(dao), PAUSE_PERMISSION_ID);
        dao.execute("", actions, 0);
        assertFalse(plugin.paused());
        assertEq(budget.baseTimestamp(), block.timestamp);
        assertEq(_available(budget), 0);
    }

    function testDeferredSignerAndReplacementRevokeOldExecutor() public {
        install("burn");
        address firstSigner = makeAddr("first-kms-signer");
        address nextSigner = makeAddr("replacement-kms-signer");
        GenericFillSolver old = new GenericFillSolver(firstSigner, plugin);
        GenericFillSolver replacement = new GenericFillSolver(nextSigner, plugin);
        AuthorizeSolver authorization = new AuthorizeSolver();
        dao.execute("", authorization.buildActions(address(dao), address(plugin), address(old), new address[](0)), 0);
        address[] memory retired = new address[](1);
        retired[0] = address(old);
        dao.execute("", authorization.buildActions(address(dao), address(plugin), address(replacement), retired), 0);
        assertFalse(dao.hasPermission(address(plugin), address(old), TRIGGER_PERMISSION_ID, ""));
        assertTrue(dao.hasPermission(address(plugin), address(replacement), TRIGGER_PERMISSION_ID, ""));
        assertFalse(dao.hasPermission(address(dao), address(replacement), dao.EXECUTE_PERMISSION_ID(), ""));
        assertFalse(dao.hasPermission(address(plugin), nextSigner, TRIGGER_PERMISSION_ID, ""));
        assertFalse(dao.hasPermission(address(dao), nextSigner, dao.EXECUTE_PERMISSION_ID(), ""));
        assertEq(old.authorized(), firstSigner);
        assertEq(replacement.authorized(), nextSigner);
        vm.prank(firstSigner);
        vm.expectRevert(GenericFillSolver.Unauthorized.selector);
        replacement.trigger(new bytes[](0));
        dao.execute("", operations.buildActions(plugin, budget, "unpause", ""), 0);
        vm.prank(firstSigner);
        vm.expectRevert();
        old.trigger(new bytes[](0));
    }

    function testSeparateManagementDaoGrantsBothRegistryPrincipals() public {
        DAO management = DAO(
            payable(ProxyLib.deployUUPSProxy(
                    address(new DAO()), abi.encodeCall(DAO.initialize, ("", address(this), address(0), ""))
                ))
        );
        management.grant(address(management), address(management), management.ROOT_PERMISSION_ID());
        management.grant(address(management), address(this), management.EXECUTE_PERMISSION_ID());
        roles.managementDao = address(management);
        ComponentRegistry registry = preparation.deployComponents(address(management), "burn").registry();
        management.execute("", preparation.registryActions(registry, roles), 0);
        assertEq(address(registry.dao()), address(management));
        ComponentRegistry.Registration memory entry =
            ComponentRegistry.Registration(keccak256("extra"), address(burn), "");
        vm.prank(roles.registryOperator);
        registry.register(entry);
        entry.id = keccak256("management");
        Action[] memory actions = new Action[](1);
        actions[0] = Action(address(registry), 0, abi.encodeCall(ComponentRegistry.register, (entry)));
        management.execute("", actions, 0);
        entry.id = keccak256("unprivileged");
        vm.prank(address(dao));
        vm.expectRevert();
        registry.register(entry);
    }

    function testTemplatesRejectUnsetSenderBeforeCreation() public {
        vm.chainId(8453);
        vm.serializeJson("unset-sender", vm.readFile("config/releases/coinage-staging-v2.json"));
        string memory config = vm.serializeAddress("unset-sender", "deployer", address(0));
        vm.expectRevert(bytes("Set deployment sender"));
        preparation.validateRelease(config);
    }

    function testReleaseAllowsDeferredSignerButRejectsEOAGovernance() public {
        vm.chainId(8453);
        vm.serializeJson("release", vm.readFile("config/releases/coinage-staging-v2.json"));
        vm.serializeAddress("release", "deployer", address(this));
        vm.serializeAddress("release", "coreTeamMultisig", address(preparation));
        vm.serializeAddress("release", "aragonMultisig", address(operations));
        vm.serializeAddress("release", "controllerMultisig", address(operations));
        vm.serializeAddress("release", "feeRecipientMultisig", address(vault));
        vm.serializeAddress("release", "aragonManagementDao", address(dao));
        string memory config = vm.serializeAddress("release", "registryOperationalMultisig", address(operations));
        preparation.validateRelease(config);
        config = vm.serializeAddress("release", "coreTeamMultisig", address(0));
        preparation.validateRelease(config);
        config = vm.serializeAddress("release", "coreTeamMultisig", alice);
        vm.expectRevert(bytes("Set core-team multisig execution address"));
        preparation.validateRelease(config);
        vm.serializeAddress("release", "coreTeamMultisig", address(0));
        config = vm.serializeAddress("release", "controllerMultisig", carol);
        vm.expectRevert(bytes("Set controller multisig execution address"));
        preparation.validateRelease(config);
    }
}
