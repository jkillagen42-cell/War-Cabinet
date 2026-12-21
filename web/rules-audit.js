// War Cabinet combat rules audit
//
// Audits the engine's combat model against the official Call of War wiki
// (wiki.callofwar.com). Each entry records what the official source says,
// what the engine does, and whether the figure is verified, a mismatch,
// unknown or not modelled. Unknown values are never filled in from memory.
//
// Supremacy 1914 rules are a different game and are kept separate from this
// audit. Verified: 2026-12-21.

export const AUDIT_VERIFIED_DATE = "2026-12-21";

export const OFFICIAL_SOURCES = [
  {
    id: "COMBAT",
    title: "Call of War Wiki — COMBAT",
    url: "https://wiki.callofwar.com/wiki/COMBAT",
    lastEdited: "2025-10-29",
    verifiedAt: "2026-12-21",
  },
  {
    id: "UNITS",
    title: "Call of War Wiki — UNITS",
    url: "https://wiki.callofwar.com/wiki/UNITS",
    verifiedAt: "2026-12-21",
  },
  {
    id: "DOCTRINES",
    title: "Call of War Wiki — DOCTRINES",
    url: "https://wiki.callofwar.com/wiki/DOCTRINES",
    verifiedAt: "2026-12-21",
  },
  {
    id: "TERRAIN",
    title: "Call of War Wiki — TERRAIN",
    url: "https://wiki.callofwar.com/wiki/TERRAIN",
    verifiedAt: "2026-12-21",
  },
  {
    id: "NEWSPAPER",
    title: "Call of War Wiki — NEWSPAPER (World Herald; page is a stub)",
    url: "https://wiki.callofwar.com/wiki/NEWSPAPER",
    lastEdited: "2020-12-14",
    verifiedAt: "2026-12-21",
  },
  {
    id: "COALITIONS",
    title: "Call of War Wiki — COALITIONS",
    url: "https://wiki.callofwar.com/wiki/COALITIONS",
    verifiedAt: "2026-12-21",
  },
  {
    id: "MORALE",
    title: "Call of War Wiki — MORALE & UPRISINGS",
    url: "https://wiki.callofwar.com/wiki/MORALE_%26_UPRISINGS",
    verifiedAt: "2026-12-21",
  },
  {
    id: "ESPIONAGE",
    title: "Call of War Wiki — ESPIONAGE",
    url: "https://wiki.callofwar.com/wiki/ESPIONAGE",
    verifiedAt: "2026-12-21",
  },
  {
    id: "MARKET",
    title: "Call of War Wiki — RESOURCES & MARKET",
    url: "https://wiki.callofwar.com/wiki/RESOURCES_%26_MARKET",
    verifiedAt: "2026-12-21",
  },
];

// status: "verified" | "mismatch" | "unknown" | "not-modelled"
export const COMBAT_AUDIT = [
  {
    id: "combat-interval",
    title: "Combat exchange interval",
    status: "verified",
    official: "Damage is exchanged every 30 minutes. Air patrol deals 50% damage every 15 minutes and returns 50% of defence damage.",
    sourceIds: ["COMBAT"],
    engine: "stanceIntervalMinutes: 30 minutes; airPatrol 15 minutes and 0.5 damage multiplier.",
  },
  {
    id: "randomness",
    title: "Random damage roll",
    status: "verified",
    official: "Damage potential is increased or reduced by a random factor between -20% and +20%, rolled again with each combat round. The roll applies to each side.",
    sourceIds: ["COMBAT"],
    engine: "Each side rolls SeededRandom.doubleIn(-0.2, 0.2) once per exchange, reproducibly from the battle seed.",
  },
  {
    id: "damage-efficiency-hp",
    title: "Damage efficiency from hitpoints",
    status: "verified",
    official: "Efficiency is not lowered at full hitpoints and falls linearly to 20% near 0% health.",
    sourceIds: ["COMBAT"],
    engine: "healthEfficiency(fraction) = 0.2 + 0.8 × clamp(fraction, 0, 1).",
  },
  {
    id: "ten-strongest",
    title: "Ten strongest units per damage category",
    status: "verified",
    official: "Only the 10 strongest attack and defence damage values against each armor class are used in combat. Unused values determine the efficiency loss.",
    sourceIds: ["COMBAT"],
    engine: "For every armor class the engine sorts all unit contributions (count expanded) and sums the top 10 for attack and the top 10 for defence separately, per army.",
  },
  {
    id: "ten-strongest-formula",
    title: "Exact efficiency formula above ten units",
    status: "unknown",
    official: "The wiki describes the ten-strongest rule but publishes no numeric efficiency table or formula for stacks above ten units.",
    sourceIds: ["COMBAT"],
    engine: "Uses top-10 sum ÷ all-contributions sum. This is a reasonable reading of the description, not a published formula.",
  },
  {
    id: "armor-classes",
    title: "Armor classes",
    status: "verified",
    official: "Land classes include Unarmored, Light armor and Heavy armor; air and naval classes include Aircraft, Ship and Submarine. Damage distribution works per armor class.",
    sourceIds: ["COMBAT", "UNITS"],
    engine: "Nine classes: Unarmored, LightArmor, HeavyArmor, Airplane, Ship, Submarine, Buildings, ProvinceMorale, Rocket. The last three come from the unit data source, not the wiki's unit list.",
  },
  {
    id: "damage-distribution",
    title: "Damage distribution",
    status: "verified",
    official: "Damage is split across the target's armor classes by their share of units, then within a class by unit-type share.",
    sourceIds: ["COMBAT"],
    engine: "applyDamage distributes by class share of remaining unit counts, then by type share inside the class.",
  },
  {
    id: "home-defense",
    title: "Home defence bonus",
    status: "verified",
    official: "Armies in a core province of their own nation get +15% damage potential and +15% damage reduction.",
    sourceIds: ["COMBAT"],
    engine: "potentialFor multiplies by 1.15 when inCoreProvince is true; protectionOf adds 0.15 to damage reduction.",
  },
  {
    id: "fortification",
    title: "Fortification and bunker reduction",
    status: "unknown",
    official: "Reduction depends on building level and increases per level. The wiki publishes no percentages and defers to the in-game info panel.",
    sourceIds: ["COMBAT"],
    engine: "Accepts a caller-supplied fortificationReduction value; it is not derived from building level. Do not treat any built-in number as official.",
  },
  {
    id: "unit-destruction",
    title: "Unit destruction below 50% hitpoints",
    status: "mismatch",
    official: "Units can be destroyed once the hitpoints for the whole unit type drop below 50%. Below 50%, destruction depends on whether incoming damage exceeds the remaining hitpoints of one or more units; the wiki gives a 5-tank worked example where 9 damage kills nothing and a second 9 kills one tank.",
    sourceIds: ["COMBAT"],
    engine: "Removes units only when the type's remaining hitpoints reach zero (perUnitRemaining <= 0). The 50% threshold is checked but does not remove units by itself. Kept unchanged to preserve the committed parity corpus; record as a known divergence.",
  },
  {
    id: "unit-stat-values",
    title: "Unit levels, hitpoints, attack and defence values",
    status: "unknown",
    official: "UNITS gives only qualitative tiers and points to the in-game info panel for exact values. Doctrine tables are published as images only.",
    sourceIds: ["UNITS", "DOCTRINES"],
    engine: "Catalogue values are transcribed from the MIT-licensed agokule/cow-calc Allies data (levels 1-7). Allies rows are tagged observed; Axis, Comintern and Pan-Asian rows are derived from the transcribed doctrine table and tagged estimated. Not verified against a live game panel.",
  },
  {
    id: "terrain",
    title: "Terrain effects",
    status: "unknown",
    official: "TERRAIN describes effects qualitatively (plains, forest and hills, mountains, urban, sea) and gives no numeric table; values are in the in-game unit details panel.",
    sourceIds: ["TERRAIN"],
    engine: "Applies the catalogue's terrain strength modifiers (from cow-calc). Treat as estimated inputs, not official figures.",
  },
  {
    id: "doctrine",
    title: "Doctrine modifiers",
    status: "unknown",
    official: "Four doctrines (Allies, Axis, Comintern, Pan-Asian). Percentages are added before applying to a unit. The wiki publishes the tables only as images.",
    sourceIds: ["DOCTRINES"],
    engine: "DoctrineResolver applies the transcribed table. Non-Allies records are tagged estimated.",
  },
  {
    id: "speed-range",
    title: "Speed, range and combat intervals",
    status: "not-modelled",
    official: "Melee range is 5 with splash to armies within 5; ranged armies are not locked in battle; air attack timing depends on distance and speed; air defenders deal defensive damage first.",
    sourceIds: ["COMBAT"],
    engine: "No map distance, movement speed or range model. Stances are explicit (mutual, attackerOnly, airAttack, airPatrol). airAttack applies defender damage first; airPatrol uses 15 minutes and half damage.",
  },
  {
    id: "supremacy-1914",
    title: "Supremacy 1914 rules",
    status: "not-modelled",
    official: "Supremacy 1914 is a separate game with different combat values and rules. None of its rules are used here.",
    sourceIds: ["COMBAT"],
    engine: "Kept separate: this audit covers Call of War only.",
  },
];

export const AUDIT_SUMMARY = {
  verified: COMBAT_AUDIT.filter((item) => item.status === "verified").length,
  mismatch: COMBAT_AUDIT.filter((item) => item.status === "mismatch").length,
  unknown: COMBAT_AUDIT.filter((item) => item.status === "unknown").length,
  notModelled: COMBAT_AUDIT.filter((item) => item.status === "not-modelled").length,
  total: COMBAT_AUDIT.length,
};

export const auditSource = (id) => OFFICIAL_SOURCES.find((source) => source.id === id) ?? null;

/** Rules relevant to a department's recommendations. */
export function applicableRules(department) {
  if (department === "Army Command" || department === "Chief of Staff") {
    return ["combat-interval", "ten-strongest", "damage-efficiency-hp", "home-defense", "unit-destruction", "fortification"];
  }
  if (department === "Air Command" || department === "Naval Command") {
    return ["combat-interval", "ten-strongest", "damage-efficiency-hp", "home-defense", "speed-range"];
  }
  if (department === "Industry" || department === "Logistics" || department === "Production") {
    return ["unit-stat-values", "terrain", "fortification"];
  }
  if (department === "Research") return ["unit-stat-values", "doctrine"];
  if (department === "Intelligence" || department === "Diplomacy" || department === "Strategic Planning") {
    return ["randomness", "speed-range"];
  }
  return ["combat-interval", "randomness"];
}
