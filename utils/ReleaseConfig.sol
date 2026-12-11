// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {IBootstrapMultisig} from "./BootstrapGovernance.sol";
import {Script} from "forge-std/Script.sol";
import {stdJson} from "forge-std/StdJson.sol";

/// Labelled principals. Dual-plugin addresses are resolved from the fresh DAO record.
contract ReleaseConfig is Script {
    using stdJson for string;

    /// Read-only CLI preflight, also used before the separate executor deployment script.
    function run(string memory configPath) external view {
        validateRelease(vm.readFile(configPath));
    }

    struct Roles {
        address coreTeam;
        address aragon;
        address controller;
        address feeRecipient;
        address managementDao;
        address registryOperator;
    }

    /// Read each labelled principal independently, even when roles share an address.
    function readRoles(string memory config) public pure returns (Roles memory r) {
        r.coreTeam = config.readAddress(".coreTeamMultisig");
        r.aragon = config.readAddress(".aragonMultisig");
        r.controller = config.readAddress(".controllerMultisig");
        r.feeRecipient = config.readAddress(".feeRecipientMultisig");
        r.managementDao = config.readAddress(".aragonManagementDao");
        r.registryOperator = config.readAddress(".registryOperationalMultisig");
    }

    function isDual(string memory config) public view returns (bool) {
        return vm.keyExistsJson(config, ".governanceModel")
            && keccak256(bytes(config.readString(".governanceModel"))) == keccak256("dual-plugin");
    }

    /// Resolve newly installed plugin identities without editing the reviewed input config.
    /// Controller starts as the Aragon plugin; fee recipient and registry roles stay independent.
    function resolveGovernance(string memory config, string memory record) public returns (string memory) {
        require(isDual(config), "Use dual-plugin config");
        require(
            keccak256(bytes(record.readString(".governanceModel"))) == keccak256("dual-plugin"), "Not a dual-plugin DAO"
        );
        require(record.readUint(".chainId") == block.chainid, "Wrong chain");
        require(record.readAddress(".deployer") == config.readAddress(".deployer"), "Deployer mismatch");
        address aragon = record.readAddress(".aragonMultisig");
        address protocol = record.readAddress(".protocolMultisig");
        require(aragon.code.length > 0 && protocol.code.length > 0 && aragon != protocol, "Invalid governance plugins");
        require(
            IBootstrapMultisig(aragon).dao() == record.readAddress(".dao")
                && IBootstrapMultisig(protocol).dao() == record.readAddress(".dao"),
            "Governance DAO mismatch"
        );
        vm.serializeJson("resolved-release", config);
        vm.serializeAddress("resolved-release", "aragonMultisig", aragon);
        vm.serializeAddress("resolved-release", "coreTeamMultisig", protocol);
        return vm.serializeAddress("resolved-release", "controllerMultisig", aragon);
    }

    /// Both installed governance plugins are explicit administrators.
    function adminPrincipals(Roles memory r) public pure returns (address[] memory admins) {
        require(r.aragon != address(0) && r.coreTeam != address(0), "Resolve both governance plugins first");
        admins = new address[](2);
        admins[0] = r.aragon;
        admins[1] = r.coreTeam;
    }

    /// Reject placeholders and EOA governance before creation; membership itself is reviewed externally.
    function validateRelease(string memory config) public view returns (Roles memory r) {
        require(block.chainid == config.readUint(".chainId"), "Wrong chain");
        require(config.readAddress(".deployer") != address(0), "Set deployment sender");
        r = readRoles(config);
        require(r.coreTeam == address(0) || r.coreTeam.code.length > 0, "Set core-team multisig execution address");
        require(
            (isDual(config) && r.aragon == address(0)) || r.aragon.code.length > 0,
            "Set Aragon multisig execution address"
        );
        require(
            (isDual(config) && r.controller == address(0)) || r.controller.code.length > 0,
            "Set controller multisig execution address"
        );
        require(r.feeRecipient.code.length > 0, "Set fee-recipient multisig address");
        require(r.managementDao.code.length > 0, "Set Aragon management DAO");
        require(r.registryOperator.code.length > 0, "Set registry operational execution address");
        require(
            (isDual(config) && r.aragon == address(0) && r.coreTeam == address(0)) || r.coreTeam != r.aragon,
            "Governance principals must be distinct"
        );
        require(!config.readBool(".recipe.publicTrigger"), "Release must disable public triggering");
        address signer = config.readAddress(".solverSigner");
        require(
            signer == address(0)
                || (signer != r.coreTeam
                    && signer != r.aragon
                    && signer != r.controller
                    && signer != r.managementDao
                    && signer != r.registryOperator),
            "Signer must not be an administrator"
        );
    }
}
