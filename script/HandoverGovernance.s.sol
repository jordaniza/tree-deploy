// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {Vm} from "forge-std/Vm.sol";
import {stdJson} from "forge-std/StdJson.sol";
import {DAO} from "@aragon/osx/core/dao/DAO.sol";
import {Action} from "@aragon/osx-commons-contracts/src/executors/IExecutor.sol";
import {CapitalTreePlugin} from "capital-tree/src/CapitalTreePlugin.sol";
import {ReleaseConfig} from "../utils/ReleaseConfig.sol";
import {ActionWriter} from "../utils/ActionWriter.sol";
import {BootstrapGovernance, IBootstrapMultisig} from "../utils/BootstrapGovernance.sol";
import {DeploymentPermissions} from "../utils/DeploymentPermissions.sol";

/// One atomic proposal replaces both memberships and removes any direct deployer EXECUTE.
/// Final signers must be explicit. Member changes do NOT cancel older OSx proposals.
contract HandoverGovernance is ReleaseConfig, ActionWriter {
    using stdJson for string;

    struct Team {
        address[] members;
        uint16 minApprovals;
    }

    function run(string memory configPath, string memory directory) external {
        string memory config = vm.readFile(configPath);
        require(isDual(config), "Use dual-plugin config");
        validateRelease(config);
        string memory record = vm.readFile(string.concat(directory, "/dao.json"));
        config = resolveGovernance(config, record);
        Roles memory roles = validateRelease(config);
        address dao = record.readAddress(".dao");
        address deployer = config.readAddress(".deployer");
        BootstrapGovernance.check(roles.aragon, dao, deployer, record.readAddress(".executor"));
        BootstrapGovernance.check(roles.coreTeam, dao, deployer, record.readAddress(".executor"));
        string memory installation = vm.readFile(string.concat(directory, "/installation.json"));
        require(
            installation.readUint(".chainId") == block.chainid && installation.readAddress(".dao") == dao,
            "Installation mismatch"
        );
        CapitalTreePlugin tree = CapitalTreePlugin(installation.readAddress(".plugin"));
        require(address(tree.dao()) == dao && tree.paused(), "Complete and pause installation first");
        require(
            DAO(payable(dao)).hasPermission(dao, address(tree), keccak256("EXECUTE_PERMISSION"), ""),
            "Installation not applied"
        );
        Team memory aragon = readTeam(config, ".governance.aragon", deployer);
        Team memory protocol = readTeam(config, ".governance.protocol", deployer);
        // Scan mined history of BOTH plugins, including proposals the deployer has not yet approved.
        checkProposalHistory(roles.aragon, record.readUint(".creationBlock"));
        checkProposalHistory(roles.coreTeam, record.readUint(".creationBlock"));
        Action[] memory actions = buildActions(dao, roles.aragon, roles.coreTeam, deployer, aragon, protocol);
        writeActions(actions, string.concat(directory, "/handover.actions.json"));
        vm.startBroadcast();
        BootstrapGovernance.submit(roles.aragon, BootstrapGovernance.throughDao(dao, actions));
        vm.stopBroadcast();
        checkFinal(roles.aragon, deployer, aragon);
        checkFinal(roles.coreTeam, deployer, protocol);
        require(
            !DAO(payable(dao)).hasPermission(dao, deployer, keccak256("EXECUTE_PERMISSION"), ""),
            "Deployer EXECUTE remains"
        );
        require(
            !DAO(payable(dao)).hasPermission(dao, deployer, keccak256("ROOT_PERMISSION"), ""), "Deployer ROOT remains"
        );
    }

    function readTeam(string memory config, string memory path, address deployer) public pure returns (Team memory t) {
        t.members = config.readAddressArray(string.concat(path, ".members"));
        uint256 threshold = config.readUint(string.concat(path, ".minApprovals"));
        require(
            threshold > 0 && threshold <= t.members.length && threshold <= type(uint16).max,
            "Set final members and threshold"
        );
        t.minApprovals = uint16(threshold);
        validateTeam(t, deployer);
    }

    function validateTeam(Team memory t, address deployer) internal pure {
        require(t.minApprovals > 0 && t.minApprovals <= t.members.length, "Invalid final threshold");
        for (uint256 i; i < t.members.length; ++i) {
            require(t.members[i] != address(0) && t.members[i] != deployer, "Invalid final member");
            for (uint256 j; j < i; ++j) {
                require(t.members[i] != t.members[j], "Duplicate final member");
            }
        }
    }

    function buildActions(address dao, address aragon, address protocol, address deployer, Team memory a, Team memory p)
        public
        pure
        returns (Action[] memory)
    {
        validateTeam(a, deployer);
        validateTeam(p, deployer);
        require(aragon != protocol && aragon != address(0) && protocol != address(0), "Invalid plugins");
        Action[] memory actions = new Action[](6);
        address[] memory remove = new address[](1);
        remove[0] = deployer;
        for (uint256 i; i < 2; ++i) {
            address plugin = i == 0 ? aragon : protocol;
            Team memory team = i == 0 ? a : p;
            actions[i * 3] = Action(plugin, 0, abi.encodeCall(IBootstrapMultisig.addAddresses, (team.members)));
            actions[i * 3 + 1] = Action(
                plugin,
                0,
                abi.encodeCall(
                    IBootstrapMultisig.updateMultisigSettings, (IBootstrapMultisig.Settings(true, team.minApprovals))
                )
            );
            actions[i * 3 + 2] = Action(plugin, 0, abi.encodeCall(IBootstrapMultisig.removeAddresses, (remove)));
        }
        return DeploymentPermissions.withDeployerRevocation(actions, dao, deployer);
    }

    function checkFinal(address plugin, address deployer, Team memory team) public view {
        IBootstrapMultisig m = IBootstrapMultisig(plugin);
        require(!m.isMember(deployer) && m.addresslistLength() == team.members.length, "Membership handover incomplete");
        (bool listed, uint16 threshold) = m.multisigSettings();
        require(listed && threshold == team.minApprovals, "Final settings mismatch");
        for (uint256 i; i < team.members.length; ++i) {
            require(m.isMember(team.members[i]), "Missing final member");
        }
    }

    function checkClosed(address plugin, uint256 id) public view {
        (bool executed,, IBootstrapMultisig.Parameters memory parameters,,,) =
            IBootstrapMultisig(plugin).getProposal(id);
        require(parameters.snapshotBlock != 0, "Unknown proposal");
        require(
            executed || parameters.endDate < block.timestamp, "Outstanding bootstrap proposal; execute or let expire"
        );
    }

    /// Read mined proposal history in bounded chunks. Do not send parallel bootstrap transactions.
    function checkProposalHistory(address plugin, uint256 fromBlock) public view {
        require(fromBlock > 0 && fromBlock <= block.number, "Invalid creation block");
        bytes32[] memory topics = new bytes32[](1);
        topics[0] = keccak256("ProposalCreated(uint256,address,uint64,uint64,bytes,(address,uint256,bytes)[],uint256)");
        for (uint256 start = fromBlock; start <= block.number; start += 2000) {
            uint256 end = start + 1999 < block.number ? start + 1999 : block.number;
            Vm.EthGetLogs[] memory logs = vm.eth_getLogs(start, end, plugin, topics);
            for (uint256 i; i < logs.length; ++i) {
                require(!logs[i].removed && logs[i].topics.length == 3, "Invalid proposal event");
                checkClosed(plugin, uint256(logs[i].topics[1]));
            }
        }
    }
}
