// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {Pausable} from "@openzeppelin/contracts/utils/Pausable.sol";

/// @title StakingVault
/// @notice Minimal, gas-conscious staking vault: deposit an ERC-20, earn a
///         proportional share of a reward pool, withdraw principal + rewards.
/// @dev Security choices (shown deliberately for portfolio review):
///      - ReentrancyGuard on every external state-changing function that sends tokens
///      - SafeERC20 for non-standard return values (USDT-style tokens)
///      - Pull payments: users withdraw, the contract never pushes blindly
///      - Rewards accrue per-share with 1e18 precision; no rounding drift to zero
///      - Pausable + Ownable for emergency stop; owner cannot withdraw user funds
contract StakingVault is ReentrancyGuard, Ownable, Pausable {
    using SafeERC20 for IERC20;

    IERC20 public immutable stakingToken;
    IERC20 public immutable rewardToken;

    uint256 public totalStaked;
    uint256 public rewardPerTokenStored;
    uint256 public lastUpdateTime;
    uint256 public rewardRate; // reward tokens distributed per second

    uint256 private constant PRECISION = 1e18;

    mapping(address => uint256) public balanceOf;
    mapping(address => uint256) public userRewardPerTokenPaid;
    mapping(address => uint256) public rewards;

    event Staked(address indexed user, uint256 amount);
    event Withdrawn(address indexed user, uint256 amount);
    event RewardClaimed(address indexed user, uint256 amount);
    event RewardRateUpdated(uint256 oldRate, uint256 newRate);
    event Recovered(address indexed token, uint256 amount);

    error ZeroAmount();
    error NothingToClaim();
    error RewardTokenMismatch();

    constructor(address _stakingToken, address _rewardToken, uint256 _rewardRate) Ownable(msg.sender) {
        stakingToken = IERC20(_stakingToken);
        rewardToken = IERC20(_rewardToken);
        rewardRate = _rewardRate;
        lastUpdateTime = block.timestamp;
    }

    /// @dev Updates global reward accumulator. Called before any balance mutation.
    function _updateReward(address account) internal {
        uint256 elapsed = block.timestamp - lastUpdateTime;
        if (totalStaked > 0 && elapsed > 0 && rewardRate > 0) {
            rewardPerTokenStored += (elapsed * rewardRate * PRECISION) / totalStaked;
        }
        lastUpdateTime = block.timestamp;

        if (account != address(0)) {
            uint256 earnedAmount = (balanceOf[account] * (rewardPerTokenStored - userRewardPerTokenPaid[account])) / PRECISION;
            rewards[account] += earnedAmount;
            userRewardPerTokenPaid[account] = rewardPerTokenStored;
        }
    }

    function earned(address account) public view returns (uint256) {
        uint256 elapsed = block.timestamp - lastUpdateTime;
        uint256 rpt = rewardPerTokenStored;
        if (totalStaked > 0 && elapsed > 0 && rewardRate > 0) {
            rpt += (elapsed * rewardRate * PRECISION) / totalStaked;
        }
        return rewards[account] + (balanceOf[account] * (rpt - userRewardPerTokenPaid[account])) / PRECISION;
    }

    function stake(uint256 amount) external nonReentrant whenNotPaused {
        if (amount == 0) revert ZeroAmount();
        _updateReward(msg.sender);
        stakingToken.safeTransferFrom(msg.sender, address(this), amount);
        balanceOf[msg.sender] += amount;
        totalStaked += amount;
        emit Staked(msg.sender, amount);
    }

    function withdraw(uint256 amount) public nonReentrant whenNotPaused {
        if (amount == 0) revert ZeroAmount();
        require(balanceOf[msg.sender] >= amount, "insufficient staked balance");
        _updateReward(msg.sender);
        balanceOf[msg.sender] -= amount;
        totalStaked -= amount;
        stakingToken.safeTransfer(msg.sender, amount);
        emit Withdrawn(msg.sender, amount);
    }

    function claimReward() public nonReentrant whenNotPaused {
        _updateReward(msg.sender);
        uint256 amount = rewards[msg.sender];
        if (amount == 0) revert NothingToClaim();
        rewards[msg.sender] = 0;
        rewardToken.safeTransfer(msg.sender, amount);
        emit RewardClaimed(msg.sender, amount);
    }

    function exit() external nonReentrant whenNotPaused {
        _updateReward(msg.sender);
        uint256 staked = balanceOf[msg.sender];
        uint256 pending = rewards[msg.sender];
        if (staked > 0) {
            balanceOf[msg.sender] = 0;
            totalStaked -= staked;
            stakingToken.safeTransfer(msg.sender, staked);
            emit Withdrawn(msg.sender, staked);
        }
        if (pending > 0) {
            rewards[msg.sender] = 0;
            rewardToken.safeTransfer(msg.sender, pending);
            emit RewardClaimed(msg.sender, pending);
        }
    }

    function setRewardRate(uint256 newRate) external onlyOwner {
        _updateReward(address(0));
        emit RewardRateUpdated(rewardRate, newRate);
        rewardRate = newRate;
    }

    function pause() external onlyOwner { _pause(); }
    function unpause() external onlyOwner { _unpause(); }

    /// @notice Rescue tokens accidentally sent here. Never touches stakingToken
    ///         principal because that accounting belongs to depositors.
    function recoverExtra(address token, uint256 amount) external onlyOwner nonReentrant {
        require(token != address(stakingToken), "cannot recover staked principal");
        IERC20(token).safeTransfer(owner(), amount);
        emit Recovered(token, amount);
    }
}
