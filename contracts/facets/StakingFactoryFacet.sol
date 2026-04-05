// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

import {IERC20} from "../interfaces/IERC20.sol";
import {LibDiamond} from "../libraries/LibDiamond.sol";

/**
 * @title StakingFactoryFacet
 * @dev Factory functionality to create and manage multiple staking pools
 */
contract StakingFactoryFacet {
    // Pool info structure
    struct PoolInfo {
        address poolAddress;
        address stakingToken;
        address rewardToken;
        uint256 rewardRate;
        uint256 lockPeriod;
        uint256 penaltyRate;
        bool active;
    }

    // Storage structure for factory data
    struct FactoryStorage {
        mapping(uint256 => PoolInfo) pools;
        mapping(address => uint256[]) userPools; // User's staked pools
        uint256 poolCount;
        
        // Initialization flag
        bool initialized;
    }

    // Storage position for factory data
    bytes32 constant FACTORY_STORAGE_POSITION = keccak256("diamond.factory.storage");

    // Events
    event PoolCreated(
        uint256 indexed poolId,
        address indexed poolAddress,
        address stakingToken,
        address rewardToken,
        uint256 rewardRate,
        uint256 lockPeriod,
        uint256 penaltyRate
    );
    event PoolDeactivated(uint256 indexed poolId);
    event PoolActivated(uint256 indexed poolId);
    event FactoryInitialized();

    modifier whenInitialized() {
        FactoryStorage storage fs = _factoryStorage();
        require(fs.initialized, "Factory not initialized");
        _;
    }

    /**
     * @dev Get factory storage
     */
    function _factoryStorage() internal pure returns (FactoryStorage storage fs) {
        bytes32 position = FACTORY_STORAGE_POSITION;
        assembly {
            fs.slot := position
        }
    }

    /**
     * @dev Initialize factory
     */
    function initializeFactory() external {
        LibDiamond.enforceIsContractOwner();
        FactoryStorage storage fs = _factoryStorage();
        require(!fs.initialized, "Already initialized");
        fs.initialized = true;
        emit FactoryInitialized();
    }

    /**
     * @dev Create a new staking pool
     * @param stakingToken Address of staking token
     * @param rewardToken Address of reward token
     * @param rewardRate Reward rate per second
     * @param lockPeriod Lock period in seconds
     * @param penaltyRate Penalty rate in basis points (1000 = 10%)
     * @return poolId The ID of the created pool
     * @return poolAddress The address of the created pool
     */
    function createPool(
        address stakingToken,
        address rewardToken,
        uint256 rewardRate,
        uint256 lockPeriod,
        uint256 penaltyRate
    ) external whenInitialized returns (uint256 poolId, address poolAddress) {
        LibDiamond.enforceIsContractOwner();
        require(stakingToken != address(0), "Invalid staking token");
        require(rewardToken != address(0), "Invalid reward token");
        
        FactoryStorage storage fs = _factoryStorage();
        
        poolId = fs.poolCount;
        
        // In a Diamond pattern, we don't deploy separate pool contracts
        // Instead, we use the same Diamond with different pool IDs
        // The pool address is the Diamond address itself
        poolAddress = address(this);
        
        fs.pools[poolId] = PoolInfo({
            poolAddress: poolAddress,
            stakingToken: stakingToken,
            rewardToken: rewardToken,
            rewardRate: rewardRate,
            lockPeriod: lockPeriod,
            penaltyRate: penaltyRate,
            active: true
        });
        
        fs.poolCount++;
        
        emit PoolCreated(
            poolId,
            poolAddress,
            stakingToken,
            rewardToken,
            rewardRate,
            lockPeriod,
            penaltyRate
        );
        
        return (poolId, poolAddress);
    }

    /**
     * @dev Get pool info
     * @param poolId The ID of the pool
     */
    function getPool(uint256 poolId) external view whenInitialized returns (PoolInfo memory) {
        FactoryStorage storage fs = _factoryStorage();
        require(poolId < fs.poolCount, "Pool does not exist");
        return fs.pools[poolId];
    }

    /**
     * @dev Get all pools
     */
    function getAllPools() external view whenInitialized returns (PoolInfo[] memory) {
        FactoryStorage storage fs = _factoryStorage();
        PoolInfo[] memory allPools = new PoolInfo[](fs.poolCount);
        for (uint256 i = 0; i < fs.poolCount; i++) {
            allPools[i] = fs.pools[i];
        }
        return allPools;
    }

    /**
     * @dev Deactivate a pool
     * @param poolId The ID of the pool
     */
    function deactivatePool(uint256 poolId) external whenInitialized {
        LibDiamond.enforceIsContractOwner();
        FactoryStorage storage fs = _factoryStorage();
        require(poolId < fs.poolCount, "Pool does not exist");
        fs.pools[poolId].active = false;
        emit PoolDeactivated(poolId);
    }

    /**
     * @dev Activate a pool
     * @param poolId The ID of the pool
     */
    function activatePool(uint256 poolId) external whenInitialized {
        LibDiamond.enforceIsContractOwner();
        FactoryStorage storage fs = _factoryStorage();
        require(poolId < fs.poolCount, "Pool does not exist");
        fs.pools[poolId].active = true;
        emit PoolActivated(poolId);
    }

    /**
     * @dev Update pool parameters
     * @param poolId The ID of the pool
     * @param newRewardRate New reward rate per second
     * @param newLockPeriod New lock period in seconds
     * @param newPenaltyRate New penalty rate in basis points
     */
    function updatePoolParams(
        uint256 poolId,
        uint256 newRewardRate,
        uint256 newLockPeriod,
        uint256 newPenaltyRate
    ) external whenInitialized {
        LibDiamond.enforceIsContractOwner();
        FactoryStorage storage fs = _factoryStorage();
        require(poolId < fs.poolCount, "Pool does not exist");
        
        PoolInfo storage poolInfo = fs.pools[poolId];
        
        // Note: In a Diamond pattern, pool parameters are stored in the factory
        // The actual staking logic would need to be adapted to work with pool IDs
        // For now, we just update the stored parameters
        poolInfo.rewardRate = newRewardRate;
        poolInfo.lockPeriod = newLockPeriod;
        poolInfo.penaltyRate = newPenaltyRate;
    }

    /**
     * @dev Fund a pool with reward tokens
     * @param poolId The ID of the pool
     * @param amount Amount of tokens to fund
     */
    function fundPool(uint256 poolId, uint256 amount) external whenInitialized {
        LibDiamond.enforceIsContractOwner();
        FactoryStorage storage fs = _factoryStorage();
        require(poolId < fs.poolCount, "Pool does not exist");
        
        PoolInfo storage poolInfo = fs.pools[poolId];
        IERC20 rewardToken = IERC20(poolInfo.rewardToken);
        
        require(
            rewardToken.transferFrom(msg.sender, address(this), amount),
            "Transfer failed"
        );
    }

    /**
     * @dev Get pool count
     */
    function getPoolCount() external view whenInitialized returns (uint256) {
        FactoryStorage storage fs = _factoryStorage();
        return fs.poolCount;
    }

    /**
     * @dev Check if pool is active
     * @param poolId The ID of the pool
     */
    function isPoolActive(uint256 poolId) external view whenInitialized returns (bool) {
        FactoryStorage storage fs = _factoryStorage();
        require(poolId < fs.poolCount, "Pool does not exist");
        return fs.pools[poolId].active;
    }
}
