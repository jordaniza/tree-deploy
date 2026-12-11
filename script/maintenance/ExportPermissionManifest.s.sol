// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {ReleaseConfig} from "../../utils/ReleaseConfig.sol";
import {DeploymentPermissions as Permissions} from "../../utils/DeploymentPermissions.sol";
import {PermissionLib} from "@aragon/osx-commons-contracts/src/permission/PermissionLib.sol";

/// Read-only export of our explicit permission changes, used by the review grid.
/// No RPC, keystore, deployment record or broadcast required.
contract ExportPermissionManifest is ReleaseConfig {
    function run() external {
        Permissions.Change[] memory changes = Permissions.changes();
        string memory json = '{"changes":[';
        for (uint256 i; i < changes.length; ++i) {
            Permissions.Change memory c = changes[i];
            if (i > 0) json = string.concat(json, ",");
            json = string.concat(
                json,
                '{"stage":"',
                Permissions.stageName(c.stage),
                '","operation":"',
                c.operation == PermissionLib.Operation.Revoke ? "Revoke" : "Grant",
                '","holder":"',
                Permissions.entityName(c.holder),
                '","target":"',
                Permissions.entityName(c.target),
                '","permission":"',
                c.permission,
                '","permissionId":"',
                vm.toString(Permissions.permissionId(c)),
                '","condition":"',
                c.holder == Permissions.Entity.RetiredSolver
                    ? "Each explicitly supplied retired executor"
                    : c.holder == Permissions.Entity.Deployer ? "Defensive cleanup at installation and handover" : "",
                '"}'
            );
        }
        json = string.concat(
            json, '],"deployments":{"coinage":', deployment("coinage"), ',"katana":', deployment("katana"), "}}"
        );
        vm.writeJson(json, "output/permission-manifest.json");
    }

    function deployment(string memory client) private view returns (string memory) {
        string memory config = vm.readFile(string.concat("config/releases/", client, "-staging-v2.json"));
        Roles memory r = readRoles(config);
        return string.concat(
            '{"AragonTeam":"',
            vm.toString(r.aragon),
            '","ProtocolTeam":"',
            vm.toString(r.coreTeam),
            '","Controller":"',
            vm.toString(r.controller),
            '","ManagementDao":"',
            vm.toString(r.managementDao),
            '","RegistryOperator":"',
            vm.toString(r.registryOperator),
            '","Deployer":"',
            vm.toString(vm.parseJsonAddress(config, ".deployer")),
            '"}'
        );
    }
}
