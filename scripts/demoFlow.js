const { ethers } = require("hardhat");

async function main() {
  const [deployer, member1, member2, recipient] = await ethers.getSigners();

  // addresses from deployment (if you redeploy, update these)
  const timelockAddr = "0x5FbDB2315678afecb367f032d93F642f64180aa3";
  const daoAddr = "0xe7f1725E7734CE288F8367e1Bb143E90bb3F0512";

  const timelock = await ethers.getContractAt("DAOTimeLock", timelockAddr);
  const dao = await ethers.getContractAt("CryptoVenturesDAO", daoAddr);

  console.log("DAO:", daoAddr);
  console.log("Timelock:", timelockAddr);

  // ---- Grant proposer role to member1 (so they can create proposals) ----
  const PROPOSER_ROLE = await dao.PROPOSER_ROLE();
  const hasRole = await dao.hasRole(PROPOSER_ROLE, member1.address);

  if (!hasRole) {
    console.log("\nGranting PROPOSER_ROLE to member1...");
    await (await dao.connect(deployer).grantRole(PROPOSER_ROLE, member1.address)).wait();
    console.log("PROPOSER_ROLE granted to member1");
  } else {
    console.log("\nmember1 already has PROPOSER_ROLE");
  }

  // ProposalType.OPERATIONAL = 2
  const proposalType = 2;
  const amount = ethers.parseEther("0.1");
  const description = "Pay for operational expense: tools subscription";

  console.log("\nCreating proposal (by member1)...");
  await (await dao.connect(member1).createProposal(
    proposalType,
    recipient.address,
    amount,
    description
  )).wait();

  const proposalId = Number(await dao.proposalCount());
  console.log("Proposal ID:", proposalId);

  // Wait until voting starts (we set startTime = now + 10 seconds)
  console.log("Waiting 12 seconds for voting to start...");
  await new Promise((res) => setTimeout(res, 12000));

  console.log("\nCasting votes...");
  // member1 votes FOR
  await (await dao.connect(member1).castVote(proposalId, 1)).wait(); // FOR = 1
  console.log("member1 voted FOR");

  // member2 votes FOR
  await (await dao.connect(member2).castVote(proposalId, 1)).wait();
  console.log("member2 voted FOR");

  const p = await dao.proposals(proposalId);
  console.log("\nVotes now:");
  console.log("forVotes:", p.forVotes.toString());
  console.log("againstVotes:", p.againstVotes.toString());
  console.log("abstainVotes:", p.abstainVotes.toString());

  // Fast-forward time (Hardhat only)
  console.log("\nFast forwarding time to end voting...");
  await ethers.provider.send("evm_increaseTime", [24 * 60 * 60 + 20]); // 1 day + buffer
  await ethers.provider.send("evm_mine", []);

  console.log("Queueing proposal (by deployer/executor)...");
  await (await dao.connect(deployer).queueProposal(proposalId)).wait();

  const queued = await dao.proposals(proposalId);
  console.log("Queued TxId:", queued.timelockTxId);
  console.log("Execute After:", queued.executeAfter.toString());

  // Fast-forward to timelock expiry
  console.log("\nFast forwarding time to timelock expiry...");
  await ethers.provider.send("evm_increaseTime", [7 * 60 * 60]); // 7 hours (ops fast track = 1 hour)
  await ethers.provider.send("evm_mine", []);

  console.log("\nExecuting from timelock...");
  await (await timelock.connect(deployer).execute(queued.timelockTxId)).wait();
  console.log("Timelock executed transfer");

  console.log("Marking executed in DAO...");
  await (await dao.connect(deployer).markExecuted(proposalId)).wait();
  console.log("DAO marked proposal executed");

  const state = await dao.getState(proposalId);
  console.log("\nFinal Proposal State:", state.toString(), "(4 = EXECUTED)");

  console.log("\nDONE ✅ Full lifecycle complete");
}

main().catch((error) => {
  console.error(error);
  process.exitCode = 1;
});
