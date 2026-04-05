// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

import "forge-std/Test.sol";
import "../contracts/Diamond.sol";
import "../contracts/facets/DiamondCutFacet.sol";
import "../contracts/facets/DiamondLoupeFacet.sol";
import "../contracts/facets/OwnershipFacet.sol";
import "../contracts/facets/StakingFacet.sol";
import "../contracts/facets/StakingFactoryFacet.sol";
import "../contracts/interfaces/IDiamondCut.sol";
import "../contracts/interfaces/IERC20.sol";
import "../contracts/mocks/MockERC20.sol";
import "../contracts/upgradeInitializers/DiamondInit.sol";

contract StakingFacetTest is Test {
    Diamond diamond;
    StakingFacet stakingFacet;
    StakingFactoryFacet stakingFactoryFacet;
    MockERC20 stakingToken;
    MockERC20 rewardToken;
    
    address owner = address(this);
    address user1 = address(0x1);
    address user2 = address(0x2);
    
    uint256 constant REWARD_RATE = 0.001 ether; // 0.001 tokens per second
    uint256 constant LOCK_PERIOD = 86400; // 1 day in seconds
    uint256 constant PENALTY_RATE = 1000; // 10% in basis points
    uint256 constant STAKE_AMOUNT = 100 ether;
    
    function setUp() public {
        // Deploy mock ERC20 tokens
        stakingToken = new MockERC20("Staking Token", "STK", 1000000 ether);
        rewardToken = new MockERC20("Reward Token", "RWD", 1000000 ether);
        
        // Deploy DiamondCutFacet
        DiamondCutFacet diamondCutFacet = new DiamondCutFacet();
        
        // Deploy Diamond
        diamond = new Diamond(owner, address(diamondCutFacet));
        
        // Deploy DiamondInit
        DiamondInit diamondInit = new DiamondInit();
        
        // Deploy DiamondLoupeFacet
        DiamondLoupeFacet diamondLoupeFacet = new DiamondLoupeFacet();
        
        // Deploy OwnershipFacet
        OwnershipFacet ownershipFacet = new OwnershipFacet();
        
        // Deploy StakingFacet
        StakingFacet stakingFacetImpl = new StakingFacet();
        
        // Deploy StakingFactoryFacet
        StakingFactoryFacet stakingFactoryFacetImpl = new StakingFactoryFacet();
        
        // Prepare facet cuts
        IDiamondCut.FacetCut[] memory cut = new IDiamondCut.FacetCut[](4);
        
        bytes4[] memory diamondLoupeSelectors = getSelectors("DiamondLoupeFacet");
        cut[0] = IDiamondCut.FacetCut({
            facetAddress: address(diamondLoupeFacet),
            action: IDiamondCut.FacetCutAction.Add,
            functionSelectors: diamondLoupeSelectors
        });
        
        bytes4[] memory ownershipSelectors = getSelectors("OwnershipFacet");
        cut[1] = IDiamondCut.FacetCut({
            facetAddress: address(ownershipFacet),
            action: IDiamondCut.FacetCutAction.Add,
            functionSelectors: ownershipSelectors
        });
        
        bytes4[] memory stakingSelectors = getSelectors("StakingFacet");
        cut[2] = IDiamondCut.FacetCut({
            facetAddress: address(stakingFacetImpl),
            action: IDiamondCut.FacetCutAction.Add,
            functionSelectors: stakingSelectors
        });
        
        bytes4[] memory factorySelectors = getSelectors("StakingFactoryFacet");
        cut[3] = IDiamondCut.FacetCut({
            facetAddress: address(stakingFactoryFacetImpl),
            action: IDiamondCut.FacetCutAction.Add,
            functionSelectors: factorySelectors
        });
        
        // Execute diamond cut
        IDiamondCut(address(diamond)).diamondCut(cut, address(diamondInit), abi.encodeCall(DiamondInit.init, ()));
        
        // Get facet instances
        stakingFacet = StakingFacet(address(diamond));
        stakingFactoryFacet = StakingFactoryFacet(address(diamond));
        
        // Initialize staking
        stakingFacet.initializeStaking(
            address(stakingToken),
            address(rewardToken),
            REWARD_RATE,
            LOCK_PERIOD,
            PENALTY_RATE
        );
        
        // Transfer tokens to users for testing
        stakingToken.transfer(user1, 1000 ether);
        stakingToken.transfer(user2, 1000 ether);
        rewardToken.transfer(address(diamond), 10000 ether);
    }
    
    function getSelectors(string memory facetName) internal returns (bytes4[] memory) {
        string[] memory cmd = new string[](3);
        cmd[0] = "node";
        cmd[1] = "scripts/genSelectors.js";
        cmd[2] = facetName;
        bytes memory res = vm.ffi(cmd);
        bytes4[] memory selectors = abi.decode(res, (bytes4[]));
        return selectors;
    }
    
    // Test initialization
    function testInitialization() public {
        assertEq(address(stakingFacet.getStakingToken()), address(stakingToken));
        assertEq(address(stakingFacet.getRewardToken()), address(rewardToken));
        
        (uint256 rewardRate, uint256 lockPeriod, uint256 penaltyRate, uint256 totalStaked) = stakingFacet.getPoolParams();
        assertEq(rewardRate, REWARD_RATE);
        assertEq(lockPeriod, LOCK_PERIOD);
        assertEq(penaltyRate, PENALTY_RATE);
        assertEq(totalStaked, 0);
    }
    
    function testCannotDoubleInitialize() public {
        vm.expectRevert("Already initialized");
        stakingFacet.initializeStaking(
            address(stakingToken),
            address(rewardToken),
            REWARD_RATE,
            LOCK_PERIOD,
            PENALTY_RATE
        );
    }
    
    // Test staking
    function testStake() public {
        vm.startPrank(user1);
        stakingToken.approve(address(diamond), STAKE_AMOUNT);
        stakingFacet.stake(STAKE_AMOUNT);
        vm.stopPrank();
        
        (uint256 amount,,,,) = stakingFacet.getUserInfo(user1);
        assertEq(amount, STAKE_AMOUNT);
    }
    
    function testStakeEmitsEvent() public {
        vm.startPrank(user1);
        stakingToken.approve(address(diamond), STAKE_AMOUNT);
        
        vm.expectEmit(true, true, false, true);
        emit StakingFacet.Staked(user1, STAKE_AMOUNT);
        stakingFacet.stake(STAKE_AMOUNT);
        vm.stopPrank();
    }
    
    function testCannotStakeZero() public {
        vm.expectRevert("Cannot stake 0");
        stakingFacet.stake(0);
    }
    
    // Test withdrawals
    function testWithdrawAfterLockPeriod() public {
        vm.startPrank(user1);
        stakingToken.approve(address(diamond), STAKE_AMOUNT);
        stakingFacet.stake(STAKE_AMOUNT);
        
        // Fast forward time past lock period
        vm.warp(block.timestamp + LOCK_PERIOD + 1);
        
        stakingFacet.withdraw(STAKE_AMOUNT);
        vm.stopPrank();
        
        (uint256 amount,,,,) = stakingFacet.getUserInfo(user1);
        assertEq(amount, 0);
    }
    
    function testEarlyWithdrawalWithPenalty() public {
        vm.startPrank(user1);
        stakingToken.approve(address(diamond), STAKE_AMOUNT);
        stakingFacet.stake(STAKE_AMOUNT);
        
        uint256 penalty = STAKE_AMOUNT * PENALTY_RATE / 10000;
        uint256 withdrawAmount = STAKE_AMOUNT - penalty;
        
        vm.expectEmit(true, true, false, true);
        emit StakingFacet.Withdrawn(user1, withdrawAmount, penalty);
        stakingFacet.withdraw(STAKE_AMOUNT);
        vm.stopPrank();
    }
    
    function testCannotWithdrawMoreThanStaked() public {
        vm.startPrank(user1);
        stakingToken.approve(address(diamond), STAKE_AMOUNT);
        stakingFacet.stake(STAKE_AMOUNT);
        
        vm.expectRevert("Insufficient staked balance");
        stakingFacet.withdraw(STAKE_AMOUNT + 1);
        vm.stopPrank();
    }
    
    // Test rewards
    function testAccumulateRewards() public {
        vm.startPrank(user1);
        stakingToken.approve(address(diamond), STAKE_AMOUNT);
        stakingFacet.stake(STAKE_AMOUNT);
        
        // Fast forward time
        vm.warp(block.timestamp + 1000);
        
        uint256 earned = stakingFacet.earned(user1);
        assertGt(earned, 0);
        vm.stopPrank();
    }
    
    function testClaimRewards() public {
        vm.startPrank(user1);
        stakingToken.approve(address(diamond), STAKE_AMOUNT);
        stakingFacet.stake(STAKE_AMOUNT);
        
        // Fast forward time
        vm.warp(block.timestamp + 1000);
        
        uint256 earnedBefore = stakingFacet.earned(user1);
        uint256 balanceBefore = rewardToken.balanceOf(user1);
        
        stakingFacet.claimRewards();
        
        uint256 balanceAfter = rewardToken.balanceOf(user1);
        assertEq(balanceAfter - balanceBefore, earnedBefore);
        vm.stopPrank();
    }
    
    function testClaimRewardsEmitsEvent() public {
        vm.startPrank(user1);
        stakingToken.approve(address(diamond), STAKE_AMOUNT);
        stakingFacet.stake(STAKE_AMOUNT);
        
        // Fast forward time
        vm.warp(block.timestamp + 1000);
        
        uint256 earned = stakingFacet.earned(user1);
        
        vm.expectEmit(true, true, false, true);
        emit StakingFacet.RewardsClaimed(user1, earned);
        stakingFacet.claimRewards();
        vm.stopPrank();
    }
    
    // Test emergency withdrawal
    function testEmergencyWithdraw() public {
        vm.startPrank(user1);
        stakingToken.approve(address(diamond), STAKE_AMOUNT);
        stakingFacet.stake(STAKE_AMOUNT);
        
        stakingFacet.emergencyWithdraw();
        vm.stopPrank();
        
        (uint256 amount,,,,) = stakingFacet.getUserInfo(user1);
        assertEq(amount, 0);
    }
    
    function testEmergencyWithdrawWithPenalty() public {
        vm.startPrank(user1);
        stakingToken.approve(address(diamond), STAKE_AMOUNT);
        stakingFacet.stake(STAKE_AMOUNT);
        
        uint256 penalty = STAKE_AMOUNT * PENALTY_RATE / 10000;
        uint256 withdrawAmount = STAKE_AMOUNT - penalty;
        
        vm.expectEmit(true, true, false, true);
        emit StakingFacet.EmergencyWithdrawn(user1, withdrawAmount);
        stakingFacet.emergencyWithdraw();
        vm.stopPrank();
    }
    
    // Test admin functions
    function testUpdateRewardRate() public {
        uint256 newRate = 0.002 ether;
        
        vm.expectEmit(true, true, false, true);
        emit StakingFacet.RewardRateUpdated(REWARD_RATE, newRate);
        stakingFacet.setRewardRate(newRate);
    }
    
    function testUpdateLockPeriod() public {
        uint256 newPeriod = 172800; // 2 days
        
        vm.expectEmit(true, true, false, true);
        emit StakingFacet.LockPeriodUpdated(LOCK_PERIOD, newPeriod);
        stakingFacet.setLockPeriod(newPeriod);
    }
    
    function testUpdatePenaltyRate() public {
        uint256 newRate = 2000; // 20%
        
        vm.expectEmit(true, true, false, true);
        emit StakingFacet.PenaltyRateUpdated(PENALTY_RATE, newRate);
        stakingFacet.setPenaltyRate(newRate);
    }
    
    function testNonOwnerCannotUpdateRewardRate() public {
        vm.expectRevert("NotDiamondOwner");
        vm.startPrank(user1);
        stakingFacet.setRewardRate(0.002 ether);
        vm.stopPrank();
    }
    
    // Test view functions
    function testGetUserInfo() public {
        vm.startPrank(user1);
        stakingToken.approve(address(diamond), STAKE_AMOUNT);
        stakingFacet.stake(STAKE_AMOUNT);
        vm.stopPrank();
        
        (uint256 amount, uint256 pendingRewards, uint256 stakeTime, uint256 lastClaimTime, uint256 availableRewards) = stakingFacet.getUserInfo(user1);
        assertEq(amount, STAKE_AMOUNT);
        assertGt(stakeTime, 0);
    }
    
    function testCanWithdrawWithoutPenalty() public {
        vm.startPrank(user1);
        stakingToken.approve(address(diamond), STAKE_AMOUNT);
        stakingFacet.stake(STAKE_AMOUNT);
        vm.stopPrank();
        
        bool canWithdraw = stakingFacet.canWithdrawWithoutPenalty(user1);
        assertFalse(canWithdraw);
        
        // Fast forward time past lock period
        vm.warp(block.timestamp + LOCK_PERIOD + 1);
        
        canWithdraw = stakingFacet.canWithdrawWithoutPenalty(user1);
        assertTrue(canWithdraw);
    }
    
    function testTimeUntilUnlock() public {
        vm.startPrank(user1);
        stakingToken.approve(address(diamond), STAKE_AMOUNT);
        stakingFacet.stake(STAKE_AMOUNT);
        vm.stopPrank();
        
        uint256 timeUntilUnlock = stakingFacet.timeUntilUnlock(user1);
        assertGt(timeUntilUnlock, 0);
        assertLe(timeUntilUnlock, LOCK_PERIOD);
    }
}
