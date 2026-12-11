// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {DAO} from "@aragon/osx/core/dao/DAO.sol";
import {IPlugin} from "@aragon/osx-commons-contracts/src/plugin/IPlugin.sol";
import {Action} from "@aragon/osx-commons-contracts/src/executors/IExecutor.sol";
import {Executor} from "@aragon/osx-commons-contracts/src/executors/Executor.sol";

/// ABI of the standard, pinned OSx Multisig 1.3. No implementation is copied here.
interface IBootstrapMultisig {
    struct Settings {
        bool onlyListed;
        uint16 minApprovals;
    }

    struct Parameters {
        uint16 minApprovals;
        uint64 snapshotBlock;
        uint64 startDate;
        uint64 endDate;
    }
    function dao() external view returns (address);
    function isMember(address member) external view returns (bool);
    function addresslistLength() external view returns (uint256);
    function multisigSettings() external view returns (bool onlyListed, uint16 minApprovals);
    function getTargetConfig() external view returns (IPlugin.TargetConfig memory);
    function addAddresses(address[] calldata members) external;
    function removeAddresses(address[] calldata members) external;
    function updateMultisigSettings(Settings calldata settings) external;
    function createProposal(bytes calldata, Action[] calldata, uint256, bool, bool, uint64, uint64)
        external
        returns (uint256);
    function getProposal(uint256 id)
        external
        view
        returns (bool, uint16, Parameters memory, Action[] memory, uint256, IPlugin.TargetConfig memory);
}

/// Bootstrap uses membership, never a direct EOA ROOT grant.
library BootstrapGovernance {
    function check(address plugin, address dao, address deployer, address executor) internal view {
        IBootstrapMultisig m = IBootstrapMultisig(plugin);
        require(m.dao() == dao, "Multisig DAO mismatch");
        require(m.addresslistLength() == 1 && m.isMember(deployer), "Not deployer-only bootstrap");
        (bool listed, uint16 threshold) = m.multisigSettings();
        require(listed && threshold == 1, "Not 1-of-1 members-only bootstrap");
        IPlugin.TargetConfig memory target = m.getTargetConfig();
        require(
            target.target == executor && target.operation == IPlugin.Operation.DelegateCall, "Wrong multisig target"
        );
        require(executor.codehash == keccak256(type(Executor).runtimeCode), "Not the standard executor");
        DAO d = DAO(payable(dao));
        require(d.hasPermission(dao, plugin, d.EXECUTE_PERMISSION_ID(), ""), "Plugin lacks EXECUTE");
        require(!d.hasPermission(dao, deployer, d.ROOT_PERMISSION_ID(), ""), "Deployer must not hold ROOT");
    }

    /// Permission management must originate at the DAO; direct CT operations can target CT itself.
    function throughDao(address dao, Action[] memory inner) internal pure returns (Action[] memory outer) {
        outer = new Action[](1);
        outer[0] = Action(dao, 0, abi.encodeCall(DAO.execute, (bytes32(0), inner, 0)));
    }

    /// Same-transaction approval/execution; callers must check execution because tryExecution can skip.
    function submit(address plugin, Action[] memory actions) internal returns (uint256 id) {
        id = IBootstrapMultisig(plugin).createProposal("", actions, 0, true, true, 0, uint64(block.timestamp + 1 hours));
        (bool executed,,,,,) = IBootstrapMultisig(plugin).getProposal(id);
        require(executed, "Bootstrap proposal did not execute");
    }
}
