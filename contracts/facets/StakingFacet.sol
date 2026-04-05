// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

import {IERC20} from "../interfaces/IERC20.sol";
import {LibDiamond} from "../libraries/LibDiamond.sol";

/**
 * @title StakingFacet
 * @dev Staking pool functionality for the Diamond contract
 */
contract StakingFacet {
    // User data structure
    struct UserInfo {
        uint256 amount; // Staked amount
        uint256 rewardDebt; // Reward debt for calculation
        uint256 pendingRewards; // Accumulated pending rewards
        uint256 stakeTime; // Timestamp when staked
        uint256 lastClaimTime; // Last time user claimed rewards
    }

    // Storage structure for staking data
    struct StakingStorage {
        // The staking token
        IERC20 stakingToken;
        // The reward token
        IERC20 rewardToken;
        
        // Pool parameters
        uint256 rewardRate; // Rewards per second
        uint256 lockPeriod; // Lock period in seconds
        uint256 penaltyRate; // Penalty percentage (in basis points, e.g., 1000 = 10%)
        
        // Pool state
        uint256 lastUpdateTime;
        uint256 rewardPerTokenStored;
        uint256 totalStaked;
        
        // User data mapping
        mapping(address => UserInfo) userInfo;
        
        // Initialization flag
        bool initialized;
    }

    // Storage position for staking data
    bytes32 constant STAKING_STORAGE_POSITION = keccak256("diamond.staking.storage");

    // Events
    event Staked(address indexed user, uint256 amount);
    event Withdrawn(address indexed user, uint256 amount, uint256 penalty);
    event RewardsClaimed(address indexed user, uint256 amount);
    event EmergencyWithdrawn(address indexed user, uint256 amount);
    event RewardRateUpdated(uint256 oldRate, uint256 newRate);
    event LockPeriodUpdated(uint256 oldPeriod, uint256 newPeriod);
    event PenaltyRateUpdated(uint256 oldRate, uint256 newRate);
    event StakingInitialized(address stakingToken, address rewardToken);

    // Modifiers
    modifier updateReward(address account) {
        _updateReward(account);
        _;
    }

    modifier whenInitialized() {
        StakingStorage storage ss = _stakingStorage();
        require(ss.initialized, "Staking not initialized");
        _;
    }

    /**
     * @dev Get staking storage
     */
    function _stakingStorage() internal pure returns (StakingStorage storage ss) {
        bytes32 position = STAKING_STORAGE_POSITION;
        assembly {
            ss.slot := position
        }
    }

    /**
     * @dev Initialize staking pool
     * @param _stakingToken Address of staking token
     * @param _rewardToken Address of reward token
     * @param _rewardRate Reward rate per second
     * @param _lockPeriod Lock period in seconds
     * @param _penaltyRate Penalty rate in basis points (1000 = 10%)
     */
    function initializeStaking(
        address _stakingToken,
        address _rewardToken,
        uint256 _rewardRate,
        uint256 _lockPeriod,
        uint256 _penaltyRate
    ) external {
        LibDiamond.enforceIsContractOwner();
        StakingStorage storage ss = _stakingStorage();
        require(!ss.initialized, "Already initialized");
        require(_stakingToken != address(0), "Invalid staking token");
        require(_rewardToken != address(0), "Invalid reward token");
        require(_penaltyRate <= 10000, "Penalty rate too high"); // Max 100%
        
        ss.stakingToken = IERC20(_stakingToken);
        ss.rewardToken = IERC20(_rewardToken);
        ss.rewardRate = _rewardRate;
        ss.lockPeriod = _lockPeriod;
        ss.penaltyRate = _penaltyRate;
        ss.lastUpdateTime = block.timestamp;
        ss.initialized = true;
        
        emit StakingInitialized(_stakingToken, _rewardToken);
    }

    /**
     * @dev Calculate reward per token
     */
    function rewardPerToken() public view whenInitialized returns (uint256) {
        StakingStorage storage ss = _stakingStorage();
        if (ss.totalStaked == 0) {
            return ss.rewardPerTokenStored;
        }
        return ss.rewardPerTokenStored + (
            (block.timestamp - ss.lastUpdateTime) * ss.rewardRate * 1e18 / ss.totalStaked
        );
    }

    /**
     * @dev Calculate earned rewards for a user
     */
    function earned(address account) public view whenInitialized returns (uint256) {
        StakingStorage storage ss = _stakingStorage();
        UserInfo storage user = ss.userInfo[account];
        uint256 rewardPerTokenValue = rewardPerToken();
        return user.pendingRewards + (
            user.amount * (rewardPerTokenValue - user.rewardDebt) / 1e18
        );
    }

    /**
     * @dev Internal function to update reward state
     */
    function _updateReward(address account) internal whenInitialized {
        StakingStorage storage ss = _stakingStorage();
        ss.rewardPerTokenStored = rewardPerToken();
        ss.lastUpdateTime = block.timestamp;
        
        if (account != address(0)) {
            UserInfo storage user = ss.userInfo[account];
            user.pendingRewards = earned(account);
            user.rewardDebt = ss.rewardPerTokenStored;
        }
    }

    /**
     * @dev Stake tokens into the pool
     * @param amount Amount of tokens to stake
     */
    function stake(uint256 amount) external updateReward(msg.sender) whenInitialized {
        require(amount > 0, "Cannot stake 0");
        
        StakingStorage storage ss = _stakingStorage();
        
        // Transfer tokens from user to diamond
        require(
            ss.stakingToken.transferFrom(msg.sender, address(this), amount),
            "Transfer failed"
        );
        
        UserInfo storage user = ss.userInfo[msg.sender];
        
        // If user already has stake, claim pending rewards first
        if (user.amount > 0) {
            uint256 pending = user.pendingRewards + (
                user.amount * (ss.rewardPerTokenStored - user.rewardDebt) / 1e18
            );
            user.pendingRewards = pending;
        }
        
        user.amount += amount;
        user.stakeTime = block.timestamp;
        user.rewardDebt = ss.rewardPerTokenStored;
        ss.totalStaked += amount;
        
        emit Staked(msg.sender, amount);
    }

    /**
     * @dev Withdraw staked tokens
     * @param amount Amount to withdraw
     */
    function withdraw(uint256 amount) external updateReward(msg.sender) whenInitialized {
        StakingStorage storage ss = _stakingStorage();
        UserInfo storage user = ss.userInfo[msg.sender];
        require(user.amount >= amount, "Insufficient staked balance");
        require(amount > 0, "Cannot withdraw 0");
        
        uint256 penalty = 0;
        
        // Check if lock period has passed
        if (block.timestamp < user.stakeTime + ss.lockPeriod) {
            // Apply penalty for early withdrawal
            penalty = amount * ss.penaltyRate / 10000;
        }
        
        uint256 withdrawAmount = amount - penalty;
        
        // Update state before transfer
        user.amount -= amount;
        user.rewardDebt = ss.rewardPerTokenStored;
        ss.totalStaked -= amount;
        
        // Transfer staked tokens back to user
        require(
            ss.stakingToken.transfer(msg.sender, withdrawAmount),
            "Transfer failed"
        );
        
        // Penalty stays in the contract as protocol fees
        
        emit Withdrawn(msg.sender, withdrawAmount, penalty);
    }

    /**
     * @dev Claim accumulated rewards
     */
    function claimRewards() external updateReward(msg.sender) whenInitialized {
        StakingStorage storage ss = _stakingStorage();
        UserInfo storage user = ss.userInfo[msg.sender];
        uint256 pending = earned(msg.sender);
        
        require(pending > 0, "No rewards to claim");
        
        user.pendingRewards = 0;
        user.lastClaimTime = block.timestamp;
        user.rewardDebt = ss.rewardPerTokenStored;
        
        // Transfer reward tokens to user
        require(
            ss.rewardToken.transfer(msg.sender, pending),
            "Reward transfer failed"
        );
        
        emit RewardsClaimed(msg.sender, pending);
    }

    /**
     * @dev Emergency withdraw - withdraw all staked tokens without claiming rewards
     * Applies penalty if within lock period
     */
    function emergencyWithdraw() external whenInitialized {
        StakingStorage storage ss = _stakingStorage();
        UserInfo storage user = ss.userInfo[msg.sender];
        uint256 amount = user.amount;
        
        require(amount > 0, "No stake to withdraw");
        
        uint256 penalty = 0;
        
        // Check if lock period has passed
        if (block.timestamp < user.stakeTime + ss.lockPeriod) {
            penalty = amount * ss.penaltyRate / 10000;
        }
        
        uint256 withdrawAmount = amount - penalty;
        
        // Reset user state
        user.amount = 0;
        user.pendingRewards = 0;
        user.rewardDebt = ss.rewardPerTokenStored;
        ss.totalStaked -= amount;
        
        // Transfer staked tokens
        require(
            ss.stakingToken.transfer(msg.sender, withdrawAmount),
            "Transfer failed"
        );
        
        emit EmergencyWithdrawn(msg.sender, withdrawAmount);
    }

    /**
     * @dev Update reward rate (only callable by owner)
     * @param newRate New reward rate per second
     */
    function setRewardRate(uint256 newRate) external {
        LibDiamond.enforceIsContractOwner();
        _updateReward(address(0));
        
        StakingStorage storage ss = _stakingStorage();
        uint256 oldRate = ss.rewardRate;
        ss.rewardRate = newRate;
        
        emit RewardRateUpdated(oldRate, newRate);
    }

    /**
     * @dev Update lock period (only callable by owner)
     * @param newPeriod New lock period in seconds
     */
    function setLockPeriod(uint256 newPeriod) external {
        LibDiamond.enforceIsContractOwner();
        StakingStorage storage ss = _stakingStorage();
        uint256 oldPeriod = ss.lockPeriod;
        ss.lockPeriod = newPeriod;
        
        emit LockPeriodUpdated(oldPeriod, newPeriod);
    }

    /**
     * @dev Update penalty rate (only callable by owner)
     * @param newRate New penalty rate in basis points
     */
    function setPenaltyRate(uint256 newRate) external {
        LibDiamond.enforceIsContractOwner();
        require(newRate <= 10000, "Penalty rate too high");
        
        StakingStorage storage ss = _stakingStorage();
        uint256 oldRate = ss.penaltyRate;
        ss.penaltyRate = newRate;
        
        emit PenaltyRateUpdated(oldRate, newRate);
    }

    /**
     * @dev Get user info
     */
    function getUserInfo(address user) external view whenInitialized returns (
        uint256 amount,
        uint256 pendingRewards,
        uint256 stakeTime,
        uint256 lastClaimTime,
        uint256 availableRewards
    ) {
        StakingStorage storage ss = _stakingStorage();
        UserInfo storage info = ss.userInfo[user];
        return (
            info.amount,
            info.pendingRewards,
            info.stakeTime,
            info.lastClaimTime,
            earned(user)
        );
    }

    /**
     * @dev Check if user can withdraw without penalty
     */
    function canWithdrawWithoutPenalty(address user) external view whenInitialized returns (bool) {
        StakingStorage storage ss = _stakingStorage();
        UserInfo storage info = ss.userInfo[user];
        return block.timestamp >= info.stakeTime + ss.lockPeriod;
    }

    /**
     * @dev Get time remaining until lock expires
     */
    function timeUntilUnlock(address user) external view whenInitialized returns (uint256) {
        StakingStorage storage ss = _stakingStorage();
        UserInfo storage info = ss.userInfo[user];
        if (block.timestamp >= info.stakeTime + ss.lockPeriod) {
            return 0;
        }
        return (info.stakeTime + ss.lockPeriod) - block.timestamp;
    }

    /**
     * @dev Get staking token address
     */
    function getStakingToken() external view whenInitialized returns (address) {
        StakingStorage storage ss = _stakingStorage();
        return address(ss.stakingToken);
    }

    /**
     * @dev Get reward token address
     */
    function getRewardToken() external view whenInitialized returns (address) {
        StakingStorage storage ss = _stakingStorage();
        return address(ss.rewardToken);
    }

    /**
     * @dev Get pool parameters
     */
    function getPoolParams() external view whenInitialized returns (
        uint256 rewardRate,
        uint256 lockPeriod,
        uint256 penaltyRate,
        uint256 totalStaked
    ) {
        StakingStorage storage ss = _stakingStorage();
        return (ss.rewardRate, ss.lockPeriod, ss.penaltyRate, ss.totalStaked);
    }
}
