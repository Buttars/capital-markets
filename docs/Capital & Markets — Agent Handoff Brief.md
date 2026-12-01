# Capital & Markets — Agent Handoff Brief

Nov 30, 2026 · @Landon Buttars

This brief gives a coding agent the context behind the Capital & Markets Factorio mod: read it before the design doc and implementation spec.

## Start here

Capital & Markets is a Factorio 2.0 mod (base game and Space Age) that replaces research with an economy: players sell goods for credits and buy knowledge, recipes and resources, inspired by EVE Online's market depth and Offworld Trading Company's balance. The design was settled in a long structured interview with the user; nothing has been built yet.

| Document | What it is | How to use it |
| --- | --- | --- |
| This brief | Context, preferences, reasoning, rejected ideas | Read first; it explains why |
| Design doc | The agreed design, in prose | Source of truth for intent and scope |
| Implementation spec | Numbered requirements (MUST/SHOULD/MAY) and per-phase acceptance criteria | Build and test against it; cite requirement IDs in commits and questions |

If the spec and design doc disagree, the design doc wins and the conflict should be raised with the user. Anything marked *(Spec assumption)* in the spec was not decided by the user and needs confirmation.

## About the user and how to work with them

The user is a software engineer who hasn't written Lua in a while and has never written a Factorio mod; they expect to rely heavily on AI to write the code.

- **Roles:** the agent drafts code; the user playtests in-game and reports bugs, balance notes and screenshots.
- **Explain Factorio specifics, not programming basics.** Explain modding concepts (data vs control stage, `storage`, determinism); don't explain general software engineering.
- **Prefers options to fixed decisions when unsure.** Many design choices became playtest toggles; when a new design question has no clear answer, propose a setting rather than picking silently.
- **Ambitious scope, phased delivery.** Everything through Space Age is in scope, but each phase must be playable and tested before the next.
- **Values realism.** Specialization should emerge from economic forces (scale, value-add, logistics), not from rules or restrictions.
- **Interactions live on entities and items.** Prefer panels attached to an entity's own window, flying text and item-based mechanics over permanent HUD elements.
- **Decides quickly and expects recommendations.** When asking a question, give a recommended answer so a short "yes" can accept it.
- **Unanswered questions defaulted to the recommendation.** That convention applied during design; confirm anything new that isn't trivial.

## Key decisions and the reasoning behind them

| Decision | Why |
| --- | --- |
| Support Space Age from the start, and the base game | User sees only upside in planets, quality and recycling as economic features; base-game support keeps the audience wide |
| Research removed; knowledge and recipes are bought | Core premise: money and trade-offs replace an endless research stream |
| Every refined material needs its own knowledge | Owning smelting shouldn't grant steel; each step is a real investment |
| Assembled items are individually bought recipes, no prerequisites | Lets players specialize as assemblers who import materials |
| Bundles are discounts only (curated packs; auto-generated behind a toggle) | Reward specializing without forcing paths |
| Buy outright or license with a per-unit royalty; 25% counts toward buyout | Flexible access; "rent-to-own" means licensing isn't wasted money |
| Hybrid pricing: Offworld-style curve feeds NPC orders on an EVE-style order book | Readable and tunable, with depth and a path to player shops |
| Demand depth and value-add scale with refinement | Resolves the tension between saturation and economies of scale |
| Science has no in-factory use; it earns per-market standing | Standing unlocks markets and wealthier customer tiers; user's own idea, replacing a secondary currency |
| Local planet markets plus a Global Exchange reached physically via orbit | Makes arbitrage and shipping a real business instead of instant |
| Whole-number credits, cheapest raw items near 10 | User finds decimals add digits without meaning; 10 keeps price moves visible |
| Full bank: credit score, credit line, term loans; garnishment, never seizure | User wanted depth; seizure feels punitive and is messy to implement |
| Deep circuit network integration | User called it "next level"; Factorio-native way to get EVE-like trading depth |
| Junker: buys anything at scrap value in base game; only `scrap` in Space Age | Space Age recycling is a capability to work toward, not something to bypass |
| Gate selling raw resources, not mining them | Blocking mining is clunky to implement and adds little; sale gating keeps knowledge meaningful |
| Start with no credits; optional starter loan | Players kickstart by chopping and mining by hand; a loan can speed this up but is never required |
| Export terminals sell at market above a per-terminal minimum price | Always-sell would mean belts never back up, losing the saturation signal |
| No forced ending; rocket is optional | Open-ended economy; the rocket opens high-value export rather than ending the game |

## Rejected ideas: do not re-propose

The user considered and turned these down. Raise them again only if the user brings them up.

| Rejected | User's reason or preference |
| --- | --- |
| Exclusive specialization branches (choosing one locks another) | Players must be able to switch freely |
| License slots or capacity limits | Unnecessary; specialization should come from economics |
| Recurring upkeep on owned licenses | Replaced by per-unit royalties on licensed items only |
| "Pay for the legal right to produce" licenses or mining rights | Gates are framed as buying knowledge of a process, not permission |
| Prerequisite chains between recipes | One-off recipes are buyable anytime; only process knowledge gates capabilities |
| Insight (a secondary currency from science) | Replaced by the user's idea: science earns standing and market access |
| Generic floor buyer that accepts anything | Use Factorio's scrap concept instead (the junker) |
| Tiered terminal upgrades ("more, better") | Shallow; experimental terminal types with trade-offs are behind an off-by-default setting instead |
| Cents / decimal prices | Adds digits without meaningful difference |
| Blocking mining of resources without knowledge | Clunky; replaced by sale gating |
| A starting credit balance | Players should earn their first credits by hand |
| Building the base game first and Space Age later | User sees only upside in Space Age; support both from day one |

## Technical context and gotchas

Target Factorio 2.0 only; most modding examples online are for 1.1 and will be wrong.

- **Use the official 2.0 API docs** at lua-api.factorio.com as the reference, not memory or old forum posts. Persistent state lives in `storage` (2.0), not `global` (1.1).
- **Tooling:** VS Code with the Factorio Modding Toolkit extension for type checking and debugging. Treat its warnings as errors.
- **Determinism:** multiplayer runs the same script on every client; no wall-clock time, no per-client data affecting game state, randomness only from Factorio's deterministic sources.
- **Headless testing:** if available, load the mod on a Factorio headless server to catch startup and runtime errors before handing off. Whether Space Age content works on headless needs checking.
- **Space Age as optional dependency:** gate planet, quality, recycling and spoilage code on the content being present.

**Known hard problems** (prove in phase 2 before building around them):

| Problem | Why it's hard | Candidate approach | Fallback |
| --- | --- | --- | --- |
| Per-craft royalties | No craft-completed event | Throttled polling of machine output counters | Charge per batch or timer |
| Market simulation cost | Items × quality × planets | Fixed interval, work spread across ticks | Simulate untraded items rarely |

## Open items and first task

The first task is phase 1, the vertical slice; balance numbers are placeholders until playtesting.

**Open items**

- [ ] Phase 2 risk spike must produce a written decision for royalties (LIC-02).
- [ ] Decide with the user whether extraction knowledge should also gate refining self-mined ore; under sale gating, Iron Smelting without Iron Ore Mining lets a team smelt ore it mined.
- [ ] Exact formulas still to define: price derivation, customer tier thresholds, credit score, contract generation, delivery delay, starter loan terms.
- [ ] Out of scope until later: player shops, per-player wallets, rentable warehouses. Parked: futures, auctions, stock and buyouts, insurance, sabotage.

**First task: phase 1 vertical slice**

1. Set up the mod skeleton (`info.json`, `data.lua`, `control.lua`, settings) with Space Age as an optional dependency.
2. Disable research and all recipes except `wooden-chest`; replace the starting inventory with pistol and ammo.
3. Add the starter trading post, a team wallet in `storage` starting at 0, fixed prices for a few raw items, and sale gating for raw resources.
4. Add a minimal catalog GUI to buy Iron Ore Mining and the burner drill recipe, and to take the optional starter loan.
5. Hand off to the user to play, with a short list of what to try and what feedback is wanted.

The slice passes when the phase 1 checks in the spec hold in single-player and two-player multiplayer.
