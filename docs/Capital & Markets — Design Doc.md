# Capital & Markets — Design Doc

Nov 30, 2026 · @Landon Buttars

## Overview & design pillars

Capital & Markets is a Factorio mod that replaces research with an economy: players sell goods for credits and spend credits on knowledge, recipes and resources. There is no forced ending; growth comes from choosing what to buy, what to make and where to sell.

**Design pillars**

- **EVE Online depth:** a real order book, escrow, fees, per-market standing, regional prices and player-built trading logic.
- **Offworld Trading Company balance:** readable equilibrium prices that move with every trade and drift back, plus market events.
- **Real trade-offs, not an endless tree:** money is scarce, every purchase competes with every other.
- **Natural specialization:** economies of scale and refining value-add make specializing efficient. Nothing is exclusive and players can switch freely.
- **Factorio-native:** backed-up belts signal saturated markets, and the circuit network drives trading.

**Core loop:** gather → sell at a terminal → buy knowledge, recipes or inputs → refine into higher-value goods → sell into deeper markets → expand to new markets and planets.

## Scope, compatibility & build phases

The mod targets Factorio 2.0 and works with or without Space Age, with Space Age features (planets, quality, recycling, spoilage) enabled only when present. It is built for personal play first, structured so it can be published later.

**Build order** (everything listed is in scope; phases keep each step testable):

1. **Vertical slice:** one starter trading post, a handful of items with fixed prices, a team wallet starting at zero, an optional starter loan, and buying one knowledge (Iron Ore Mining) and one recipe. Playtested for an evening before anything else.
2. **Risk spikes:** prove per-craft royalty charging in isolation, including performance at scale.
3. **Core economy:** wallets, credit-denominated prices, starter trading post, export/import/fluid terminals, junker, knowledge and recipe purchases, bundles.
4. **Markets:** hybrid pricing model, NPC simulation, player limit orders, escrow and fees, market events, quality-tier markets.
5. **Circuit network:** terminal read modes, circuit-placed orders, market combinator.
6. **Science & standing:** science exports, per-market standing, customer tiers.
7. **Contracts and banking:** contract board, credit score, credit line, term loans.
8. **Space Age:** per-planet markets, Global Exchange via orbital terminals, interplanetary contracts, recycling and scrap.

**Out of scope for now** (later, unless trivial): player shops, per-player wallets, rentable warehouses for temporary scaled processing.

**Parked:** futures and forward contracts, knowledge auctions, company stock and buyouts, shipment insurance, sabotage and black markets.

## Progression

Research, labs and the tech tree UI are removed; everything is bought with credits. Purchases come in two kinds.

| Kind | What it gates | Examples | Prerequisites |
| --- | --- | --- | --- |
| Knowledge | Extracting each resource and making each refined material | Iron Ore Mining, Crude Oil Extraction, Iron Smelting, Steel Making, Plastic, Vulcanus discovery, Recycling | None between knowledge items |
| Recipe | Building each assembled item | Gears, belts, inserters, burner drill, machines | Only that its inputs can be obtained, including by import |

- Owning one process does not grant another: Smelting iron does not allow Steel Making.
- An assembler specialist can own no smelting knowledge and import plates.
- Planet discovery and space platforms are purchasable knowledge in Space Age.

**Bundles** are discounts for players choosing to specialize:

- **Curated specialization packs,** such as Steel Mill or Oil Baron, for Nauvis and each planet.
- **Auto-generated bundles,** one per vanilla technology, behind a playtest toggle.

**Pricing of purchases:** each vanilla tech's science cost, converted at science pack equilibrium value at the time of purchase and scaled by a tuning multiplier. Recipes inside it are fractions of that total, so other mods' content is priced automatically.

**Starting conditions**

- Inventory: pistol and ammo. No credits, burner drill or furnace; players kickstart by chopping trees and mining stone by hand.
- Free recipes: wooden chest only.
- A starter trading post at spawn: hand-insert only, low prices and a high fee, so export terminals are worth building early.
- Only wood and stone are sellable at first. Coal and ore can be mined but not sold until their knowledge is bought.
- First purchases are priced at a few minutes of selling wood and stone.
- An optional starter loan is available from the start. It speeds things up but is never needed to progress.

**Resource gating:** everything can be mined, by hand or drill. Terminals refuse to sell a raw resource until the team owns its extraction knowledge. Blocking mining itself was dropped as too clunky for what it adds.

## Licensing & royalties

Any knowledge or recipe can be bought outright or licensed: licensing gives immediate access for a per-unit fee charged each time an item is crafted or a unit is extracted or refined. There are no "pay for the legal right to produce" licenses, slots or exclusive branches.

- **Rent-to-own:** 25% of royalties paid counts toward the buyout price (tunable).
- **Empty wallet:** royalties draw on the credit line; past the credit limit, licensed machines pause until the balance is restored.
- **Ownership follows the wallet:** a team wallet buys or licenses for the team.

## Markets

The default market is a hybrid: an Offworld-style equilibrium curve sets and refreshes NPC orders, and player limit orders sit on the same EVE-style order book. Pure order-book and pure curve models are selectable for playtesting.

**Prices**

- Base prices are auto-derived from the recipe graph: raw resource values, plus input costs, plus crafting time, times a value-add multiplier. Hand overrides are allowed.
- Prices are whole credits. The cheapest raw items start around 10 credits so percentage moves stay visible.
- Each unit sold pushes the price down a small percentage and each unit bought pushes it up; prices drift back toward equilibrium over time.

**Making scale and refining pay**

- Demand depth scales with refinement: raw ore saturates fast, while circuits and engines have deep, stable demand.
- Refined goods are worth more than their inputs (the value-add multiplier).
- Bulk import orders and bulk contracts get better prices.

**Order book**

- Limit orders: "sell at X or higher," "buy at Y or lower." Orders fill against NPC liquidity and other players.
- Escrow: buy orders lock their credits when placed. Sell orders hold their items in the terminal until filled.
- Every trade pays a broker fee and sales tax; higher standing in that market reduces both.

**NPC simulation:** each market has background NPC producers and consumers with production rates and price responses. They are numbers, not real factories, and they let prices recover after saturation.

**Market events:** random events shift supply or demand for a limited time, such as an iron shortage or a copper glut, announced on a news ticker. Frequency is a runtime setting.

**Quality (Space Age):** each quality tier of an item has its own market and demand curve. Higher tiers are thin, high-value markets.

**Local and global markets**

- **Hybrid (default):** each planet has a local market with its own prices and demand, plus one Global Exchange. Reaching the Global Exchange requires physically delivering goods to an orbital exchange terminal on a space platform.
- **Base game:** one Nauvis market; the Global Exchange is reached by rocket launch.
- **Toggles:** local-only and global-only modes for playtesting.
- The wallet is global; goods are not. Arbitrage means buying cheap locally, lifting to orbit and selling globally.

**Junker and scrap**

- **Base game:** the junker buys any item at its scrap value: what a recycler would return (25% of ingredients) at junker rates. Raw resources get a flat small fraction of base price.
- **Space Age:** the junker buys only the `scrap` item. Recycling is a purchasable knowledge; to get value from unwanted goods, players recycle them and sell the outputs. Scrap is also a tradeable commodity, cheap on Fulgora.

## Science, standing & customer tiers

Science packs have no use in the player's factory; they are exported to earn standing, which unlocks markets and wealthier customers.

- Delivering science to a market raises your standing there. Standing is per market and slowly decays without continued deliveries.
- Higher science colors give more standing, and some tiers require specific colors.
- Standing reduces broker fees and sales tax in that market.
- Standing unlocks new markets: the Global Exchange and, after landing, higher tiers on each planet.

| Customer tier | Buyers | Prices | Demand |
| --- | --- | --- | --- |
| Tier 1 | Commodity | Low | Shallow, saturates fast |
| Tier 2 | Industrial | Higher | Deeper; larger contracts |
| Tier 3 | Luxury | Premium | Deep, stable; biggest contracts |

Science is also sold for credits. With Space Age, spoilage-prone science pays a freshness premium.

## Terminals, logistics & circuit network

Goods move physically through terminals; orders can be placed and watched from anywhere through a hotkey GUI.

**Terminals** (no tiered upgrades)

- **Export terminal:** fed by inserters or belts; holds items for open sell orders until they fill. Items with no order sell at market while the price is at or above the terminal's minimum price (default about half of equilibrium) and wait below it. A backed-up terminal stops inserters, so a saturated market shows on your belts.
- **Import terminal:** outputs purchases into your logistics after a delivery delay that grows with order size.
- **Fluid terminal:** trades fluids by pipe.
- **Experimental, off by default:** bulk terminal (low fees, slow, large batches), express terminal (high fees, near-instant), contract dock (contracts only, no fee).

**Circuit reads** (selectable modes, so wires aren't flooded)

- Best buy and best sell price per item in this market.
- Market saturation per item.
- Wallet balance, credit available, standing in this market, open order quantities.

**Circuit orders:** set a terminal to circuit-controlled. An item signal's value is its limit price: positive means sell at that price or higher, negative means buy at that price or lower. A separate signal caps quantity. Orders update when signals change, with a cooldown to prevent spamming.

**Market combinator:** a cheap entity that reads market data for any market where you have standing, without a terminal, for trading floors and dashboards.

## Contracts

An NPC contract board offers above-market pay for committed delivery, giving scale an outlet that doesn't crash prices.

| Type | Task | Notes |
| --- | --- | --- |
| Supply | Deliver X of an item to a market by a deadline | Core early-game contract |
| Interplanetary delivery | Move X from planet A to planet B | Space Age |
| Bulk purchase | Large volume at a fixed premium price | Higher tiers offer bigger ones |

Accepting a contract posts a deposit as collateral. Failing it forfeits the deposit and lowers your credit score.

## Banking & credit

A full bank is in scope: a credit score drives a revolving credit line and term loans, and nothing is ever seized.

- **Credit score:** built from repayment history, net worth (assets, inventory value, knowledge owned) and contract reliability. It sets credit limits and interest rates.
- **Credit line:** revolving, with interest; also covers royalties when the wallet is empty.
- **Term loans:** lump-sum credits repaid in installments over a fixed time.
- **Starter loan:** one fixed-term loan available from game start, before a credit score exists. Optional; the game never requires it.
- **Over the limit:** purchases are blocked and licensed production pauses.
- **Missed payments:** a percentage of sales is garnished until current, and the credit score drops. Repeated defaults freeze new purchases.

## Multiplayer, wallets & currency

Wallets belong to teams (Factorio forces), and multiple teams can compete in the same markets and order books.

- **Currency:** credits, whole numbers only.
- **Representation:** an abstract balance by default; physical coin items available as a playtest option.
- **Team spending roles:** an owner and admins set per-player spending limits; loans and purchases above a threshold need owner approval. Members default to trusted.
- **Later:** per-player wallets and player shops, built on the same order book.
- **Enemies:** biters stay on. Weapons, turrets and walls are purchasable recipes, and military goods are a tradeable category with steady demand.

## Settings & playtest toggles

Structural options are startup settings, recorded when a game is created; if they change on a later load, the mod keeps the recorded values where it can and warns players. Tuning numbers are runtime settings an admin can change mid-game.

| Setting | Type | Options | Default |
| --- | --- | --- | --- |
| Pricing model | Startup | Hybrid, order book only, curve only | Hybrid |
| Market structure | Startup | Hybrid local + global, local only, global only | Hybrid |
| Currency | Startup | Abstract balance, physical coins | Abstract |
| Auto-generated bundles | Startup | On, off | Off |
| Experimental terminal types | Startup | On, off | Off |
| Price and value-add multipliers | Runtime | Numbers | Tuned in playtest |
| Saturation and recovery speed | Runtime | Numbers | Tuned in playtest |
| Fees, tax and interest rates | Runtime | Numbers | Tuned in playtest |
| Royalty-to-buyout credit | Runtime | Percent | 25% |
| Market event frequency | Runtime | Number | Tuned in playtest |
| Standing decay rate | Runtime | Number | Tuned in playtest |

## Development approach & technical risks

An AI coding agent writes most of the mod; you playtest at the end of every phase, because balance and fun can only be judged by playing.

**Workflow**

1. The agent builds one phase against the official Factorio 2.0 API docs, not 1.1-era examples.
2. It loads the mod on a Factorio headless server to catch startup and runtime errors itself (Space Age support on headless to be confirmed).
3. You play the phase, then report bugs, balance notes and screenshots.
4. Findings are folded into the doc before the next phase starts.

**Agent rules:** keep all game logic deterministic for multiplayer, store state in `storage` (the 2.0 replacement for `global`), and treat type-check warnings from the Modding Toolkit as errors.

| Risk | Why it's hard | Plan | Fallback |
| --- | --- | --- | --- |
| Per-craft royalties | No event when an assembler finishes an item | Spike: poll machine output counters on a throttled schedule | Charge royalties per batch or on a timer |
| Market simulation cost | Items × quality tiers × planets updated live | Throttle updates, spread work across ticks, budget per tick | Fewer simulated items; update untraded markets rarely |
| Factorio 2.0 API drift | Most online examples are 1.1 | Official docs, type checking, headless error loop | Manual fix from your error reports |

## Open questions & implementation notes

All design decisions are settled; what remains is detail work to resolve while building.

- [ ] Exact price derivation formula and value-add multiplier per refinement step
- [ ] Customer tier thresholds and standing amounts per science color
- [ ] Market GUI layout: order book view, price history charts, order management
- [ ] Contract generation rules, deposit sizes and deadlines
- [ ] Credit score formula, credit limits and loan terms
- [ ] Market tick rate and simulation performance budget (keep UPS impact low)
- [ ] Delivery delay curve for import terminals
- [ ] Starter loan size and terms, and first purchase prices
- [ ] Whether extraction knowledge should also gate refining self-mined ore (with sale gating, a team owning Iron Smelting but not Iron Ore Mining can mine and smelt its own ore)

**Development setup:** VS Code with the Factorio Modding Toolkit extension for Lua type checking against the Factorio API and in-game debugging. Claude drafts the mod; you test in-game and report back.
