import { z } from 'zod';
import { Class, Faction, Profession, Race, ResourceType } from './rpg-types.js';

export const MAX_UINT256 = (1n << 256n) - 1n;

export const uuidSchema = z.string().uuid();

export const evmAddressSchema = z
  .string()
  .regex(/^0x[0-9a-fA-F]{40}$/)
  .transform((value) => value.toLowerCase() as `0x${string}`);

export const bytes16Schema = z
  .string()
  .regex(/^0x[0-9a-fA-F]{32}$/)
  .transform((value) => value.toLowerCase() as `0x${string}`);

export const uint256Schema = z
  .string()
  .regex(/^\d+$/)
  .refine((value) => BigInt(value) <= MAX_UINT256, 'Value exceeds uint256');

export const positiveUint256Schema = uint256Schema.refine(
  (value) => BigInt(value) > 0n,
  'Value must be greater than zero'
);

export const chainIdSchema = z.number().int().positive().refine(Number.isSafeInteger, 'Chain ID must be a safe integer');
export const factionSchema = z.nativeEnum(Faction);
export const raceSchema = z.nativeEnum(Race);
export const classSchema = z.nativeEnum(Class);
export const professionSchema = z.nativeEnum(Profession);
export const resourceTypeSchema = z.nativeEnum(ResourceType);

export const goldDepositSchema = z.object({
  mcUuid: uuidSchema,
  characterId: uuidSchema,
  amount: positiveUint256Schema
});

export const withdrawGoldSchema = z.object({
  mcUuid: uuidSchema,
  characterId: uuidSchema,
  recipient: evmAddressSchema,
  amount: positiveUint256Schema,
  nonce: uint256Schema,
  deadline: uint256Schema
});

export type GoldDeposit = z.infer<typeof goldDepositSchema>;
export type WithdrawGold = z.infer<typeof withdrawGoldSchema>;

export function uuidToBytes16(uuid: string): `0x${string}` {
  const parsed = uuidSchema.parse(uuid);
  return `0x${parsed.replace(/-/g, '')}` as `0x${string}`;
}
