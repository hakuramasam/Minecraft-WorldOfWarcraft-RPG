import {
  chainIdSchema,
  uuidToBytes16,
  withdrawGoldSchema,
  type WithdrawGold
} from './schemas.js';

export const BRIDGE_VAULT_NAME = 'BridgeVault';
export const BRIDGE_VAULT_VERSION = '1';

export const withdrawGoldTypes = {
  EIP712Domain: [
    { name: 'name', type: 'string' },
    { name: 'version', type: 'string' },
    { name: 'chainId', type: 'uint256' },
    { name: 'verifyingContract', type: 'address' }
  ],
  WithdrawGold: [
    { name: 'mcUuid', type: 'bytes16' },
    { name: 'characterId', type: 'bytes16' },
    { name: 'recipient', type: 'address' },
    { name: 'amount', type: 'uint256' },
    { name: 'nonce', type: 'uint256' },
    { name: 'deadline', type: 'uint256' }
  ]
} as const;

export function getBridgeVaultDomain(chainId: number, verifyingContract: `0x${string}`) {
  return {
    name: BRIDGE_VAULT_NAME,
    version: BRIDGE_VAULT_VERSION,
    chainId: chainIdSchema.parse(chainId),
    verifyingContract
  };
}

export function getWithdrawGoldTypedData(
  chainId: number,
  verifyingContract: `0x${string}`,
  message: WithdrawGold
) {
  const parsed = withdrawGoldSchema.parse(message);

  return {
    domain: getBridgeVaultDomain(chainId, verifyingContract),
    types: withdrawGoldTypes,
    primaryType: 'WithdrawGold' as const,
    message: {
      mcUuid: uuidToBytes16(parsed.mcUuid),
      characterId: uuidToBytes16(parsed.characterId),
      recipient: parsed.recipient,
      amount: parsed.amount,
      nonce: parsed.nonce,
      deadline: parsed.deadline
    }
  };
}
