// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "@openzeppelin/contracts/access/AccessControl.sol";
import "@openzeppelin/contracts/utils/Pausable.sol";

interface IDAOTimeLock {
    function queue(address target, uint256 value, bytes calldata data, uint256 executeAfter) external returns (bytes32);
    function cancel(bytes32 txId) external;
}

contract CryptoVenturesDAO is AccessControl, Pausable {
    bytes32 public constant PROPOSER_ROLE = keccak256("PROPOSER_ROLE");
    bytes32 public constant EXECUTOR_ROLE = keccak256("EXECUTOR_ROLE");
    bytes32 public constant GUARDIAN_ROLE = keccak256("GUARDIAN_ROLE");

    enum ProposalType { HIGH_CONVICTION, EXPERIMENTAL, OPERATIONAL }
    enum VoteType { AGAINST, FOR, ABSTAIN }
    enum ProposalState { PENDING, ACTIVE, DEFEATED, QUEUED, EXECUTED, CANCELED }

    struct Proposal {
        uint256 id;
        ProposalType pType;
        address proposer;
        address recipient;
        uint256 amount;
        string description;

        uint256 startTime;
        uint256 endTime;

        uint256 forVotes;
        uint256 againstVotes;
        uint256 abstainVotes;

        bool queued;
        bool executed;
        bool canceled;

        bytes32 timelockTxId;
        uint256 queuedAt;
        uint256 executeAfter;
    }

    struct VoteReceipt {
        bool hasVoted;
        VoteType vote;
        uint256 weight;
    }

    uint256 public proposalCount;
    mapping(uint256 => Proposal) public proposals;

    mapping(address => uint256) public stakeWei;
    mapping(uint256 => mapping(address => VoteReceipt)) public receipts;

    mapping(uint256 => mapping(address => address)) public delegation;
    mapping(uint256 => mapping(address => uint256)) public delegatedTo;

    uint256 public highConvictionBalance;
    uint256 public experimentalBalance;
    uint256 public operationalBalance;

    uint256 public constant MIN_PROPOSER_STAKE = 0.1 ether;

    struct Rules {
        uint256 quorumBps;
        uint256 approvalBps;
        uint256 timelockSeconds;
        uint256 votingSeconds;
        uint256 smallOpsLimit;
    }

    mapping(ProposalType => Rules) public rules;
    IDAOTimeLock public timelock;

    event Deposited(address indexed member, uint256 amount, uint256 newStake);
    event ProposalCreated(
        uint256 indexed proposalId,
        ProposalType indexed proposalType,
        address indexed proposer,
        address recipient,
        uint256 amount
    );
    event VoteCast(
        uint256 indexed proposalId,
        address indexed voter,
        VoteType voteType,
        uint256 weight
    );
    event Delegated(uint256 indexed proposalId, address indexed from, address indexed to, uint256 weight);
    event DelegationRevoked(uint256 indexed proposalId, address indexed from, address indexed to, uint256 weight);
    event ProposalQueued(uint256 indexed proposalId, bytes32 indexed txId, uint256 executeAfter);
    event ProposalExecuted(uint256 indexed proposalId, bytes32 indexed txId);
    event ProposalCanceled(uint256 indexed proposalId, bytes32 indexed txId);
    event DAOPaused(address indexed by);
    event DAOUnpaused(address indexed by);

    constructor(address admin, address timelockAddr) {
        timelock = IDAOTimeLock(timelockAddr);

        _grantRole(DEFAULT_ADMIN_ROLE, admin);
        _grantRole(PROPOSER_ROLE, admin);
        _grantRole(EXECUTOR_ROLE, admin);
        _grantRole(GUARDIAN_ROLE, admin);

        rules[ProposalType.HIGH_CONVICTION] = Rules({
            quorumBps: 2500,
            approvalBps: 6500,
            timelockSeconds: 2 days,
            votingSeconds: 2 days,
            smallOpsLimit: 0
        });

        rules[ProposalType.EXPERIMENTAL] = Rules({
            quorumBps: 1500,
            approvalBps: 5500,
            timelockSeconds: 1 days,
            votingSeconds: 1 days,
            smallOpsLimit: 0
        });

        rules[ProposalType.OPERATIONAL] = Rules({
            quorumBps: 1000,
            approvalBps: 5000,
            timelockSeconds: 6 hours,
            votingSeconds: 1 days,
            smallOpsLimit: 0.2 ether
        });
    }

    function pause() external onlyRole(GUARDIAN_ROLE) {
        _pause();
        emit DAOPaused(msg.sender);
    }

    function unpause() external onlyRole(GUARDIAN_ROLE) {
        _unpause();
        emit DAOUnpaused(msg.sender);
    }

    function setRules(ProposalType pType, Rules calldata r) external onlyRole(DEFAULT_ADMIN_ROLE) {
        require(r.quorumBps <= 10000 && r.approvalBps <= 10000, "Invalid bps");
        rules[pType] = r;
    }

    function deposit() external payable whenNotPaused {
        require(msg.value > 0, "No ETH");

        stakeWei[msg.sender] += msg.value;

        uint256 third = msg.value / 3;
        highConvictionBalance += third;
        experimentalBalance += third;
        operationalBalance += (msg.value - (2 * third));

        emit Deposited(msg.sender, msg.value, stakeWei[msg.sender]);
    }

    function totalTreasury() public view returns (uint256) {
        return highConvictionBalance + experimentalBalance + operationalBalance;
    }

    function votingPower(address member) public view returns (uint256) {
        return _sqrt(stakeWei[member]);
    }

    function totalVotingPower() public view returns (uint256) {
        return _sqrt(totalTreasury());
    }

    function createProposal(
        ProposalType pType,
        address recipient,
        uint256 amount,
        string calldata description
    ) external whenNotPaused onlyRole(PROPOSER_ROLE) returns (uint256 id) {
        require(stakeWei[msg.sender] >= MIN_PROPOSER_STAKE, "Insufficient stake to propose");
        require(recipient != address(0), "Bad recipient");
        require(amount > 0, "Bad amount");
        require(_bucketBalance(pType) >= amount, "Insufficient bucket funds");

        Rules memory r = rules[pType];

        id = ++proposalCount;

        uint256 start = block.timestamp + 10;
        uint256 end = start + r.votingSeconds;

        proposals[id] = Proposal({
            id: id,
            pType: pType,
            proposer: msg.sender,
            recipient: recipient,
            amount: amount,
            description: description,
            startTime: start,
            endTime: end,
            forVotes: 0,
            againstVotes: 0,
            abstainVotes: 0,
            queued: false,
            executed: false,
            canceled: false,
            timelockTxId: bytes32(0),
            queuedAt: 0,
            executeAfter: 0
        });

        emit ProposalCreated(id, pType, msg.sender, recipient, amount);
    }

    function delegate(uint256 proposalId, address to) external whenNotPaused {
        Proposal storage p = proposals[proposalId];
        require(p.id != 0, "No proposal");
        require(getState(proposalId) == ProposalState.ACTIVE, "Not active");
        require(to != address(0) && to != msg.sender, "Bad delegate");

        VoteReceipt storage r = receipts[proposalId][msg.sender];
        require(!r.hasVoted, "Already voted");

        address prev = delegation[proposalId][msg.sender];
        if (prev != address(0)) {
            _revokeDelegation(proposalId, msg.sender);
        }

        uint256 w = votingPower(msg.sender);
        delegation[proposalId][msg.sender] = to;
        delegatedTo[proposalId][to] += w;

        emit Delegated(proposalId, msg.sender, to, w);
    }

    function revokeDelegation(uint256 proposalId) external whenNotPaused {
        _revokeDelegation(proposalId, msg.sender);
    }

    function _revokeDelegation(uint256 proposalId, address from) internal {
        Proposal storage p = proposals[proposalId];
        require(p.id != 0, "No proposal");

        address to = delegation[proposalId][from];
        require(to != address(0), "No delegation");

        VoteReceipt storage r = receipts[proposalId][from];
        require(!r.hasVoted, "Already voted");

        uint256 w = votingPower(from);
        delegation[proposalId][from] = address(0);

        if (delegatedTo[proposalId][to] >= w) {
            delegatedTo[proposalId][to] -= w;
        } else {
            delegatedTo[proposalId][to] = 0;
        }

        emit DelegationRevoked(proposalId, from, to, w);
    }

    function castVote(uint256 proposalId, VoteType voteType) external whenNotPaused {
        Proposal storage p = proposals[proposalId];
        require(p.id != 0, "No proposal");
        require(getState(proposalId) == ProposalState.ACTIVE, "Voting closed");

        VoteReceipt storage r = receipts[proposalId][msg.sender];
        require(!r.hasVoted, "Already voted");

        uint256 selfWeight = votingPower(msg.sender);
        require(selfWeight > 0, "No voting power");

        uint256 delegatedWeight = delegatedTo[proposalId][msg.sender];
        uint256 totalWeight = selfWeight + delegatedWeight;

        r.hasVoted = true;
        r.vote = voteType;
        r.weight = totalWeight;

        if (voteType == VoteType.FOR) p.forVotes += totalWeight;
        else if (voteType == VoteType.AGAINST) p.againstVotes += totalWeight;
        else p.abstainVotes += totalWeight;

        emit VoteCast(proposalId, msg.sender, voteType, totalWeight);
    }

    function queueProposal(uint256 proposalId) external whenNotPaused onlyRole(EXECUTOR_ROLE) {
        Proposal storage p = proposals[proposalId];
        require(p.id != 0, "No proposal");

        require(block.timestamp > p.endTime, "Voting not ended");
        require(!_isDefeated(p), "Not approved");

        require(!p.queued, "Already queued");
        require(!p.executed, "Already executed");
        require(!p.canceled, "Canceled");

        require(_bucketBalance(p.pType) >= p.amount, "Insufficient bucket funds");

        uint256 delay = _timelockFor(p.pType, p.amount);
        uint256 executeAfter = block.timestamp + delay;

        bytes memory data = "";
        bytes32 txId = timelock.queue(p.recipient, p.amount, data, executeAfter);

        p.queued = true;
        p.timelockTxId = txId;
        p.queuedAt = block.timestamp;
        p.executeAfter = executeAfter;

        emit ProposalQueued(proposalId, txId, executeAfter);
    }

    function cancelQueuedProposal(uint256 proposalId) external onlyRole(GUARDIAN_ROLE) {
        Proposal storage p = proposals[proposalId];
        require(p.id != 0, "No proposal");
        require(p.queued, "Not queued");
        require(!p.executed, "Already executed");
        require(!p.canceled, "Already canceled");

        p.canceled = true;
        timelock.cancel(p.timelockTxId);

        emit ProposalCanceled(proposalId, p.timelockTxId);
    }

    function markExecuted(uint256 proposalId) external onlyRole(EXECUTOR_ROLE) {
        Proposal storage p = proposals[proposalId];
        require(p.id != 0, "No proposal");
        require(p.queued, "Not queued");
        require(!p.executed, "Already executed");
        require(!p.canceled, "Canceled");
        require(block.timestamp >= p.executeAfter, "Timelock not expired");

        p.executed = true;
        _deductBucket(p.pType, p.amount);

        emit ProposalExecuted(proposalId, p.timelockTxId);
    }

    function getState(uint256 proposalId) public view returns (ProposalState) {
        Proposal storage p = proposals[proposalId];
        require(p.id != 0, "No proposal");

        if (p.canceled) return ProposalState.CANCELED;
        if (p.executed) return ProposalState.EXECUTED;
        if (p.queued) return ProposalState.QUEUED;

        if (block.timestamp < p.startTime) return ProposalState.PENDING;
        if (block.timestamp <= p.endTime) return ProposalState.ACTIVE;

        if (_isDefeated(p)) return ProposalState.DEFEATED;

        return ProposalState.ACTIVE;
    }

    function _isDefeated(Proposal storage p) internal view returns (bool) {
        uint256 totalCast = p.forVotes + p.againstVotes + p.abstainVotes;
        uint256 totalPow = totalVotingPower();

        Rules memory r = rules[p.pType];

        if (totalCast == 0) return true;
        if (totalPow == 0) return true;

        uint256 quorumNeeded = (totalPow * r.quorumBps) / 10000;
        if (totalCast < quorumNeeded) return true;

        uint256 decisive = p.forVotes + p.againstVotes;
        if (decisive == 0) return true;

        uint256 approval = (p.forVotes * 10000) / decisive;
        if (approval < r.approvalBps) return true;

        if (p.forVotes == p.againstVotes) return true;

        return false;
    }

    function _timelockFor(ProposalType pType, uint256 amount) internal view returns (uint256) {
        Rules memory r = rules[pType];

        if (pType == ProposalType.OPERATIONAL && amount <= r.smallOpsLimit) {
            return 1 hours;
        }
        return r.timelockSeconds;
    }

    function _bucketBalance(ProposalType pType) internal view returns (uint256) {
        if (pType == ProposalType.HIGH_CONVICTION) return highConvictionBalance;
        if (pType == ProposalType.EXPERIMENTAL) return experimentalBalance;
        return operationalBalance;
    }

    function _deductBucket(ProposalType pType, uint256 amount) internal {
        if (pType == ProposalType.HIGH_CONVICTION) {
            require(highConvictionBalance >= amount, "Insufficient funds");
            highConvictionBalance -= amount;
        } else if (pType == ProposalType.EXPERIMENTAL) {
            require(experimentalBalance >= amount, "Insufficient funds");
            experimentalBalance -= amount;
        } else {
            require(operationalBalance >= amount, "Insufficient funds");
            operationalBalance -= amount;
        }
    }

    function _sqrt(uint256 x) internal pure returns (uint256) {
        if (x == 0) return 0;
        uint256 z = (x + 1) / 2;
        uint256 y = x;
        while (z < y) {
            y = z;
            z = (x / z + z) / 2;
        }
        return y;
    }

    receive() external payable {}
}
