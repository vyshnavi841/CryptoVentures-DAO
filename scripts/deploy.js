const { ethers } = require("hardhat");

async function main() {
  const [deployer, member1, member2] = await ethers.getSigners();

  console.log("Deployer:", deployer.address);

  // 1) Deploy Timelock
  const TimeLock = await ethers.getContractFactory("DAOTimeLock");
  const timelock = await TimeLock.deploy(deployer.address);
  await timelock.waitForDeployment();

  const timelockAddr = await timelock.getAddress();
  console.log("DAOTimeLock deployed to:", timelockAddr);

  // 2) Deploy DAO
  const DAO = await ethers.getContractFactory("CryptoVenturesDAO");
  const dao = await DAO.deploy(deployer.address, timelockAddr);
  await dao.waitForDeployment();

  const daoAddr = await dao.getAddress();
  console.log("CryptoVenturesDAO deployed to:", daoAddr);

  // 3) Fund timelock so it can send ETH during execute()
  // (IMPORTANT: queue/execute sends ETH from timelock contract)
  const fundTx = await deployer.sendTransaction({
    to: timelockAddr,
    value: ethers.parseEther("5"),
  });
  await fundTx.wait();
  console.log("Funded Timelock with 5 ETH");

  // 4) Members deposit into DAO (for voting power)
  const d1 = await dao.connect(member1).deposit({ value: ethers.parseEther("1") });
  await d1.wait();
  console.log("member1 deposited 1 ETH");

  const d2 = await dao.connect(member2).deposit({ value: ethers.parseEther("2") });
  await d2.wait();
  console.log("member2 deposited 2 ETH");

  console.log("Total DAO treasury:", (await dao.totalTreasury()).toString());
  console.log("member1 voting power:", (await dao.votingPower(member1.address)).toString());
  console.log("member2 voting power:", (await dao.votingPower(member2.address)).toString());

  console.log("\nDONE ✅");
}

main().catch((error) => {
  console.error(error);
  process.exitCode = 1;
});
