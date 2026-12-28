# PROJECT SPECIFICATION: MINECRAFT <-> BASE TWO-WAY ASSET BRIDGE

## 1. SYSTEM OVERVIEW & GOALS
- **Architecture Style:** Monorepo, Event-Driven, Off-Chain Game Loop + On-Chain Settlement.
- **Target Blockchain:** Base Mainnet (Chain ID: `8453`) / Base Sepolia Testnet (Chain ID: `84532`).
- **Asset Flow:** Live two-way bridging for fungible tokens (`ERC-20`) and non-fungible/semi-fungible game items (`ERC-1155`).
- **Core Invariant:** The Minecraft server main tick thread (`20 TPS / 50ms`) MUST NEVER execute blocking network I/O, cryptographic signing, or RPC calls. Private keys MUST NEVER exist on the Minecraft game server host.


## 2. MONOREPO DIRECTORY STRUCTURE
```text
/
├── contracts/          # Solidity smart contracts (Foundry)
├── bridge-api/         # Unified backend, RPC listener & signer (Node.js + TypeScript)
├── web-portal/         # Wallet linking & on-chain deposit/withdraw UI (Next.js)
├── mc-plugin/          # Minecraft Paper plugin (Kotlin + Gradle)
└── shared/             # OpenAPI specs, Zod schemas, shared JSON event types
```

## 3. TECHNOLOGY STACK BY LAYER

### Layer A: Minecraft Runtime (`mc-plugin/`)
- **Server Engine:** Paper `1.21.x` (Java 21 runtime)
- **Optional Network Layer:** Velocity Proxy + GeyserMC/Floodgate (Bedrock UUID normalization)
- **Language & Concurrency:** Kotlin (using `kotlinx.coroutines` + MCCoroutine) OR Java 21 (Virtual Threads)
- **Build System:** Gradle (Kotlin DSL) with `com.gradleup.shadow`
- **Core Libraries:**
  - `io.papermc.paper:paper-api` (Native `PersistentDataContainer` & Adventure `MiniMessage`)
  - `org.incendo:cloud-paper` (Type-safe Brigadier command framework)
  - `com.github.retrooper:packetevents` (Packet-level inventory lock during in-flight bridge ops)
  - `com.squareup.okhttp3:okhttp` (Async HTTP/WebSocket client with HMAC-SHA256 request signing)

### Layer B: Backend, Indexer & Signer (`bridge-api/`)
- **Runtime:** Node.js `22 LTS` + TypeScript (`strict: true`)
- **HTTP/WS Server:** Fastify or Hono
- **EVM Client:** `viem` (strictly typed Base RPC interactions)
- **Chain Indexer:** `Ponder` (listens to Base contract events, handles reorg safety & finality)
- **Key Management (KMS):** Turnkey API or AWS KMS (signs EIP-712 withdrawal permits; no raw `.env` private keys)

### Layer C: Smart Contracts (`contracts/`)
- **Framework:** Foundry (`forge`, `cast`, `anvil`)
- **Solidity Version:** `^0.8.24`
- **Libraries:** OpenZeppelin Contracts v5 (`ERC20`, `ERC1155`, `EIP712`, `ECDSA`, `Pausable`, `ReentrancyGuard`, `AccessControl`)
- **Core Contract (`BridgeVault.sol`):**
  - Escrows ERC-20 tokens and mints/escrows ERC-1155 item IDs.
  - Enforces a rolling 24-hour withdrawal rate limit (`dailyWithdrawCap`) and global circuit breaker (`pause()`).

### Layer D: Database, Cache & Web Portal (`web-portal/` + Infra)
- **Primary Database:** PostgreSQL 16 (Supabase or self-hosted) with strict ACID row locking (`SELECT ... FOR UPDATE`).
- **Cache / Locks:** Redis (Upstash) for distributed player inventory locks, one-time link nonces, and rate limiting.
- **Web Frontend:** Next.js (App Router) + `wagmi` + `viem` + Privy/RainbowKit deployed on Vercel.

## 4. DATABASE SCHEMA (POSTGRESQL)

```sql
CREATE TYPE tx_direction AS ENUM ('CHAIN_TO_GAME', 'GAME_TO_CHAIN');
CREATE TYPE tx_status AS ENUM ('LOCKED', 'PENDING_CHAIN', 'CONFIRMED', 'DELIVERED', 'FAILED', 'REVERTED');

CREATE TABLE player_wallets (
    mc_uuid UUID PRIMARY KEY,
    evm_address VARCHAR(42) UNIQUE NOT NULL,
    linked_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    signature_proof TEXT NOT NULL
);

CREATE TABLE bridge_items (
    item_uuid UUID PRIMARY KEY,              -- Stored in Minecraft PersistentDataContainer (PDC)
    erc1155_token_id BIGINT NOT NULL,        -- Maps to on-chain ERC-1155 ID
    metadata_hash VARCHAR(66) NOT NULL,      -- SHA-256 of item attributes/enchantments
    current_owner_mc_uuid UUID,
    location VARCHAR(16) NOT NULL CHECK (location IN ('IN_GAME', 'IN_FLIGHT', 'ON_CHAIN')),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE bridge_transactions (
    tx_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    idempotency_key VARCHAR(128) UNIQUE NOT NULL,
    mc_uuid UUID NOT NULL REFERENCES player_wallets(mc_uuid),
    evm_address VARCHAR(42) NOT NULL,
    direction tx_direction NOT NULL,
    asset_type VARCHAR(16) NOT NULL CHECK (asset_type IN ('ERC20', 'ERC1155')),
    token_id BIGINT DEFAULT 0,               -- 0 for ERC20, >0 for ERC1155
    amount NUMERIC(78, 0) NOT NULL,          -- Raw wei / integer count
    item_uuid UUID REFERENCES bridge_items(item_uuid),
    chain_tx_hash VARCHAR(66) UNIQUE,
    status tx_status NOT NULL DEFAULT 'LOCKED',
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
```

## 5. TWO-WAY BRIDGE STATE MACHINES

### Flow 1: Game -> Chain (Withdrawal)
1. **Player Action:** Player runs `/bridge withdraw` in-game while holding item (or specifying token amount).
2. **Plugin Lock:** `mc-plugin` freezes player inventory interaction via `PacketEvents`, reads `item_uuid` from item's `PersistentDataContainer` (PDC), and sends `POST /v1/bridge/withdraw/init` signed with HMAC-SHA256.
3. **Backend Atomic Lock:** `bridge-api` opens a Postgres transaction (`SELECT ... FOR UPDATE`), verifies `location == 'IN_GAME'`, sets `location = 'IN_FLIGHT'`, and inserts a `bridge_transactions` row with `status = 'LOCKED'`.
4. **Plugin Burn/Remove:** Upon receiving HTTP `200 OK` from `bridge-api`, `mc-plugin` deletes the item from the player's inventory and unlocks UI. (If HTTP fails/times out, plugin aborts and keeps item in inventory).
5. **KMS Permit Signature:** `bridge-api` requests an EIP-712 typed signature from KMS for `(mcUuid, evmAddress, assetType, tokenId, amount, nonce, deadline)` and sets `status = 'PENDING_CHAIN'`.
6. **On-Chain Claim:** Player clicks the MiniMessage link -> opens `web-portal` -> calls `BridgeVault.withdrawWithSig(...)` on Base.
7. **Finalization:** `Ponder` indexes `Withdrawn` event after safe block confirmations -> updates DB `status = 'CONFIRMED'` and `location = 'ON_CHAIN'`.

### Flow 2: Chain -> Game (Deposit)
1. **On-Chain Deposit:** Player calls `BridgeVault.depositERC20(...)` or `BridgeVault.depositERC1155(...)` via `web-portal`, passing their `mc_uuid`.
2. **Event Indexing:** `Ponder` waits for Base safe finality (`>= 12` blocks / ~24s) to prevent reorg exploits, then emits an internal webhook to `bridge-api` (`POST /v1/internal/chain-deposit`).
3. **DB Credit:** `bridge-api` inserts `bridge_transactions` (`status = 'CONFIRMED'`, idempotent on `chain_tx_hash`) and sets `bridge_items.location = 'IN_GAME'`.
4. **In-Game Delivery:**
   - If player is online: `bridge-api` pushes payload over WebSocket to `mc-plugin`.
   - If offline: `mc-plugin` polls `GET /v1/bridge/pending-deliveries/:mcUuid` on `PlayerJoinEvent`.
5. **PDC Minting & Ack:** `mc-plugin` verifies free inventory slots, spawns the `ItemStack`, writes `item_uuid` into its `PersistentDataContainer`, and calls `POST /v1/bridge/deliver/ack` to set `status = 'DELIVERED'`.

## 6. SECURITY & ANTI-EXPLOIT INVARIANTS (MANDATORY FOR AGENTS)
1. **No Raw Keys in Game Server:** `mc-plugin` config (`config.yml`) MUST ONLY contain `BRIDGE_API_URL` and an `HMAC_SHARED_SECRET`.
2. **Duplication Prevention:** Every bridgeable item MUST be assigned a server-generated `item_uuid` at creation time. If two items ever appear in-game with the same `item_uuid`, `mc-plugin` MUST quarantine both items and alert `bridge-api`.
3. **Tick-Thread Isolation:** All `OkHttp` calls in `mc-plugin` MUST execute off the main thread; inventory mutations MUST switch back to the main server thread (`Bukkit.getScheduler().runTask(...)`).
4. **Idempotency:** Every API endpoint mutating balances or items MUST require an `Idempotency-Key` header and enforce database-level unique constraints.
5. **Circuit Breakers:** `BridgeVault.sol` MUST implement `Pausable` and a rolling 24h outflow cap; `bridge-api` MUST auto-pause withdrawals if outflow anomalies occur.
6. **Mojang Commercial Usage Compliance:** Bridged assets must adhere to Minecraft Commercial Usage Guidelines (e.g., cosmetic-only or restricted/private server scopes; avoid pay-to-win competitive gating on public servers).

## 7. AGENT EXECUTION ORDER (BUILD ROADMAP)
1. **`shared/`:** Define TypeScript/Zod schemas and OpenAPI contract for `/wallet/link`, `/bridge/withdraw/init`, `/bridge/pending-deliveries`, and `/bridge/deliver/ack`.
2. **`contracts/`:** Implement `BridgeVault.sol` + Foundry unit & invariant fuzz tests proving `totalWithdrawn <= totalDeposited`.
3. **`bridge-api/`:** Implement PostgreSQL migrations, Redis lock helpers, KMS EIP-712 signer, Fastify routes, and Ponder indexer.
4. **`mc-plugin/`:** Implement Paper Kotlin plugin with `PersistentDataContainer` UUID tagging, `PacketEvents` inventory lock, Cloud commands (`/wallet link`, `/bridge`), and HMAC HTTP client.
5. **`web-portal/`:** Implement Next.js wallet-linking (SIWE / EIP-191) and Base deposit/claim interface.
