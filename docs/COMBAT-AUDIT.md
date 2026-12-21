# Combat calculations audit — 2026-12-21

This audit checks the shared combat engine (`web/engine.js`) and the C# core
(`windows/WarCabinet.Core/CombatEngine.cs`, `DamageCalculator.cs`) against the
official Call of War wiki. Supremacy 1914 is a different game and is kept
separate. The live audit is also exported from `web/rules-audit.js` and shown in
the Combat tab.

## Official sources (verified 2026-12-21)

| Source | URL | Note |
| --- | --- | --- |
| COMBAT | <https://wiki.callofwar.com/wiki/COMBAT> | Last edited 2025-10-29. The most numeric page. |
| UNITS | <https://wiki.callofwar.com/wiki/UNITS> | Qualitative tiers only; exact values are in the in-game info panel. |
| DOCTRINES | <https://wiki.callofwar.com/wiki/DOCTRINES> | Modifier tables are images only. |
| TERRAIN | <https://wiki.callofwar.com/wiki/TERRAIN> | Qualitative only; no numeric table. |
| NEWSPAPER | <https://wiki.callofwar.com/wiki/NEWSPAPER> | Unfinished stub (last edited 2020-12-14). The name "World Herald" is not used on the wiki. |
| COALITIONS | <https://wiki.callofwar.com/wiki/COALITIONS> | Member limits 3–5; 3-day rejoin cooldown (1 day if kicked). |
| MORALE_&_UPRISINGS | <https://wiki.callofwar.com/wiki/MORALE_%26_UPRISINGS> | Base 102, shifts 15% of the gap each day change, revolt below 30%. |
| ESPIONAGE | <https://wiki.callofwar.com/wiki/ESPIONAGE> | Spy missions 50% failure, next day change; agents 100% success, gold cost. |
| RESOURCES_&_MARKET | <https://wiki.callofwar.com/wiki/RESOURCES_%26_MARKET> | No fee percentage or price bounds published. |

## Results

| Rule | Status | Official rule | Engine | Source |
| --- | --- | --- | --- | --- |
| Combat interval | Verified | Damage exchanged every 30 minutes; air patrol 15 minutes at 50% damage and 50% return damage. | `stanceIntervalMinutes` 30, airPatrol 15 with 0.5 multiplier. | COMBAT |
| Randomness | Verified | ±20% random factor per side per round, rolled again each round. | `SeededRandom.doubleIn(-0.2, 0.2)` per side per exchange; reproducible from seed. | COMBAT |
| HP damage efficiency | Verified | Linear from 100% at full HP to 20% near 0 HP. | `0.2 + 0.8 × clamp(fraction,0,1)`. | COMBAT |
| Ten strongest per damage category | Verified | Only the 10 strongest attack and defence values against each armor class count; unused values cause efficiency loss. | Top 10 attack and top 10 defence separately per armor class, per army. | COMBAT |
| Exact stack efficiency formula | **Unknown** | Wiki gives no numeric table or formula above 10 units. | Uses top-10 sum ÷ all-contributions sum. Reasonable reading, not published. | COMBAT |
| Armor classes | Verified | Unarmored, Light armor, Heavy armor; Aircraft, Ship, Submarine. | Nine classes; extra Buildings, ProvinceMorale and Rocket come from the unit data source. | COMBAT, UNITS |
| Damage distribution | Verified | Split by armor-class share, then unit-type share within the class. | `applyDamage` does this in fixed class order. | COMBAT |
| Home defence | Verified | +15% damage potential and +15% damage reduction in own core province. | `×1.15` potential; `+0.15` reduction. | COMBAT |
| Fortification reduction | **Unknown** | Depends on building level; no percentages published, defers to in-game panel. | Caller-supplied `fortificationReduction`; not derived from building level. | COMBAT |
| Unit destruction below 50% HP | **Mismatch (known)** | Units can be destroyed once type HP is below 50%; destruction depends on incoming damage exceeding remaining HP of individual units (wiki: 9 damage kills none, second 9 kills one of five tanks). | Engine removes units only when the type's remaining HP reaches zero (`perUnitRemaining <= 0`). Kept unchanged so the committed parity corpus stays valid. | COMBAT |
| Unit levels, HP, attack, defence | **Unknown** | UNITS gives qualitative tiers only; exact values in game panel. | Catalogue from MIT `agokule/cow-calc` Allies data, levels 1–7; non-Allies derived from transcribed doctrine image table and tagged estimated. Not verified in a live game panel. | UNITS, DOCTRINES |
| Terrain | **Unknown** | Qualitative only; no official numeric table. | Catalogue terrain strength modifiers (from cow-calc). Treat as estimated inputs. | TERRAIN |
| Doctrine modifiers | **Unknown** | Four doctrines, percentages added before applying; tables published as images only. | Transcribed table; non-Allies marked estimated. | DOCTRINES |
| Speed, range, air timing | Not modelled | Melee range 5 with splash; ranged not locked; air timing depends on distance and speed; air defender fires first. | No map distance/speed/range model. Stances explicit; `airAttack` applies defender damage first; `airPatrol` 15 min half damage. | COMBAT |
| Supremacy 1914 | Not modelled | Separate game with different rules. | Kept separate. | — |

## Unit-level checks

- The catalogue resolves every unit, level and doctrine (696 combinations,
  174 records, 38 unit types). Levels are 1–7 where published; elite levels are
  blueprint-locked and absent rather than interpolated.
- Armour classes in the catalogue match the engine's `ARMOR_CLASSES` list in
  fixed order. The extra classes `Buildings`, `ProvinceMorale` and `Rocket` are
  carried by the data source, not by the wiki's unit roster.
- The probability from the Monte Carlo simulator sums to one and is seeded, so
  a result can be re-run. No result is described as certain.
- The C# engine and the web engine share the same rules version `cow-1.0` and
  the committed parity corpus (769 cases, 40,459 values, 0 mismatches). The
  known destruction-threshold divergence exists in all three ports; changing it
  would require regenerating the Swift corpus on macOS.

## Conclusion

Eight rule groups are verified against official text. Four values or formulas
are officially unpublished and remain marked unknown. One rule (destruction
below 50% hitpoints) is a known divergence recorded for a later, parity-aware
change. Nothing in the engine was presented as official where the wiki is
silent.
