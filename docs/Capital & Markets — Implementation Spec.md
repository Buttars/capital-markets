# Capital & Markets — Implementation Spec

Nov 30, 2026 · @Landon Buttars

## Purpose & conventions

This spec turns the Capital & Markets design doc into testable requirements for building the mod. The design doc explains why; this spec says what the mod must do.

- **MUST** = required for the phase to pass. **SHOULD** = expected unless a documented reason prevents it. **MAY** = optional.
- Requirement IDs use an area prefix and number: `PROG-01`, `MKT-03`. IDs are stable; removed requirements are struck, not renumbered.
- Internal names use the prefix `cm-` (for prototypes and settings) and `cm_` (for Lua identifiers).
- All money values are integer **credits**.
- "Team" means a Factorio force. "Market" means one planet's local market or the Global Exchange.
- Tunable numbers marked *(tunable)* are runtime settings; their starting values are placeholders for playtesting.

## Compatibility & settings

- **COMP-01** The mod MUST run on Factorio 2.0 with only the base game enabled.
- **COMP-02** The mod MUST run with Space Age enabled, declared as an optional dependency.
- **COMP-03** Planet, quality, recycling, scrap and spoilage features MUST activate only when the content they depend on is present.
- **COMP-04** Items and technologies added by other mods SHOULD receive auto-derived prices without code changes.
- **COMP-05** Startup settings MUST be recorded in `storage` at `on_init`. If they differ on a later load, control-stage logic MUST keep using the recorded values where possible, and all players MUST be warned.

Startup settings are recorded per save (COMP-05); runtime-global settings are changeable by an admin mid-game.

| Internal name | Kind | Values | Default |
| --- | --- | --- | --- |
| `cm-pricing-model` | Startup | `hybrid`, `order-book`, `curve` | `hybrid` |
| `cm-market-structure` | Startup | `hybrid`, `local-only`, `global-only` | `hybrid` |
| `cm-currency` | Startup | `abstract`, `coins` | `abstract` |
| `cm-auto-bundles` | Startup | Boolean | false |
| `cm-experimental-terminals` | Startup | Boolean | false |
| `cm-price-multiplier` | Runtime | Number | 1.0 |
| `cm-value-add-multiplier` | Runtime | Number | Tuned in playtest |
| `cm-saturation-rate` | Runtime | Percent per unit | Tuned in playtest |
| `cm-recovery-rate` | Runtime | Percent per minute | Tuned in playtest |
| `cm-broker-fee` | Runtime | Percent | Tuned in playtest |
| `cm-sales-tax` | Runtime | Percent | Tuned in playtest |
| `cm-base-interest` | Runtime | Percent per hour | Tuned in playtest |
| `cm-royalty-buyout-credit` | Runtime | Percent | 25 |
| `cm-event-frequency` | Runtime | Events per hour | Tuned in playtest |
| `cm-standing-decay` | Runtime | Percent per hour | Tuned in playtest |
| `cm-starting-balance` | Runtime | Credits | 0 |
| `cm-starter-fee` | Runtime | Percent | 20 |
| `cm-starter-loan` | Runtime | Credits | Tuned in playtest |

## Data model

All persistent state lives in `storage` and MUST survive save/load. Wallets are keyed so per-player wallets can be added later without migration of other tables.

```lua
storage.cm = {
  wallets = {          -- [wallet_id] ("force:<name>" now, "player:<index>" later)
    balance, credit_used, credit_score,
    owned = { knowledge = {[name]=true}, recipes = {[name]=true} },
    licensed = { [name] = { royalty_paid } },
    standing = { [market_id] = value },
    loans = { [loan_id] = { principal, rate, installment, next_due_tick, missed } },
    roles = { [player_index] = { role, spend_limit } },
  },
  markets = {          -- [market_id] ("nauvis", "vulcanus", "global")
    items = {          -- [item_key] = "<item>|<quality>"
      equilibrium, price, saturation,
      npc = { supply_rate, demand_rate },
      history = { ring buffer of {tick, price} },
    },
    customer_tiers = { [tier] = { min_standing, price_mult, depth_mult } },
  },
  orders = {           -- [order_id]
    wallet_id, market_id, item_key, side, limit_price,
    quantity, filled, escrow, source_entity, created_tick,
  },
  contracts = { [contract_id] = { type, market_id, item_key, quantity,
               delivered, reward, deposit, deadline_tick, taker } },
  terminals = { [unit_number] = { kind, wallet_id, market_id, circuit_mode, min_price, cooldown_until } },
  events = { active = {...}, next_tick },
  prices = { base = { [item_name] = credits }, scrap = { [item_name] = credits } },
  tech_costs = { [tech_name] = { [science_pack] = count } },
  startup_settings = { [setting_name] = value },
}
```

- **DATA-01** Base and scrap prices and technology science costs (as pack counts) MUST be computed once at `on_init` / `on_configuration_changed` and cached. Knowledge credit prices are not cached (see PROG-05).
- **DATA-02** Order, contract and loan IDs MUST be monotonically increasing integers stored in `storage`.
- **DATA-03** Game state MUST NOT live in file-level Lua locals; local caches are allowed only if rebuilt deterministically in `on_load`.

## Prototypes

| Internal name | Type | Purpose | Phase |
| --- | --- | --- | --- |
| `cm-starter-post` | Entity | Hand-insert sell point at spawn; low prices, high fee; not minable or craftable | Slice |
| `cm-export-terminal` | Entity + item | Accepts items from inserters; holds items for sell orders | Core |
| `cm-import-terminal` | Entity + item | Outputs purchased items after a delivery delay | Core |
| `cm-fluid-terminal` | Entity + item | Buys and sells fluids by pipe | Core |
| `cm-junker` | Entity + item | Scrap buyer (see MKT-14, MKT-15) | Core |
| `cm-market-combinator` | Entity + item | Outputs market data signals without a terminal | Circuits |
| `cm-orbital-exchange` | Entity + item | Space platform terminal for the Global Exchange (Space Age) | Space Age |
| `cm-bulk-terminal`, `cm-express-terminal`, `cm-contract-dock` | Entity + item | Experimental terminals, only with `cm-experimental-terminals` | Later |
| `cm-coin` | Item | Physical currency, only with `cm-currency = coins` | Core |
| `cm-knowledge-<name>` | Hidden technology | Represents purchasable knowledge so vanilla unlock effects can be reused | Slice |

- **PROTO-01** Labs MUST be removed from crafting and the research UI MUST be unusable; all technologies are hidden and unlocked only by purchase.
- **PROTO-02** Science pack recipes MUST remain craftable once purchased, with no in-factory use.
- **PROTO-03** Every recipe except `wooden-chest` MUST start disabled.
- **PROTO-04** The freeplay starting inventory MUST be replaced with a pistol and ammo, and the crash-site items MUST be removed. The team wallet MUST start at `cm-starting-balance` (default 0).
- **PROTO-05** Terminal sprites MAY reuse vanilla graphics with a tint until custom art exists.

## Progression & licensing

**Knowledge and recipes**

- **PROG-01** Knowledge items MUST exist for each extractable resource and each refined material (anything made in a furnace, refinery, chemical plant or other processing machine), plus planet discovery, space platforms and Recycling.
- **PROG-02** Owning one knowledge MUST NOT grant any other; e.g. Iron Smelting does not enable the steel recipe.
- **PROG-03** Recipes for assembled items MUST be purchasable individually with no prerequisite.
- **PROG-04** Buying knowledge or a recipe MUST enable the corresponding recipes for the owning team immediately.
- **PROG-05** Knowledge price MUST be derived from the matching vanilla technology's cached science cost (DATA-01) × each pack's equilibrium price at purchase time × `cm-price-multiplier`. Spot prices MUST NOT be used, so dumping science can't make knowledge cheap. Recipe prices MUST be fractions of their technology's total.
- **PROG-06** Curated specialization bundles MUST be defined in a data file, with a discount percent per bundle.
- **PROG-07** With `cm-auto-bundles` on, each vanilla technology MUST also be offered as a bundle of its unlocks at a discount.
- **PROG-08** Bundle price MUST be computed from only the unowned items it contains.

**Resource gating**

- ~~**PROG-09** Mining gating.~~ Removed: blocking mining was dropped as too clunky.
- **PROG-10** Mining MUST be allowed for every resource; terminals MUST refuse to sell a raw resource the team lacks extraction knowledge for.
- **PROG-11** At game start only wood and stone MUST be sellable.

**Licensing**

- **LIC-01** Any knowledge or recipe MUST be licensable instead of bought, enabling it immediately.
- **LIC-02** A royalty MUST be charged per unit produced with a licensed recipe or process. Approach is decided by risk spike 2.
- **LIC-03** `cm-royalty-buyout-credit` percent of royalties paid MUST reduce the buyout price.
- **LIC-04** When balance plus available credit cannot cover a royalty, machines using that license MUST pause until it can.
- **LIC-05** Buying a licensed item outright MUST end its royalties.

## Markets

**Pricing**

- **MKT-01** Base prices MUST be auto-derived from the recipe graph: raw value + input costs + crafting time cost, × `cm-value-add-multiplier` per processing step. A data-file override table MUST take precedence.
- **MKT-02** The cheapest raw items (wood, stone) SHOULD have base prices near 10 credits; all prices MUST be whole numbers.
- **MKT-03** Under `curve` and `hybrid`, each unit sold MUST lower the price by `cm-saturation-rate` and each unit bought MUST raise it; prices MUST drift toward equilibrium at `cm-recovery-rate`.
- **MKT-04** Demand depth (how fast saturation occurs) MUST scale with refinement level: raw items saturate fastest.
- **MKT-05** With quality present, each quality tier of an item MUST be a separate market entry with its own equilibrium and depth.

**Order book**

- **MKT-06** Players MUST be able to place limit sell and buy orders on any market they can access.
- **MKT-07** Buy orders MUST move `limit_price × quantity` from balance into escrow when placed and return the unfilled remainder on cancel.
- **MKT-08** Under `hybrid`, the curve price MUST be represented as NPC orders on the same book, refreshed on each market update; player orders MAY undercut them.
- **MKT-09** Under `order-book`, prices MUST come only from resting orders, with NPCs placing orders per the simulation.
- **MKT-10** Matching MUST be price-then-time priority and deterministic.
- **MKT-11** Every fill MUST charge `cm-broker-fee` and `cm-sales-tax`, reduced by the payer's standing in that market.

**Simulation and events**

- **MKT-12** Each market MUST simulate NPC supply and demand per item as rates, with no physical entities.
- **MKT-13** Market events MUST temporarily change an item's demand or supply in one market, at `cm-event-frequency`, and MUST be announced to all players.

**Junker**

- **MKT-14** Without Space Age, the junker MUST accept any item and pay its scrap value: the market value of 25% of its ingredients at junker rates, or a flat fraction of base price for raw resources.
- **MKT-15** With Space Age, the junker MUST accept only the `scrap` item, and `scrap` MUST be tradeable on markets.

**Market structure**

- **MKT-16** Under `hybrid` structure, each planet MUST have a local market, and the Global Exchange MUST be reachable only through `cm-orbital-exchange` (Space Age) or rocket launch (base game).
- **MKT-17** `local-only` and `global-only` structures MUST disable the other market type.

## Terminals & circuit network

**Terminals**

- **TERM-01** A terminal MUST belong to the placing player's team wallet and to the market of the surface it is on.
- **TERM-02** The export terminal MUST hold items in its inventory until a sell order fills; when full, it MUST stop accepting items so inserters back up.
- **TERM-03** Each export terminal MUST have a minimum price per item, defaulting to 50% of equilibrium *(tunable)*. Items with no order MUST sell at market while the price is at or above the minimum and wait in the terminal below it. A minimum of 0 always sells; a hold mode MUST sell only to explicit orders.
- **TERM-04** The import terminal MUST deliver filled buy orders into its inventory after a delay that grows with order size *(tunable)*.
- **TERM-05** The fluid terminal MUST trade fluids through its pipe connections under the same rules.
- **TERM-06** The starter post MUST accept hand insertion only and apply `cm-starter-fee`.
- **TERM-07** Orders MUST be placeable and cancellable from a hotkey GUI anywhere; items still move only through terminals.

**Circuit reads** (one selectable mode per terminal or combinator)

| Mode | Signals out |
| --- | --- |
| Prices | Per item: best bid and best ask (two channels selectable) |
| Saturation | Per item: saturation as 0–100 |
| Account | Balance, available credit, standing in this market (virtual signals) |
| Orders | Per item: open quantity on this terminal's orders |

**Circuit orders**

- **CIRC-01** A terminal in circuit-order mode MUST treat each input item signal as an order: positive value = sell at that limit price or higher; negative = buy at that price or lower.
- **CIRC-02** A dedicated virtual signal MUST cap order quantity per item.
- **CIRC-03** Orders MUST update only when signals change and no sooner than a cooldown *(tunable)* after the last update.
- **CIRC-04** The market combinator MUST output the read modes for any market where its team has standing, without moving goods.
- **CIRC-05** Circuit reads SHOULD refresh on the market update cycle, not every tick.

## Science, standing, contracts & banking

**Science and standing**

- **SCI-01** Science packs sold at a terminal MUST pay credits and add standing in that market, with more standing per higher color *(tunable)*.
- **SCI-02** Standing MUST be stored per wallet per market and decay at `cm-standing-decay`.
- **SCI-03** Each market MUST define three customer tiers with standing thresholds; higher tiers MUST raise price and demand depth for that wallet's sales.
- **SCI-04** Tiers MAY require deliveries of specific science colors.
- **SCI-05** Access to the Global Exchange MUST require a standing threshold *(tunable)*.
- **SCI-06** With Space Age, spoilable science SHOULD sell at a premium scaled by freshness.

**Contracts**

- **CON-01** Each market MUST post NPC contracts of types supply, bulk purchase and (Space Age) interplanetary delivery.
- **CON-02** Taking a contract MUST move a deposit into escrow; completing it MUST return the deposit and pay the reward.
- **CON-03** Deliveries MUST count only items delivered through a terminal on the contract's destination market.
- **CON-04** Missing a deadline MUST forfeit the deposit and lower the credit score.
- **CON-05** Higher customer tiers SHOULD unlock larger contracts.

**Banking**

- **BANK-01** Each wallet MUST have a credit score derived from repayment history, net worth and contract reliability.
- **BANK-02** Credit limit and interest rate MUST be functions of credit score, using `cm-base-interest`.
- **BANK-03** Spending beyond balance MUST draw on the credit line, accruing interest.
- **BANK-04** Term loans MUST pay out a lump sum and collect fixed installments on schedule.
- **BANK-05** A missed installment MUST garnish a percentage of sales *(tunable)* until current and lower the credit score.
- **BANK-06** Over the credit limit, purchases MUST be blocked and licensed machines MUST pause (see LIC-04). Repeated defaults MUST freeze new purchases.
- **BANK-07** The mod MUST NOT seize or destroy player entities or items for debt.
- **BANK-08** From game start, each wallet MUST be offered one starter loan of `cm-starter-loan` with fixed installments, available before credit scores exist. It MUST be optional: all phase 1 checks MUST be achievable without it. Missed installments follow BANK-05 (phase 1 MAY use a flat garnish rate).

## Multiplayer, GUI, performance & determinism

**Multiplayer**

- **MP-01** Each force MUST have its own wallet; multiple forces MUST share the same markets and order books.
- **MP-02** Team roles MUST support owner, admin and member, with per-player spend limits set by owner or admin.
- **MP-03** Loans and purchases above a threshold *(tunable)* MUST require owner approval.
- **MP-04** New members MUST default to trusted (no spend limit).
- **MP-05** Physical coins, when enabled, MUST convert to and from wallet balance only at terminals.

**GUI**

- **GUI-01** A hotkey MUST open a market window with tabs: Market (prices, history chart, order book), Orders, Catalog (knowledge, recipes, bundles), Contracts, Bank.
- **GUI-02** The Catalog MUST show buy price, license royalty and owned/licensed state for every entry.
- **GUI-03** Balance and available credit MUST be shown where the player trades: terminal panels and the market window. The mod MUST NOT add permanent on-screen elements; interactions SHOULD happen on entities and items.
- **GUI-04** Market events MUST appear in a news ticker and in chat.

**Performance and determinism**

- **PERF-01** Market updates MUST run on a fixed interval *(tunable)* and spread work across ticks so no single tick exceeds a budget (target: under 1 ms with 2,000 market entries).
- **PERF-02** Royalty polling MUST be throttled and batched.
- **PERF-03** Randomness MUST come from Factorio's deterministic random sources; wall-clock time MUST NOT be used.
- **PERF-04** Game state changes MUST NOT depend on per-client data such as a player's local GUI state or per-user settings.

## Phase acceptance criteria

Each phase passes when its checks hold in a fresh save and a loaded save, in single-player and a two-player multiplayer session, with no desyncs or script errors.

**1. Vertical slice**

- [ ] New game: inventory is pistol and ammo; balance is 0; only wooden chest is craftable; all resources can be mined but only wood and stone can be sold.
- [ ] Wood and stone sold at the starter post increase the team balance by the posted price minus fee.
- [ ] Iron ore is refused at the starter post until the team buys Iron Ore Mining, then accepted.
- [ ] Buying the burner drill recipe enables it for the whole team only.
- [ ] Iron Ore Mining and the burner drill can be bought from wood and stone sales alone, without the starter loan.
- [ ] The starter loan pays out, collects installments and garnishes sales on a missed one; it can be taken only once.

**2. Risk spikes**

- [ ] Royalties charge correctly per item for 200 licensed assemblers, with per-tick cost within the PERF-01 budget.
- [ ] A written decision records the chosen approach for LIC-02.

**3. Core economy**

- [ ] Export, import, fluid terminals and junker meet TERM-01 to TERM-06 and MKT-14.
- [ ] Every vanilla item has a derived base price; overrides apply.
- [ ] Licensing, rent-to-own and pause-on-empty behave per LIC-01 to LIC-05.
- [ ] Curated bundles price only unowned contents.

**4. Markets**

- [ ] Selling 1,000 iron ore visibly drops its price, which recovers over time.
- [ ] Escrow, fees, matching priority and all three pricing models pass MKT-03 to MKT-11.
- [ ] Events fire, announce and expire.

**5. Circuit network**

- [ ] A combinator circuit sells plates only above a threshold price and stops when it drops.
- [ ] All read modes output correct values; cooldown is enforced.

**6. Science & standing**

- [ ] Delivering science raises standing, which decays; tier thresholds change sale prices and unlock the Global Exchange.

**7. Contracts & banking**

- [ ] A contract completes, pays and returns its deposit; a missed one forfeits it and lowers credit score.
- [ ] A term loan pays out, collects installments and garnishes on a missed payment; nothing is seized.

**8. Space Age**

- [ ] Each planet has its own market; goods sold through the orbital exchange reach the Global Exchange.
- [ ] Quality tiers trade as separate markets; recycling is purchasable and the junker accepts only scrap.
- [ ] The mod still passes phases 1–7 with Space Age disabled.
