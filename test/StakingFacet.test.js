const { expect } = require('chai')
const { ethers } = require('hardhat')
const { getSelectors, FacetCutAction } = require('../scripts/libraries/diamond.js')

describe('StakingFacet', function () {
  let diamond
  let stakingFacet
  let stakingToken
  let rewardToken
  let owner
  let user1
  let user2

  const REWARD_RATE = ethers.utils.parseEther('0.001') // 0.001 tokens per second
  const LOCK_PERIOD = 86400 // 1 day in seconds
  const PENALTY_RATE = 1000 // 10% in basis points
  const STAKE_AMOUNT = ethers.utils.parseEther('100')

  beforeEach(async function () {
    // Get signers
    ;[owner, user1, user2] = await ethers.getSigners()

    // Deploy mock ERC20 tokens
    const MockERC20 = await ethers.getContractFactory('MockERC20')
    stakingToken = await MockERC20.deploy('Staking Token', 'STK', ethers.utils.parseEther('1000000'))
    rewardToken = await MockERC20.deploy('Reward Token', 'RWD', ethers.utils.parseEther('1000000'))

    // Deploy DiamondCutFacet
    const DiamondCutFacet = await ethers.getContractFactory('DiamondCutFacet')
    const diamondCutFacet = await DiamondCutFacet.deploy()

    // Deploy Diamond
    const Diamond = await ethers.getContractFactory('Diamond')
    diamond = await Diamond.deploy(owner.address, diamondCutFacet.address)

    // Deploy DiamondInit
    const DiamondInit = await ethers.getContractFactory('DiamondInit')
    const diamondInit = await DiamondInit.deploy()

    // Deploy DiamondLoupeFacet
    const DiamondLoupeFacet = await ethers.getContractFactory('DiamondLoupeFacet')
    const diamondLoupeFacet = await DiamondLoupeFacet.deploy()

    // Deploy OwnershipFacet
    const OwnershipFacet = await ethers.getContractFactory('OwnershipFacet')
    const ownershipFacet = await OwnershipFacet.deploy()

    // Deploy StakingFacet
    const StakingFacet = await ethers.getContractFactory('StakingFacet')
    stakingFacet = await StakingFacet.deploy()

    // Deploy StakingFactoryFacet
    const StakingFactoryFacet = await ethers.getContractFactory('StakingFactoryFacet')
    const stakingFactoryFacet = await StakingFactoryFacet.deploy()

    // Prepare facet cuts
    const cut = [
      {
        facetAddress: diamondLoupeFacet.address,
        action: FacetCutAction.Add,
        functionSelectors: getSelectors(diamondLoupeFacet),
      },
      {
        facetAddress: ownershipFacet.address,
        action: FacetCutAction.Add,
        functionSelectors: getSelectors(ownershipFacet),
      },
      {
        facetAddress: stakingFacet.address,
        action: FacetCutAction.Add,
        functionSelectors: getSelectors(stakingFacet),
      },
      {
        facetAddress: stakingFactoryFacet.address,
        action: FacetCutAction.Add,
        functionSelectors: getSelectors(stakingFactoryFacet),
      },
    ]

    // Execute diamond cut
    const diamondCut = await ethers.getContractAt('IDiamondCut', diamond.address)
    const functionCall = diamondInit.interface.encodeFunctionData('init')
    await diamondCut.diamondCut(cut, diamondInit.address, functionCall)

    // Get staking facet instance
    stakingFacet = await ethers.getContractAt('StakingFacet', diamond.address)

    // Initialize staking
    await stakingFacet.initializeStaking(
      stakingToken.address,
      rewardToken.address,
      REWARD_RATE,
      LOCK_PERIOD,
      PENALTY_RATE
    )

    // Transfer tokens to users for testing
    await stakingToken.transfer(user1.address, ethers.utils.parseEther('1000'))
    await stakingToken.transfer(user2.address, ethers.utils.parseEther('1000'))
    await rewardToken.transfer(diamond.address, ethers.utils.parseEther('10000'))
  })

  describe('Initialization', function () {
    it('should initialize staking correctly', async function () {
      const stakingTokenAddr = await stakingFacet.getStakingToken()
      const rewardTokenAddr = await stakingFacet.getRewardToken()
      const params = await stakingFacet.getPoolParams()

      expect(stakingTokenAddr).to.equal(stakingToken.address)
      expect(rewardTokenAddr).to.equal(rewardToken.address)
      expect(params.rewardRate).to.equal(REWARD_RATE)
      expect(params.lockPeriod).to.equal(LOCK_PERIOD)
      expect(params.penaltyRate).to.equal(PENALTY_RATE)
    })

    it('should not allow double initialization', async function () {
      await expect(
        stakingFacet.initializeStaking(
          stakingToken.address,
          rewardToken.address,
          REWARD_RATE,
          LOCK_PERIOD,
          PENALTY_RATE
        )
      ).to.be.revertedWith('Already initialized')
    })
  })

  describe('Staking', function () {
    it('should allow users to stake tokens', async function () {
      await stakingToken.connect(user1).approve(diamond.address, STAKE_AMOUNT)
      await stakingFacet.connect(user1).stake(STAKE_AMOUNT)

      const userInfo = await stakingFacet.getUserInfo(user1.address)
      expect(userInfo.amount).to.equal(STAKE_AMOUNT)
    })

    it('should emit Staked event', async function () {
      await stakingToken.connect(user1).approve(diamond.address, STAKE_AMOUNT)
      await expect(stakingFacet.connect(user1).stake(STAKE_AMOUNT))
        .to.emit(stakingFacet, 'Staked')
        .withArgs(user1.address, STAKE_AMOUNT)
    })

    it('should not allow staking 0 tokens', async function () {
      await expect(stakingFacet.connect(user1).stake(0)).to.be.revertedWith('Cannot stake 0')
    })
  })

  describe('Withdrawals', function () {
    beforeEach(async function () {
      await stakingToken.connect(user1).approve(diamond.address, STAKE_AMOUNT)
      await stakingFacet.connect(user1).stake(STAKE_AMOUNT)
    })

    it('should allow withdrawal after lock period', async function () {
      // Fast forward time past lock period
      await ethers.provider.send('evm_increaseTime', [LOCK_PERIOD + 1])
      await ethers.provider.send('evm_mine')

      await stakingFacet.connect(user1).withdraw(STAKE_AMOUNT)
      const userInfo = await stakingFacet.getUserInfo(user1.address)
      expect(userInfo.amount).to.equal(0)
    })

    it('should apply penalty for early withdrawal', async function () {
      const penalty = STAKE_AMOUNT.mul(PENALTY_RATE).div(10000)
      const withdrawAmount = STAKE_AMOUNT.sub(penalty)

      await expect(stakingFacet.connect(user1).withdraw(STAKE_AMOUNT))
        .to.emit(stakingFacet, 'Withdrawn')
        .withArgs(user1.address, withdrawAmount, penalty)
    })

    it('should not allow withdrawal of more than staked', async function () {
      await expect(
        stakingFacet.connect(user1).withdraw(STAKE_AMOUNT.add(1))
      ).to.be.revertedWith('Insufficient staked balance')
    })
  })

  describe('Rewards', function () {
    beforeEach(async function () {
      await stakingToken.connect(user1).approve(diamond.address, STAKE_AMOUNT)
      await stakingFacet.connect(user1).stake(STAKE_AMOUNT)
    })

    it('should accumulate rewards over time', async function () {
      // Fast forward time
      await ethers.provider.send('evm_increaseTime', [1000])
      await ethers.provider.send('evm_mine')

      const earned = await stakingFacet.earned(user1.address)
      expect(earned).to.be.gt(0)
    })

    it('should allow claiming rewards', async function () {
      // Fast forward time
      await ethers.provider.send('evm_increaseTime', [1000])
      await ethers.provider.send('evm_mine')

      const earnedBefore = await stakingFacet.earned(user1.address)
      const balanceBefore = await rewardToken.balanceOf(user1.address)

      await stakingFacet.connect(user1).claimRewards()

      const balanceAfter = await rewardToken.balanceOf(user1.address)
      expect(balanceAfter.sub(balanceBefore)).to.equal(earnedBefore)
    })

    it('should emit RewardsClaimed event', async function () {
      // Fast forward time
      await ethers.provider.send('evm_increaseTime', [1000])
      await ethers.provider.send('evm_mine')

      const earned = await stakingFacet.earned(user1.address)
      await expect(stakingFacet.connect(user1).claimRewards())
        .to.emit(stakingFacet, 'RewardsClaimed')
        .withArgs(user1.address, earned)
    })
  })

  describe('Emergency Withdrawal', function () {
    beforeEach(async function () {
      await stakingToken.connect(user1).approve(diamond.address, STAKE_AMOUNT)
      await stakingFacet.connect(user1).stake(STAKE_AMOUNT)
    })

    it('should allow emergency withdrawal', async function () {
      await stakingFacet.connect(user1).emergencyWithdraw()
      const userInfo = await stakingFacet.getUserInfo(user1.address)
      expect(userInfo.amount).to.equal(0)
    })

    it('should apply penalty for early emergency withdrawal', async function () {
      const penalty = STAKE_AMOUNT.mul(PENALTY_RATE).div(10000)
      const withdrawAmount = STAKE_AMOUNT.sub(penalty)

      await expect(stakingFacet.connect(user1).emergencyWithdraw())
        .to.emit(stakingFacet, 'EmergencyWithdrawn')
        .withArgs(user1.address, withdrawAmount)
    })
  })

  describe('Admin Functions', function () {
    it('should allow owner to update reward rate', async function () {
      const newRate = ethers.utils.parseEther('0.002')
      await expect(stakingFacet.setRewardRate(newRate))
        .to.emit(stakingFacet, 'RewardRateUpdated')
        .withArgs(REWARD_RATE, newRate)
    })

    it('should allow owner to update lock period', async function () {
      const newPeriod = 172800 // 2 days
      await expect(stakingFacet.setLockPeriod(newPeriod))
        .to.emit(stakingFacet, 'LockPeriodUpdated')
        .withArgs(LOCK_PERIOD, newPeriod)
    })

    it('should allow owner to update penalty rate', async function () {
      const newRate = 2000 // 20%
      await expect(stakingFacet.setPenaltyRate(newRate))
        .to.emit(stakingFacet, 'PenaltyRateUpdated')
        .withArgs(PENALTY_RATE, newRate)
    })

    it('should not allow non-owner to update reward rate', async function () {
      await expect(
        stakingFacet.connect(user1).setRewardRate(ethers.utils.parseEther('0.002'))
      ).to.be.revertedWith('Not owner')
    })
  })

  describe('View Functions', function () {
    beforeEach(async function () {
      await stakingToken.connect(user1).approve(diamond.address, STAKE_AMOUNT)
      await stakingFacet.connect(user1).stake(STAKE_AMOUNT)
    })

    it('should return correct user info', async function () {
      const userInfo = await stakingFacet.getUserInfo(user1.address)
      expect(userInfo.amount).to.equal(STAKE_AMOUNT)
      expect(userInfo.stakeTime).to.be.gt(0)
    })

    it('should check if user can withdraw without penalty', async function () {
      const canWithdraw = await stakingFacet.canWithdrawWithoutPenalty(user1.address)
      expect(canWithdraw).to.be.false

      // Fast forward time past lock period
      await ethers.provider.send('evm_increaseTime', [LOCK_PERIOD + 1])
      await ethers.provider.send('evm_mine')

      const canWithdrawAfter = await stakingFacet.canWithdrawWithoutPenalty(user1.address)
      expect(canWithdrawAfter).to.be.true
    })

    it('should return time until unlock', async function () {
      const timeUntilUnlock = await stakingFacet.timeUntilUnlock(user1.address)
      expect(timeUntilUnlock).to.be.gt(0)
      expect(timeUntilUnlock).to.be.lte(LOCK_PERIOD)
    })
  })
})
