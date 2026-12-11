// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {stdJson} from "forge-std/StdJson.sol";
import {DAO} from "@aragon/osx/core/dao/DAO.sol";
import {PermissionLib} from "@aragon/osx-commons-contracts/src/permission/PermissionLib.sol";
import {IPluginSetup} from "@aragon/osx-commons-contracts/src/plugin/setup/IPluginSetup.sol";
import {Action} from "@aragon/osx-commons-contracts/src/executors/IExecutor.sol";
import {CapitalTreePlugin} from "capital-tree/src/CapitalTreePlugin.sol";
import {CapitalTreePluginSetup} from "capital-tree/src/setup/CapitalTreePluginSetup.sol";
import {ReleaseConfig} from "../utils/ReleaseConfig.sol";
import {ActionWriter} from "../utils/ActionWriter.sol";
import {PrepareInstallation} from "./PrepareInstallation.s.sol";
import {BootstrapGovernance} from "../utils/BootstrapGovernance.sol";
import {DeploymentPermissions} from "../utils/DeploymentPermissions.sol";

/// Complete through the deployer-controlled Aragon plugin, never a direct EOA ROOT grant.
/// Grants, pause and the deployer's own revocation execute atomically through the DAO.
contract CompleteInstallation is ReleaseConfig, ActionWriter {
    using stdJson for string;

    function run(string memory configPath, string memory directory) external {
        string memory config = vm.readFile(configPath);

        string memory record = vm.readFile(string.concat(directory, "/installation.json"));
        string memory daoRecord = vm.readFile(string.concat(directory, "/dao.json"));
        require(
            record.readUint(".chainId") == block.chainid && daoRecord.readUint(".chainId") == block.chainid,
            "Wrong chain"
        );
        config = resolveGovernance(config, daoRecord);
        Roles memory roles = validateRelease(config);
        require(isDual(config), "Use dual-plugin config");
        DAO dao = DAO(payable(record.readAddress(".dao")));
        require(address(dao) == daoRecord.readAddress(".dao"), "DAO record mismatch");
        CapitalTreePlugin plugin = CapitalTreePlugin(record.readAddress(".plugin"));
        require(address(plugin.dao()) == address(dao), "Plugin DAO mismatch");
        address deployer = config.readAddress(".deployer");
        require(!dao.hasPermission(address(dao), deployer, dao.ROOT_PERMISSION_ID(), ""), "Deployer must not hold ROOT");
        require(
            !dao.hasPermission(address(dao), address(plugin), dao.EXECUTE_PERMISSION_ID(), ""),
            "Installation already applied"
        );

        IPluginSetup.PreparedSetupData memory prepared;
        prepared.permissions = readPermissions(vm.readFile(string.concat(directory, "/permissions.json")));
        CapitalTreePluginSetup setup = CapitalTreePluginSetup(record.readAddress(".setup"));
        require(
            setup.permissionsHash(address(plugin)) == keccak256(abi.encode(prepared.permissions)),
            "Setup permissions mismatch"
        );
        Action[] memory installation =
            new PrepareInstallation().releaseInstallationActions(address(dao), address(plugin), prepared, roles);
        Action[] memory reviewed = readActions(vm.readFile(string.concat(directory, "/installation.actions.json")));
        require(
            keccak256(abi.encode(installation)) == keccak256(abi.encode(reviewed)),
            "Reviewed installation differs from current plan"
        );
        Action[] memory actions = DeploymentPermissions.withDeployerRevocation(installation, address(dao), deployer);
        writeActions(actions, string.concat(directory, "/installation-and-revoke-deployer.actions.json"));

        {
            BootstrapGovernance.check(roles.aragon, address(dao), deployer, daoRecord.readAddress(".executor"));
            BootstrapGovernance.check(roles.coreTeam, address(dao), deployer, daoRecord.readAddress(".executor"));
        }
        vm.startBroadcast();
        BootstrapGovernance.submit(roles.aragon, BootstrapGovernance.throughDao(address(dao), actions));
        vm.stopBroadcast();
        require(plugin.paused(), "Installation did not pause plugin");
        require(!dao.hasPermission(address(dao), deployer, dao.EXECUTE_PERMISSION_ID(), ""), "Deployer EXECUTE remains");
    }

    function readPermissions(string memory json)
        internal
        pure
        returns (PermissionLib.MultiTargetPermission[] memory permissions)
    {
        permissions = new PermissionLib.MultiTargetPermission[](vm.parseJsonArrayLength(json, "."));
        for (uint256 i; i < permissions.length; ++i) {
            string memory path = string.concat(".[", vm.toString(i), "]");
            permissions[i] = PermissionLib.MultiTargetPermission({
                operation: PermissionLib.Operation(json.readUint(string.concat(path, ".operation"))),
                where: json.readAddress(string.concat(path, ".where")),
                who: json.readAddress(string.concat(path, ".who")),
                condition: json.readAddress(string.concat(path, ".condition")),
                permissionId: json.readBytes32(string.concat(path, ".permissionId"))
            });
        }
    }
}
