// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {VmSafe} from "forge-std/Script.sol";
import {stdJson} from "forge-std/StdJson.sol";
import {DAO} from "@aragon/osx/core/dao/DAO.sol";
import {DAOFactory} from "@aragon/osx/framework/dao/DAOFactory.sol";
import {PluginRepo} from "@aragon/osx/framework/plugin/repo/PluginRepo.sol";
import {PluginSetupRef} from "@aragon/osx/framework/plugin/setup/PluginSetupProcessorHelpers.sol";
import {IPlugin} from "@aragon/osx-commons-contracts/src/plugin/IPlugin.sol";
import {Executor} from "@aragon/osx-commons-contracts/src/executors/Executor.sol";
import {ReleaseConfig} from "../utils/ReleaseConfig.sol";

/// Create one OSx DAO with two standard Multisig 1.3 plugins
contract DeployDao is ReleaseConfig {
    using stdJson for string;

    struct MultisigSettings {
        bool onlyListed;
        uint16 minApprovals;
    }

    /// Read members/settings, create the DAO through its factory, and record the returned addresses.
    function run(string memory configPath, string memory outputPath) external {
        string memory config = vm.readFile(configPath);
        require(block.chainid == config.readUint(".chainId"), "Wrong chain");
        require(!vm.exists(outputPath), "DAO record exists; use a fresh directory");
        validateRelease(config);

        require(isDual(config), "Use dual-plugin config");
        vm.startBroadcast();
        DualDao memory deployed = createDualDao(config);
        vm.stopBroadcast();
        if (vm.isContext(VmSafe.ForgeContext.ScriptBroadcast)) writeDualDeployment(config, deployed, outputPath);
    }

    struct DualDao {
        address dao;
        address aragonMultisig;
        address protocolMultisig;
        address executor;
    }

    /// Two standard Multisig 1.3 instances, both temporarily 1-of-1 with the deployer.
    /// Delegatecall to the standard stateless executor makes action calls originate at each plugin.
    function createDualDao(string memory config) public returns (DualDao memory d) {
        require(isDual(config), "Use dual-plugin config");
        address deployer = config.readAddress(".deployer");
        require(deployer != address(0), "Set deployer");
        d.executor = address(new Executor());
        address[] memory members = new address[](1);
        members[0] = deployer;
        DAOFactory.PluginSettings[] memory plugins = new DAOFactory.PluginSettings[](2);
        for (uint256 i; i < plugins.length; ++i) {
            plugins[i] = DAOFactory.PluginSettings({
                pluginSetupRef: PluginSetupRef(PluginRepo.Tag(1, 3), PluginRepo(config.readAddress(".multisigRepo"))),
                data: abi.encode(
                    members,
                    MultisigSettings(true, 1),
                    IPlugin.TargetConfig(d.executor, IPlugin.Operation.DelegateCall),
                    bytes(i == 0 ? "Aragon team" : "Protocol team")
                )
            });
        }
        DAOFactory.DAOSettings memory settings = DAOFactory.DAOSettings({
            trustedForwarder: address(0), daoURI: "", subdomain: "", metadata: bytes(config.readString(".metadataUri"))
        });
        (DAO dao, DAOFactory.InstalledPlugin[] memory installed) =
            DAOFactory(config.readAddress(".daoFactory")).createDao(settings, plugins);
        require(installed.length == 2, "Expected two plugins");
        d.dao = address(dao);
        d.aragonMultisig = installed[0].plugin;
        d.protocolMultisig = installed[1].plugin;
        require(!dao.hasPermission(d.dao, deployer, dao.ROOT_PERMISSION_ID(), ""), "Unexpected deployer ROOT");
        require(!dao.hasPermission(d.dao, deployer, dao.EXECUTE_PERMISSION_ID(), ""), "Unexpected deployer EXECUTE");
    }

    function writeDualDeployment(string memory config, DualDao memory d, string memory path) internal {
        vm.serializeString("dual-dao", "status", "bootstrap-check-foundry-receipts");
        vm.serializeString("dual-dao", "governanceModel", "dual-plugin");
        vm.serializeUint("dual-dao", "chainId", block.chainid);
        // Lower bound for the handover proposal-log scan; actual inclusion may be later.
        vm.serializeUint("dual-dao", "creationBlock", block.number);
        vm.serializeAddress("dual-dao", "deployer", config.readAddress(".deployer"));
        vm.serializeAddress("dual-dao", "dao", d.dao);
        vm.serializeAddress("dual-dao", "aragonMultisig", d.aragonMultisig);
        vm.serializeAddress("dual-dao", "protocolMultisig", d.protocolMultisig);
        string memory record = vm.serializeAddress("dual-dao", "executor", d.executor);
        vm.writeJson(record, path);
    }
}
