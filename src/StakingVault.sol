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

    function recoverExtra(address token, uint256 amount) external onlyOwner nonReentrant {
        require(token != address(stakingToken), "cannot recover staked principal");
        IERC20(token).safeTransfer(owner(), amount);
        emit Recovered(token, amount);
    }
}
