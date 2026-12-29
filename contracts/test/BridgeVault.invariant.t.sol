// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {GameGoldToken} from "../src/GameGoldToken.sol";
import {BridgeVault} from "../src/BridgeVault.sol";

contract BridgeVaultHandler is Test {
    uint256 public constant SIGNER_PRIVATE_KEY = 0xA11CE;
    bytes32 internal constant EIP712_DOMAIN_TYPEHASH =
        keccak256("EIP712Domain(string name,string version,uint256 chainId,address verifyingContract)");

    struct WithdrawGoldParams {
        uint256 amount;
        uint256 nonce;
        uint256 deadline;
        address recipient;
        bytes16 mcUuid;
        bytes16 characterId;
    }

    GameGoldToken internal gold;
    BridgeVault internal vault;

    constructor(GameGoldToken gold_, BridgeVault vault_) {
        gold = gold_;
        vault = vault_;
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

    function _sign(WithdrawGoldParams memory params) internal view returns (bytes memory) {
        bytes32 structHash = keccak256(
            abi.encode(
                vault.WITHDRAW_GOLD_TYPEHASH(),
                params.mcUuid,
                params.characterId,
                params.recipient,
                params.amount,
                params.nonce,
                params.deadline
            )
        );
        bytes32 digest = _hashTypedDataV4(structHash);
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(SIGNER_PRIVATE_KEY, digest);
        return abi.encodePacked(r, s, v);
    }

    function depositGold(uint256 amount, bytes16 mcUuid, bytes16 characterId) external {
        amount = bound(amount, 1, 1000 ether);
        mcUuid = bytes16(uint128(bound(uint128(mcUuid), 1, 1000000)));
        characterId = bytes16(uint128(bound(uint128(characterId), 1, 1000000)));

        try vault.depositGold(mcUuid, characterId, amount) {} catch {}
    }

    function withdrawGold(
        uint256 amount,
        uint256 nonce,
        uint256 deadline,
        address recipient,
        bytes16 mcUuid,
        bytes16 characterId
    ) external {
        WithdrawGoldParams memory params = WithdrawGoldParams({
            amount: bound(amount, 1, 1000 ether),
            nonce: bound(nonce, 1, type(uint256).max),
            deadline: bound(deadline, block.timestamp, block.timestamp + 1 days),
            recipient: address(uint160(bound(uint160(recipient), 1, 1000))),
            mcUuid: bytes16(uint128(bound(uint128(mcUuid), 1, 1000000))),
            characterId: bytes16(uint128(bound(uint128(characterId), 1, 1000000)))
        });
        bytes memory sig = _sign(params);

        try vault.withdrawGoldWithSig(
            params.mcUuid, params.characterId, params.recipient, params.amount, params.nonce, params.deadline, sig
        ) {}
            catch {}
    }
}

contract BridgeVaultInvariantTest is Test {
    GameGoldToken internal gold;
    BridgeVault internal vault;
    BridgeVaultHandler internal handler;

    uint256 internal initialSupply;

    function setUp() public {
        gold = new GameGoldToken();
        vault = new BridgeVault(address(gold));
        handler = new BridgeVaultHandler(gold, vault);

        gold.grantRole(gold.MINTER_ROLE(), address(vault));
        gold.grantRole(gold.BURNER_ROLE(), address(vault));
        gold.grantRole(gold.MINTER_ROLE(), address(this));

        vault.grantRole(vault.SIGNER_ROLE(), vm.addr(handler.SIGNER_PRIVATE_KEY()));
        vault.setGoldOutflowLimit(type(uint256).max);

        gold.mint(address(handler), 1_000_000 ether);
        initialSupply = gold.totalSupply();

        targetContract(address(handler));
    }

    function invariant_supplyConservation() public view {
        assertEq(gold.totalSupply() + vault.totalGoldDeposited(), initialSupply + vault.totalGoldWithdrawn());
    }

    function invariant_vaultDoesNotHoldGold() public view {
        assertEq(gold.balanceOf(address(vault)), 0);
    }
}
