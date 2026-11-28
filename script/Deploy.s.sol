// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "forge-std/Script.sol";
import "forge-std/console.sol";
import "../src/StakingVault.sol";

/// @notice Deploy with:
/// forge script script/Deploy.s.sol:DeployVault \
///   --rpc-url $RPC_URL --private-key $PRIVATE_KEY --broadcast --verify
contract DeployVault is Script {
    function run() external {
        address stakingToken = vm.envAddress("STAKING_TOKEN");
        address rewardToken  = vm.envAddress("REWARD_TOKEN");
        uint256 rewardRate   = vm.envUint("REWARD_RATE"); // tokens per second, 1e18 scale

        vm.startBroadcast();
        StakingVault vault = new StakingVault(stakingToken, rewardToken, rewardRate);
        vm.stopBroadcast();

        console.log("StakingVault deployed at:", address(vault));
    }
}
