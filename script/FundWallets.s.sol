// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {Script, console2} from "forge-std/Script.sol";
import {stdJson} from "forge-std/StdJson.sol";

/// Top up operational wallets from the deployer. Foundry owns signing, receipts and resume.
contract FundWallets is Script {
    using stdJson for string;

    /// Keep the deployment reserve and send only the deficits against the saved 72-hour targets.
    function run(string memory configPath) external {
        string memory config = vm.readFile(configPath);
        require(block.chainid == config.readUint(".chainId"), "Wrong chain");
        address deployer = config.readAddress(".deployer");
        address operator = config.readAddress(".trustedController");
        address solver = config.readAddress(".solverSigner");
        require(operator != address(0) && solver != address(0), "Set wallet addresses");
        require(deployer != operator && deployer != solver && operator != solver, "Use distinct wallets");
        uint256 operatorTopUp = deficit(operator, vm.parseUint(config.readString(".funding.operatorTargetWei")));
        uint256 solverTopUp = deficit(solver, vm.parseUint(config.readString(".funding.solverTargetWei")));
        console2.log("Deployer balance (wei)", deployer.balance);
        console2.log("Operator top-up (wei)", operatorTopUp);
        console2.log("Solver top-up (wei)", solverTopUp);
        if (operatorTopUp + solverTopUp == 0) {
            console2.log("Both wallets already funded; no transfers needed.");
            return;
        }
        uint256 reserve = vm.parseUint(config.readString(".funding.deployerReserveWei"));
        uint256 transferFees = vm.parseUint(config.readString(".funding.transferFeeReserveWei"));
        uint256 required = reserve + transferFees + operatorTopUp + solverTopUp;
        console2.log("Retained deployment reserve (wei)", reserve);
        console2.log("Required deployer balance including transfer allowance (wei)", required);
        if (deployer.balance < required) {
            console2.log("Additional ETH needed (wei)", required - deployer.balance);
            revert("Fund deployer with the printed ETH shortfall");
        }

        vm.startBroadcast(deployer);
        topUp(operator, operatorTopUp);
        topUp(solver, solverTopUp);
        vm.stopBroadcast();
    }

    /// Existing funds count toward the target, so a fresh run does not send the full amount again.
    function deficit(address wallet, uint256 target) internal view returns (uint256) {
        return wallet.balance >= target ? 0 : target - wallet.balance;
    }

    /// Skip funded wallets; a failed transfer stays visible in Foundry's execution output.
    function topUp(address wallet, uint256 amount) internal {
        if (amount == 0) return;
        (bool sent,) = wallet.call{value: amount}("");
        require(sent, "ETH transfer failed");
    }
}
