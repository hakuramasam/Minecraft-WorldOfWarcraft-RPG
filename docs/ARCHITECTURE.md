# PROJECT SPECIFICATION: OPEN-WORLD WOW-STYLE MMORPG <-> BASE MAINNET

## 1. SYSTEM OVERVIEW & GOALS
- **Genre & Core Loop:** Open-World MMORPG inspired by *World of Warcraft (Wrath of the Lich King / Level 80 era)* built on Minecraft `1.21.x` (Paper) with custom 3D models/UI via Resource Packs (`ItemsAdder` / `Oraxen` or custom model data) and server-side RPG engine plugins.
- **Target Blockchain:** Base Mainnet (Chain ID: `8453`) / Base Sepolia Testnet (Chain ID: `84532`).
- **Economic & Asset Model:**
  - **Utility & Currency Token (`$GOLD` / `ERC-20`):** Dual-state currency. Earned via quests, mobs, and professions; tradable player-to-player in-game (zero gas) OR bridged 1:1 on-chain as an `ERC-20` token.
  - **Player-Owned Equipment & Collectibles (`ERC-721` / `ERC-1155`):** Bind-on-Equip (BoE) epic gear, mounts, cosmetic transmogs, and rare crafting schematics can be minted/bridged to Base as NFTs with on-chain metadata reflecting item tier, stats, and provenance.
  - **Soulbound Progression (Off-Chain Only):** Character levels (1–80), Talent Trees, Honor/Arena ratings, and Bind-on-Pickup (BoP) raid gear remain strictly off-chain in PostgreSQL to prevent pay-to-win character stat inflation and preserve competitive PvP integrity.
- **Core Technical Invariant:** The Minecraft main tick thread (`20 TPS / 50ms`) MUST NEVER execute blocking RPC, database, or KMS calls. Private keys NEVER reside on the game server.

---

## 2. MONOREPO DIRECTORY STRUCTURE
```text
/
├── contracts/          # Solidity smart contracts on Base (Foundry)
│   ├── src/
│   │   ├── GameGoldToken.sol       # ERC-20 utility token with BridgeVault minter/burner role
│   │   ├── GameGearNFT.sol         # ERC-721 equipment, mounts & cosmetics with ERC2981 royalties
│   │   ├── BridgeVault.sol         # Two-way escrow/mint bridge with 24h outflow caps
│   │   └── GuildTreasury.sol       # Optional on-chain multi-sig / guild bank vault
├── bridge-api/         # Node.js + TypeScript unified backend, Ponder indexer & KMS signer
├── web-portal/         # Next.js Armory, Character Viewer, Marketplace & Wallet Connect portal
├── rpg-plugin/         # Kotlin Paper plugin: Races, Classes, Level 80, Quests, Guilds, PvP & Bridge
└── shared/             # Zod schemas, RPG stat enums, EIP-712 types, OpenAPI contracts
```

---

## 3. MMORPG GAMEPLAY ARCHITECTURE (`rpg-plugin/`)

### 3.1 Character Creation, Races & Classes (Level 1–80)
- **Multi-Character Slots:** One Minecraft UUID (`mc_uuid`) maps to up to `4` distinct RPG characters in PostgreSQL (`character_id`).
- **Playable Races (with Racial Passives & Custom Skins/Models):**
  - *Alliance-style:* **Human** (Diplomacy: +5% rep/quest gold), **Dwarf** (Stoneform: temporary bleed/poison immunity + mining bonus), **Night/High Elf** (Shadowmeld / Arcane affinity), **Gnome** (Escape Artist + engineering bonus).
  - *Horde-style:* **Orc** (Blood Fury: +attack power cooldown), **Undead** (Will of the Forsaken: fear/sleep break), **Tauren** (War Stomp: AoE stun + herbalism bonus), **Troll** (Berserking: +attack/cast speed), **Blood Elf** (Arcane Torrent: AoE silence + resource restore).
- **Playable Classes (Level Cap: `80`):**
  - **Warrior** (Rage resource; Arms / Fury / Protection)
  - **Paladin** (Mana + Holy Power; Holy / Protection / Retribution)
  - **Hunter** (Focus + Pet AI; Beast Mastery / Marksmanship / Survival)
  - **Mage** (Mana; Arcane / Fire / Frost)
  - **Priest** (Mana; Discipline / Holy / Shadow)
  - *(Extensible via `ClassDefinition` registry for Rogue, Warlock, Druid, Shaman).*
- **Appearance Customization:** Selected via an in-game GUI/camera stage on first login (skin overlay layers, hair/horn/tusk custom model variants, starter faction armor).

### 3.2 Talent Trees & Professions
- **Talent Trees:** Players earn `1 Talent Point per level` starting at Level 10 (`71 total points at Level 80`) distributed across 3 specialization trees per class. Stored as a serialized JSON bitmask/node map in PostgreSQL and cached in Redis on login.
- **Professions (Primary Cap: 2 per character; Skill Cap: `450`):**
  - *Gathering:* Mining, Herbalism, Skinning (node spawning in open-world zones).
  - *Crafting:* Blacksmithing, Alchemy, Enchanting, Tailoring, Jewelcrafting.
  - *On-Chain Tie-in:* Master-level (`450`) crafters can forge **Mintable Blueprints/Gear** using rare world-boss reagents + `$GOLD` sink, producing items eligible for NFT minting.

### 3.3 Quests, Open World & Guilds
- **NPC & Quest Engine:** Supports Kill, Collect, Escort, Dungeon Boss, and Daily/Weekly repeatable quests with branching dialogue trees, prerequisite chains, XP curves (`Level 1 -> 80`), and faction reputation.
- **Guild System:**
  - Guild creation requires a `$GOLD` fee and charter signatures.
  - Ranks (`Guild Master`, `Officer`, `Veteran`, `Member`), guild chat channel, shared **Guild Bank** tabs, and optional linked **On-Chain Guild Treasury** (`GuildTreasury.sol`) on Base for tournament prizes.

### 3.4 PvP Honor & Matching Playgrounds (Battlegrounds & Arenas)
- **Instanced Matchmaking Queue:** Cross-world queue manager matching players into:
  - **Battlegrounds (10v10 / 15v15):** Capture-the-Flag (Warsong-style) and Resource Node Control (Arathi-style).
  - **Arenas (2v2 / 3v3):** Ranked Elo/MMR deathmatch ladders.
- **Rewards & Anti-Win-Trading:**
  - Awards **Honor Points** and **Arena Points** (off-chain currencies used to buy PvP gear) plus seasonal `$GOLD` prize pools funded by game-economy sinks.
  - Enforces IP/wallet cluster checks, minimum match duration, and MMR delta caps before emitting any rewards.

### 3.5 Player-to-Player Trading (In-Game vs. On-Chain)
- **In-Game Secure Trade Window (`/trade <player>`):**
  - Custom dual-pane chest GUI with a two-step **Lock -> Confirm** state machine and a 3-second anti-scam timer whenever either side modifies gold or items.
  - Transfers off-chain `$GOLD` and items instantly with zero gas fees inside a single PostgreSQL ACID transaction.
- **On-Chain Transfer / Minting (`/bridge`):**
  - Converts off-chain `$GOLD` into `ERC-20` tokens or mints eligible `item_uuid` gear/mounts into `ERC-721`/`ERC-1155` NFTs on Base so players can hold them in self-custody wallets (MetaMask, Coinbase Smart Wallet, Rabby) or trade on external NFT marketplaces.

---

## 4. SMART CONTRACTS & BLOCKCHAIN KNOWLEDGE (`contracts/`)

### 4.1 Contract Suite on Base Mainnet
1. **`GameGoldToken.sol` (`ERC-20` + `ERC20Permit` + `AccessControl`):**
   - Capped or emission-controlled utility token (`18 decimals`).
   - Only `BridgeVault.sol` holds `MINTER_ROLE` and `BURNER_ROLE` (or escrow custody) so supply on Base always matches bridged in-game gold.
   - Implements `ERC20Permit` (EIP-2612) so players can approve + deposit gold into the game in **one single transaction** without a separate `approve()` step.
2. **`GameGearNFT.sol` (`ERC-721URIStorage` or `ERC-1155` + `ERC2981` Royalties):**
   - Stores immutable on-chain attributes (`itemTemplateId`, `itemLevel`, `rarity`, `craftNonce`, `metadataHash`) alongside dynamic metadata URI (`https://api.<domain>/metadata/{tokenId}`).
   - Implements `ERC2981` creator royalties (e.g., `2.5%`–`5%`) routed to the game ecosystem treasury to fund seasonal PvP/PvE rewards.
3. **`BridgeVault.sol` (Two-Way Escrow/Mint Gateway):**
   - **Chain -> Game (`depositGold`, `depositGear`):** Locks/burns on-chain assets, emits `GoldDeposited(mcUuid, characterId, amount)` or `GearDeposited(mcUuid, characterId, tokenId)`.
   - **Game -> Chain (`withdrawGoldWithSig`, `mintGearWithSig`):** Verifies EIP-712 KMS signature, enforces replay nonces, checks rolling **24-hour outflow caps**, and transfers/mints assets to the player's Base address.

### 4.2 Wallet-Connect & Auth Architecture (`web-portal/` + `rpg-plugin/`)
- **Account Linking Flow (SIWE / EIP-191):**
  1. Player runs `/wallet link` in Minecraft -> `rpg-plugin` requests a 6-character one-time code + `nonce` (TTL: 5 minutes, stored in Redis) and displays a clickable `MiniMessage` link.
  2. Player opens `web-portal` -> connects via **RainbowKit / Wagmi / Coinbase Smart Wallet** (supports passkeys/FaceID for non-crypto-native gamers).
  3. Player signs an **EIP-4361 (Sign-In With Ethereum)** message binding `mc_uuid`, `evm_address`, `chain_id: 8453`, and `nonce`.
  4. `bridge-api` verifies the ECDSA signature (or ERC-1271 smart wallet signature via `viem.verifyMessage`), binds `mc_uuid <-> evm_address` in PostgreSQL, and pushes a WebSocket event to unlock `/bridge` commands in-game.
- **Gas Sponsorship (Optional Paymaster UX):**
  - Integrate **Coinbase Developer Platform (CDP) Paymaster** (`ERC-4337`) on Base so first-time players can claim bridged items or link wallets without needing ETH for gas initially.

---

## 5. DATABASE SCHEMA (POSTGRESQL)

See `docs/schema.sql` for the complete executable DDL covering `player_wallets`, `characters`, `guilds`, `game_items`, and `bridge_transactions`.

---

## 6. SECURITY, ANTI-CHEAT & COMPLIANCE INVARIANTS
1. **Soulbound vs. Mintable Separation:** Character XP, Level (1–80), Talent Points, and Soulbound (`is_soulbound = true`) raid/PvP rewards CANNOT be traded in-game or minted on-chain. Only `$GOLD` and non-soulbound gear/mounts/cosmetics (`is_soulbound = false`) can cross `BridgeVault.sol`.
2. **Item Duplication Quarantine:** Every bridgeable item carries a server-issued `item_uuid` inside Minecraft's `PersistentDataContainer` (PDC). `rpg-plugin` scans player inventories on login, trade, and bridge events; duplicate `item_uuid` instances trigger immediate item deletion and account freeze.
3. **EIP-1271 Smart Wallet Support:** `bridge-api` MUST verify wallet-linking signatures using `viem`'s `publicClient.verifyMessage()` (which natively supports both EOA ECDSA signatures and Coinbase Smart Wallet / Safe ERC-1271 contracts).
4. **Reorg & Finality Protection:** `Ponder` MUST wait for `>= 12` Base block confirmations (`~24 seconds`) before crediting on-chain `$GOLD` or NFT deposits to a character in-game.
5. **Mojang Commercial Usage Compliance:** Ensure all tokenized/NFT items and public server monetization structures comply with [Minecraft's Commercial Usage Guidelines](https://www.minecraft.net/en-us/usage-guidelines).

---

## 7. AGENT EXECUTION ROADMAP
1. **`shared/`:** Update Zod schemas and EIP-712 types to include `characterId`, `ERC20_GOLD`, `ERC721_GEAR`, and SIWE wallet-linking payloads.
2. **`contracts/`:** Build `GameGoldToken.sol` (ERC-20 + Permit), `GameGearNFT.sol` (ERC-721 + ERC-2981), and updated `BridgeVault.sol` with Foundry unit + invariant tests.
3. **`bridge-api/`:** Implement SIWE verification (EOA + ERC-1271), character gold/item atomic locking, AWS KMS / Turnkey EIP-712 signer, and Ponder Base event indexer.
4. **`rpg-plugin/`:** Build Kotlin Paper plugin modules: Character Creator GUI, Race/Class/Level 80 & Talent engine, Quest/Guild/PvP Honor queues, Secure `/trade` GUI, and `/bridge` PDC locking.
5. **`web-portal/`:** Build Next.js Armory (inspect Level 80 characters, gear, guilds), SIWE Wallet-Connect modal, and Base `$GOLD` / Gear NFT bridge UI.
