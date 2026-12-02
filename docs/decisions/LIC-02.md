# LIC-02: charging royalties per unit produced

Dec 2, 2026 · Phase 2 risk spike

## Decision

Charge royalties by **polling each crafting machine's `LuaEntity::products_finished` counter**, once a second per machine, with the work spread evenly across 60 ticks. Factorio has no craft-completed event, and the counter gives an exact count without per-tick work.

- **What's tracked:** every assembling machine, furnace and rocket silo is registered when built (and found by a scan when the mod is updated). Polling reads the counter even for machines without a license, so that licensing a recipe later never charges for crafts made before it.
- **What's charged:** each new craft of a licensed recipe owes `cm-royalty-rate` (10%) of the normal (base) value of the recipe's products. Whole credits are paid at each poll and the fraction carries over, so frequent polling doesn't round every payment up.
- **LIC-04, pausing:** a machine whose royalty can't be paid is paused with `disabled_by_script` and shows a red "Royalty unpaid" status. Its debt is kept and paid when money arrives, and then it resumes.
- **Hand crafting:** charged when the craft is queued (`on_pre_player_crafted_item`). A craft the team can't pay for is cancelled.
- **Extraction knowledge:** a licensed resource pays its royalty per unit sold, taken from the sale.
- **LIC-03 and LIC-05:** `cm-royalty-buyout-credit` (25%) of royalties paid comes off the buyout price. Buying out ends royalties.

## Evidence

Headless test `tests/cm-royalty` ran 200 licensed stone furnaces (iron smelting) and a licensed copper cable assembler, in both the base game and Space Age.

| Check | Result |
|---|---|
| Royalties match production | 600 plates made, 1,600 credits paid against about 1,605 expected; the gap is the unpaid fractions carried forward |
| What `products_finished` counts | Crafts, not products: 9 for an assembler holding 18 cables. Royalties are therefore charged per craft, valued at the craft's full output |
| Pausing on unpaid royalties | With the balance at 0, all 200 furnaces paused and stopped crafting |
| Resuming | After the balance was restored, none stayed paused and crafting continued |
| Polling cost | One full second of polling (all 60 slices) for 201 machines took 0.55–0.72 ms in total, which is about 0.01 ms per tick |

At that rate, 10,000 crafting machines would cost roughly 0.5 ms per tick, within PERF-01's 1 ms budget. That figure is linear extrapolation and hasn't been measured.

## Known limits

- **Production comes slightly before payment.** A machine pauses at the first poll after a craft it can't pay for, so it can be about a second ahead of its payments. The debt isn't forgiven; it's paid on resume.
- **A paused machine has just finished a craft,** so it restarts from near zero progress.
- **Productivity bonus output isn't charged,** because `products_finished` counts crafts. That reads as fair (productivity is the player's own investment), but it's a choice worth confirming.
- **Hand crafting hasn't been tested.** Headless runs have no players, so cancelling an unaffordable queued craft needs a playtest.
- **Quality is ignored:** royalties use the normal-quality value.

## Rejected alternatives

- **Watching `crafting_progress` every tick:** catches every craft, but costs per machine per tick, which is 60 times the work of polling.
- **Charging per batch or on a timer (the brief's fallback):** not needed, since polling is exact and cheap.
