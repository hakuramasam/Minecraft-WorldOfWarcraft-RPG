-- PostgreSQL 16 Schema for Open-World WoW-Style MMORPG <-> Base Mainnet Bridge

CREATE EXTENSION IF NOT EXISTS "pgcrypto";

CREATE TYPE tx_direction AS ENUM ('CHAIN_TO_GAME', 'GAME_TO_CHAIN');
CREATE TYPE asset_kind AS ENUM ('ERC20_GOLD', 'ERC721_GEAR');
CREATE TYPE item_location AS ENUM ('IN_GAME', 'IN_FLIGHT', 'ON_CHAIN', 'QUARANTINED');
CREATE TYPE tx_status AS ENUM ('LOCKED', 'PENDING_CHAIN', 'CONFIRMED', 'DELIVERED', 'FAILED', 'REVERTED');

-- 1. Account & Wallet Binding
CREATE TABLE player_wallets (
    mc_uuid UUID PRIMARY KEY,
    evm_address VARCHAR(42) UNIQUE NOT NULL,
    linked_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    siwe_signature TEXT NOT NULL
);

-- 2. Guilds
CREATE TABLE guilds (
    guild_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    name VARCHAR(32) UNIQUE NOT NULL,
    tag VARCHAR(6) UNIQUE NOT NULL,
    leader_character_id UUID,
    guild_gold_balance NUMERIC(78, 0) NOT NULL DEFAULT 0 CHECK (guild_gold_balance >= 0),
    treasury_evm_address VARCHAR(42),
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- 3. WoW-Style Characters (Up to 4 per mc_uuid)
CREATE TABLE characters (
    character_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    mc_uuid UUID NOT NULL REFERENCES player_wallets(mc_uuid) ON DELETE CASCADE,
    name VARCHAR(16) UNIQUE NOT NULL,
    race VARCHAR(24) NOT NULL,
    class VARCHAR(24) NOT NULL,
    level INT NOT NULL DEFAULT 1 CHECK (level BETWEEN 1 AND 80),
    xp BIGINT NOT NULL DEFAULT 0 CHECK (xp >= 0),
    gold_balance NUMERIC(78, 0) NOT NULL DEFAULT 0 CHECK (gold_balance >= 0),
    honor_points INT NOT NULL DEFAULT 0 CHECK (honor_points >= 0),
    arena_rating INT NOT NULL DEFAULT 1500,
    appearance_json JSONB NOT NULL DEFAULT '{}'::jsonb,
    talents_json JSONB NOT NULL DEFAULT '{}'::jsonb,
    professions_json JSONB NOT NULL DEFAULT '[]'::jsonb,
    guild_id UUID REFERENCES guilds(guild_id) ON DELETE SET NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

ALTER TABLE guilds
    ADD CONSTRAINT fk_guild_leader
    FOREIGN KEY (leader_character_id) REFERENCES characters(character_id) ON DELETE SET NULL;

-- 4. Bridgeable Items & NFT Provenance
CREATE TABLE game_items (
    item_uuid UUID PRIMARY KEY,
    template_id INT NOT NULL,
    nft_token_id NUMERIC(78, 0) UNIQUE,
    owner_character_id UUID REFERENCES characters(character_id) ON DELETE SET NULL,
    is_soulbound BOOLEAN NOT NULL DEFAULT FALSE,
    stats_json JSONB NOT NULL DEFAULT '{}'::jsonb,
    metadata_hash VARCHAR(66) NOT NULL,
    location item_location NOT NULL DEFAULT 'IN_GAME',
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- 5. Two-Way Bridge Ledger
CREATE TABLE bridge_transactions (
    tx_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    idempotency_key VARCHAR(128) UNIQUE NOT NULL,
    mc_uuid UUID NOT NULL REFERENCES player_wallets(mc_uuid),
    character_id UUID NOT NULL REFERENCES characters(character_id),
    evm_address VARCHAR(42) NOT NULL,
    direction tx_direction NOT NULL,
    asset_type asset_kind NOT NULL,
    amount NUMERIC(78, 0) NOT NULL CHECK (amount > 0),
    item_uuid UUID REFERENCES game_items(item_uuid),
    chain_tx_hash VARCHAR(66) UNIQUE,
    status tx_status NOT NULL DEFAULT 'LOCKED',
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX idx_characters_mc_uuid ON characters(mc_uuid);
CREATE INDEX idx_game_items_owner ON game_items(owner_character_id);
CREATE INDEX idx_bridge_tx_character ON bridge_transactions(character_id, status);
