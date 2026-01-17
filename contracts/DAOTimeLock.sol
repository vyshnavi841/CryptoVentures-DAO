// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "@openzeppelin/contracts/access/AccessControl.sol";
import "@openzeppelin/contracts/utils/Pausable.sol";

contract DAOTimeLock is AccessControl, Pausable {
    bytes32 public constant EXECUTOR_ROLE = keccak256("EXECUTOR_ROLE");
    bytes32 public constant GUARDIAN_ROLE = keccak256("GUARDIAN_ROLE");

    struct QueuedTx {
        address target;
        uint256 value;
        bytes data;
        uint256 executeAfter;
        bool executed;
        bool canceled;
    }

    mapping(bytes32 => QueuedTx) public queued;

    event Queued(bytes32 indexed txId, address indexed target, uint256 value, uint256 executeAfter);
    event Executed(bytes32 indexed txId, address indexed target, uint256 value);
    event Canceled(bytes32 indexed txId);
    event TimelockPaused(address indexed by);
    event TimelockUnpaused(address indexed by);

    constructor(address admin) {
        _grantRole(DEFAULT_ADMIN_ROLE, admin);
        _grantRole(GUARDIAN_ROLE, admin);
        _grantRole(EXECUTOR_ROLE, admin);
    }

    function pause() external onlyRole(GUARDIAN_ROLE) {
        _pause();
        emit TimelockPaused(msg.sender);
    }

    function unpause() external onlyRole(GUARDIAN_ROLE) {
        _unpause();
        emit TimelockUnpaused(msg.sender);
    }

    function getTxId(
        address target,
        uint256 value,
        bytes calldata data,
        uint256 executeAfter
    ) public pure returns (bytes32) {
        return keccak256(abi.encode(target, value, data, executeAfter));
    }

    function queue(
        address target,
        uint256 value,
        bytes calldata data,
        uint256 executeAfter
    ) external whenNotPaused returns (bytes32 txId) {
        require(executeAfter > block.timestamp, "executeAfter must be future");

        txId = getTxId(target, value, data, executeAfter);

        QueuedTx storage q = queued[txId];
        require(q.executeAfter == 0, "Already queued");

        queued[txId] = QueuedTx({
            target: target,
            value: value,
            data: data,
            executeAfter: executeAfter,
            executed: false,
            canceled: false
        });

        emit Queued(txId, target, value, executeAfter);
    }

    function cancel(bytes32 txId) external onlyRole(GUARDIAN_ROLE) {
        QueuedTx storage q = queued[txId];
        require(q.executeAfter != 0, "Not queued");
        require(!q.executed, "Already executed");
        require(!q.canceled, "Already canceled");

        q.canceled = true;
        emit Canceled(txId);
    }

    function execute(bytes32 txId) external whenNotPaused onlyRole(EXECUTOR_ROLE) {
        QueuedTx storage q = queued[txId];
        require(q.executeAfter != 0, "Not queued");
        require(!q.executed, "Already executed");
        require(!q.canceled, "Canceled");
        require(block.timestamp >= q.executeAfter, "Timelock not expired");

        q.executed = true;

        (bool ok, ) = q.target.call{value: q.value}(q.data);
        require(ok, "Execution failed");

        emit Executed(txId, q.target, q.value);
    }

    receive() external payable {}
}
