// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {Script, console2} from "forge-std/Script.sol";

/// Shared native-gas top-up logic. Wrappers choose the chain and funding policy.
abstract contract FundGas is Script {
    function _fund(
        address deployer,
        address signer,
        uint256 signerTarget,
        uint256 deployerReserve,
        uint256 transferFeeReserve
    ) internal {
        require(deployer != address(0) && signer != address(0), "Set deployer and KMS signer");
        require(deployer != signer, "Use separate deployer and KMS signer");
        require(signer.code.length == 0, "Use KMS signing EOA, not executor or multisig");
        require(signerTarget > 0 && deployerReserve > 0 && transferFeeReserve > 0, "Set positive funding targets");

        uint256 topUp = signer.balance >= signerTarget ? 0 : signerTarget - signer.balance;
        console2.log("Deployment sender", deployer);
        console2.log("KMS gas recipient", signer);
        console2.log("KMS current balance (wei)", signer.balance);
        console2.log("KMS target balance (wei)", signerTarget);
        console2.log("KMS top-up (wei)", topUp);
        console2.log("Retained deployment reserve (wei)", deployerReserve);
        console2.log("Transfer fee allowance (wei)", transferFeeReserve);
        if (topUp == 0) {
            console2.log("KMS signer already funded; no transfer needed.");
            return;
        }

        uint256 required = topUp + deployerReserve + transferFeeReserve;
        console2.log("Required deployer balance (wei)", required);
        console2.log("Current deployer balance (wei)", deployer.balance);
        if (deployer.balance < required) {
            console2.log("Additional deployer funding needed (wei)", required - deployer.balance);
            revert("Fund deployer with the printed ETH shortfall");
        }

        // Foundry simulates by default. Only --broadcast signs and submits the transaction.
        vm.startBroadcast(deployer);
        (bool sent,) = signer.call{value: topUp}("");
        require(sent, "KMS gas transfer failed");
        vm.stopBroadcast();
    }
}

/// Base staging: fixed KMS target, retained deployer balance and transfer-fee allowance.
contract FundCoinageStaging is FundGas {
    address public constant DEPLOYER = 0x22D4103e39c5937DA16125a325589798AC1C8135;
    address public constant KMS_SIGNER = 0x3528cf81ECCFd86d5DFB133C49E353501E15E418;

    function run() external {
        require(block.chainid == 8453, "Use Base for Coinage staging");
        _fund(DEPLOYER, KMS_SIGNER, 0.0002 ether, 0.0002 ether, 0.00001 ether);
    }
}

/// Katana staging: fixed KMS target, retained deployer balance and transfer-fee allowance.
contract FundKatanaStaging is FundGas {
    address public constant DEPLOYER = 0xfFf07e46082b80451a916362781Fec0a8445d420;
    address public constant KMS_SIGNER = 0xde197dB420E8Fe5110da49778026DdA9994A6726;

    function run() external {
        require(block.chainid == 747474, "Use Katana for Katana staging");
        _fund(DEPLOYER, KMS_SIGNER, 0.005 ether, 0.003 ether, 0.00001 ether);
    }
}
