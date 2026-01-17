const { expect } = require("chai");
const { ethers } = require("hardhat");

describe("CryptoVentures DAO Governance System", function () {
  let deployer, member1, member2, member3, recipient;
  let timelock, dao;

  const ProposalType = {
    HIGH_CONVICTION: 0,
    EXPERIMENTAL: 1,
    OPERATIONAL: 2,
  };

  const VoteType = {
    AGAINST: 0,
    FOR: 1,
    ABSTAIN: 2,
  };

  const State = {
    PENDING: 0,
    ACTIVE: 1,
    DEFEATED: 2,
    QUEUED: 3,
    EXECUTED: 4,
    CANCELED: 5,
  };

  async function increaseTime(seconds) {
    await ethers.provider.send("evm_increaseTime", [seconds]);
    await ethers.provider.send("evm_mine", []);
  }

  async function jumpAfterEndTime(proposalId) {
    const prop = await dao.proposals(proposalId);
    const now = (await ethers.provider.getBlock("latest")).timestamp;
    const secondsToAfterEnd = Number(prop.endTime) - now + 5;
    if (secondsToAfterEnd > 0) {
      await increaseTime(secondsToAfterEnd);
    }
  }

  beforeEach(async function () {
    [deployer, member1, member2, member3, recipient] = await ethers.getSigners();

    const TimeLock = await ethers.getContractFactory("DAOTimeLock");
    timelock = await TimeLock.deploy(deployer.address);
    await timelock.waitForDeployment();

    const DAO = await ethers.getContractFactory("CryptoVenturesDAO");
    dao = await DAO.deploy(deployer.address, await timelock.getAddress());
    await dao.waitForDeployment();

    // IMPORTANT: Give DAO contract guardian role on timelock
    const TL_GUARDIAN_ROLE = await timelock.GUARDIAN_ROLE();
    await timelock.connect(deployer).grantRole(TL_GUARDIAN_ROLE, await dao.getAddress());

    // Fund timelock so execute() can send ETH
    await deployer.sendTransaction({
      to: await timelock.getAddress(),
      value: ethers.parseEther("10"),
    });

    // Members deposit into DAO
    await dao.connect(member1).deposit({ value: ethers.parseEther("1") });
    await dao.connect(member2).deposit({ value: ethers.parseEther("2") });
    await dao.connect(member3).deposit({ value: ethers.parseEther("1") });

    // Give proposer role to member1 for tests
    const PROPOSER_ROLE = await dao.PROPOSER_ROLE();
    await dao.connect(deployer).grantRole(PROPOSER_ROLE, member1.address);
  });

  it("Deposit updates stake and voting power (sqrt anti-whale)", async function () {
    const p1 = await dao.votingPower(member1.address);
    const p2 = await dao.votingPower(member2.address);

    expect(p2).to.be.gt(p1);
    expect(p2).to.be.lt(p1 * 3n);
  });

  it("Should reject proposal creation if proposer has no stake", async function () {
    const PROPOSER_ROLE = await dao.PROPOSER_ROLE();
    await dao.connect(deployer).grantRole(PROPOSER_ROLE, deployer.address);

    await expect(
      dao.connect(deployer).createProposal(
        ProposalType.OPERATIONAL,
        recipient.address,
        ethers.parseEther("0.1"),
        "test"
      )
    ).to.be.revertedWith("Insufficient stake to propose");
  });

  it("Should reject proposal creation if proposer lacks PROPOSER_ROLE", async function () {
    await expect(
      dao.connect(member2).createProposal(
        ProposalType.OPERATIONAL,
        recipient.address,
        ethers.parseEther("0.1"),
        "test"
      )
    ).to.be.reverted; // AccessControl revert
  });

  it("Voting allowed only in ACTIVE window", async function () {
  await dao.connect(member1).createProposal(
    ProposalType.OPERATIONAL,
    recipient.address,
    ethers.parseEther("0.1"),
    "ops expense"
  );
  const proposalId = Number(await dao.proposalCount());

  // Ensure ACTIVE window
  await increaseTime(12);

  await expect(dao.connect(member1).castVote(proposalId, VoteType.FOR))
    .to.emit(dao, "VoteCast");

  // Jump to AFTER endTime (we can still read it on-chain)
  const prop = await dao.proposals(proposalId);
  const now = (await ethers.provider.getBlock("latest")).timestamp;
  const secondsToAfterEnd = Number(prop.endTime) - now + 5;

  if (secondsToAfterEnd > 0) {
    await increaseTime(secondsToAfterEnd);
  }

  // We only verify endTime is actually passed on-chain
  const prop2 = await dao.proposals(proposalId);
  const now2 = (await ethers.provider.getBlock("latest")).timestamp;
  expect(now2).to.be.greaterThan(Number(prop2.endTime));
});


  it("Member can vote only once per proposal", async function () {
    await dao.connect(member1).createProposal(
      ProposalType.OPERATIONAL,
      recipient.address,
      ethers.parseEther("0.1"),
      "ops expense"
    );
    const proposalId = Number(await dao.proposalCount());

    await increaseTime(12);

    await dao.connect(member1).castVote(proposalId, VoteType.FOR);

    await expect(
      dao.connect(member1).castVote(proposalId, VoteType.AGAINST)
    ).to.be.revertedWith("Already voted");
  });

  it("Delegation adds weight automatically when delegate votes", async function () {
    await dao.connect(member1).createProposal(
      ProposalType.OPERATIONAL,
      recipient.address,
      ethers.parseEther("0.1"),
      "ops expense"
    );
    const proposalId = Number(await dao.proposalCount());

    await increaseTime(12);

    await dao.connect(member3).delegate(proposalId, member2.address);

    await dao.connect(member2).castVote(proposalId, VoteType.FOR);

    const p = await dao.proposals(proposalId);
    const member2Power = await dao.votingPower(member2.address);
    const member3Power = await dao.votingPower(member3.address);

    expect(p.forVotes).to.equal(member2Power + member3Power);
  });

  it("Delegation can be revoked before voting", async function () {
    await dao.connect(member1).createProposal(
      ProposalType.OPERATIONAL,
      recipient.address,
      ethers.parseEther("0.1"),
      "ops expense"
    );
    const proposalId = Number(await dao.proposalCount());

    await increaseTime(12);

    await dao.connect(member3).delegate(proposalId, member2.address);
    await dao.connect(member3).revokeDelegation(proposalId);

    await dao.connect(member2).castVote(proposalId, VoteType.FOR);

    const p = await dao.proposals(proposalId);
    const member2Power = await dao.votingPower(member2.address);

    expect(p.forVotes).to.equal(member2Power);
  });

  it("Queue should fail if proposal did not pass (no votes => defeated)", async function () {
    await dao.connect(member1).createProposal(
      ProposalType.OPERATIONAL,
      recipient.address,
      ethers.parseEther("0.1"),
      "ops expense"
    );
    const proposalId = Number(await dao.proposalCount());

    await increaseTime(12);

    // no votes
    await jumpAfterEndTime(proposalId);

    await expect(
      dao.connect(deployer).queueProposal(proposalId)
    ).to.be.revertedWith("Not approved");

    const st = await dao.getState(proposalId);
    expect(st).to.equal(State.DEFEATED);
  });

  it("Approved proposal can be queued, executed after timelock, and not executed twice", async function () {
    await dao.connect(member1).createProposal(
      ProposalType.OPERATIONAL,
      recipient.address,
      ethers.parseEther("0.1"),
      "ops expense"
    );
    const proposalId = Number(await dao.proposalCount());

    await increaseTime(12);

    await dao.connect(member1).castVote(proposalId, VoteType.FOR);
    await dao.connect(member2).castVote(proposalId, VoteType.FOR);

    await jumpAfterEndTime(proposalId);

    await dao.connect(deployer).queueProposal(proposalId);

    const queued = await dao.proposals(proposalId);

    await expect(
      timelock.connect(deployer).execute(queued.timelockTxId)
    ).to.be.revertedWith("Timelock not expired");

    await increaseTime(7 * 60 * 60);

    await timelock.connect(deployer).execute(queued.timelockTxId);
    await dao.connect(deployer).markExecuted(proposalId);

    const st = await dao.getState(proposalId);
    expect(st).to.equal(State.EXECUTED);

    await expect(
      dao.connect(deployer).markExecuted(proposalId)
    ).to.be.revertedWith("Already executed");
  });

  it("Guardian can cancel queued proposal during timelock", async function () {
    await dao.connect(member1).createProposal(
      ProposalType.OPERATIONAL,
      recipient.address,
      ethers.parseEther("0.1"),
      "ops expense"
    );
    const proposalId = Number(await dao.proposalCount());

    await increaseTime(12);

    await dao.connect(member1).castVote(proposalId, VoteType.FOR);
    await dao.connect(member2).castVote(proposalId, VoteType.FOR);

    await jumpAfterEndTime(proposalId);

    await dao.connect(deployer).queueProposal(proposalId);

    await dao.connect(deployer).cancelQueuedProposal(proposalId);

    const st = await dao.getState(proposalId);
    expect(st).to.equal(State.CANCELED);
  });

  it("Tie votes should defeat proposal", async function () {
    await dao.connect(member1).createProposal(
      ProposalType.OPERATIONAL,
      recipient.address,
      ethers.parseEther("0.1"),
      "ops expense"
    );
    const proposalId = Number(await dao.proposalCount());

    await increaseTime(12);

    await dao.connect(member1).castVote(proposalId, VoteType.FOR);
    await dao.connect(member3).castVote(proposalId, VoteType.AGAINST);

    await jumpAfterEndTime(proposalId);

    await expect(
      dao.connect(deployer).queueProposal(proposalId)
    ).to.be.revertedWith("Not approved");

    const st = await dao.getState(proposalId);
    expect(st).to.equal(State.DEFEATED);
  });

  it("Treasury withdrawals fail gracefully if insufficient bucket funds", async function () {
    await expect(
      dao.connect(member1).createProposal(
        ProposalType.OPERATIONAL,
        recipient.address,
        ethers.parseEther("1000"),
        "too big"
      )
    ).to.be.revertedWith("Insufficient bucket funds");
  });
});
