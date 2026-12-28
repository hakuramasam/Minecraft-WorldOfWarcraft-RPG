// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {AccessControl} from "@openzeppelin/contracts/access/AccessControl.sol";
import {Pausable} from "@openzeppelin/contracts/utils/Pausable.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {EIP712} from "@openzeppelin/contracts/utils/cryptography/EIP712.sol";
import {ECDSA} from "@openzeppelin/contracts/utils/cryptography/ECDSA.sol";
import {GameGoldToken} from "./GameGoldToken.sol";

contract BridgeVault is AccessControl, Pausable, ReentrancyGuard, EIP712 {
    bytes32 public constant SIGNER_ROLE = keccak256("SIGNER_ROLE");
    bytes32 public constant PAUSER_ROLE = keccak256("PAUSER_ROLE");
    bytes32 public constant WITHDRAW_GOLD_TYPEHASH = keccak256(
        "WithdrawGold(bytes16 mcUuid,bytes16 characterId,address recipient,uint256 amount,uint256 nonce,uint256 deadline)"
    );

    struct OutflowCheckpoint {
        uint64 timestamp;
        uint256 cumulative;
    }

    GameGoldToken public immutable goldToken;

    uint256 public dailyGoldOutflowLimit;
    uint256 public totalGoldDeposited;
    uint256 public totalGoldWithdrawn;
    uint256 public totalGoldOutflow;

    mapping(uint256 => bool) public usedNonces;

    OutflowCheckpoint[] private _goldOutflowHistory;

    event GoldDeposited(bytes16 indexed mcUuid, bytes16 indexed characterId, address indexed depositor, uint256 amount);
    event GoldWithdrawn(
        bytes16 indexed mcUuid, bytes16 indexed characterId, address indexed recipient, uint256 amount, uint256 nonce
    );
    event GoldOutflowLimitUpdated(uint256 oldLimit, uint256 newLimit);

    error ZeroAddress();
    error ZeroAmount();
    error ZeroUuid();
    error ExpiredDeadline();
    error NonceAlreadyUsed();
    error InvalidSigner();
    error OutflowLimitExceeded();

    constructor(address goldToken_) EIP712("BridgeVault", "1") {
        if (goldToken_ == address(0)) revert ZeroAddress();
        goldToken = GameGoldToken(goldToken_);
        _grantRole(DEFAULT_ADMIN_ROLE, msg.sender);
    }

    function depositGold(bytes16 mcUuid, bytes16 characterId, uint256 amount) external whenNotPaused nonReentrant {
        if (amount == 0) revert ZeroAmount();
        if (mcUuid == bytes16(0) || characterId == bytes16(0)) revert ZeroUuid();

        goldToken.burn(msg.sender, amount);
        totalGoldDeposited += amount;

        emit GoldDeposited(mcUuid, characterId, msg.sender, amount);
    }

    function withdrawGoldWithSig(
        bytes16 mcUuid,
        bytes16 characterId,
        address recipient,
        uint256 amount,
        uint256 nonce,
        uint256 deadline,
        bytes calldata sig
    ) external whenNotPaused nonReentrant {
        if (recipient == address(0)) revert ZeroAddress();
        if (amount == 0) revert ZeroAmount();
        if (mcUuid == bytes16(0) || characterId == bytes16(0)) revert ZeroUuid();
        if (block.timestamp > deadline) revert ExpiredDeadline();
        if (usedNonces[nonce]) revert NonceAlreadyUsed();

        bytes32 structHash =
            keccak256(abi.encode(WITHDRAW_GOLD_TYPEHASH, mcUuid, characterId, recipient, amount, nonce, deadline));
        address signer = ECDSA.recover(_hashTypedDataV4(structHash), sig);
        if (!hasRole(SIGNER_ROLE, signer)) revert InvalidSigner();

        uint256 outflow = goldOutflowInLast24h();
        if (outflow > dailyGoldOutflowLimit || amount > dailyGoldOutflowLimit - outflow) {
            revert OutflowLimitExceeded();
        }

        usedNonces[nonce] = true;
        totalGoldOutflow += amount;
        totalGoldWithdrawn += amount;
        _goldOutflowHistory.push(OutflowCheckpoint({timestamp: uint64(block.timestamp), cumulative: totalGoldOutflow}));

        goldToken.mint(recipient, amount);

        emit GoldWithdrawn(mcUuid, characterId, recipient, amount, nonce);
    }

    function goldOutflowInLast24h() public view returns (uint256) {
        uint256 length = _goldOutflowHistory.length;
        if (length == 0) return 0;

        uint256 cutoff = block.timestamp > 24 hours ? block.timestamp - 24 hours : 0;
        uint256 low = 0;
        uint256 high = length;

        while (low < high) {
            uint256 mid = (low + high) / 2;
            if (uint256(_goldOutflowHistory[mid].timestamp) <= cutoff) {
                low = mid + 1;
            } else {
                high = mid;
            }
        }

        uint256 total = _goldOutflowHistory[length - 1].cumulative;
        uint256 before = low == 0 ? 0 : _goldOutflowHistory[low - 1].cumulative;
        return total - before;
    }

    function setGoldOutflowLimit(uint256 newLimit) external onlyRole(DEFAULT_ADMIN_ROLE) {
        uint256 oldLimit = dailyGoldOutflowLimit;
        dailyGoldOutflowLimit = newLimit;
        emit GoldOutflowLimitUpdated(oldLimit, newLimit);
    }

    function pause() external onlyRole(PAUSER_ROLE) {
        _pause();
    }

    function unpause() external onlyRole(PAUSER_ROLE) {
        _unpause();
    }
}
