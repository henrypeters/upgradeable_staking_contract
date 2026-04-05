const { getSelectors, FacetCutAction } = require('./libraries/diamond.js')
const { ethers } = require('hardhat')

async function deployStakingFacets() {
  const accounts = await ethers.getSigners()
  const contractOwner = accounts[0]

  console.log('Deploying staking facets with account:', contractOwner.address)

  // Deploy StakingFacet
  console.log('')
  console.log('Deploying StakingFacet')
  const StakingFacet = await ethers.getContractFactory('StakingFacet')
  const stakingFacet = await StakingFacet.deploy()
  await stakingFacet.deployed()
  console.log('StakingFacet deployed:', stakingFacet.address)

  // Deploy StakingFactoryFacet
  console.log('')
  console.log('Deploying StakingFactoryFacet')
  const StakingFactoryFacet = await ethers.getContractFactory('StakingFactoryFacet')
  const stakingFactoryFacet = await StakingFactoryFacet.deploy()
  await stakingFactoryFacet.deployed()
  console.log('StakingFactoryFacet deployed:', stakingFactoryFacet.address)

  // Get function selectors for staking facets
  const stakingSelectors = getSelectors(stakingFacet)
  const factorySelectors = getSelectors(stakingFactoryFacet)

  console.log('')
  console.log('StakingFacet selectors:', stakingSelectors)
  console.log('StakingFactoryFacet selectors:', factorySelectors)

  // Create facet cuts
  const cut = [
    {
      facetAddress: stakingFacet.address,
      action: FacetCutAction.Add,
      functionSelectors: stakingSelectors,
    },
    {
      facetAddress: stakingFactoryFacet.address,
      action: FacetCutAction.Add,
      functionSelectors: factorySelectors,
    }
  ]

  console.log('')
  console.log('Facet cuts prepared:', cut)

  return {
    stakingFacetAddress: stakingFacet.address,
    stakingFactoryFacetAddress: stakingFactoryFacet.address,
    cut: cut
  }
}

async function addStakingToDiamond(diamondAddress) {
  const accounts = await ethers.getSigners()
  const contractOwner = accounts[0]

  console.log('Adding staking facets to diamond at:', diamondAddress)
  console.log('Using account:', contractOwner.address)

  // Deploy staking facets
  const { stakingFacetAddress, stakingFactoryFacetAddress, cut } = await deployStakingFacets()

  // Get diamond cut interface
  const diamondCut = await ethers.getContractAt('IDiamondCut', diamondAddress)

  // Execute diamond cut to add staking facets
  console.log('')
  console.log('Executing diamond cut to add staking facets...')
  const tx = await diamondCut.diamondCut(cut, ethers.constants.AddressZero, '0x')
  console.log('Diamond cut tx:', tx.hash)
  const receipt = await tx.wait()

  if (!receipt.status) {
    throw Error(`Diamond upgrade failed: ${tx.hash}`)
  }

  console.log('Successfully added staking facets to diamond')

  return {
    diamondAddress,
    stakingFacetAddress,
    stakingFactoryFacetAddress
  }
}

async function initializeStaking(diamondAddress, stakingToken, rewardToken, rewardRate, lockPeriod, penaltyRate) {
  const accounts = await ethers.getSigners()
  const contractOwner = accounts[0]

  console.log('Initializing staking on diamond at:', diamondAddress)
  console.log('Staking token:', stakingToken)
  console.log('Reward token:', rewardToken)
  console.log('Reward rate:', rewardRate)
  console.log('Lock period:', lockPeriod)
  console.log('Penalty rate:', penaltyRate)

  // Get staking facet
  const stakingFacet = await ethers.getContractAt('StakingFacet', diamondAddress)

  // Initialize staking
  const tx = await stakingFacet.initializeStaking(
    stakingToken,
    rewardToken,
    rewardRate,
    lockPeriod,
    penaltyRate
  )
  console.log('Initialize staking tx:', tx.hash)
  const receipt = await tx.wait()

  if (!receipt.status) {
    throw Error(`Staking initialization failed: ${tx.hash}`)
  }

  console.log('Successfully initialized staking')
  return tx.hash
}

async function initializeFactory(diamondAddress) {
  const accounts = await ethers.getSigners()
  const contractOwner = accounts[0]

  console.log('Initializing factory on diamond at:', diamondAddress)

  // Get factory facet
  const factoryFacet = await ethers.getContractAt('StakingFactoryFacet', diamondAddress)

  // Initialize factory
  const tx = await factoryFacet.initializeFactory()
  console.log('Initialize factory tx:', tx.hash)
  const receipt = await tx.wait()

  if (!receipt.status) {
    throw Error(`Factory initialization failed: ${tx.hash}`)
  }

  console.log('Successfully initialized factory')
  return tx.hash
}

// We recommend this pattern to be able to use async/await everywhere
// and properly handle errors.
if (require.main === module) {
  // Example usage:
  // node scripts/deployStaking.js <diamondAddress> <stakingToken> <rewardToken> <rewardRate> <lockPeriod> <penaltyRate>
  const args = process.argv.slice(2)
  
  if (args.length === 6) {
    const [diamondAddress, stakingToken, rewardToken, rewardRate, lockPeriod, penaltyRate] = args
    
    addStakingToDiamond(diamondAddress)
      .then(() => initializeStaking(diamondAddress, stakingToken, rewardToken, rewardRate, lockPeriod, penaltyRate))
      .then(() => initializeFactory(diamondAddress))
      .then(() => process.exit(0))
      .catch((error) => {
        console.error(error)
        process.exit(1)
      })
  } else if (args.length === 1) {
    // Just add facets without initializing
    addStakingToDiamond(args[0])
      .then(() => process.exit(0))
      .catch((error) => {
        console.error(error)
        process.exit(1)
      })
  } else {
    console.log('Usage:')
    console.log('  Add staking facets to diamond:')
    console.log('    node scripts/deployStaking.js <diamondAddress>')
    console.log('')
    console.log('  Add staking facets and initialize:')
    console.log('    node scripts/deployStaking.js <diamondAddress> <stakingToken> <rewardToken> <rewardRate> <lockPeriod> <penaltyRate>')
    console.log('')
    console.log('Example:')
    console.log('  node scripts/deployStaking.js 0x123... 0x456... 0x789... 100 86400 1000')
    process.exit(1)
  }
}

exports.deployStakingFacets = deployStakingFacets
exports.addStakingToDiamond = addStakingToDiamond
exports.initializeStaking = initializeStaking
exports.initializeFactory = initializeFactory
