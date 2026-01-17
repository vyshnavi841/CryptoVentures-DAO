# CryptoVentures DAO Governance System

A decentralized governance + treasury system for an investment DAO.  
Members deposit ETH to gain voting power, create proposals, vote, delegate votes, and execute approved proposals through a secure timelock.

---

## Features
- ETH deposits into DAO treasury
- Whale-resistant weighted voting power (sqrt-based)
- Proposal types: High Conviction, Experimental, Operational
- Proposal lifecycle: Pending → Active → Queued → Executed / Defeated / Canceled
- Voting: For / Against / Abstain (only once per proposal)
- Delegation per proposal (revocable)
- Timelock enforced execution delay + guardian cancel option
- Role-based access control (proposer, executor, guardian)
- Events for all major actions
- Full Hardhat test suite included

---

## Project Structure
contracts/
CryptoVenturesDAO.sol
DAOTimeLock.sol

scripts/
deploy.js
demoFlow.js

test/
CryptoVenturesDAO.test.js


---

## Setup
```bash
npm install
npx hardhat compile
Run Tests
npx hardhat test
Run Demo (Full Governance Flow)
Terminal 1
npx hardhat node
Terminal 2
npx hardhat run scripts/deploy.js --network localhost
npx hardhat run scripts/demoFlow.js --network localhost
Demo includes:
Deposit → Create Proposal → Vote → Queue → Execute via Timelock → Mark Executed
