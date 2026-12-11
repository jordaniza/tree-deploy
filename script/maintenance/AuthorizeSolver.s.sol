// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {stdJson} from "forge-std/StdJson.sol";
import {ActionWriter} from "../../utils/ActionWriter.sol";
import {ReleaseConfig} from "../../utils/ReleaseConfig.sol";
import {Action} from "@aragon/osx-commons-contracts/src/executors/IExecutor.sol";
import {DeploymentPermissions} from "../../utils/DeploymentPermissions.sol";
import {GenericFillSolver} from "capital-tree/src/solvers/GenericFillSolver.sol";
import {CapitalTreePlugin} from "capital-tree/src/CapitalTreePlugin.sol";

/// Connect a separately deployed executor; all permission changes remain an unsigned DAO proposal.
contract AuthorizeSolver is ActionWriter, ReleaseConfig {
    using stdJson for string;

    /// Require the new signer binding and every explicitly retired executor to match the same installation.
    function run(
        string memory configPath,
        string memory installationPath,
        string memory solverPath,
        address[] memory retired,
        string memory output
    ) external {
        string memory config = vm.readFile(configPath);
        validateRelease(config);
        string memory installation = vm.readFile(installationPath);
        string memory record = vm.readFile(solverPath);
        require(
            block.chainid == config.readUint(".chainId") && block.chainid == installation.readUint(".chainId")
                && block.chainid == record.readUint(".chainId"),
            "Wrong chain"
        );
        CapitalTreePlugin plugin = CapitalTreePlugin(installation.readAddress(".plugin"));
        address dao = installation.readAddress(".dao");
        require(
            address(plugin.dao()) == dao && record.readAddress(".dao") == dao
                && record.readAddress(".plugin") == address(plugin),
            "Installation differs from solver record"
        );
        GenericFillSolver solver = GenericFillSolver(record.readAddress(".solver"));
        require(record.readAddress(".signerAddress") == config.readAddress(".solverSigner"), "Signer record mismatch");
        require(solver.authorized() == config.readAddress(".solverSigner"), "Solver signer mismatch");
        require(address(solver.plugin()) == address(plugin) && solver.dao() == dao, "Solver binding mismatch");
        for (uint256 i; i < retired.length; ++i) {
            require(retired[i] != address(solver) && retired[i] != address(0), "Invalid retired executor");
            require(
                address(GenericFillSolver(retired[i]).plugin()) == address(plugin), "Retired executor plugin mismatch"
            );
        }
        writeActions(buildActions(dao, address(plugin), address(solver), retired), output);
    }

    /// Revoke public and old executor access before granting the replacement, in one atomic proposal.
    function buildActions(address dao, address plugin, address solver, address[] memory retired)
        public
        pure
        returns (Action[] memory actions)
    {
        return DeploymentPermissions.solverActions(dao, plugin, solver, retired);
    }
}
