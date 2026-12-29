// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {GameGoldToken} from "../src/GameGoldToken.sol";
import {BridgeVault} from "../src/BridgeVault.sol";

contract BridgeVaultTest is Test {
    uint256 internal constant SIGNER_PRIVATE_KEY = 0xA11CE;
    bytes32 internal constant EIP712_DOMAIN_TYPEHASH =
        keccak256("EIP712Domain(string name,string version,uint256 chainId,address verifyingContract)");

    GameGoldToken internal gold;
    BridgeVault internal vault;

    address internal signer;
    address internal user = address(0xBEEF);
    address internal recipient = address(0xCAFE);

    bytes16 internal mcUuid = bytes16(uint128(1));
    bytes16 internal characterId = bytes16(uint128(2));

    function setUp() public {
        gold = new GameGoldToken();
        vault = new BridgeVault(address(gold));
        signer = vm.addr(SIGNER_PRIVATE_KEY);

        gold.grantRole(gold.MINTER_ROLE(), address(vault));
        gold.grantRole(gold.BURNER_ROLE(), address(vault));
        gold.grantRole(gold.MINTER_ROLE(), address(this));

        vault.grantRole(vault.SIGNER_ROLE(), signer);
        vault.grantRole(vault.PAUSER_ROLE(), address(this));
        vault.setGoldOutflowLimit(1000 ether);

        gold.mint(user, 1000 ether);
    }

    function testDepositGoldBurnsCallerTokens() public {
        uint256 supplyBefore = gold.totalSupply();

        vm.prank(user);
        vault.depositGold(mcUuid, characterId, 100 ether);

        assertEq(gold.balanceOf(user), 900 ether);
        assertEq(gold.totalSupply(), supplyBefore - 100 ether);
        assertEq(vault.totalGoldDeposited(), 100 ether);
    }

    function testDepositGoldRevertsZeroAmount() public {
        vm.prank(user);
        vm.expectRevert(BridgeVault.ZeroAmount.selector);
        vault.depositGold(mcUuid, characterId, 0);
    }

    function testDepositGoldRevertsZeroUuid() public {
        vm.prank(user);
        vm.expectRevert(BridgeVault.ZeroUuid.selector);
        vault.depositGold(bytes16(0), characterId, 1 ether);
    }

    function testWithdrawGoldWithValidSignature() public {
        uint256 nonce = 1;
        uint256 deadline = block.timestamp + 900;
        bytes memory sig = _signWithdrawGold(recipient, 100 ether, nonce, deadline);

        vault.withdrawGoldWithSig(mcUuid, characterId, recipient, 100 ether, nonce, deadline, sig);

        assertEq(gold.balanceOf(recipient), 100 ether);
        assertTrue(vault.usedNonces(nonce));
        assertEq(vault.totalGoldWithdrawn(), 100 ether);
        assertEq(vault.goldOutflowInLast24h(), 100 ether);
    }

    function testWithdrawGoldRevertsReplay() public {
        uint256 nonce = 2;
        uint256 deadline = block.timestamp + 900;
        bytes memory sig = _signWithdrawGold(recipient, 100 ether, nonce, deadline);

        vault.withdrawGoldWithSig(mcUuid, characterId, recipient, 100 ether, nonce, deadline, sig);

        vm.expectRevert(BridgeVault.NonceAlreadyUsed.selector);
        vault.withdrawGoldWithSig(mcUuid, characterId, recipient, 100 ether, nonce, deadline, sig);
    }

    function testWithdrawGoldRevertsInvalidSigner() public {
        uint256 nonce = 3;
        uint256 deadline = block.timestamp + 900;
        bytes memory sig = _signWithKey(0xBAD, recipient, 100 ether, nonce, deadline);

        vm.expectRevert(BridgeVault.InvalidSigner.selector);
        vault.withdrawGoldWithSig(mcUuid, characterId, recipient, 100 ether, nonce, deadline, sig);
    }

    function testWithdrawGoldRevertsExpiredDeadline() public {
        uint256 nonce = 4;
        uint256 deadline = block.timestamp - 1;
        bytes memory sig = _signWithdrawGold(recipient, 100 ether, nonce, deadline);

        vm.expectRevert(BridgeVault.ExpiredDeadline.selector);
        vault.withdrawGoldWithSig(mcUuid, characterId, recipient, 100 ether, nonce, deadline, sig);
    }

    function testWithdrawGoldRevertsWhenPaused() public {
        uint256 nonce = 5;
        uint256 deadline = block.timestamp + 900;
        bytes memory sig = _signWithdrawGold(recipient, 100 ether, nonce, deadline);

        vault.pause();

        vm.expectRevert(abi.encodeWithSignature("EnforcedPause()"));
        vault.withdrawGoldWithSig(mcUuid, characterId, recipient, 100 ether, nonce, deadline, sig);
    }

    function testOutflowCapIsEnforced() public {
        vault.setGoldOutflowLimit(100 ether);

        uint256 firstNonce = 6;
        uint256 firstDeadline = block.timestamp + 900;
        bytes memory firstSig = _signWithdrawGold(recipient, 60 ether, firstNonce, firstDeadline);
        vault.withdrawGoldWithSig(mcUuid, characterId, recipient, 60 ether, firstNonce, firstDeadline, firstSig);

        uint256 secondNonce = 7;
        uint256 secondDeadline = block.timestamp + 900;
        bytes memory secondSig = _signWithdrawGold(recipient, 50 ether, secondNonce, secondDeadline);

        vm.expectRevert(BridgeVault.OutflowLimitExceeded.selector);
        vault.withdrawGoldWithSig(mcUuid, characterId, recipient, 50 ether, secondNonce, secondDeadline, secondSig);
    }

    function testRollingOutflowWindowExpires() public {
        vault.setGoldOutflowLimit(100 ether);

        uint256 firstNonce = 8;
        uint256 firstDeadline = block.timestamp + 900;
        bytes memory firstSig = _signWithdrawGold(recipient, 100 ether, firstNonce, firstDeadline);
        vault.withdrawGoldWithSig(mcUuid, characterId, recipient, 100 ether, firstNonce, firstDeadline, firstSig);

        vm.warp(block.timestamp + 24 hours + 1);

        uint256 secondNonce = 9;
        uint256 secondDeadline = block.timestamp + 900;
        bytes memory secondSig = _signWithdrawGold(recipient, 100 ether, secondNonce, secondDeadline);
        vault.withdrawGoldWithSig(mcUuid, characterId, recipient, 100 ether, secondNonce, secondDeadline, secondSig);

        assertEq(vault.goldOutflowInLast24h(), 100 ether);
    }

    function testOnlyAdminCanSetOutflowLimit() public {
        vm.prank(user);
        vm.expectRevert();
        vault.setGoldOutflowLimit(1 ether);
    }

    function _hashTypedDataV4(bytes32 structHash) internal view returns (bytes32) {
        bytes32 domainSeparator = keccak256(
            abi.encode(
                EIP712_DOMAIN_TYPEHASH,
                keccak256(bytes("BridgeVault")),
                keccak256(bytes("1")),
                block.chainid,
                address(vault)
            )
        );
        return keccak256(abi.encodePacked("\x19\x01", domainSeparator, structHash));
    }

    function _signWithdrawGold(address recipient_, uint256 amount, uint256 nonce, uint256 deadline)
        internal
        view
        returns (bytes memory)
    {
        return _signWithKey(SIGNER_PRIVATE_KEY, recipient_, amount, nonce, deadline);
    }

    function _signWithKey(uint256 privateKey, address recipient_, uint256 amount, uint256 nonce, uint256 deadline)
        internal
        view
        returns (bytes memory)
    {
        bytes32 structHash = keccak256(
            abi.encode(vault.WITHDRAW_GOLD_TYPEHASH(), mcUuid, characterId, recipient_, amount, nonce, deadline)
        );
        bytes32 digest = _hashTypedDataV4(structHash);
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(privateKey, digest);
        return abi.encodePacked(r, s, v);
    }
}
