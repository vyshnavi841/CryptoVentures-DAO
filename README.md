# CryptoVentures DAO Governance System

A decentralized governance + treasury system for an investment DAO.
Members deposit ETH to gain governance influence, create proposals, vote, queue approved proposals through a timelock, and execute transfers securely.

## Features
- ETH deposits into DAO treasury
- Anti-whale voting power (sqrt(stake))
- Proposal types:
  - High Conviction
  - Experimental
  - Operational (supports faster execution for small ops)
- Proposal lifecycle:
  Pending → Active → Queued → Executed / Defeated / Canceled
- Delegation per proposal (revocable)
- Timelock enforced execution delay + guardian cancel
- Role based access control (proposer, executor, guardian)
- Events emitted for all major actions
- Full test suite included

## Setup
```bash
npm install
npx hardhat compile
Run Tests
npx hardhat test
Local Demo Flow
Terminal 1:

npx hardhat node
Terminal 2:

npx hardhat run scripts/deploy.js --network localhost
npx hardhat run scripts/demoFlow.js --network localhost
Contracts
contracts/DAOTimeLock.sol

contracts/CryptoVenturesDAO.sol

