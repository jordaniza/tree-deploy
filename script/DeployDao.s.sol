// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {Script, VmSafe} from "forge-std/Script.sol";
import {stdJson} from "forge-std/StdJson.sol";
import {SafeCast} from "@openzeppelin/contracts/utils/math/SafeCast.sol";
import {DAO} from "@aragon/osx/core/dao/DAO.sol";
import {DAOFactory} from "@aragon/osx/framework/dao/DAOFactory.sol";
import {PluginRepo} from "@aragon/osx/framework/plugin/repo/PluginRepo.sol";
import {PluginSetupRef} from "@aragon/osx/framework/plugin/setup/PluginSetupProcessorHelpers.sol";
import {IPlugin} from "@aragon/osx-commons-contracts/src/plugin/IPlugin.sol";

/// Create an OSx DAO with the standard Multisig 1.3 plugin
contract DeployDao is Script {
    using stdJson for string;
    using SafeCast for uint256;

    struct MultisigSettings {
        bool onlyListed;
        uint16 minApprovals;
    }

    /// Read members/settings, create the DAO through its factory, and record the returned addresses.
    function run(string memory configPath, string memory outputPath) external {
        string memory config = vm.readFile(configPath);
        require(block.chainid == config.readUint(".chainId"), "Wrong chain");

        vm.startBroadcast();
        (address dao, address multisig) = createDao(config);
        vm.stopBroadcast();

        // A dry run must not overwrite a deployment record. --broadcast still requires receipt checks.
        if (vm.isContext(VmSafe.ForgeContext.ScriptBroadcast)) {
            writeDeployment(dao, multisig, outputPath);
        }
    }

    /// Create the configured multisig DAO; shared by the runner and fork estimates.
    function createDao(string memory config) public returns (address daoAddress, address multisig) {
        DAOFactory.PluginSettings[] memory plugins = multisigSettings(config);
        DAOFactory.DAOSettings memory settings = DAOFactory.DAOSettings({
            trustedForwarder: address(0), daoURI: "", subdomain: "", metadata: bytes(config.readString(".metadataUri"))
        });
        (DAO dao, DAOFactory.InstalledPlugin[] memory installed) =
            DAOFactory(config.readAddress(".daoFactory")).createDao(settings, plugins);
        return (address(dao), installed[0].plugin);
    }

    /// Encode the standard Multisig 1.3 setup inputs, requiring members to create proposals.
    function multisigSettings(string memory config) internal pure returns (DAOFactory.PluginSettings[] memory plugins) {
        address[] memory members = config.readAddressArray(".multisig.members");
        for (uint256 i; i < members.length; ++i) {
            require(members[i] != address(0), "Set multisig member address");
        }
        uint16 approvals = config.readUint(".multisig.minApprovals").toUint16();

        plugins = new DAOFactory.PluginSettings[](1);
        plugins[0] = DAOFactory.PluginSettings({
            pluginSetupRef: PluginSetupRef(PluginRepo.Tag(1, 3), PluginRepo(config.readAddress(".multisigRepo"))),
            // A zero target means normal DAO execution.
            data: abi.encode(
                members,
                MultisigSettings(true, approvals),
                IPlugin.TargetConfig(address(0), IPlugin.Operation.Call),
                bytes("")
            )
        });
    }

    /// Record public identities without treating simulation output as proof of deployment.
    /// @dev Each call adds a field to the same in-memory "dao" object; the last returns the complete JSON.
    function writeDeployment(address dao, address multisig, string memory outputPath) internal {
        vm.serializeString("dao", "status", "check-foundry-receipts");
        vm.serializeUint("dao", "chainId", block.chainid);
        vm.serializeAddress("dao", "dao", dao);
        string memory record = vm.serializeAddress("dao", "multisig", multisig);
        vm.writeJson(record, outputPath);
    }
}
