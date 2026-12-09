// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {Test} from "forge-std/Test.sol";
import {stdJson} from "forge-std/StdJson.sol";
import {FundWallets} from "../script/FundWallets.s.sol";

contract FundWalletsTest is Test {
    using stdJson for string;

    /// Real runner transfers only missing ETH for either config; repeating sends nothing more.
    function testTopUpsRetainReserveAndRepeatWithoutTransfers() public {
        FundWallets runner = new FundWallets();
        string[2] memory paths = [string("config/katana.json"), string("config/coinage.json")];
        for (uint256 i; i < paths.length; ++i) {
            string memory config = vm.readFile(paths[i]);
            vm.chainId(config.readUint(".chainId"));
            address deployer = config.readAddress(".deployer");
            address operator = config.readAddress(".trustedController");
            address solver = config.readAddress(".solverSigner");
            uint256 operatorTarget = vm.parseUint(config.readString(".funding.operatorTargetWei"));
            uint256 solverTarget = vm.parseUint(config.readString(".funding.solverTargetWei"));
            vm.deal(deployer, 1 ether);
            vm.deal(operator, operatorTarget / 2);
            vm.deal(solver, 0);
            runner.run(paths[i]);
            assertEq(operator.balance, operatorTarget);
            assertEq(solver.balance, solverTarget);
            assertEq(deployer.balance, 1 ether - operatorTarget / 2 - solverTarget);
            uint256 retained = deployer.balance;
            runner.run(paths[i]);
            assertEq(deployer.balance, retained);
            assertGt(retained, vm.parseUint(config.readString(".funding.deployerReserveWei")));
        }
    }

    /// Wrong-chain and underfunded runs stop before either wallet receives funds.
    function testRejectWrongChainAndInsufficientReserve() public {
        FundWallets runner = new FundWallets();
        string memory config = vm.readFile("config/katana.json");
        vm.chainId(1);
        vm.expectRevert(bytes("Wrong chain"));
        runner.run("config/katana.json");
        vm.chainId(config.readUint(".chainId"));
        address deployer = config.readAddress(".deployer");
        address operator = config.readAddress(".trustedController");
        address solver = config.readAddress(".solverSigner");
        vm.deal(deployer, 0.001 ether);
        vm.deal(operator, 0);
        vm.deal(solver, 0);
        vm.expectRevert(bytes("Fund deployer with the printed ETH shortfall"));
        runner.run("config/katana.json");
        assertEq(operator.balance, 0);
        assertEq(solver.balance, 0);
        assertEq(deployer.balance, 0.001 ether);
    }
}
