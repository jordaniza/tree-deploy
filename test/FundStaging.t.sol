// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {Test} from "forge-std/Test.sol";
import {stdJson} from "forge-std/StdJson.sol";
import {FundCoinageStaging} from "../script/funding/FundStaging.s.sol";
import {FundKatanaStaging} from "../script/funding/FundStaging.s.sol";
import {FundGas} from "../script/funding/FundStaging.s.sol";

interface IStagingFunding {
    function run() external;
    function DEPLOYER() external view returns (address);
    function KMS_SIGNER() external view returns (address);
}

contract FundingBaseHarness is FundGas {
    function run(address deployer, address signer) external {
        _fund(deployer, signer, 0.0002 ether, 0.0002 ether, 0.00001 ether);
    }
}

contract FundStagingTest is Test {
    using stdJson for string;

    function testCurrentReleaseWalletsTopUpOnlyDeficitAndRetainReserve() public {
        for (uint256 i; i < 2; ++i) {
            IStagingFunding runner = wrapper(i);
            string memory config = vm.readFile(
                i == 0 ? "config/releases/coinage-staging-v2.json" : "config/releases/katana-staging-v2.json"
            );
            vm.chainId(config.readUint(".chainId"));
            address deployer = config.readAddress(".deployer");
            address signer = config.readAddress(".solverSigner");
            assertEq(runner.DEPLOYER(), deployer);
            assertEq(runner.KMS_SIGNER(), signer);
            uint256 target = i == 0 ? 0.0002 ether : 0.005 ether;
            uint256 reserve = i == 0 ? 0.0002 ether : 0.003 ether;
            uint256 fees = 0.00001 ether;
            vm.deal(signer, target / 2);
            vm.deal(deployer, reserve + fees + target / 2);
            runner.run();
            assertEq(signer.balance, target);
            // Test VM does not charge native transaction fees; production consumes some allowance.
            assertEq(deployer.balance, reserve + fees);
            runner.run();
            assertEq(deployer.balance, reserve + fees);
            vm.deal(signer, target + 1 ether);
            runner.run();
            assertEq(signer.balance, target + 1 ether);
            assertEq(deployer.balance, reserve + fees);
        }
    }

    function testInsufficientReserveStopsBeforeTransfer() public {
        for (uint256 i; i < 2; ++i) {
            IStagingFunding runner = wrapper(i);
            vm.chainId(i == 0 ? 8453 : 747474);
            address deployer = runner.DEPLOYER();
            address signer = runner.KMS_SIGNER();
            uint256 target = i == 0 ? 0.0002 ether : 0.005 ether;
            uint256 reserve = i == 0 ? 0.0002 ether : 0.003 ether;
            uint256 balance = target + reserve + 0.00001 ether - 1;
            vm.deal(deployer, balance);
            vm.deal(signer, 0);
            vm.expectRevert(bytes("Fund deployer with the printed ETH shortfall"));
            runner.run();
            assertEq(deployer.balance, balance);
            assertEq(signer.balance, 0);
        }
    }

    function testRejectWrongChainAndInvalidRecipients() public {
        FundCoinageStaging coinage = new FundCoinageStaging();
        FundKatanaStaging katana = new FundKatanaStaging();
        address deployer = makeAddr("deployer");
        address signer = makeAddr("kms");
        vm.chainId(1);
        vm.expectRevert(bytes("Use Base for Coinage staging"));
        coinage.run();
        vm.expectRevert(bytes("Use Katana for Katana staging"));
        katana.run();
        vm.chainId(8453);
        FundingBaseHarness base = new FundingBaseHarness();
        vm.expectRevert(bytes("Set deployer and KMS signer"));
        base.run(deployer, address(0));
        vm.expectRevert(bytes("Set deployer and KMS signer"));
        base.run(address(0), signer);
        vm.expectRevert(bytes("Use separate deployer and KMS signer"));
        base.run(deployer, deployer);
        vm.expectRevert(bytes("Use KMS signing EOA, not executor or multisig"));
        base.run(deployer, address(katana));
    }

    function wrapper(uint256 i) internal returns (IStagingFunding) {
        return IStagingFunding(i == 0 ? address(new FundCoinageStaging()) : address(new FundKatanaStaging()));
    }
}
