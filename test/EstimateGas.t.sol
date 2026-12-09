// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {Test, console2} from "forge-std/Test.sol";
import {stdJson} from "forge-std/StdJson.sol";
import {DeployDao} from "../script/DeployDao.s.sol";
import {PrepareInstallation} from "../script/PrepareInstallation.s.sol";
import {Operate} from "../script/Operate.s.sol";
import {DeploySolver} from "solver-contracts/DeploySolver.s.sol";
import {Action} from "@aragon/osx-commons-contracts/src/executors/IExecutor.sol";
import {CapitalTreePluginSetup as Setup} from "capital-tree/src/setup/CapitalTreePluginSetup.sol";
import {CapitalTreePlugin} from "capital-tree/src/CapitalTreePlugin.sol";
import {GenericFillSolver} from "capital-tree/src/solvers/GenericFillSolver.sol";
import {StreamBudget} from "capital-tree/src/budgets/StreamBudget.sol";
import {IPluginSetup} from "@aragon/osx-commons-contracts/src/plugin/setup/IPluginSetup.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

interface IMultisigGas {
    function createProposal(bytes calldata, Action[] calldata, uint256, bool, bool, uint64, uint64)
        external
        returns (uint256);
}

/// Opt-in fork estimate. All deployments, token funding and swaps exist only inside the local test VM.
contract EstimateGasTest is Test {
    using stdJson for string;
    string internal config;
    string internal network;
    string internal json;
    string internal fixtureConfig;
    string internal fixtureInstallation;
    address internal deployer;
    address internal operator;
    address internal worker;
    address internal dao;
    address internal multisig;
    CapitalTreePlugin internal plugin;
    StreamBudget internal budget;
    GenericFillSolver internal solver;

    /// Run the real factory, installation, governance, operational calls and one real-pool swap.
    function testEstimateGas() public {
        vm.skip(!vm.envOr("RUN_GAS_ESTIMATE", false));
        network = vm.envString("GAS_NETWORK");
        config = vm.readFile(string.concat("config/", network, ".json"));
        vm.createSelectFork(vm.envString("GAS_RPC_URL"), vm.envUint("GAS_BLOCK"));
        assertEq(block.chainid, config.readUint(".chainId"));
        deployer = config.readAddress(".deployer");
        operator = config.readAddress(".trustedController");
        worker = config.readAddress(".solverSigner");
        fixtureConfig = string.concat("deployments/gas-config-", network, ".json");
        fixtureInstallation = string.concat("deployments/gas-installation-", network, ".json");
        vm.writeFile(fixtureConfig, config);
        vm.serializeUint("gas", "chainId", block.chainid);
        vm.serializeUint("gas", "block", block.number);
        vm.serializeString("gas", "demandPerFill", vm.readFile(fixtureConfig).readString(".recipe.demandPerFill"));
        _createDao();
        _install();
        _onboardSolver();
        _fundAndOperate();
        _fill();
        vm.writeJson(json, string.concat("deployments/gas-direct-", network, ".json"));
    }

    /// Call the production DAO helper, including its multisig settings and metadata.
    function _createDao() internal {
        DeployDao runner = new DeployDao();
        uint256 before = gasleft();
        (dao, multisig) = runner.createDao(config);
        _record("dao", before - gasleft() + 35000);
        vm.roll(block.number + 1); // The multisig requires a block after initialization.
    }

    /// Reuse production component deployment, direct setup and the exact two-action proposal.
    function _install() internal {
        PrepareInstallation preparation = new PrepareInstallation();
        uint256 before = gasleft();
        Setup setup = preparation.deployComponents(dao, config.readString(".recipe.kind"));
        _record("componentsAndSetup", before - gasleft() + 7 * 21000);
        before = gasleft();
        (address pluginAddress, IPluginSetup.PreparedSetupData memory prepared) =
            preparation.prepare(config, dao, setup);
        _record("prepareInstallation", before - gasleft() + 80000);
        plugin = CapitalTreePlugin(pluginAddress);
        budget = StreamBudget(address(plugin.budget()));
        Action[] memory actions = preparation.installationActions(dao, pluginAddress, prepared);
        assertEq(actions.length, 2);
        assertEq(actions[0].to, dao);
        assertEq(actions[1].to, pluginAddress);
        _proposal("installAndPause", actions);
        assertTrue(plugin.paused());
        assertEq(address(setup.registry().dao()), dao);
        vm.serializeUint("installation", "chainId", block.chainid);
        vm.serializeAddress("installation", "plugin", address(plugin));
        vm.writeJson(vm.serializeAddress("installation", "budget", address(budget)), fixtureInstallation);
    }

    /// Deploy through the production helper and execute its actual exported permission actions.
    function _onboardSolver() internal {
        DeploySolver runner = new DeploySolver();
        uint256 before = gasleft();
        solver = runner.deploy(worker, plugin);
        _record(
            "deploySolver",
            before - gasleft()
                + _intrinsic(abi.encodePacked(type(GenericFillSolver).creationCode, abi.encode(worker, plugin)))
        );
        string memory exported = runner.authorizationActions(dao, address(plugin), address(solver));
        Action[] memory actions = new Action[](2);
        for (uint256 i; i < actions.length; ++i) {
            string memory path = string.concat("[", vm.toString(i), "]");
            actions[i] = Action(
                exported.readAddress(string.concat(path, ".to")),
                vm.parseUint(exported.readString(string.concat(path, ".value"))),
                exported.readBytes(string.concat(path, ".data"))
            );
        }
        _proposal("authorizeSolver", actions);
    }

    /// Fund the DAO locally, then exercise the production operator runner.
    function _fundAndOperate() internal {
        IERC20 token = IERC20(config.readAddress(".recipe.offeredToken"));
        deal(address(token), deployer, 1000e6);
        _call("fundDaoUsdc", address(token), abi.encodeCall(IERC20.transfer, (dao, 100e6)), deployer);
        _operate("sync", "sync", 1);
        _operate("firstStart", "unpause", 2);
        _operate("pause", "pause", 1);
        vm.warp(block.timestamp + 60);
        _operate("restart", "unpause", 2);
        vm.warp(block.timestamp + 60);
        _operate("checkpoint", "checkpoint", 1);
    }

    /// Measure the shared operator flow; unpause includes checkpoint plus unpause as two transactions.
    function _operate(string memory label, string memory operation, uint256 transactions) internal {
        Operate runner = new Operate();
        vm.cool(address(budget));
        vm.cool(address(plugin));
        uint256 before = gasleft();
        runner.run(fixtureConfig, fixtureInstallation, operation);
        _record(label, before - gasleft() + transactions * 21064);
    }

    /// Swap through the real pool, pay the demanded amount and sweep surplus, as the worker does.
    function _fill() internal {
        uint256 offered = vm.parseUint(config.readString(".recipe.maxBudget")) * 51 / 100; // 2% above sampled market spend.
        vm.warp(block.timestamp + (offered * 604800 + 100e6 - 1) / 100e6);
        offered = budget.available(address(0), "");
        address tokenIn = config.readAddress(".recipe.offeredToken");
        address tokenOut = config.readAddress(".recipe.demandedToken");
        uint256 demanded = vm.parseUint(config.readString(".recipe.demandPerFill"));
        // FFI invokes the same TS swap encoder and callback builder used by the running solver.
        vm.serializeUint("fill", "chainId", block.chainid);
        vm.serializeAddress("fill", "dao", dao);
        vm.serializeAddress("fill", "solver", address(solver));
        vm.serializeAddress("fill", "offeredToken", tokenIn);
        vm.serializeAddress("fill", "demandedToken", tokenOut);
        vm.serializeString("fill", "offeredAmount", vm.toString(offered));
        vm.serializeString("fill", "demandedAmount", vm.toString(demanded));
        vm.serializeAddress("fill", "surplusRecipient", worker);
        string memory terms = vm.serializeString("fill", "deadline", vm.toString(block.timestamp + 300));
        string[] memory command = new string[](3);
        command[0] = "bun";
        command[1] = "../solver-service/test/fixtures/encode-gas-fill.ts";
        command[2] = terms;
        bytes memory callback = vm.ffi(command);
        bytes[] memory nodeData = new bytes[](plugin.nodes().length);
        nodeData[0] = callback;
        _call("fill", address(solver), abi.encodeCall(GenericFillSolver.trigger, (nodeData)), worker);
        assertEq(budget.available(address(0), ""), 0);
        assertEq(IERC20(tokenOut).balanceOf(address(solver)), 0);
        assertGt(IERC20(tokenOut).balanceOf(worker), 0);
    }

    /// Execute a 1-of-1 multisig proposal with approval and execution in the same transaction.
    function _proposal(string memory label, Action[] memory actions) internal {
        _call(
            label,
            multisig,
            abi.encodeCall(
                IMultisigGas.createProposal,
                (bytes(""), actions, 0, true, true, uint64(0), uint64(block.timestamp + 1 days))
            ),
            deployer
        );
    }

    /// Measure call execution plus intrinsic calldata gas. Fork warm-state differences need a margin.
    function _call(string memory label, address target, bytes memory data, address sender)
        internal
        returns (bytes memory result)
    {
        vm.cool(target);
        uint256 before = gasleft();
        vm.prank(sender);
        bool ok;
        (ok, result) = target.call(data);
        uint256 used = before - gasleft();
        if (!ok) {
            assembly { revert(add(result, 32), mload(result)) }
        }
        vm.serializeUint("gas", string.concat(label, "CalldataBytes"), data.length);
        _record(label, used + _intrinsic(data));
    }

    /// Standard transaction intrinsic gas; each chain's extra fees are calculated off-chain.
    function _intrinsic(bytes memory data) internal pure returns (uint256 gas) {
        gas = 21000;
        for (uint256 i; i < data.length; ++i) {
            gas += data[i] == 0 ? 4 : 16;
        }
    }

    /// Save public gas figures; no keys, transaction signing or broadcasting are involved.
    function _record(string memory label, uint256 gas) internal {
        console2.log(label, gas);
        json = vm.serializeUint("gas", label, gas);
    }
}
