// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {ReleaseConfig} from "./ReleaseConfig.sol";
import {CapitalTreePluginSetup as Setup} from "capital-tree/src/setup/CapitalTreePluginSetup.sol";
import {CapitalTreePlugin} from "capital-tree/src/CapitalTreePlugin.sol";
import {PermissionLib} from "@aragon/osx-commons-contracts/src/permission/PermissionLib.sol";
import {Action} from "@aragon/osx-commons-contracts/src/executors/IExecutor.sol";
import {PermissionManager} from "@aragon/osx/core/permission/PermissionManager.sol";

/// Only permission changes explicitly made by our release scripts, holder -> target.
/// AragonTeam and ProtocolTeam are the two installed governance plugins in the v2 flow.
/// Standard factory/setup grants and code-enforced membership are deliberately omitted.
/// Standard OSx setup grants remain upstream-owned.
library DeploymentPermissions {
    /// @notice Named identities used as permission holders or targets in this deployment.
    enum Entity {
        // Governance plugins and DAOs.
        /// @notice Aragon team multisig plugin on the fresh DAO; independent administration and execution.
        AragonTeam,
        /// @notice Protocol team multisig plugin on the same fresh DAO; independent administration and execution.
        ProtocolTeam,
        /// @notice Network Aragon management DAO; governs the registry's permission system.
        ManagementDao,
        /// @notice Fresh DAO hosting Capital Tree; both team plugins receive EXECUTE on this address.
        CapitalTreeDao,

        // Smart contracts targeted by our permission grants or revocations.
        /// @notice Capital Tree plugin installed on the fresh DAO; target for PAUSE and TRIGGER.
        CapitalTree,
        /// @notice Stream budget; target for SYNC, CHECKPOINT, SET_RATE and SET_BUDGET.
        Budget,
        /// @notice Root OpenFill action; target for SET_FILL to change the demanded amount per fill.
        OpenFill,
        /// @notice Root weight splitter; target for SET_SETTINGS to change allocation weights.
        Splitter,
        /// @notice Component registry governed by ManagementDao; target for REGISTER.
        Registry,

        // Other privileged roles/callers, plus the wildcard whose access we revoke.
        /// @notice Operational caller; currently AragonTeam, labelled separately for later reassignment.
        Controller,
        /// @notice Existing external fee/registry DAO; separate from both new team plugins and ManagementDao.
        RegistryOperator,
        /// @notice GenericFillSolver executor receiving TRIGGER; the KMS signer calls this contract.
        Solver,
        /// @notice Each explicitly supplied old solver executor whose TRIGGER permission is revoked.
        RetiredSolver,
        /// @notice OSx ANY_ADDR wildcard; represents public access to revoke, not a privileged wallet.
        Anyone,
        /// @notice Temporary 1-of-1 signer of both plugins; direct DAO EXECUTE is defensively revoked.
        Deployer
    }

    enum Stage {
        Installation,
        RegistryAuthorization,
        SolverAuthorization,
        Finalization
    }

    struct Change {
        Stage stage;
        Entity holder;
        Entity target;
        string permission;
        PermissionLib.Operation operation;
    }

    /// One row per explicit change. Shared addresses (e.g. Controller = AragonTeam) may
    /// resolve to the same grant. Both team plugins are required.
    /// Permission identifiers are keccak256("<permission>_PERMISSION").
    function changes() internal pure returns (Change[] memory g) {
        g = new Change[](27);
        uint256 i;

        // ARAGON TEAM: DAO execution and direct Capital Tree administration.
        g[i++] = row(Stage.Installation, Entity.AragonTeam, Entity.CapitalTreeDao, "EXECUTE");

        g[i++] = row(Stage.Installation, Entity.AragonTeam, Entity.CapitalTree, "PAUSE");
        g[i++] = row(Stage.Installation, Entity.AragonTeam, Entity.Budget, "SYNC");
        g[i++] = row(Stage.Installation, Entity.AragonTeam, Entity.Budget, "CHECKPOINT");
        g[i++] = row(Stage.Installation, Entity.AragonTeam, Entity.Budget, "SET_RATE");
        g[i++] = row(Stage.Installation, Entity.AragonTeam, Entity.Budget, "SET_BUDGET");
        g[i++] = row(Stage.Installation, Entity.AragonTeam, Entity.OpenFill, "SET_FILL");
        g[i++] = row(Stage.Installation, Entity.AragonTeam, Entity.Splitter, "SET_SETTINGS");

        // PROTOCOL TEAM: DAO execution and direct Capital Tree administration.
        g[i++] = row(Stage.Installation, Entity.ProtocolTeam, Entity.CapitalTreeDao, "EXECUTE");
        g[i++] = row(Stage.Installation, Entity.ProtocolTeam, Entity.CapitalTree, "PAUSE");
        g[i++] = row(Stage.Installation, Entity.ProtocolTeam, Entity.Budget, "SYNC");
        g[i++] = row(Stage.Installation, Entity.ProtocolTeam, Entity.Budget, "CHECKPOINT");
        g[i++] = row(Stage.Installation, Entity.ProtocolTeam, Entity.Budget, "SET_RATE");
        g[i++] = row(Stage.Installation, Entity.ProtocolTeam, Entity.Budget, "SET_BUDGET");
        g[i++] = row(Stage.Installation, Entity.ProtocolTeam, Entity.OpenFill, "SET_FILL");
        g[i++] = row(Stage.Installation, Entity.ProtocolTeam, Entity.Splitter, "SET_SETTINGS");

        // CONTROLLER: currently the Aragon team; label separately if changed later.
        g[i++] = row(Stage.Installation, Entity.Controller, Entity.CapitalTreeDao, "EXECUTE");
        g[i++] = row(Stage.Installation, Entity.Controller, Entity.Budget, "CHECKPOINT");
        g[i++] = row(Stage.Installation, Entity.Controller, Entity.Budget, "SYNC");
        g[i++] = row(Stage.Installation, Entity.Controller, Entity.Budget, "SET_RATE");
        g[i++] = row(Stage.Installation, Entity.Controller, Entity.OpenFill, "SET_FILL");

        // REGISTRY: separate proposal executed by the network management DAO.
        g[i++] = row(Stage.RegistryAuthorization, Entity.ManagementDao, Entity.Registry, "REGISTER");
        g[i++] = row(Stage.RegistryAuthorization, Entity.RegistryOperator, Entity.Registry, "REGISTER");

        // SOLVER: later proposal, in this order; RetiredSolver expands to the supplied list.
        g[i] = row(Stage.SolverAuthorization, Entity.Anyone, Entity.CapitalTree, "TRIGGER");
        g[i++].operation = PermissionLib.Operation.Revoke;
        g[i] = row(Stage.SolverAuthorization, Entity.RetiredSolver, Entity.CapitalTree, "TRIGGER");
        g[i++].operation = PermissionLib.Operation.Revoke;
        g[i++] = row(Stage.SolverAuthorization, Entity.Solver, Entity.CapitalTree, "TRIGGER");
        // OPTIONAL DEPLOYER COMPLETION: last action, after grants and pause, in the same DAO call.
        g[i] = row(Stage.Finalization, Entity.Deployer, Entity.CapitalTreeDao, "EXECUTE");
        g[i++].operation = PermissionLib.Operation.Revoke;
        assert(i == g.length);
    }

    function row(Stage stage, Entity holder, Entity target, string memory permission)
        private
        pure
        returns (Change memory)
    {
        return Change(stage, holder, target, permission, PermissionLib.Operation.Grant);
    }

    function permissionId(Change memory g) internal pure returns (bytes32) {
        return keccak256(bytes(string.concat(g.permission, "_PERMISSION")));
    }

    function entityName(Entity entity) internal pure returns (string memory) {
        string[15] memory names = [
            "AragonTeam",
            "ProtocolTeam",
            "ManagementDao",
            "CapitalTreeDao",
            "CapitalTree",
            "Budget",
            "OpenFill",
            "Splitter",
            "Registry",
            "Controller",
            "RegistryOperator",
            "Solver",
            "RetiredSolver",
            "Anyone",
            "Deployer"
        ];
        return names[uint256(entity)];
    }

    function stageName(Stage stage) internal pure returns (string memory) {
        string[4] memory names =
            ["Installation", "Registry authorization", "Solver authorization", "Deployer finalization"];
        return names[uint256(stage)];
    }

    // Adapters below consume the table above. No additional release grants live here.

    /// Append the controller grants and the same administrative permissions for both team plugins.
    function applyTeamRecipeGrants(Setup.InstallParams memory recipe, address controller, address[] memory admins)
        internal
        pure
    {
        require(admins.length == 2, "Expected both governance plugins");
        appendHolder(recipe, Entity.Controller, controller);
        appendHolder(recipe, Entity.AragonTeam, admins[0]);
        appendHolder(recipe, Entity.ProtocolTeam, admins[1]);
    }

    function appendHolder(Setup.InstallParams memory recipe, Entity holder, address who) private pure {
        require(who != address(0), "Set permission holder");
        Change[] memory plan = changes();
        for (uint256 i; i < plan.length; ++i) {
            Change memory g = plan[i];
            if (g.stage != Stage.Installation || g.holder != holder || g.target == Entity.CapitalTreeDao) continue;
            require(g.operation == PermissionLib.Operation.Grant, "Recipe cannot revoke permissions");
            Setup.Grant memory extra = Setup.Grant(who, permissionId(g));
            if (g.target == Entity.CapitalTree) {
                recipe.pluginPermissions = append(recipe.pluginPermissions, extra);
            } else if (g.target == Entity.Budget) {
                recipe.budget.permissions = append(recipe.budget.permissions, extra);
            } else if (g.target == Entity.OpenFill) {
                recipe.nodes[0].action.permissions = append(recipe.nodes[0].action.permissions, extra);
            } else if (g.target == Entity.Splitter) {
                recipe.nodes[0].splitter.permissions = append(recipe.nodes[0].splitter.permissions, extra);
            } else {
                revert("Unsupported recipe permission target");
            }
        }
    }

    function append(Setup.Grant[] memory existing, Setup.Grant memory extra)
        private
        pure
        returns (Setup.Grant[] memory result)
    {
        result = new Setup.Grant[](existing.length + 1);
        for (uint256 i; i < existing.length; ++i) {
            result[i] = existing[i];
        }
        result[existing.length] = extra;
    }

    function identities(ReleaseConfig.Roles memory roles, address dao) internal pure returns (address[15] memory a) {
        a[uint256(Entity.CapitalTreeDao)] = dao;
        a[uint256(Entity.AragonTeam)] = roles.aragon;
        a[uint256(Entity.ProtocolTeam)] = roles.coreTeam;
        a[uint256(Entity.Controller)] = roles.controller;
        a[uint256(Entity.ManagementDao)] = roles.managementDao;
        a[uint256(Entity.RegistryOperator)] = roles.registryOperator;
        a[uint256(Entity.Anyone)] = address(type(uint160).max);
    }

    function installationIdentities(ReleaseConfig.Roles memory roles, address dao, address plugin)
        internal
        view
        returns (address[15] memory a)
    {
        a = identities(roles, dao);
        CapitalTreePlugin tree = CapitalTreePlugin(plugin);
        a[uint256(Entity.CapitalTree)] = plugin;
        a[uint256(Entity.Budget)] = address(tree.budget());
        a[uint256(Entity.OpenFill)] = address(tree.nodes()[0].action);
        a[uint256(Entity.Splitter)] = address(tree.nodes()[0].splitter);
    }

    /// Additional DAO EXECUTE grants; standard tree EXECUTE comes from setup.
    function executionActions(address dao, ReleaseConfig.Roles memory roles) internal pure returns (Action[] memory) {
        return grantActions(Stage.Installation, identities(roles, dao), dao);
    }

    function registryActions(address registry, ReleaseConfig.Roles memory roles)
        internal
        pure
        returns (Action[] memory)
    {
        address[15] memory a = identities(roles, address(0));
        a[uint256(Entity.Registry)] = registry;
        return grantActions(Stage.RegistryAuthorization, a, roles.managementDao);
    }

    /// Zero identities are undeployed/non-applicable rows, such as a solver awaiting deployment.
    function grantActions(Stage stage, address[15] memory a, address permissionManager)
        private
        pure
        returns (Action[] memory actions)
    {
        Change[] memory plan = changes();
        uint256 count;
        for (uint256 i; i < plan.length; ++i) {
            Change memory g = plan[i];
            if (g.stage == stage && a[uint256(g.holder)] != address(0) && a[uint256(g.target)] != address(0)) ++count;
        }
        actions = new Action[](count);
        count = 0;
        for (uint256 i; i < plan.length; ++i) {
            Change memory g = plan[i];
            address who = a[uint256(g.holder)];
            address where = a[uint256(g.target)];
            if (g.stage != stage || who == address(0) || where == address(0)) continue;
            actions[count++] = permissionAction(permissionManager, where, who, g);
        }
    }

    function solverActions(address dao, address plugin, address solver, address[] memory retired)
        internal
        pure
        returns (Action[] memory actions)
    {
        require(solver != address(0), "Set executor address");
        Change[] memory plan = changes();
        actions = new Action[](retired.length + 2);
        uint256 next;
        for (uint256 i; i < plan.length; ++i) {
            Change memory g = plan[i];
            if (g.stage != Stage.SolverAuthorization) continue;
            if (g.holder == Entity.RetiredSolver) {
                for (uint256 j; j < retired.length; ++j) {
                    require(retired[j] != address(0) && retired[j] != solver, "Invalid retired executor");
                    actions[next++] = permissionAction(dao, plugin, retired[j], g);
                }
            } else {
                address who = g.holder == Entity.Anyone ? address(type(uint160).max) : solver;
                actions[next++] = permissionAction(dao, plugin, who, g);
            }
        }
        assert(next == actions.length);
    }

    /// The caller's EXECUTE is removed only if every installation action succeeds.
    function withDeployerRevocation(Action[] memory installation, address dao, address deployer)
        internal
        pure
        returns (Action[] memory actions)
    {
        require(deployer != address(0), "Set deployer");
        actions = new Action[](installation.length + 1);
        for (uint256 i; i < installation.length; ++i) {
            actions[i] = installation[i];
        }
        Change[] memory plan = changes();
        for (uint256 i; i < plan.length; ++i) {
            if (plan[i].stage == Stage.Finalization) {
                actions[installation.length] = permissionAction(dao, dao, deployer, plan[i]);
                return actions;
            }
        }
        revert("Missing deployer revocation");
    }

    function permissionAction(address dao, address target, address holder, Change memory g)
        private
        pure
        returns (Action memory)
    {
        bytes memory data = g.operation == PermissionLib.Operation.Revoke
            ? abi.encodeCall(PermissionManager.revoke, (target, holder, permissionId(g)))
            : abi.encodeCall(PermissionManager.grant, (target, holder, permissionId(g)));
        return Action(dao, 0, data);
    }

    /// Confirm our custom component grants are present in upstream's returned setup.
    /// Upstream's own standard grants remain upstream-owned, outside this manifest.
    function checkSetup(PermissionLib.MultiTargetPermission[] memory actual, address[15] memory a) internal pure {
        Change[] memory plan = changes();
        for (uint256 j; j < plan.length; ++j) {
            Change memory g = plan[j];
            if (
                g.stage != Stage.Installation || g.target == Entity.CapitalTreeDao || a[uint256(g.holder)] == address(0)
            ) continue;
            bool found;
            for (uint256 i; i < actual.length; ++i) {
                if (
                    actual[i].operation == g.operation && actual[i].condition == address(0)
                        && actual[i].who == a[uint256(g.holder)] && actual[i].where == a[uint256(g.target)]
                        && actual[i].permissionId == permissionId(g)
                ) found = true;
            }
            require(found, "Missing custom setup grant");
        }
    }
}
