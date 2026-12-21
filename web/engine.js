// War Cabinet web engine
//
// A faithful JavaScript port of the Swift engine in `War Cabinet Mobile/`, so
// the installable web app gives the same advice as the iPhone and Windows
// apps: the same unit catalogue, the same combat rules, the same eleven
// advisors, the same ranking, digest and dossier. Everything here is a pure
// function of its inputs — no network, no DOM, no clock except where a date is
// passed in. The Node test runner imports this module directly.

import { applicableRules, COMBAT_AUDIT, OFFICIAL_SOURCES, AUDIT_SUMMARY, AUDIT_VERIFIED_DATE } from "./rules-audit.js";

export const RULES_VERSION = "cow-1.0";

// The combat audit is re-exported alongside the engine so the interface can
// show what is verified, unknown and a known divergence.
export { COMBAT_AUDIT, OFFICIAL_SOURCES, AUDIT_SUMMARY, AUDIT_VERIFIED_DATE };

// MARK: - Constants

export const DOCTRINES = ["Allies", "Axis", "Comintern", "Pan-Asian"];
export const DOCTRINE_SHORT = { Allies: "ALL", Axis: "AXS", Comintern: "COM", "Pan-Asian": "PAN" };

export const ARMOR_CLASSES = [
  "Unarmored", "LightArmor", "HeavyArmor", "Airplane", "Ship", "Submarine",
  "Buildings", "ProvinceMorale", "Rocket",
];
export const ARMOR_DISPLAY = {
  Unarmored: "Unarmored", LightArmor: "Light Armor", HeavyArmor: "Heavy Armor",
  Airplane: "Aircraft", Ship: "Ship", Submarine: "Submarine", Buildings: "Buildings",
  ProvinceMorale: "Morale", Rocket: "Rocket",
};

export const TERRAINS = ["plains", "hills", "mountains", "forest", "urban", "sea", "enemyTerritory"];
export const TERRAIN_DISPLAY = {
  plains: "Plains", hills: "Hills", mountains: "Mountains", forest: "Forest",
  urban: "Urban", sea: "Sea", enemyTerritory: "Enemy Territory",
};
export const LAND_TERRAINS = ["plains", "hills", "mountains", "forest", "urban"];

export const RESOURCES = {
  food: { displayName: "Food", abbreviation: "FD" },
  goods: { displayName: "Goods", abbreviation: "GD" },
  metal: { displayName: "Metal", abbreviation: "MT" },
  oil: { displayName: "Oil", abbreviation: "OL" },
  rareMaterials: { displayName: "Rare Materials", abbreviation: "RM" },
  manpower: { displayName: "Manpower", abbreviation: "MP" },
  money: { displayName: "Money", abbreviation: "MY" },
};
export const RESOURCE_KEYS = Object.keys(RESOURCES);
export const STOCKPILED = ["food", "goods", "metal", "oil", "rareMaterials"];
export const resourceName = (resource) => RESOURCES[resource]?.displayName ?? resource;

export const CATEGORIES = ["Infantry", "Ordnance", "Tanks", "Aircraft", "Naval", "Secret"];

export const ORDER_STATUSES = [
  "Pending", "Awaiting Information", "Approved", "In Progress", "Completed",
  "Rejected", "Failed", "Expired",
];
export const isOpenStatus = (status) =>
  ["Pending", "Awaiting Information", "Approved", "In Progress"].includes(status);
export const isDecidedStatus = (status) =>
  ["Completed", "Rejected", "Failed", "Expired"].includes(status);

export const DEPARTMENTS = [
  "Chief of Staff", "Army Command", "Air Command", "Naval Command", "Industry",
  "Production", "Research", "Intelligence", "Diplomacy", "Logistics", "Strategic Planning",
];
export const DEPARTMENT_SHORT = {
  "Chief of Staff": "Chief", "Army Command": "Army", "Air Command": "Air",
  "Naval Command": "Naval", Industry: "Industry", Production: "Production",
  Research: "Research", Intelligence: "Intel", Diplomacy: "Diplomacy",
  Logistics: "Logistics", "Strategic Planning": "Planning",
};

export const PANEL_KINDS = [
  "Resource Bar", "Province", "Province Administration", "Army Composition", "Army Info",
  "Production Queue", "Construction Queue", "Research", "Diplomacy", "Coalition",
  "Espionage Report", "Market", "World Herald", "Map", "Unrecognised",
];
export const PANEL_HINTS = {
  "Resource Bar": "The main map, with the resource bar visible at the top.",
  Province: "A province selected, with its panel open.",
  "Province Administration": "A province selected, then its administration panel.",
  "Army Composition": "An army selected, with its unit list showing.",
  "Army Info": "An army selected, then the info button for its combat values.",
  "Production Queue": "A city's build menu, with the production queue showing.",
  "Construction Queue": "A city's buildings panel.",
  Research: "The research panel, with a category open.",
  Diplomacy: "The diplomacy list from the More menu.",
  Coalition: "The coalition panel, with members and leader showing.",
  "Espionage Report": "The espionage Reports tab.",
  Market: "The stock market.",
  "World Herald": "The World Herald newspaper, scrolled to the day you want.",
  Map: "The map, zoomed out enough to see army markers.",
  Unrecognised: "Any game screen.",
};

export const ORDER_OUTCOMES = ["Achieved", "Not Achieved", "Unknown"];

// MARK: - Small helpers

export const clamp = (value, low, high) => Math.max(low, Math.min(high, value));
export const isUsableProvenance = (provenance) => provenance === "observed" || provenance === "derived";

let idCounter = 0;
/** A fresh id, using the platform's UUID generator when it has one. */
export function newId() {
  if (typeof crypto !== "undefined" && typeof crypto.randomUUID === "function") return crypto.randomUUID();
  idCounter += 1;
  const tail = String(idCounter % 100000).padStart(5, "0").slice(0, 5);
  return `00000000-0000-4000-8000-${Date.now().toString(16).padStart(12, "0").slice(-12)}`.replace(/^(.{24}).{5}$/, `$1${tail}`);
}

const roundToTenth = (value) => Math.round(value * 10) / 10;

// MARK: - Catalogue decoding

const COST_KEYS = [
  ["mp", "manpower"], ["gd", "goods"], ["f", "food"], ["m", "metal"],
  ["o", "oil"], ["r", "rareMaterials"], ["c", "money"],
];

/** Decodes one line of the bundled `unit-catalogue.txt` (tilde-separated). */
export function decodeCatalogueLine(line) {
  const fields = String(line).split("~");
  if (fields.length < 12) throw new Error(`malformed catalogue line: ${String(line).slice(0, 60)}`);

  const genericName = fields[0];
  const level = Number.parseInt(fields[1], 10);
  const category = fields[2];
  const armorClass = fields[3];
  if (!Number.isFinite(level) || !CATEGORIES.includes(category) || !ARMOR_CLASSES.includes(armorClass)) {
    throw new Error(`malformed catalogue line: ${String(line).slice(0, 60)}`);
  }

  const mode = fields[4] === "" ? null : fields[4];
  const hitpoints = Number.parseFloat(fields[5]) || 0;
  const averageDamage = Number.parseFloat(fields[6]) || 0;
  const buildSeconds = Number.parseFloat(fields[7]) || 0;

  const costs = {};
  for (const pair of fields[8].split(",")) {
    if (pair === "") continue;
    for (const [key, resource] of COST_KEYS) {
      if (pair.startsWith(key)) {
        const value = Number.parseFloat(pair.slice(key.length));
        if (Number.isFinite(value)) costs[resource] = value;
        break;
      }
    }
  }

  const specialProperties = fields[9] === "" ? [] : fields[9].split("|");

  const combatNumbers = fields[10].split("|");
  const attack = {};
  const defense = {};
  ARMOR_CLASSES.forEach((armor, index) => {
    const attackIndex = index * 2;
    const defenseIndex = attackIndex + 1;
    if (attackIndex >= combatNumbers.length) return;
    attack[armor] = Number.parseFloat(combatNumbers[attackIndex]) || 0;
    if (defenseIndex < combatNumbers.length) {
      const token = combatNumbers[defenseIndex];
      defense[armor] = token === "x" ? null : Number.parseFloat(token);
    } else {
      defense[armor] = null;
    }
  });

  const terrain = {};
  for (const group of fields[11].split("|")) {
    const parts = group.split(":");
    if (parts.length !== 2) continue;
    const index = Number.parseInt(parts[0], 10);
    if (!Number.isFinite(index) || index >= TERRAINS.length) continue;
    const effect = { health: null, attackModifier: null, speedModifier: null, strengthModifier: null };
    for (const token of parts[1].split(",")) {
      const field = token[0];
      const value = Number.parseFloat(token.slice(1));
      if (!Number.isFinite(value)) continue;
      if (field === "h") effect.health = value;
      else if (field === "a") effect.attackModifier = value;
      else if (field === "s") effect.speedModifier = value;
      else if (field === "g") effect.strengthModifier = value;
    }
    terrain[TERRAINS[index]] = effect;
  }

  return {
    genericName, unitName: genericName, level, doctrine: "Allies", category, armorClass,
    hitpoints, averageDamage,
    production: { costs, minTimeInSeconds: buildSeconds },
    specialProperties,
    combat: { attack, defense },
    terrain, mode, provenance: "observed",
  };
}

export const recordId = (record) =>
  `${record.doctrine}|${record.genericName}|${record.level}|${record.mode ?? ""}`;

export const isBoosterOnly = (record) => record.specialProperties.includes("Booster Only");
export const attackAgainst = (record, armor) => record.combat.attack[armor] ?? 0;
export const defenseAgainst = (record, armor) => record.combat.defense[armor] ?? 0;
export const terrainEffect = (record, terrain) =>
  record.terrain[terrain] ?? { health: record.hitpoints, attackModifier: null, speedModifier: null, strengthModifier: null };

// MARK: - Doctrine modifiers

const modifier = (damageAll = 0, hitpoints = 0, cost = 0, time = 0, damage = {}, terrain = {}) => ({
  damageAll, damageByClass: damage, hitpoints, productionCost: cost, productionTime: time,
  terrainAll: 0, terrainByType: terrain,
});

/** The percentage adjustments a doctrine applies, transcribed from the wiki. */
export const DOCTRINE_MODIFIERS = {
  Allies: {
    overall: modifier(0, 0, 0, -30),
    perUnit: {
      "Mechanized Infantry": modifier(0, 10, -10),
      Commandos: modifier(0, 0, 0, 0, { Unarmored: 15 }),
      Paratroopers: modifier(0, 10, -15),
      "SP Artillery": modifier(0, 10, 0, 0, { HeavyArmor: 15 }),
      "Tank Destroyer": modifier(0, 0, -15),
      "Tactical Bomber": modifier(0, 0, 0, 0, { LightArmor: 15 }),
      "Strategic Bomber": modifier(0, 15),
      Destroyer: modifier(0, 0, 0, 0, { Submarine: 15 }),
      "Nuclear Bomber": modifier(0, 15),
    },
  },
  Axis: {
    overall: modifier(15, 15, 10),
    perUnit: {
      "Motorized Infantry": modifier(0, 0, 0, 0, { Unarmored: 15 }),
      "Anti Air": modifier(0, 0, 0, 0, { HeavyArmor: 15, Airplane: 15 }),
      "Medium Tank": modifier(0, 10),
      "Heavy Tank": modifier(10),
      "Attack Bomber": modifier(0, 0, 0, 0, { Unarmored: 15, HeavyArmor: 15 }),
      Submarine: modifier(0, 0, 0, 0, { Ship: 15 }),
      Rocket: modifier(15),
      "Rocket Fighter": modifier(0, 0, 0, 0, { Airplane: 15 }),
    },
  },
  Comintern: {
    overall: modifier(-10, 0, -15),
    perUnit: {
      Militia: modifier(0, 0, 0, 0, {}, { mountains: 50, urban: 25 }),
      Infantry: modifier(0, 0, 0, -30),
      Artillery: modifier(0, 0, -10, -20),
      "Anti Tank": modifier(0, 0, 0, 0, { LightArmor: 15, HeavyArmor: 15 }),
      "Medium Tank": modifier(10, 0, 0, -20),
      "Heavy Tank": modifier(0, 10, 0, 0, { HeavyArmor: 15 }),
      "Attack Bomber": modifier(0, 15, 0, -15),
      Cruiser: modifier(0, 15),
      "Rocket Artillery": modifier(0, 0, 0, -20),
      "SP Rocket Artillery": modifier(10),
    },
  },
  "Pan-Asian": {
    overall: { ...modifier(0, -10), terrainAll: 20 },
    perUnit: {
      Infantry: modifier(0, 10, 0, 0, {}, { forest: 30 }),
      Artillery: modifier(0, 0, -10, 0, { Unarmored: 15 }),
      "Armored Car": modifier(0, 0, 0, 0, { Unarmored: 20 }),
      "Light Tank": modifier(0, 0, 0, 0, { Unarmored: 15, LightArmor: 15 }),
      Interceptor: modifier(0, 0, 0, 0, { Airplane: 15 }),
      "Naval Bomber": modifier(0, 0, 0, 0, { Ship: 15, Submarine: 15 }),
      Battleship: modifier(10, 10),
      "Aircraft Carrier": modifier(0, 0, 0, -20),
      "Flying Bomb": modifier(20, 0, 0, -30),
    },
  },
};

function combine(a, b) {
  const result = {
    damageAll: a.damageAll + b.damageAll,
    damageByClass: { ...a.damageByClass },
    hitpoints: a.hitpoints + b.hitpoints,
    productionCost: a.productionCost + b.productionCost,
    productionTime: a.productionTime + b.productionTime,
    terrainAll: a.terrainAll + b.terrainAll,
    terrainByType: { ...a.terrainByType },
  };
  for (const [key, value] of Object.entries(b.damageByClass)) {
    result.damageByClass[key] = (result.damageByClass[key] ?? 0) + value;
  }
  for (const [key, value] of Object.entries(b.terrainByType)) {
    result.terrainByType[key] = (result.terrainByType[key] ?? 0) + value;
  }
  return result;
}

/** Applies a percentage adjustment, e.g. scaleBy(100, -30) is 70. */
export function scaleBy(value, percent) {
  if (percent === 0) return value;
  return roundToTenth(value * (1 + percent / 100));
}

function applyDoctrine(modifiers, target, unit, base) {
  const unitSpecific = modifiers.perUnit[unit] ?? modifier();
  const combined = combine(modifiers.overall, unitSpecific);

  const record = {
    ...base,
    doctrine: target,
    provenance: "estimated",
    production: { costs: {}, minTimeInSeconds: scaleBy(base.production.minTimeInSeconds, combined.productionTime) },
    combat: { attack: {}, defense: {} },
    terrain: { ...base.terrain },
  };
  record.hitpoints = scaleBy(base.hitpoints, combined.hitpoints);
  for (const [resource, cost] of Object.entries(base.production.costs)) {
    record.production.costs[resource] = scaleBy(cost, combined.productionCost);
  }
  for (const armor of ARMOR_CLASSES) {
    const attackValue = attackAgainst(base, armor);
    const defenseValue = base.combat.defense[armor] ?? null;
    const adjustment = combined.damageAll + (combined.damageByClass[armor] ?? 0);
    record.combat.attack[armor] = scaleBy(attackValue, adjustment);
    record.combat.defense[armor] = defenseValue === null ? null : scaleBy(defenseValue, adjustment);
  }
  record.averageDamage = scaleBy(base.averageDamage, combined.damageAll);
  for (const [terrainType, effect] of Object.entries(base.terrain)) {
    const addition = combined.terrainAll + (combined.terrainByType[terrainType] ?? 0);
    if (addition === 0) continue;
    record.terrain[terrainType] = {
      ...effect,
      strengthModifier: (effect.strengthModifier ?? 0) + addition / 100,
    };
  }
  return record;
}

/** The catalogue: decoded Allies records, and resolution for any doctrine. */
export class UnitCatalogue {
  constructor() {
    this.records = [];
    this.unitNames = [];
    this.levelsByUnit = {};
    this.byKey = {};
    this.baseByUnitLevel = {};
    this.doctrineModifiers = DOCTRINE_MODIFIERS;
    this.loadError = null;
  }

  ingest(text) {
    const parsed = [];
    const namesSeen = new Set();
    for (const line of String(text).split("\n")) {
      if (line.trim() === "") continue;
      const record = decodeCatalogueLine(line.trim());
      parsed.push(record);
      namesSeen.add(record.genericName);
    }
    if (parsed.length === 0) throw new Error("The unit catalogue contained no records.");
    this.records = parsed;
    this.unitNames = [...namesSeen].sort();
    this.levelsByUnit = {};
    this.byKey = {};
    this.baseByUnitLevel = {};
    for (const record of parsed) {
      (this.levelsByUnit[record.genericName] ??= []).push(record.level);
      this.byKey[recordId(record)] = record;
      this.baseByUnitLevel[`${record.genericName}|${record.level}|${record.mode ?? ""}`] = record;
    }
    for (const name of Object.keys(this.levelsByUnit)) this.levelsByUnit[name].sort((a, b) => a - b);
  }

  describedLevels(unit) { return this.levelsByUnit[unit] ?? []; }

  highestLevel(unit) {
    const levels = this.levelsByUnit[unit];
    return levels && levels.length ? levels[levels.length - 1] : null;
  }

  resolve(unit, level, doctrine, mode = null) {
    const modeKey = mode ?? "";
    const direct = this.byKey[`${doctrine}|${unit}|${level}|${modeKey}`];
    if (direct) return { kind: "found", record: direct };

    const base = this.baseByUnitLevel[`${unit}|${level}|${modeKey}`];
    if (!base) {
      if (this.levelsByUnit[unit]) {
        return { kind: "levelNotPublished", unit, availableLevels: this.describedLevels(unit) };
      }
      return { kind: "unknownUnit", unit };
    }
    if (doctrine === "Allies") return { kind: "found", record: base };
    const modifiers = this.doctrineModifiers[doctrine];
    if (!modifiers) return { kind: "found", record: base };
    return { kind: "found", record: applyDoctrine(modifiers, doctrine, unit, base) };
  }

  /** The record for a lookup, or null when the level is not published. */
  record(unit, level, doctrine, mode = null) {
    const lookup = this.resolve(unit, level, doctrine, mode);
    return lookup.kind === "found" ? lookup.record : null;
  }

  categoryOf(unit) {
    return this.records.find((record) => record.genericName === unit)?.category ?? null;
  }

  unitNamesIn(category) {
    return [...new Set(this.records.filter((record) => record.category === category).map((record) => record.genericName))].sort();
  }
}

export function ingestCatalogue(text) {
  const catalogue = new UnitCatalogue();
  try {
    catalogue.ingest(text);
  } catch (error) {
    catalogue.loadError = String(error.message ?? error);
  }
  return catalogue;
}

// MARK: - Deterministic randomness

const U64 = (1n << 64n) - 1n;

/** A small, fast, reproducible generator — the same xorshift as the Swift engine. */
export class SeededRandom {
  constructor(seed) {
    let value = typeof seed === "bigint" ? seed : BigInt(seed ?? 0);
    value &= U64;
    this.state = value === 0n ? 0x9E3779B97F4A7C15n : value;
  }

  next() {
    let state = this.state;
    state = (state ^ ((state << 13n) & U64)) & U64;
    state = (state ^ (state >> 7n)) & U64;
    state = (state ^ ((state << 17n) & U64)) & U64;
    this.state = state;
    return state;
  }

  /** A double in 0..<1. */
  unit() {
    return Number(this.next() >> 11n) / 9007199254740992;
  }

  doubleIn(low, high) {
    return low + this.unit() * (high - low);
  }
}

// MARK: - Damage potential

export const COMBAT_STANCES = ["mutual", "attackerOnly", "airAttack", "airPatrol"];
export const STANCE_DISPLAY = {
  mutual: "Mutual Engagement", attackerOnly: "Attacker vs. Defender",
  airAttack: "Air Strike", airPatrol: "Air Patrol",
};
export const STANCE_DETAIL = {
  mutual: "Both sides attack. Two combat cycles run at once, so the battle resolves twice as fast.",
  attackerOnly: "The attacker attacks; the defender returns defensive damage only.",
  airAttack: "Aircraft attack. The defender's damage is applied first, then the aircraft's.",
  airPatrol: "Aircraft patrol. Half damage is dealt every 15 minutes, and return fire is halved too.",
};
export const stanceIntervalMinutes = (stance) => (stance === "airPatrol" ? 15 : 30);
export const stanceDamageMultiplier = (stance) => (stance === "airPatrol" ? 0.5 : 1.0);

/** Health efficiency: 100% at full health, falling linearly to 20% near zero. */
export function healthEfficiency(fraction) {
  return 0.2 + 0.8 * clamp(fraction, 0, 1);
}

export function potentialFor(army, catalogue) {
  const attack = {};
  const defense = {};
  const attackEfficiency = {};
  const defenseEfficiency = {};

  const resolved = [];
  for (const entry of army.units) {
    if (entry.count <= 0) continue;
    const record = catalogue.record(entry.unit, entry.level, army.doctrine, entry.mode ?? null);
    if (!record) continue;
    resolved.push({ record, count: entry.count, health: entry.healthFraction ?? 1 });
  }

  for (const armor of ARMOR_CLASSES) {
    const contributions = [];
    for (const item of resolved) {
      const terrain = terrainEffect(item.record, army.terrain);
      const terrainStrength = 1 + (terrain.strengthModifier ?? 0);
      const coreBonus = army.inCoreProvince ? 1.15 : 1.0;
      const multiplier = terrainStrength * coreBonus;
      const perUnitAttack = attackAgainst(item.record, armor) * multiplier;
      const perUnitDefense = defenseAgainst(item.record, armor) * multiplier;
      for (let i = 0; i < item.count; i += 1) contributions.push({ attack: perUnitAttack, defense: perUnitDefense });
    }

    if (contributions.length === 0) {
      attack[armor] = 0;
      defense[armor] = 0;
      attackEfficiency[armor] = 1;
      defenseEfficiency[armor] = 1;
      continue;
    }

    const topAttack = contributions.map((item) => item.attack).sort((a, b) => b - a).slice(0, 10);
    const topDefense = contributions.map((item) => item.defense).sort((a, b) => b - a).slice(0, 10);
    let totalAttack = 0;
    let totalDefense = 0;
    for (const item of contributions) {
      totalAttack += item.attack;
      totalDefense += item.defense;
    }
    let attackSum = 0;
    for (const value of topAttack) attackSum += value;
    let defenseSum = 0;
    for (const value of topDefense) defenseSum += value;

    const attackEff = totalAttack > 0 ? attackSum / totalAttack : 1;
    const defenseEff = totalDefense > 0 ? defenseSum / totalDefense : 1;
    const healthEff = weightedHealthEfficiency(resolved, armor, true);
    const healthDefEff = weightedHealthEfficiency(resolved, armor, false);

    attack[armor] = attackSum * healthEff;
    defense[armor] = defenseSum * healthDefEff;
    attackEfficiency[armor] = attackEff * healthEff;
    defenseEfficiency[armor] = defenseEff * healthDefEff;
  }

  return { attack, defense, attackEfficiency, defenseEfficiency };
}

function weightedHealthEfficiency(resolved, armor, isAttack) {
  let weighted = 0;
  let total = 0;
  for (const item of resolved) {
    const perUnit = isAttack ? attackAgainst(item.record, armor) : defenseAgainst(item.record, armor);
    const weight = perUnit * item.count;
    if (weight <= 0) continue;
    weighted += weight * healthEfficiency(item.health);
    total += weight;
  }
  return total > 0 ? weighted / total : 1.0;
}

// MARK: - Combat engine

const MINIMUM_DAMAGE = 0.0001;

export function initialState(army, catalogue) {
  const hitpoints = [];
  const counts = [];
  const maxHitpoints = [];
  for (const entry of army.units) {
    const record = catalogue.record(entry.unit, entry.level, army.doctrine, entry.mode ?? null);
    const perUnit = record ? record.hitpoints : 1;
    const count = entry.count;
    const health = entry.healthFraction ?? 1;
    hitpoints.push(perUnit * count * health);
    maxHitpoints.push(perUnit * count);
    counts.push(count);
  }
  return { hitpoints, counts, maxHitpoints };
}

export const totalUnitsOf = (state) => state.counts.reduce((sum, count) => sum + count, 0);
export const isDestroyed = (state) => totalUnitsOf(state) === 0;

export function withState(army, state) {
  const units = army.units.map((entry, index) => {
    if (index >= state.counts.length || index >= state.hitpoints.length) return { ...entry };
    const updated = { ...entry };
    updated.count = state.counts[index];
    const maximum = state.maxHitpoints[index];
    updated.healthFraction = maximum > 0 ? clamp(state.hitpoints[index] / maximum, 0, 1) : 0;
    return updated;
  });
  return { ...army, units };
}

export function compositionOf(state, army, catalogue) {
  const counts = {};
  let total = 0;
  army.units.forEach((entry, index) => {
    if (index >= state.counts.length) return;
    const remaining = state.counts[index];
    if (remaining <= 0) return;
    const record = catalogue.record(entry.unit, entry.level, army.doctrine, entry.mode ?? null);
    if (!record) return;
    counts[record.armorClass] = (counts[record.armorClass] ?? 0) + remaining;
    total += remaining;
  });
  if (total === 0) return {};
  const shares = {};
  for (const [armor, count] of Object.entries(counts)) shares[armor] = count / total;
  return shares;
}

function protectionOf(army) {
  const core = army.inCoreProvince ? 0.15 : 0;
  return Math.min(0.95, core + (army.fortificationReduction ?? 0));
}

function offensiveDamage(potential, targetComposition, stanceMultiplier) {
  let total = 0;
  for (const armor of ARMOR_CLASSES) {
    const share = targetComposition[armor];
    if (!share || share <= 0) continue;
    total += (potential.attack[armor] ?? 0) * share;
  }
  if (total === 0) total = potential.attack.Unarmored ?? 0;
  return total * stanceMultiplier;
}

function defensiveDamage(potential, targetComposition, stance) {
  let total = 0;
  for (const armor of ARMOR_CLASSES) {
    const share = targetComposition[armor];
    if (!share || share <= 0) continue;
    total += (potential.defense[armor] ?? 0) * share;
  }
  if (total === 0) total = potential.defense.Unarmored ?? 0;
  return total * stanceDamageMultiplier(stance);
}

export function applyDamage(damage, state, army, catalogue) {
  if (!(damage > MINIMUM_DAMAGE)) return;
  const composition = compositionOf(state, army, catalogue);
  if (Object.keys(composition).length === 0) return;

  for (const armor of ARMOR_CLASSES) {
    const share = composition[armor];
    if (share === undefined) continue;
    const classDamage = damage * share;
    if (!(classDamage > MINIMUM_DAMAGE)) continue;

    const members = [];
    army.units.forEach((entry, index) => {
      if (index >= state.counts.length) return;
      if (state.counts[index] <= 0) return;
      const record = catalogue.record(entry.unit, entry.level, army.doctrine, entry.mode ?? null);
      if (!record) return;
      if (record.armorClass !== armor) return;
      members.push({ index, record, count: state.counts[index] });
    });
    if (members.length === 0) continue;

    let totalInClass = 0;
    for (const member of members) totalInClass += member.count;
    if (totalInClass <= 0) continue;

    for (const member of members) {
      const unitDamage = classDamage * (member.count / totalInClass);
      state.hitpoints[member.index] -= unitDamage;

      const maximum = state.maxHitpoints[member.index];
      const threshold = maximum * 0.5;
      const current = state.hitpoints[member.index];
      if (!(current < threshold) || !(maximum > 0)) continue;

      const perUnitRemaining = current / state.counts[member.index];
      if (perUnitRemaining <= 0) {
        const lost = Math.min(
          state.counts[member.index],
          Math.ceil(-current / (maximum / state.counts[member.index])),
        );
        state.counts[member.index] -= lost;
        state.hitpoints[member.index] = Math.max(0, current);
        if (state.counts[member.index] <= 0) {
          state.counts[member.index] = 0;
          state.hitpoints[member.index] = 0;
        }
      }
    }
  }
}

/** Resolves one battle, seeded so it can be re-run and audited. */
export function resolveBattle(attacker, defender, stance, seed = 0n, maxRounds = 400, catalogue) {
  const random = new SeededRandom(seed);
  const attackerState = initialState(attacker, catalogue);
  const defenderState = initialState(defender, catalogue);
  const attackerBefore = cloneState(attackerState);
  const defenderBefore = cloneState(defenderState);
  const rounds = [];
  let exchanges = 0;

  while (exchanges < maxRounds && !isDestroyed(attackerState) && !isDestroyed(defenderState)) {
    const attackerArmy = withState(attacker, attackerState);
    const defenderArmy = withState(defender, defenderState);

    const attackerPotential = potentialFor(attackerArmy, catalogue);
    const defenderPotential = potentialFor(defenderArmy, catalogue);

    const attackerComposition = compositionOf(defenderState, defender, catalogue);
    const defenderComposition = compositionOf(attackerState, attacker, catalogue);

    const attackerOut = offensiveDamage(attackerPotential, attackerComposition, stanceDamageMultiplier(stance));
    const defenderOut = defensiveDamage(defenderPotential, defenderComposition, stance);

    const attackerRoll = random.doubleIn(-0.2, 0.2);
    const defenderRoll = random.doubleIn(-0.2, 0.2);

    let attackDamage = attackerOut * (1 + attackerRoll);
    let defenseDamage = defenderOut * (1 + defenderRoll);

    const attackerProtection = protectionOf(attacker);
    const defenderProtection = protectionOf(defender);

    if (stance === "attackerOnly") {
      attackDamage *= 1 - defenderProtection;
      applyDamage(attackDamage, defenderState, defender, catalogue);
      defenseDamage *= 1 - attackerProtection;
      applyDamage(defenseDamage, attackerState, attacker, catalogue);
    } else if (stance === "airAttack") {
      defenseDamage *= 1 - attackerProtection;
      applyDamage(defenseDamage, attackerState, attacker, catalogue);
      attackDamage *= 1 - defenderProtection;
      applyDamage(attackDamage, defenderState, defender, catalogue);
    } else {
      attackDamage *= 1 - defenderProtection;
      defenseDamage *= 1 - attackerProtection;
      applyDamage(attackDamage, defenderState, defender, catalogue);
      applyDamage(defenseDamage, attackerState, attacker, catalogue);
    }

    rounds.push({ attackDamage, defenseDamage, randomFactor: attackerRoll });
    exchanges += 1;
  }

  return {
    rounds,
    attackerBefore,
    defenderBefore,
    attackerAfter: attackerState,
    defenderAfter: defenderState,
    attackerWon: isDestroyed(defenderState) && !isDestroyed(attackerState),
    exchangeCount: exchanges,
    durationMinutes: exchanges * stanceIntervalMinutes(stance),
  };
}

function cloneState(state) {
  return {
    hitpoints: [...state.hitpoints],
    counts: [...state.counts],
    maxHitpoints: [...state.maxHitpoints],
  };
}

// MARK: - Simulation

export const DEFAULT_ITERATIONS = 2000;
export const COMPARISON_SEED = 0x5EEDn;

export function simulate(attacker, defender, stance, iterations = DEFAULT_ITERATIONS, seed = COMPARISON_SEED, catalogue) {
  const count = Math.max(1, iterations);
  const random = new SeededRandom(seed);
  let attackerWins = 0;
  let defenderWins = 0;
  let draws = 0;
  let attackerSurvivors = 0;
  let defenderSurvivors = 0;
  const attackerLosses = [];
  const attackerStart = attacker.units.reduce((sum, unit) => sum + unit.count, 0);

  for (let i = 0; i < count; i += 1) {
    const runSeed = random.next();
    const result = resolveBattle(attacker, defender, stance, runSeed, 400, catalogue);
    const attackerAfter = totalUnitsOf(result.attackerAfter);
    const defenderAfter = totalUnitsOf(result.defenderAfter);
    const defenderBefore = totalUnitsOf(result.defenderBefore);
    const attackerBefore = totalUnitsOf(result.attackerBefore);

    if (result.attackerWon) attackerWins += 1;
    else if (defenderBefore > 0 && attackerBefore > 0 && isDestroyed(result.attackerAfter) && isDestroyed(result.defenderAfter)) draws += 1;
    else if (isDestroyed(result.attackerAfter)) defenderWins += 1;
    else if (isDestroyed(result.defenderAfter)) attackerWins += 1;
    else defenderWins += 1;

    attackerSurvivors += attackerAfter;
    defenderSurvivors += defenderAfter;
    attackerLosses.push(attackerStart - attackerAfter);
  }

  attackerLosses.sort((a, b) => a - b);
  const lowIndex = Math.min(attackerLosses.length - 1, Math.trunc(attackerLosses.length * 0.1));
  const highIndex = Math.min(attackerLosses.length - 1, Math.trunc(attackerLosses.length * 0.9));

  return {
    iterations: count,
    attackerWins, defenderWins, mutualDestruction: draws,
    expectedAttackerSurvivors: attackerSurvivors / count,
    expectedDefenderSurvivors: defenderSurvivors / count,
    attackerLossLow: attackerLosses[Math.max(0, lowIndex)],
    attackerLossHigh: attackerLosses[Math.max(0, highIndex)],
    winProbability: attackerWins / count,
    lossProbability: defenderWins / count,
    drawProbability: draws / count,
  };
}

export function verdictFor(winProbability) {
  if (winProbability >= 0.9) return "Heavily favoured";
  if (winProbability >= 0.7) return "Favoured";
  if (winProbability >= 0.45) return "Close to even";
  if (winProbability >= 0.2) return "Unfavourable";
  return "Heavily unfavourable";
}

export function certaintyNote(winProbability) {
  if (winProbability >= 0.9) return "Even a heavily favoured attack can be lost to the ±20% combat roll. Commit only what you can afford to lose.";
  if (winProbability <= 0.2) return "This attack is likely to fail. If it must be made, change the conditions first: more anti-armour, better terrain, or a weaker target.";
  return "This is close enough that a few unlucky rolls decide it. Reinforce, or do not start it.";
}

/** Compares candidate attacker compositions against one defender, same seed. */
export function compareCompositions(candidates, defender, stance, iterations = 400, seed = COMPARISON_SEED, catalogue) {
  return candidates
    .map((candidate, index) => ({
      index,
      army: candidate,
      result: simulate(candidate, defender, stance, iterations, seed, catalogue),
    }))
    .sort((a, b) => {
      if (a.result.winProbability !== b.result.winProbability) return b.result.winProbability - a.result.winProbability;
      return a.index - b.index;
    })
    .map(({ army, result }) => ({ army, result }));
}



// MARK: - Panel classification

const SIGNATURES = [
  ["Resource Bar", [["food", 1.0], ["goods", 1.0], ["metal", 1.0], ["oil", 1.0], ["rare materials", 1.4], ["manpower", 1.2], ["money", 0.8]]],
  ["Province", [["morale", 1.6], ["province", 1.2], ["victory points", 1.4], ["buildings", 1.0], ["resources", 0.6]]],
  ["Army Composition", [["units", 1.0], ["split army", 1.8], ["merge", 1.0], ["move", 0.6], ["attack", 0.6], ["hitpoints", 1.2]]],
  ["Army Info", [["damage potential", 2.2], ["damage efficiency", 2.2], ["protection", 1.4], ["armor class", 1.8], ["vs unarmored", 1.6], ["vs heavy armor", 1.6], ["vs light armor", 1.6]]],
  ["Production Queue", [["production", 1.4], ["queue", 1.2], ["build", 0.8], ["remaining", 0.8], ["barracks", 1.2], ["tank plant", 1.4], ["aircraft factory", 1.4], ["ordnance foundry", 1.4], ["naval base", 1.4]]],
  ["Construction Queue", [["construction", 1.6], ["upgrade", 1.2], ["industry", 1.4], ["infrastructure", 1.2], ["fortification", 1.4], ["bunker", 1.4]]],
  ["Research", [["research", 1.8], ["technology", 1.2], ["blueprint", 1.4], ["elite", 1.0], ["day of availability", 1.8]]],
  ["Diplomacy", [["diplomacy", 1.8], ["coalition", 1.6], ["right of way", 1.8], ["shared map", 1.6], ["shared intelligence", 1.8], ["war", 0.8], ["peace", 0.8], ["alliance", 1.2]]],
  ["Espionage Report", [["espionage", 1.8], ["spy", 1.4], ["spies", 1.4], ["agents", 1.2], ["report", 0.8], ["reveal", 1.0]]],
  ["Market", [["market", 1.6], ["offer", 1.2], ["sell", 1.0], ["buy", 1.0], ["price", 1.0], ["trades", 1.0]]],
  ["Province Administration", [["province administration", 2.6], ["administration", 1.6], ["governor", 1.4], ["resistance", 1.2], ["morale", 1.0], ["buildings", 0.8]]],
  ["Coalition", [["coalition members", 2.2], ["coalition leader", 2.2], ["coalition chat", 1.8], ["coalition victory", 1.8], ["member limit", 1.6], ["coalition", 1.0]]],
  ["World Herald", [["world herald", 2.6], ["battle report", 1.6], ["unit losses", 1.8], ["casualties", 1.2], ["province captured", 1.8], ["declared war", 1.6], ["herald", 1.4], ["newspaper", 1.4]]],
  ["Map", [["day", 0.6], ["map", 1.0], ["provinces", 0.8]]],
];

const ACCEPTANCE_THRESHOLD = 2.0;

/** Decides which game panel a block of text shows, from its text alone. */
export function classifyPanel(lines) {
  const haystack = lines.map((line) => String(line).toLowerCase()).join(" ");
  const scores = SIGNATURES.map(([kind, terms]) => {
    let score = 0;
    for (const [term, weight] of terms) if (haystack.includes(term)) score += weight;
    return { kind, score };
  });
  scores.sort((a, b) => b.score - a.score);
  const best = scores[0];
  const second = scores.length > 1 ? scores[1] : null;
  const accepted = best.score >= ACCEPTANCE_THRESHOLD;
  return {
    kind: accepted ? best.kind : "Unrecognised",
    score: best.score,
    runnerUp: second ? second.kind : null,
    runnerUpScore: second ? second.score : null,
    isAmbiguous: second ? best.score - second.score < 1.0 : false,
  };
}

// MARK: - Extraction

function baseResult(panel) {
  return {
    panel, provinces: [], armies: [], economy: null, production: [], intel: [],
    research: [], diplomacy: [], market: [], herald: [], coalitions: [],
    unreadableFields: [], recordCount: 0, isEmpty: true,
  };
}

function finalize(result) {
  const economyCount = result.economy ? 1 : 0;
  result.recordCount = result.provinces.length + result.armies.length + economyCount
    + result.production.length + result.intel.length + result.research.length
    + result.diplomacy.length + result.market.length
    + (result.herald?.length ?? 0) + (result.coalitions?.length ?? 0);
  result.isEmpty = result.recordCount === 0;
  return result;
}

export function resourceTypeFrom(text) {
  if (text.includes("rare material")) return "rareMaterials";
  if (text.includes("manpower")) return "manpower";
  if (text.includes("food")) return "food";
  if (text.includes("goods")) return "goods";
  if (text.includes("metal")) return "metal";
  if (text.includes("oil")) return "oil";
  if (text.includes("money")) return "money";
  return null;
}

/** Turns recognised text from one panel into campaign records. */
export function extract(lines, panel, doctrine, now = Date.now(), catalogue) {
  const tokens = lines.map((line) => String(line));
  switch (panel) {
    case "Resource Bar": return extractResourceBar(tokens, now);
    case "Army Composition":
    case "Army Info": return extractArmy(tokens, doctrine, now, catalogue);
    case "Province": return extractProvince(tokens, now);
    case "Province Administration": return extractProvince(tokens, now, "Province Administration");
    case "Coalition": return extractCoalition(tokens, now);
    case "World Herald": return extractWorldHerald(tokens, now);
    case "Production Queue":
    case "Construction Queue": return extractProduction(tokens, panel, now, catalogue);
    case "Espionage Report": return extractEspionage(tokens, now);
    case "Map": return extractMapArmies(tokens, catalogue);
    case "Research": return extractResearchTree(tokens, now, catalogue);
    case "Diplomacy": return extractDiplomacy(tokens, now);
    case "Market": return extractMarket(tokens, now);
    default: {
      const result = baseResult(panel);
      result.unreadableFields = [`${panel} panels are recognised but not yet extracted.`];
      return finalize(result);
    }
  }
}

function extractResourceBar(tokens, now) {
  const result = baseResult("Resource Bar");
  const stock = {};
  const income = {};
  tokens.forEach((token, index) => {
    const lower = token.toLowerCase();
    const resource = resourceTypeFrom(lower);
    if (!resource) return;
    for (let offset = 1; offset <= 3; offset += 1) {
      const next = index + offset;
      if (next >= tokens.length) break;
      const value = parseCompactNumber(tokens[next]);
      if (value === null) continue;
      if (stock[resource] === undefined) stock[resource] = value;
      else if (income[resource] === undefined) income[resource] = value;
      break;
    }
  });
  if (Object.keys(stock).length === 0) {
    result.unreadableFields = ["The resource bar was recognised but no figures could be read."];
    return finalize(result);
  }
  result.economy = { stock, hourlyIncome: income, provenance: "observed", observedAt: now };
  return finalize(result);
}

function extractArmy(tokens, doctrine, now, catalogue) {
  const result = baseResult("Army Composition");
  const knownNames = [...catalogue.unitNames].sort((a, b) => b.length - a.length);
  let units = [];

  tokens.forEach((token, index) => {
    const lower = token.toLowerCase();
    let matchedName = null;
    let inlineCount = null;
    let inlineLevel = null;
    for (const name of knownNames) {
      const lowerName = name.toLowerCase();
      const position = lower.indexOf(lowerName);
      if (position < 0) continue;
      matchedName = name;
      const remainder = lower.slice(position + lowerName.length);
      const numbers = extractIntegers(remainder);
      if (numbers.length >= 2) { inlineLevel = numbers[0]; inlineCount = numbers[1]; }
      else if (numbers.length === 1) inlineCount = numbers[0];
      break;
    }
    if (!matchedName) return;

    let count = inlineCount;
    let level = inlineLevel;
    if (count === null) {
      for (let offset = 1; offset <= 2; offset += 1) {
        const next = index + offset;
        if (next >= tokens.length) break;
        const numbers = extractIntegers(tokens[next]);
        if (numbers.length >= 2 && level === null) { level = numbers[0]; count = numbers[1]; break; }
        if (numbers.length >= 1) { count = numbers[0]; break; }
      }
    }
    if (count === null || !(count > 0)) return;
    const described = catalogue.describedLevels(matchedName);
    const resolvedLevel = level ?? (described.length ? described[0] : 1);
    units.push({ id: newId(), unit: matchedName, level: resolvedLevel, count, healthFraction: 1.0 });
  });

  if (units.length === 0) {
    result.unreadableFields = ["Unit names were found but no counts could be read."];
    return finalize(result);
  }

  const merged = {};
  for (const unit of units) {
    const key = `${unit.unit}|${unit.level}`;
    if (merged[key]) merged[key].count += unit.count;
    else merged[key] = unit;
  }
  const ordered = Object.values(merged).sort((a, b) => (a.unit < b.unit ? -1 : a.unit > b.unit ? 1 : 0));
  const stamp = new Date(now).toISOString().slice(11, 16);
  result.armies = [{
    id: newId(), name: `Army observed ${stamp}`, owner: "Unknown", doctrine, isFriendly: true,
    units: ordered, terrain: "plains", provinceName: null, destination: null, arrivalAt: null,
    provenance: "observed", observedAt: now,
  }];
  return finalize(result);
}

function extractProvince(tokens, now, panelName = "Province") {
  const result = baseResult(panelName);
  let morale = null;
  tokens.forEach((token, index) => {
    if (morale !== null) return;
    if (!token.toLowerCase().includes("morale")) return;
    const value = firstPercentage(token) ?? tokens.slice(index + 1, index + 3).map(firstPercentage).find((value) => value !== null) ?? null;
    if (value !== null) morale = value;
  });
  if (morale === null) {
    result.unreadableFields = ["The province panel was recognised but morale could not be read."];
    return finalize(result);
  }
  const labels = new Set(["morale", "province", "victory points", "buildings", "resources", "production", "close", "info", "trade", "attack"]);
  const nameToken = tokens.find((token) => {
    const lower = token.toLowerCase().replace(/^[^\p{L}\p{N}]+|[^\p{L}\p{N}]+$/gu, "");
    if (lower.length <= 2) return false;
    if (labels.has(lower)) return false;
    return ![...lower].every((ch) => /[0-9%.:\s]/.test(ch));
  }) ?? "Unnamed Province";
  const lowered = tokens.map((token) => token.toLowerCase());
  const province = {
    id: newId(), name: nameToken.replace(/^[^\p{L}\p{N}]+|[^\p{L}\p{N}]+$/gu, ""),
    isCapital: lowered.some((line) => line.includes("capital")),
    isUrban: lowered.some((line) => line.includes("urban") || line.includes("city")),
    morale, produces: null, terrain: "plains", buildings: parseBuildings(tokens),
    isOwned: true, provenance: "observed", observedAt: now,
  };
  result.provinces = [province];
  return finalize(result);
}

function parseBuildings(tokens) {
  const known = [
    "barracks", "ordnance foundry", "tank plant", "aircraft factory", "naval base",
    "secret lab", "industry", "infrastructure", "fortification", "bunker", "airport", "harbour", "harbor",
  ];
  const buildings = [];
  for (const token of tokens) {
    const lower = token.toLowerCase();
    for (const name of known) {
      if (!lower.includes(name)) continue;
      const numbers = extractIntegers(lower);
      buildings.push({
        id: newId(),
        name: name.replace(/\b\w/g, (char) => char.toUpperCase()),
        level: numbers.length ? numbers[0] : 0, maxLevel: 5,
      });
      break;
    }
  }
  return buildings;
}

function extractProduction(tokens, panel, now, catalogue) {
  const result = baseResult(panel);
  const isBuilding = panel === "Construction Queue";
  const items = [];
  for (const token of tokens) {
    const lower = token.toLowerCase();
    for (const name of catalogue.unitNames) {
      if (!lower.includes(name.toLowerCase())) continue;
      const seconds = parseDurationIn(lower);
      items.push({
        id: newId(), itemName: name, cityName: "Unknown city",
        completesAt: seconds === null ? null : now + seconds * 1000,
        quantity: 1, isBuilding,
      });
      break;
    }
  }
  if (items.length === 0) {
    result.unreadableFields = ["The queue was recognised but no entries could be read."];
    return finalize(result);
  }
  result.production = items;
  return finalize(result);
}

function extractEspionage(tokens, now) {
  const result = baseResult("Espionage Report");
  const joined = tokens.join(" ");
  if (joined.length <= 20) {
    result.unreadableFields = ["The espionage panel was recognised but its report could not be read."];
    return finalize(result);
  }
  const longTokens = tokens.filter((token) => token.length > 15);
  const body = longTokens.length ? longTokens.reduce((longest, token) => (token.length > longest.length ? token : longest)) : joined;
  result.intel = [{
    id: newId(), subject: "Espionage report", summary: body, isConfirmed: true,
    source: "Espionage Report", dayOfGame: 0, recordedAt: now,
  }];
  return finalize(result);
}

function extractMapArmies(tokens, catalogue) {
  const result = baseResult("Map");
  const named = tokens.filter((token) => catalogue.unitNames.some((name) => token.toLowerCase().includes(name.toLowerCase())));
  if (named.length === 0) {
    result.unreadableFields = ["Map frames carry only decorative labels and marker counts. Nothing was recorded, because treating a map label as a live record is what produces false intelligence."];
  }
  return finalize(result);
}

function extractResearchTree(tokens, now, catalogue) {
  const result = baseResult("Research");
  const knownNames = [...catalogue.unitNames].sort((a, b) => b.length - a.length);
  const entries = [];
  for (const token of tokens) {
    const lower = token.toLowerCase();
    const unit = knownNames.find((name) => lower.includes(name.toLowerCase()));
    if (unit) entries.push({ unit, lines: [token] });
    else if (entries.length) entries[entries.length - 1].lines.push(token);
  }
  if (entries.length === 0) {
    result.unreadableFields = ["The research tree was recognised but no research entries could be read."];
    return finalize(result);
  }
  let recorded = 0;
  for (const entry of entries) {
    let level = null;
    let day = null;
    let cost = null;
    const lines = entry.lines;
    lines.forEach((line, index) => {
      const lower = line.toLowerCase();
      if (level === null && (lower.includes("level") || lower.startsWith("l"))) {
        level = extractIntegers(line)[0] ?? null;
        if (level === null && index + 1 < lines.length) level = extractIntegers(lines[index + 1])[0] ?? null;
      }
      if (day === null && (lower.includes("availability") || lower.includes("available"))) {
        day = extractIntegers(line)[0] ?? null;
        if (day === null && index + 1 < lines.length) day = extractIntegers(lines[index + 1])[0] ?? null;
      }
      if (cost === null) cost = resourceCosts(line);
    });
    const missing = [];
    if (level === null) missing.push("level");
    if (day === null) missing.push("day of availability");
    if (cost === null) missing.push("cost");
    if (missing.length) {
      result.unreadableFields.push(`${entry.unit}: ${missing.join(", ")} could not be read, so nothing was recorded.`);
      continue;
    }
    result.research.push({
      id: newId(), unit: entry.unit, level, dayOfAvailability: day, cost,
      provenance: "observed", observedAt: now,
    });
    recorded += 1;
  }
  if (recorded === 0 && result.unreadableFields.length === 0) {
    result.unreadableFields = ["The research tree was recognised but no research entries could be read."];
  }
  return finalize(result);
}

const RELATION_PHRASES = [
  ["shared intelligence", "Shared Intelligence"], ["shared map", "Shared Map"],
  ["right of way", "Right of Way"], ["coalition", "Coalition"], ["alliance", "Alliance"],
  ["war", "War"], ["peace", "Peace"],
];
const DIPLOMACY_LABELS = new Set(["diplomacy", "relations", "relation", "nation", "nations", "status", "player", "you", "list", "country", "countries", "coalition"]);

function extractDiplomacy(tokens, now) {
  const result = baseResult("Diplomacy");
  let relations = [];
  tokens.forEach((token, index) => {
    const lower = token.toLowerCase();
    const match = RELATION_PHRASES.find(([phrase]) => lower.includes(phrase));
    if (!match) return;
    let nation = null;
    for (let back = index - 1; back >= 0; back -= 1) {
      const candidate = tokens[back].trim();
      const candidateLower = candidate.toLowerCase();
      if (candidateLower.length < 2) continue;
      if (RELATION_PHRASES.some(([phrase]) => candidateLower.includes(phrase))) continue;
      if (DIPLOMACY_LABELS.has(candidateLower)) continue;
      if ([...candidateLower].every((ch) => ch === "%" || ch === "." || ch === " " || (ch >= "0" && ch <= "9"))) continue;
      nation = candidate;
      break;
    }
    if (!nation) {
      result.unreadableFields.push(`A relation (${match[1]}) was read with no nation before it, so nothing was recorded.`);
      return;
    }
    relations = relations.filter((entry) => entry.nation.toLowerCase() !== nation.toLowerCase());
    relations.push({ id: newId(), nation, relation: match[1], provenance: "observed", observedAt: now });
  });
  if (relations.length === 0) {
    if (result.unreadableFields.length === 0) result.unreadableFields = ["The diplomacy list was recognised but no relations could be read."];
    return finalize(result);
  }
  result.diplomacy = relations;
  return finalize(result);
}

function marketDirectionIn(lower) {
  const buys = lower.includes("buy");
  const sells = lower.includes("sell");
  if (buys && !sells) return "Buy";
  if (sells && !buys) return "Sell";
  return null;
}

function marketFigures(line) {
  const lower = line.toLowerCase();
  const figures = { direction: marketDirectionIn(lower), quantity: null, price: null, remaining: [] };
  let remaining = numbersIn(line);
  const claim = (value) => {
    if (value === null) return null;
    const index = remaining.indexOf(value);
    if (index >= 0) remaining.splice(index, 1);
    return value;
  };
  const quantity = numberNear("quantity", lower) ?? numberNear("amount", lower);
  if (quantity !== null) figures.quantity = claim(quantity);
  const price = numberNear("price", lower) ?? numberNear("each", lower) ?? numberNear("per unit", lower);
  if (price !== null) figures.price = claim(price);
  if (figures.price === null) {
    figures.price = claim(numberBefore("money", lower) ?? numberAfter("money", lower));
  }
  figures.remaining = remaining;
  return figures;
}

function extractMarket(tokens, now) {
  const result = baseResult("Market");
  const entries = [];
  for (const token of tokens) {
    const lower = token.toLowerCase();
    const resource = resourceTypeFrom(lower);
    if (resource && resource !== "money") entries.push({ resource, lines: [token] });
    else if (entries.length) entries[entries.length - 1].lines.push(token);
  }
  if (entries.length === 0) {
    result.unreadableFields = ["The market panel was recognised but no offers could be read."];
    return finalize(result);
  }
  for (const entry of entries) {
    let direction = null;
    let quantity = null;
    let price = null;
    const bare = [];
    for (const line of entry.lines) {
      const parsed = marketFigures(line);
      if (direction === null) direction = parsed.direction;
      if (quantity === null) quantity = parsed.quantity;
      if (price === null) price = parsed.price;
      bare.push(...parsed.remaining);
    }
    const remaining = [...bare];
    if (quantity === null && remaining.length) quantity = remaining.shift();
    if (price === null && remaining.length) price = remaining.shift();
    const missing = [];
    if (direction === null) missing.push("direction");
    if (quantity === null) missing.push("quantity");
    if (price === null) missing.push("price");
    if (missing.length) {
      result.unreadableFields.push(`${resourceName(entry.resource)}: ${missing.join(", ")} could not be read, so nothing was recorded.`);
      continue;
    }
    result.market.push({
      id: newId(), resource: entry.resource, quantity, price, direction,
      provenance: "observed", observedAt: now,
    });
  }
  if (result.market.length === 0 && result.unreadableFields.length === 0) {
    result.unreadableFields = ["The market panel was recognised but no offers could be read."];
  }
  return finalize(result);
}

// MARK: - Coalition and World Herald

const COALITION_WORDS = new Set(["coalition", "leader", "members", "member", "founder", "shared", "map", "intelligence", "chat", "victory", "invite", "leave", "disband", "the", "and", "you"]);

function cleanCountryName(line) {
  return String(line)
    .replace(/^(coalition|leader|founder|member|members|invited|ally|country|nation)\s*[:\-]\s*/i, "")
    .replace(/\s*\((leader|member|founder|you)\)\s*$/i, "")
    .replace(/^[^\p{L}\p{N}]+|[^\p{L}\p{N}]+$/gu, "")
    .trim();
}

function extractCoalition(tokens, now) {
  const result = baseResult("Coalition");
  const flattened = tokens.flatMap((token) => String(token).split(/[,;]|\s\|\s/)).map((token) => token.trim()).filter(Boolean);
  let name = null;
  let leader = null;
  const members = [];
  let sharedMap = false;
  let sharedIntelligence = false;
  for (const token of tokens) {
    const lower = token.toLowerCase();
    if (lower.includes("shared map") || lower.includes("auto shared map")) sharedMap = true;
    if (lower.includes("shared intelligence")) sharedIntelligence = true;
    const leaderMatch = token.match(/leader\s*[:\-]\s*(.+)/i) || token.match(/^(.+?)\s*\(leader\)/i);
    if (leaderMatch) {
      const value = cleanCountryName(leaderMatch[1]);
      if (value) leader = value;
    }
    const nameMatch = token.match(/coalition\s*(?:name)?\s*[:\-]\s*(.+)/i);
    if (nameMatch && !lower.startsWith("coalition members")) {
      const value = nameMatch[1].trim();
      if (value && !COALITION_WORDS.has(value.toLowerCase())) name = value;
    }
  }
  for (const token of flattened) {
    const lower = token.toLowerCase();
    if (lower === "coalition" || lower === "coalition members" || lower.startsWith("leader") || lower.startsWith("coalition leader")) continue;
    if (lower.includes("shared") || lower.includes("member limit") || lower.includes("coalition name")) continue;
    const value = cleanCountryName(token);
    if (!value || value.length < 2 || value.length > 40) continue;
    if (COALITION_WORDS.has(value.toLowerCase())) continue;
    if (/\d/.test(value)) continue;
    if (!members.some((member) => member.toLowerCase() === value.toLowerCase())) members.push(value);
  }
  if (leader && !members.some((member) => member.toLowerCase() === leader.toLowerCase())) members.unshift(leader);
  for (const member of members) {
    result.diplomacy = result.diplomacy.filter((entry) => entry.nation.toLowerCase() !== member.toLowerCase());
    result.diplomacy.push({ id: newId(), nation: member, relation: "Coalition", provenance: "observed", observedAt: now });
  }
  if (members.length === 0 && !leader && !name) {
    result.unreadableFields = ["The coalition panel was recognised but no members or leader could be read."];
    return finalize(result);
  }
  result.coalitions = [{
    id: newId(), name: name || "Coalition", leader, members,
    sharedMap, sharedIntelligence, provenance: "observed", observedAt: now,
  }];
  return finalize(result);
}

function parseHeraldDate(line) {
  const text = String(line);
  const iso = text.match(/\b(\d{4})-(\d{2})-(\d{2})\b/);
  if (iso) return `${iso[1]}-${iso[2]}-${iso[3]}`;
  const day = text.match(/\bday\s*(\d{1,4})\b/i);
  if (day) return `Day ${day[1]}`;
  const month = text.match(/\b(January|February|March|April|May|June|July|August|September|October|November|December)\s+(\d{1,2})(?:,?\s*(\d{4}))?\b/i);
  if (month) return text.slice(month.index, month.index + month[0].length).trim();
  return null;
}

function heraldUnitLosses(line) {
  const losses = {};
  const text = String(line);
  const pattern = /(\d[\d,]*)\s+(?:x\s+)?([A-Za-z][A-Za-z .'-]*?)(?=\s*(?:,|;|and\b|\.|$))/g;
  let match;
  while ((match = pattern.exec(text)) !== null) {
    const count = Number(match[1].replace(/,/g, ""));
    if (!Number.isFinite(count) || count <= 0) continue;
    const unit = match[2].trim().replace(/\s+/g, " ");
    if (!unit || unit.length < 3) continue;
    if (/^(casualt|loss|dead|killed|wounded|unit|units|soldier|soldiers|troops)$/i.test(unit)) continue;
    losses[unit] = (losses[unit] ?? 0) + count;
  }
  return losses;
}

/**
 * Reads World Herald newspaper rows. Historical losses are stored in
 * `herald` records and never added to the current army strength.
 */
function extractWorldHerald(tokens, now) {
  const result = baseResult("World Herald");
  let currentDate = null;
  let currentDay = null;
  const push = (entry) => {
    result.herald.push({
      id: newId(), date: entry.date ?? currentDate, day: entry.day ?? currentDay,
      countries: entry.countries ?? [], kind: entry.kind, text: entry.text,
      subject: entry.subject ?? null, province: entry.province ?? null,
      target: entry.target ?? null, unitLosses: entry.unitLosses ?? {},
      casualties: entry.casualties ?? null, source: "World Herald",
      provenance: "observed", observedAt: now,
    });
  };
  for (const raw of tokens) {
    const line = String(raw).trim();
    if (!line) continue;
    const lower = line.toLowerCase();
    const date = parseHeraldDate(line);
    if (date && (line.length <= 48 || lower.includes("herald") || lower.includes("day"))) {
      if (/^day\s*\d+/i.test(date)) currentDay = date; else currentDate = date;
      push({ kind: "date", text: line, subject: date, date: currentDate, day: currentDay });
      continue;
    }
    const casualtiesMatch = line.match(/(?:casualties|total casualties|casualty total)\s*[:\-]?\s*([\d,]+)/i)
      ?? line.match(/([\d,]+)\s+(?:total\s+)?casualties/i);
    if (casualtiesMatch) {
      const total = Number(casualtiesMatch[1].replace(/,/g, ""));
      if (Number.isFinite(total)) {
        push({ kind: "casualty", text: line, casualties: total, subject: "Casualty total" });
        continue;
      }
    }
    const capture = line.match(/^(.+?)\s+(?:captured|took|liberated)\s+(.+?)\.?$/i)
      ?? line.match(/^(.+?)\s+captured\s+by\s+(.+?)\.?$/i);
    if (capture && /captur|took|liberated/i.test(line)) {
      const first = cleanCountryName(capture[1]);
      const second = cleanCountryName(capture[2]);
      const reversed = /captured\s+by/i.test(line);
      const country = reversed ? second : first;
      const province = reversed ? first : second;
      if (country && province) {
        push({ kind: "capture", text: line, countries: [country], province, subject: province });
        continue;
      }
    }
    const declaration = line.match(/^(.+?)\s+declared\s+war\s+on\s+(.+?)\.?$/i);
    if (declaration) {
      const attacker = cleanCountryName(declaration[1]);
      const target = cleanCountryName(declaration[2]);
      if (attacker && target) {
        push({ kind: "declaration", text: line, countries: [attacker, target], target, subject: `${attacker} declared war on ${target}` });
        continue;
      }
    }
    const battle = line.match(/^(?:battle(?: of)?|fight(?: at| in)?|combat(?: at| in)?)\s+(.+?)\.?$/i);
    if (battle) {
      push({ kind: "battle", text: line, subject: battle[1], province: cleanCountryName(battle[1]) });
      continue;
    }
    const lossMatch = line.match(/^(.+?)\s+(?:lost|suffered|took)\s+(.+?)\.?$/i);
    if (lossMatch && /(lost|suffered|took)/i.test(line)) {
      const country = cleanCountryName(lossMatch[1]);
      const losses = heraldUnitLosses(lossMatch[2]);
      if (country && Object.keys(losses).length > 0) {
        const total = Object.values(losses).reduce((sum, value) => sum + value, 0);
        push({ kind: "losses", text: line, countries: [country], subject: country, unitLosses: losses, casualties: total });
        continue;
      }
    }
    if (/lost|casualt|battle|captur|declar|invad|bomb|raid|sunk|destroy/i.test(line) && line.length > 6) {
      const losses = heraldUnitLosses(line);
      const countries = [];
      const countryMatch = line.match(/^([A-Z][\p{L}]+(?:\s+[A-Z][\p{L}]+)*)/u);
      if (countryMatch) countries.push(countryMatch[1]);
      push({
        kind: Object.keys(losses).length ? "losses" : "entry", text: line, countries,
        subject: countries[0] ?? null, unitLosses: losses,
        casualties: Object.keys(losses).length ? Object.values(losses).reduce((sum, value) => sum + value, 0) : null,
      });
    }
  }
  if (result.herald.length === 0) {
    result.unreadableFields = ["The World Herald panel was recognised but no dates, battles, losses or declarations could be read."];
  }
  return finalize(result);
}

/** Herald rows are history only: they never replace current army strength. */
export function mergeHeraldHistory(campaign, entries) {
  campaign.herald = Array.isArray(campaign.herald) ? campaign.herald : [];
  let added = 0;
  for (const entry of entries ?? []) {
    const key = `${entry.kind}|${entry.date ?? entry.day ?? ""}|${entry.subject ?? ""}|${entry.text}`;
    const exists = campaign.herald.some((existing) => `${existing.kind}|${existing.date ?? existing.day ?? ""}|${existing.subject ?? ""}|${existing.text}` === key);
    if (exists) continue;
    campaign.herald.push({ ...entry });
    added += 1;
  }
  return added;
}

// MARK: - Action Review evidence

/**
 * Builds the evidence view for one recommendation: supporting records,
 * captured facts and screenshots, applicable rules, uncertainty and missing
 * information.
 */
export function buildActionReview(campaign, recommendation) {
  const order = recommendation ?? {};
  const evidenceIds = new Set(Array.isArray(order.evidence) ? order.evidence : []);
  const records = [];
  for (const province of campaign?.provinces ?? []) {
    if (evidenceIds.has(province.id)) {
      records.push({ id: province.id, kind: "Province", title: province.name, detail: `Morale ${typeof province.morale === "number" ? `${Math.trunc(province.morale)}%` : "not observed"} · ${province.terrain} · ${province.provenance}`, observedAt: province.observedAt });
    }
  }
  for (const army of campaign?.armies ?? []) {
    if (evidenceIds.has(army.id)) {
      const units = (army.units ?? []).map((unit) => `${unit.unit} ×${unit.count}`).join(", ") || "no units recorded";
      records.push({ id: army.id, kind: "Army", title: army.name, detail: `${army.isFriendly ? "Friendly" : "Enemy"} · ${units}`, observedAt: army.observedAt });
    }
  }
  for (const report of campaign?.intel ?? []) {
    if (evidenceIds.has(report.id)) {
      records.push({ id: report.id, kind: "Report", title: report.subject, detail: report.summary, observedAt: report.recordedAt });
    }
  }
  // Captured facts from manual sessions: explicit ids first, then facts whose
  // subject, title or text names an affected target of this recommendation.
  const targets = (order.affectedTargets ?? []).map((target) => String(target).toLowerCase()).filter((target) => target.length >= 3);
  const titleWords = String(order.title ?? campaign?.title ?? "").toLowerCase().split(/[^a-z0-9]+/).filter((word) => word.length >= 5);
  const screenshots = [];
  let capturedCount = 0;
  for (const session of campaign?.captureSessions ?? []) {
    const frameById = new Map((session.frames ?? []).map((frame) => [frame.id, frame]));
    for (const fact of session.facts ?? []) {
      if (fact.removed) continue;
      const haystack = `${fact.subject ?? ""} ${fact.attribute ?? ""} ${fact.text ?? ""} ${fact.value ?? ""}`.toLowerCase();
      const linked = evidenceIds.has(fact.id)
        || targets.some((target) => haystack.includes(target))
        || (titleWords.length > 0 && titleWords.some((word) => haystack.includes(word)));
      if (!linked) continue;
      capturedCount += 1;
      const frame = frameById.get(fact.frameId);
      records.push({
        id: fact.id, kind: `Captured ${fact.kind}`, title: `${fact.subject ?? fact.kind}${fact.attribute ? ` · ${fact.attribute}` : ""}`,
        detail: `${fact.value ?? fact.text ?? ""}${fact.corrected ? " (corrected)" : ""} · ${session.title || session.panel || "session"}`,
        observedAt: fact.observedAt,
      });
      if (frame?.screenshot) {
        if (!screenshots.some((item) => item.frameId === frame.id)) {
          screenshots.push({ frameId: frame.id, capturedAt: frame.capturedAt, panel: frame.panel, source: frame.source || "Capture", image: frame.screenshot });
        }
      }
    }
  }
  const rules = applicableRules(order.department ?? "Chief of Staff")
    .map((id) => COMBAT_AUDIT.find((item) => item.id === id))
    .filter(Boolean)
    .map((item) => ({ id: item.id, title: item.title, status: item.status, official: item.official }));

  const missing = [];
  if (records.length === 0) missing.push("No specific record, captured fact or screenshot supports this recommendation yet.");
  if (order.status === "Awaiting Information") missing.push("The order was deferred because information was missing.");
  if (screenshots.length === 0) missing.push("No screenshot is attached to the supporting records.");
  for (const record of records) {
    const at = toMs(record.observedAt ?? NaN);
    if (!Number.isFinite(at)) missing.push(`${record.title}: observation time not recorded.`);
    else if (!StrategyRules.isFresh(record.observedAt)) missing.push(`${record.title}: observation is older than the freshness window.`);
  }
  const unreadable = (campaign?.captureSessions ?? []).flatMap((session) => (session.frames ?? []).flatMap((frame) => frame.unreadableFields ?? []));
  for (const field of unreadable.slice(0, 3)) missing.push(`Unreadable: ${field}`);
  if (!order.risk) missing.push("No risk statement is recorded.");
  if (!order.expectedBenefit) missing.push("No expected benefit is recorded.");

  const confidence = clamp(Number(order.confidence ?? 0), 0, 1);
  return {
    records,
    screenshots,
    rules,
    capturedCount,
    uncertainty: {
      confidence,
      label: confidence < 0.4 ? "Low" : confidence < 0.7 ? "Moderate" : "High",
      note: confidence >= 0.7
        ? "The recommendation is well supported, but it is advice only and can still be wrong if the screen changed since capture."
        : "Confidence is limited. Re-capture the relevant panel before acting.",
    },
    missing,
  };
}

// MARK: - Parsing helpers

/** Parses "12", "1.2k", "1,200" and "980". */
export function parseCompactNumber(text) {
  const cleaned = String(text).replace(/,/g, "").replace(/ /g, "").replace(/^[^\p{L}\p{N}+\-.]+|[^\p{L}\p{N}+\-.]+$/gu, "");
  if (cleaned === "") return null;
  let multiplier = 1.0;
  let body = cleaned.toLowerCase();
  if (body.endsWith("k") || body.endsWith("m")) {
    multiplier = body.endsWith("k") ? 1_000 : 1_000_000;
    body = body.slice(0, -1);
    if (Number.isNaN(Number(body))) {
      for (const prefix of ["+", "-", "~"]) if (body.startsWith(prefix)) body = body.slice(1);
    }
  }
  const value = Number(body);
  if (Number.isNaN(value) || body === "") return null;
  return value * multiplier;
}

/** Pulls every integer out of a string, in order. */
export function extractIntegers(text) {
  const results = [];
  let current = "";
  for (const character of String(text)) {
    if (character >= "0" && character <= "9") current += character;
    else if (current !== "") { results.push(Number.parseInt(current, 10)); current = ""; }
  }
  if (current !== "") results.push(Number.parseInt(current, 10));
  return results;
}

/** Reads a percentage, as "62%" or "62 %". */
export function firstPercentage(text) {
  let digits = "";
  let sawPercent = false;
  for (const character of String(text)) {
    if ((character >= "0" && character <= "9") || character === ".") digits += character;
    else if (character === "%") sawPercent = true;
  }
  if (!sawPercent || digits === "") return null;
  const value = Number(digits);
  return Number.isNaN(value) ? null : value;
}

/** Reads a duration like "2h 30m" or "45m" as seconds. */
export function parseDurationIn(text) {
  let seconds = 0;
  let found = false;
  let digits = "";
  let pendingUnit = null;
  const flush = () => {
    const value = Number(digits);
    if (digits === "" || Number.isNaN(value)) { digits = ""; pendingUnit = null; return; }
    if (pendingUnit) {
      if (pendingUnit === "d") seconds += value * 86_400;
      else if (pendingUnit === "h") seconds += value * 3_600;
      else if (pendingUnit === "m") seconds += value * 60;
      else if (pendingUnit === "s") seconds += value;
      found = true;
    }
    digits = "";
    pendingUnit = null;
  };
  for (const character of String(text)) {
    if (character >= "0" && character <= "9") digits += character;
    else if ("dhms".includes(character)) { pendingUnit = character; flush(); }
    else if (character !== " ") flush();
  }
  return found ? seconds : null;
}

export function resourceCosts(text) {
  const keys = [["mp", "manpower"], ["gd", "goods"], ["f", "food"], ["m", "metal"], ["o", "oil"], ["r", "rareMaterials"], ["c", "money"]];
  const costs = {};
  for (const part of String(text).split(",")) {
    const token = part.trim().toLowerCase();
    const match = keys.find(([key]) => token.startsWith(key));
    if (!match) continue;
    const value = Number(token.slice(match[0].length));
    if (!Number.isNaN(value) && token.length > match[0].length) costs[match[1]] = value;
  }
  return Object.keys(costs).length ? costs : null;
}

/** Pulls every number out of a string, in order ("1.2k" scales to 1200). */
export function numbersIn(text) {
  const results = [];
  let current = "";
  const flush = () => {
    if (current === "") return;
    let body = current;
    current = "";
    let multiplier = 1.0;
    if (body.endsWith("k") || body.endsWith("m")) {
      multiplier = body.endsWith("k") ? 1_000 : 1_000_000;
      body = body.slice(0, -1);
    }
    const value = Number(body.replace(/,/g, ""));
    if (body !== "" && !Number.isNaN(value)) results.push(value * multiplier);
  };
  for (const character of String(text)) {
    if ((character >= "0" && character <= "9") || character === "." || character === ",") current += character;
    else if (current !== "" && "kKmM".includes(character)) current += character.toLowerCase();
    else flush();
  }
  flush();
  return results;
}

const numberNear = (label, lower) => numberAfter(label, lower) ?? numberBefore(label, lower);
function numberAfter(label, lower) {
  const position = lower.indexOf(label);
  if (position < 0) return null;
  const after = numbersIn(lower.slice(position + label.length));
  return after.length ? after[0] : null;
}
function numberBefore(label, lower) {
  const position = lower.indexOf(label);
  if (position < 0) return null;
  const before = numbersIn(lower.slice(0, position));
  return before.length ? before[before.length - 1] : null;
}



// MARK: - Dates

/** Milliseconds from a Date, an ISO string or a number. */
export const toMs = (value) => {
  if (typeof value === "number") return value;
  if (value instanceof Date) return value.getTime();
  if (typeof value === "string") return Date.parse(value);
  return NaN;
};
export const isoTime = (value) => new Date(typeof value === "number" ? value : toMs(value)).toISOString();

// MARK: - Rule helpers

export const StrategyRules = {
  criticalMorale: 40,
  watchMorale: 60,
  fullEfficiencyStackSize: 10,
  shortageHours: 6,
  surplusHours: 24,
  intelligenceFreshnessSeconds: 12 * 3600,

  worst(statuses) {
    if (statuses.includes("critical")) return "critical";
    if (statuses.includes("caution")) return "caution";
    if (statuses.includes("sound")) return "sound";
    return "unknown";
  },

  isFresh(date, now = Date.now()) {
    return (now - toMs(date)) / 1000 < this.intelligenceFreshnessSeconds;
  },

  hoursRemaining(stock, income) {
    if (stock == null || income == null || !(income > 0)) return null;
    return stock / income;
  },

  terrainLabel(modifier) {
    if (modifier == null || modifier === 0) return "no bonus";
    const percent = Math.round(modifier * 100);
    return percent > 0 ? `+${percent}%` : `${percent}%`;
  },

  compactFigure(value) {
    if (value >= 1_000_000) return `${(value / 1_000_000).toFixed(1)}M`;
    if (value >= 1_000) return `${(value / 1_000).toFixed(1)}k`;
    return value.toFixed(0);
  },
};

const STEPS = (list) => list.map(([instruction, location, expectedResult]) => ({
  id: newId(), instruction, location, expectedResult,
}));

const PROPOSAL = (objective, dedupeKey, options = {}) => ({
  objective, dedupeKey,
  affectedTargets: options.affectedTargets ?? [],
  requiredResources: options.requiredResources ?? {},
  estimatedMinutes: options.estimatedMinutes ?? 0,
  expectedBenefit: options.expectedBenefit ?? "",
  risk: options.risk ?? "",
  steps: options.steps ?? [],
});

const FINDING = (department, title, detail, severity, confidence, evidence = [], proposal = null) => ({
  id: newId(), department, title, detail, severity, confidence, evidence, proposal,
});

const stack = (army) => army.units.reduce((sum, unit) => sum + unit.count, 0);

function resolveUnit(unit, level, doctrine, catalogue) {
  return catalogue.record(unit, level, doctrine);
}

// MARK: - Army Command

export const ArmyAdvisor = {
  findings(campaign, now = Date.now(), catalogue) {
    const findings = [];
    const friendly = campaign.armies.filter((army) => army.isFriendly);
    const enemy = campaign.armies.filter((army) => !army.isFriendly);
    const owned = campaign.provinces.filter((province) => province.isOwned);

    if (owned.length > 0) {
      const named = new Set(friendly.filter((army) => army.provinceName).map((army) => army.provinceName.toLowerCase()));
      for (const capital of owned.filter((province) => province.isCapital)) {
        if (named.has(capital.name.toLowerCase())) continue;
        findings.push(FINDING("Army Command", `Capital ${capital.name} appears ungarrisoned`,
          `No friendly army was recorded in ${capital.name}. A province centre held without a garrison is taken the moment an enemy reaches it.`,
          "caution", 0.55, [capital.id],
          PROPOSAL(`Move a garrison into ${capital.name} and confirm the province centre is held.`,
            `army.garrison.${capital.name.toLowerCase()}`, {
              affectedTargets: [capital.name], estimatedMinutes: 120,
              expectedBenefit: "Removes an unguarded capture point in your core territory.",
              risk: "Ties down a formation that might be needed on the line. Choose the smallest force that will hold.",
              steps: STEPS([
                ["Select the nearest friendly army of 3 or more units.", "Map", "The army interface opens at the bottom of the screen."],
                [`Tap Move and target the centre of ${capital.name}.`, "Army interface", "A movement order with an arrival time appears on the map."],
                [`Confirm the army is marked as stationed in ${capital.name} on arrival.`, "Map", "The province centre shows a friendly army marker."],
              ]),
            })));
      }
    }

    for (const army of friendly.filter((item) => stack(item) > StrategyRules.fullEfficiencyStackSize * 2)) {
      const total = stack(army);
      findings.push(FINDING("Army Command", `${army.name} is over-stacked at ${total} units`,
        "Only the ten strongest damage values count in a fight. Beyond roughly 20 units the extra mass mostly adds upkeep and marching time, not fighting power. Split it, or widen the front with it.",
        "caution", 0.8, [army.id],
        PROPOSAL(`Split ${army.name} into two balanced formations, each under ${StrategyRules.fullEfficiencyStackSize * 2} units.`,
          `army.split.${army.id}`, {
            affectedTargets: [army.name], estimatedMinutes: 30,
            expectedBenefit: "Two usable formations instead of one that fights below its strength.",
            risk: "Split armies are easier to defeat in detail. Keep the halves close enough to support one another.",
            steps: STEPS([
              [`Select ${army.name}.`, "Map", "The army interface lists its units."],
              ["Use Split Army, then distribute units so each half has anti-armour and anti-infantry coverage.", "Army interface", "Two armies exist where one did."],
              ["Give each half a station or a march order.", "Map", "Neither half is left idle in the open."],
            ]),
          })));
    }

    const mismatch = this.counterMismatch(friendly, enemy, catalogue);
    if (mismatch) findings.push(mismatch);

    if (enemy.length === 0 && campaign.nation.dayOfGame > 2) {
      findings.push(FINDING("Intelligence", "No enemy formations are on file",
        "Nothing has been recorded about enemy armies. Every land recommendation from this department carries the same caveat until something is: it is advice about your army in isolation.",
        "caution", 0.9, [],
        PROPOSAL("Collect intelligence on the nearest enemy nation before committing to an offensive.",
          `intel.no.enemy.${campaign.nation.dayOfGame}`, {
            estimatedMinutes: 10,
            expectedBenefit: "Turns blind advice into advice grounded in what is actually opposite you.",
            risk: "Espionage costs gold. Reconnaissance with fast units costs only time and fuel.",
            steps: STEPS([
              ["Send a fast unit — Armored Car or Motorized Infantry — towards the nearest enemy border.", "Map", "Enemy province centres and army markers become visible."],
              ["Screenshot the enemy army panel for each formation you find.", "Map", "The panel shows unit types, counts and health."],
              ["Import those screenshots here with Collect All Intelligence.", "War Cabinet", "Enemy formations appear in the Intelligence tab."],
            ]),
          })));
    }
    return findings;
  },

  counterMismatch(own, enemy, catalogue) {
    if (enemy.length === 0) return null;
    const mix = (armies) => {
      const counts = {};
      for (const army of armies) {
        for (const unit of army.units) {
          const record = resolveUnit(unit.unit, unit.level, army.doctrine, catalogue);
          if (!record) continue;
          counts[record.armorClass] = (counts[record.armorClass] ?? 0) + unit.count;
        }
      }
      return counts;
    };
    const theirs = mix(enemy);
    if (Object.keys(theirs).length === 0) return null;
    const theirArmour = (theirs.HeavyArmor ?? 0) + (theirs.LightArmor ?? 0);
    let ourAntiArmour = 0;
    for (const army of own) {
      for (const unit of army.units) {
        const record = resolveUnit(unit.unit, unit.level, army.doctrine, catalogue);
        if (!record) continue;
        const antiTank = attackAgainst(record, "HeavyArmor") + attackAgainst(record, "LightArmor");
        const antiInfantry = attackAgainst(record, "Unarmored");
        if (antiTank > antiInfantry) ourAntiArmour += unit.count;
      }
    }
    if (!(theirArmour >= 6) || !(ourAntiArmour * 3 < theirArmour)) return null;
    return FINDING("Army Command", `Thin anti-armour against ${theirArmour} enemy armoured units`,
      "The enemy order of battle on file is heavily armoured. Your formations are strong against infantry but only lightly equipped to break armour. Tanks want Anti-Tank guns, Tank Destroyers, or aircraft carrying anti-armour ordnance.",
      "critical", 0.65, enemy.map((army) => army.id),
      PROPOSAL("Raise anti-armour production before the next engagement: Anti-Tank guns or Tank Destroyers in the nearest Tank Plant or Ordnance Foundry.",
        `army.antitank.${enemy.length}`, {
          affectedTargets: enemy.map((army) => army.name), estimatedMinutes: 240,
          expectedBenefit: "Closes the counter gap the enemy's composition opens.",
          risk: "Anti-Tank guns are poor attackers. They defend well and should not be marched into the open.",
          steps: STEPS([
            ["Open the build menu in a city with an Ordnance Foundry or Tank Plant.", "City build menu", "Anti-Tank or Tank Destroyer is listed."],
            ["Queue enough to make up the shortfall.", "Build menu", "The units appear in the city's production queue."],
          ]),
        }));
  },
};

// MARK: - Industry

export const IndustryAdvisor = {
  findings(campaign) {
    const findings = [];
    const owned = campaign.provinces.filter((province) => province.isOwned);
    if (owned.length === 0) return findings;

    for (const province of owned.filter((item) => item.isUrban)) {
      if (!province.buildings || province.buildings.length === 0) continue;
      const upgradable = province.buildings.filter((building) => !(building.level >= building.maxLevel) && building.level > 0);
      if (upgradable.length === 0) continue;
      const priority = upgradable.find((building) => building.name.toLowerCase().includes("industry")) ?? upgradable[0];
      const display = priority.level > 0 ? `${priority.name} L${priority.level}` : priority.name;
      findings.push(FINDING("Industry", `${province.name}: ${display}`,
        `${priority.name} in ${province.name} is at level ${priority.level} of ${priority.maxLevel}. Province output is multiplied by Industry level, so this upgrade pays back every hour of the round, not just once.`,
        "caution", 0.7, [province.id],
        PROPOSAL(`Upgrade ${priority.name} to level ${priority.level + 1} in ${province.name}.`,
          `industry.${province.name.toLowerCase()}.${priority.name.toLowerCase()}.${priority.level}`, {
            affectedTargets: [province.name, priority.name], estimatedMinutes: 240,
            expectedBenefit: "Permanent increase to this province's output for the rest of the round.",
            risk: "Construction competes with unit production for resources. Do not start it while a defensive emergency is running.",
            steps: STEPS([
              [`Select ${province.name} and open its buildings panel.`, "Province panel", "The building list appears with current levels."],
              [`Tap ${priority.name} and choose upgrade.`, "Province panel", "The cost and construction time are shown for confirmation."],
              ["Confirm the upgrade.", "Province panel", `${priority.name} shows a construction timer.`],
            ]),
          })));
    }

    for (const province of owned.filter((item) => typeof item.morale === "number" && item.morale < StrategyRules.watchMorale)) {
      const critical = province.morale < StrategyRules.criticalMorale;
      findings.push(FINDING("Industry", `${province.name} morale at ${Math.trunc(province.morale)}%`,
        critical
          ? `Province output scales with morale, and at ${Math.trunc(province.morale)}% this province is in uprising territory. It is producing a fraction of what its buildings are worth and is at risk of rising against you.`
          : `Province output scales with morale. At ${Math.trunc(province.morale)}% this province is producing well below what its buildings are worth, and drifting towards uprising territory.`,
        critical ? "critical" : "caution", 0.75, [province.id],
        PROPOSAL(`Raise morale in ${province.name} back above ${Math.trunc(StrategyRules.watchMorale)}%.`,
          `morale.${province.name.toLowerCase()}`, {
            affectedTargets: [province.name], estimatedMinutes: 1440,
            expectedBenefit: "Restores the province's full production.",
            risk: "Gold-fuelled morale boosts are the fee option. Waiting for natural recovery costs only time.",
            steps: STEPS([
              [`Open ${province.name} and check for recent conquest or unrest.`, "Province panel", "The morale trend and its cause are shown."],
              ["If the province was recently taken, garrison it and let morale recover; otherwise use a morale boost.", "Province panel", "Morale begins rising at the next day change."],
            ]),
          })));
    }
    return findings;
  },
};

// MARK: - Production

export const ProductionAdvisor = {
  findings(campaign, catalogue, now = Date.now()) {
    const findings = [];
    const citiesWithQueues = new Set(campaign.production.map((item) => item.cityName.toLowerCase()));
    const knownCities = campaign.provinces.filter((province) => province.isOwned && province.isUrban && isUsableProvenance(province.provenance));
    for (const city of knownCities) {
      if (citiesWithQueues.has(city.name.toLowerCase())) continue;
      findings.push(FINDING("Production", `${city.name} has an empty production queue`,
        `No production was recorded in ${city.name}. Every hour an empty queue runs is output the round does not get back.`,
        "caution", 0.6, [city.id],
        PROPOSAL(`Queue units in ${city.name}'s production buildings.`,
          `production.idle.${city.name.toLowerCase()}`, {
            affectedTargets: [city.name], estimatedMinutes: 15,
            expectedBenefit: "Converts idle capacity into formations.",
            risk: "Queueing units you do not need spends upkeep. Queue what the army plan calls for.",
            steps: STEPS([
              [`Select ${city.name} and open the build menu.`, "City build menu", "Available units are listed by production building."],
              ["Queue units until each production building is busy.", "Build menu", "Each building shows a queue and a finish time."],
            ]),
          })));
    }
    const shortage = this.resourceShortage(campaign);
    if (shortage) findings.push(shortage);
    findings.push(...this.marketBuying(campaign));
    return findings;
  },

  resourceShortage(campaign) {
    const economy = campaign.economy;
    if (!economy || !isUsableProvenance(economy.provenance) || Object.keys(economy.stock ?? {}).length === 0) return null;
    let worst = null;
    for (const resource of STOCKPILED) {
      const stock = economy.stock[resource];
      const income = economy.hourlyIncome[resource];
      if (stock == null || income == null) continue;
      if (income <= 0 && stock < 1000) { worst = { resource, hours: 0 }; continue; }
      const hours = StrategyRules.hoursRemaining(stock, income);
      if (hours === null) continue;
      if (hours < StrategyRules.shortageHours && hours < (worst?.hours ?? Infinity)) worst = { resource, hours };
    }
    if (!worst) return null;
    const name = resourceName(worst.resource);
    return FINDING("Production", `${name} runs out in ${Math.trunc(worst.hours)} hours`,
      `At the recorded income rate, ${name} stock is exhausted in about ${Math.trunc(worst.hours)} hours. Production that stalls mid-queue still costs the upkeep it had already begun.`,
      worst.hours < 2 ? "critical" : "caution", 0.85, [],
      PROPOSAL(`Restore ${name} supply before the stock runs out.`,
        `production.shortage.${worst.resource}`, {
          estimatedMinutes: 30,
          expectedBenefit: "Keeps production and upkeep running without interruption.",
          risk: "Buying on the market costs money and a fee; selling another resource may create a second shortage.",
          steps: STEPS([
            [`Open the stock market and check the offers for ${name}.`, "Market", "Offers are listed cheapest first."],
            ["Buy enough to cover 24 hours of consumption, or sell a surplus resource to raise the money.", "Market", "The resource bar shows the increased stock."],
          ]),
        }));
  },

  shortResources(campaign) {
    const economy = campaign.economy;
    if (!economy || !isUsableProvenance(economy.provenance) || Object.keys(economy.stock ?? {}).length === 0) return [];
    const short = [];
    for (const resource of STOCKPILED) {
      const stock = economy.stock[resource];
      const income = economy.hourlyIncome[resource];
      if (stock == null || income == null) continue;
      if (income <= 0 && stock < 1000) { short.push(resource); continue; }
      const hours = StrategyRules.hoursRemaining(stock, income);
      if (hours !== null && hours < StrategyRules.shortageHours) short.push(resource);
    }
    return short;
  },

  marketBuying(campaign) {
    const findings = [];
    const short = this.shortResources(campaign);
    if (short.length === 0 || !campaign.market || campaign.market.length === 0) return findings;
    for (const resource of short) {
      const offers = campaign.market.filter((offer) => offer.resource === resource && offer.direction === "Buy" && offer.quantity > 0);
      if (offers.length === 0) continue;
      let offer = offers[0];
      for (const candidate of offers) {
        if (candidate.price / candidate.quantity < offer.price / offer.quantity) offer = candidate;
      }
      const quantity = StrategyRules.compactFigure(offer.quantity);
      const price = StrategyRules.compactFigure(offer.price);
      const name = resourceName(resource);
      findings.push(FINDING("Production", `Buy ${name} on the market`,
        `${name} is short at the recorded income. The market shows an offer to buy ${quantity} ${name} for ${price} — the cheapest per unit on file.`,
        "caution", 0.8, [offer.id],
        PROPOSAL(`Buy ${name} from the market offer at ${price}.`,
          `market.buy.${resource}`, {
            affectedTargets: [name], estimatedMinutes: 5,
            expectedBenefit: "Covers the shortfall from an offer that is actually listed.",
            risk: "The offer may be taken before you reach it. Check the price per unit against other offers before committing.",
            steps: STEPS([
              [`Open the stock market and select the offer for ${name}.`, "Market", "The offer's quantity and price are shown for confirmation."],
              ["Buy the offer and confirm the stock bar rose.", "Market", "The resource bar shows the increased stock."],
            ]),
          })));
    }
    return findings;
  },
};

// MARK: - Logistics

export const LogisticsAdvisor = {
  findings(campaign, now = Date.now()) {
    const findings = [];
    const friendly = campaign.armies.filter((army) => army.isFriendly);
    for (const army of friendly.filter((item) => item.terrain === "enemyTerritory")) {
      findings.push(FINDING("Logistics", `${army.name} is operating in enemy territory`,
        "Land units move at half speed in enemy territory and cannot be reinforced as quickly. An army this far forward needs either a clear line home or enough strength to take the province centre it is standing on.",
        "caution", 0.7, [army.id],
        PROPOSAL(`Confirm ${army.name} either takes its province centre or has a withdrawal route.`,
          `logistics.exposed.${army.id}`, {
            affectedTargets: [army.name], estimatedMinutes: 60,
            expectedBenefit: "Prevents a formation being surrounded while out of supply.",
            risk: "Withdrawing forfeits ground already paid for. Reinforcing commits more units to the salient.",
            steps: STEPS([
              [`Select ${army.name} and read its arrival and combat status.`, "Army interface", "The panel shows whether it is attacking, defending or idle."],
              ["Check the provinces between it and your nearest city.", "Map", "You can name the route a reinforcement would take."],
            ]),
          })));
    }
    const stale = friendly.filter((army) => army.arrivalAt && toMs(army.arrivalAt) < now - 3600 * 1000);
    if (stale.length > 0) {
      findings.push(FINDING("Logistics", `${stale.length} movement record${stale.length === 1 ? "" : "s"} are out of date`,
        "These armies were recorded with an arrival time that has passed. Their position on file is no longer what the game shows.",
        "unknown", 0.6, stale.map((army) => army.id), null));
    }
    findings.push(...this.marketSelling(campaign));
    return findings;
  },

  surplusResources(campaign) {
    const economy = campaign.economy;
    if (!economy || !isUsableProvenance(economy.provenance) || Object.keys(economy.stock ?? {}).length === 0) return [];
    const surplus = [];
    for (const resource of STOCKPILED) {
      const stock = economy.stock[resource];
      const income = economy.hourlyIncome[resource];
      if (stock == null || income == null || !(income > 0)) continue;
      const hours = stock / income;
      if (hours >= StrategyRules.surplusHours) surplus.push({ resource, hours });
    }
    return surplus;
  },

  marketSelling(campaign) {
    const findings = [];
    const surplus = this.surplusResources(campaign);
    if (surplus.length === 0 || !campaign.market || campaign.market.length === 0) return findings;
    for (const { resource, hours } of surplus) {
      const offers = campaign.market.filter((offer) => offer.resource === resource && offer.direction === "Sell" && offer.quantity > 0);
      if (offers.length === 0) continue;
      let offer = offers[0];
      for (const candidate of offers) {
        if (candidate.price / candidate.quantity > offer.price / offer.quantity) offer = candidate;
      }
      const quantity = StrategyRules.compactFigure(offer.quantity);
      const price = StrategyRules.compactFigure(offer.price);
      const name = resourceName(resource);
      findings.push(FINDING("Logistics", `Sell surplus ${name} on the market`,
        `${name} stock is at ${Math.trunc(hours)} hours of income, above the ${Math.trunc(StrategyRules.surplusHours)}-hour surplus line. The market shows an offer to sell ${quantity} ${name} for ${price} — the best price per unit on file.`,
        "sound", 0.7, [offer.id],
        PROPOSAL(`Sell surplus ${name} into the market offer at ${price}.`,
          `market.sell.${resource}`, {
            affectedTargets: [name], estimatedMinutes: 5,
            expectedBenefit: "Turns stock above what production needs into money without slowing output.",
            risk: "Selling lowers the stock. Keep a reserve above the shortage line in case income falls.",
            steps: STEPS([
              [`Open the stock market and select the offer to sell ${name}.`, "Market", "The offer's quantity and price are shown for confirmation."],
              ["Sell the offer and confirm the stock bar still holds a reserve.", "Market", "Money rises and the stock stays above the shortage line."],
            ]),
          })));
    }
    return findings;
  },
};

// MARK: - Intelligence

export const IntelligenceAdvisor = {
  findings(campaign, now = Date.now()) {
    const findings = [];
    const intel = campaign.intel ?? [];
    const confirmed = intel.filter((report) => report.isConfirmed);
    const inferred = intel.filter((report) => !report.isConfirmed);

    if (intel.length === 0 && campaign.nation.dayOfGame > 1) {
      findings.push(FINDING("Intelligence", "No intelligence has been recorded",
        "The cabinet is advising without a single observation about the enemy. Everything below should be read as a plan, not a response.",
        "critical", 1.0, [], null));
    }
    if (inferred.length > 0) {
      findings.push(FINDING("Intelligence", `${inferred.length} item${inferred.length === 1 ? "" : "s"} rest on inference, not observation`,
        "These were reasoned out rather than seen. They are kept, marked, and never counted as a sighting when the cabinet weighs an attack.",
        "caution", 1.0, inferred.map((report) => report.id), null));
    }
    const last = campaign.lastCollection;
    if (last && now - toMs(last.endedAt) > StrategyRules.intelligenceFreshnessSeconds * 1000) {
      const hours = Math.trunc((now - toMs(last.endedAt)) / 3600000);
      findings.push(FINDING("Intelligence", `Intelligence is over ${hours} hours old`,
        "Armies move. Any recommendation about the enemy's position is now a recommendation about where it used to be.",
        "caution", 1.0, [],
        PROPOSAL("Run a fresh collection before acting on any enemy-facing recommendation.",
          `intel.stale.${hours}`, {
            estimatedMinutes: 5,
            expectedBenefit: "Restores the cabinet's picture of the enemy.",
            risk: "None. Collection is read-only.",
            steps: STEPS([
              ["Open the map screen showing your front line.", "Map", "Enemy armies and province centres are visible."],
              ["Capture the screen and import it with Collect All Intelligence.", "War Cabinet", "New observations replace the stale ones."],
            ]),
          })));
    }
    const confirmedCount = confirmed.length;
    if (confirmedCount > 0) {
      findings.push(FINDING("Intelligence", `${confirmedCount} confirmed observation${confirmedCount === 1 ? "" : "s"} on file`,
        "Direct sightings and espionage reports, which the cabinet is willing to reason from.",
        "sound", 1.0, confirmed.map((report) => report.id), null));
    }
    return findings;
  },
};

// MARK: - Stale intelligence reminder

/** The local reminder a round's staleness sets; nothing is scheduled without a collection on file. */
export const StaleReminder = {
  /** The moment the round's intelligence goes stale, or null when the round has no collection on file. */
  dueAt(campaign) {
    const endedAt = campaign?.lastCollection?.endedAt;
    if (!endedAt) return null;
    const ms = toMs(endedAt);
    if (!Number.isFinite(ms)) return null;
    return ms + StrategyRules.intelligenceFreshnessSeconds * 1000;
  },

  /** True once the round's latest collection is older than the freshness window. */
  isStale(campaign, now = Date.now()) {
    const dueAt = this.dueAt(campaign);
    return dueAt !== null && now >= dueAt;
  },

  /** The notification for a round: it names the round and when it was last collected. */
  notice(campaign, collectedLabel = "") {
    const dueAt = this.dueAt(campaign);
    if (dueAt === null) return null;
    const round = String(campaign?.name ?? "").trim() || "Untitled round";
    const hours = Math.round(StrategyRules.intelligenceFreshnessSeconds / 3600);
    const collected = collectedLabel || isoTime(campaign.lastCollection.endedAt);
    return {
      dueAt,
      title: `Intelligence is stale — ${round}`,
      message: `Last collected ${collected}. That is older than the ${hours}-hour freshness window, so the cabinet is advising from an old picture. Collect again to refresh it.`,
    };
  },

  /**
   * What the desktop shell is asked to schedule, or null when nothing is set:
   * the toggle is off, or the round has no collection on file.
   */
  schedule(campaign, options = {}) {
    if (options.enabled === false) return null;
    const notice = this.notice(campaign, options.collectedLabel ?? "");
    return notice ? { dueAt: notice.dueAt, title: notice.title, message: notice.message } : null;
  },
};

// MARK: - Research

export const ResearchAdvisor = {
  findings(campaign, catalogue) {
    const findings = [...this.observationFindings(campaign, catalogue)];
    const friendly = campaign.armies.filter((army) => army.isFriendly);
    if (friendly.length === 0) return findings;

    let lowest = null;
    for (const army of friendly) {
      for (const unit of army.units) {
        const record = resolveUnit(unit.unit, unit.level, army.doctrine, catalogue);
        if (!record) continue;
        if (isBoosterOnly(record)) continue;
        if (!lowest || unit.level < lowest.level || (unit.level === lowest.level && unit.count > lowest.count)) {
          lowest = { unit: unit.unit, level: unit.level, count: unit.count };
        }
      }
    }
    if (!lowest) return findings;
    const best = catalogue.highestLevel(lowest.unit) ?? lowest.level;
    if (!(best > lowest.level)) return findings;

    const current = resolveUnit(lowest.unit, lowest.level, campaign.nation.doctrine, catalogue);
    const target = resolveUnit(lowest.unit, best, campaign.nation.doctrine, catalogue);
    let hpGain = "more hitpoints";
    if (current && target && current.hitpoints > 0) {
      const percent = (target.hitpoints / current.hitpoints - 1) * 100;
      hpGain = `${percent.toFixed(0)}% more hitpoints`;
    }
    const category = catalogue.categoryOf(lowest.unit) ?? "matching";
    findings.push(FINDING("Research", `${lowest.unit} is still at level ${lowest.level}`,
      `${lowest.count} ${lowest.unit} at level ${lowest.level} are in service. Researching up to level ${best} gives ${hpGain} and better damage, and existing units can be upgraded in the field afterwards. This is usually the cheapest strength available.`,
      "caution", 0.7, [],
      PROPOSAL(`Research ${lowest.unit} to a higher level, then upgrade the units already in service.`,
        `research.${lowest.unit.toLowerCase()}.${lowest.level}`, {
          affectedTargets: [lowest.unit], estimatedMinutes: 600,
          expectedBenefit: "Raises the combat value of units you have already paid for.",
          risk: "Research occupies one of only two slots. An upgrade you need now beats a level you will reach anyway.",
          steps: STEPS([
            [`Open the research panel and select the ${category} category.`, "Research panel", "The research tree for that category is shown."],
            [`Select the next available level of ${lowest.unit} and start it.`, "Research panel", "A research timer appears in one of the two slots."],
            [`Once complete, select each army containing ${lowest.unit} and use Upgrade.`, "Army interface", "Units show the new level icon."],
          ]),
        })));
    return findings;
  },

  observationFindings(campaign, catalogue) {
    const day = campaign.nation.dayOfGame;
    const entries = [...(campaign.research ?? [])].sort((a, b) => {
      if (a.dayOfAvailability !== b.dayOfAvailability) return a.dayOfAvailability - b.dayOfAvailability;
      if (a.unit !== b.unit) return a.unit < b.unit ? -1 : 1;
      return a.level - b.level;
    });
    if (entries.length === 0) return [];
    const costText = (cost) => Object.entries(cost)
      .sort((a, b) => resourceName(a[0]).localeCompare(resourceName(b[0])))
      .map(([resource, value]) => `${resourceName(resource)} ${Math.trunc(value)}`).join(", ");
    const findings = [];
    const next = entries.find((entry) => entry.dayOfAvailability <= day);
    if (next) {
      findings.push(FINDING("Research", `${next.unit} level ${next.level} is available to research`,
        `The research tree shows ${next.unit} at level ${next.level}, available from day ${next.dayOfAvailability}. Its cost is ${costText(next.cost)}. Starting it fills one of your two research slots.`,
        "caution", 0.8, [next.id],
        PROPOSAL(`Start research on ${next.unit} level ${next.level}.`,
          `research.observed.${next.unit.toLowerCase()}.${next.level}`, {
            affectedTargets: [next.unit], estimatedMinutes: 5,
            expectedBenefit: `Puts a research slot to work on the next level of ${next.unit}.`,
            risk: `Research occupies one of only two slots. ${costText(next.cost)} is spent from stock before the level can be used.`,
            steps: STEPS([
              [`Open the research panel and select the ${catalogue.categoryOf(next.unit) ?? "matching"} category.`, "Research panel", "The research tree for that category is shown."],
              [`Select level ${next.level} of ${next.unit} and start it.`, "Research panel", "A research timer appears in one of the two slots."],
            ]),
          })));
    }
    const upcoming = entries.filter((entry) => entry.dayOfAvailability > day);
    if (upcoming.length > 0) {
      const list = upcoming.slice(0, 3).map((entry) => `${entry.unit} level ${entry.level} on day ${entry.dayOfAvailability}`).join(", ");
      findings.push(FINDING("Research", `${upcoming.length} research entr${upcoming.length === 1 ? "y is" : "ies are"} not yet available`,
        `The research tree shows ${list}. Nothing can be started for these until their day of availability, so no slot is being wasted on them yet.`,
        "sound", 0.8, upcoming.slice(0, 3).map((entry) => entry.id), null));
    }
    return findings;
  },
};

// MARK: - Air and Naval

export const AirAdvisor = {
  findings(campaign, catalogue) {
    const findings = [];
    let enemyAir = 0;
    for (const army of campaign.armies.filter((item) => !item.isFriendly)) {
      for (const unit of army.units) {
        const record = resolveUnit(unit.unit, unit.level, army.doctrine, catalogue);
        if (record && record.armorClass === "Airplane") enemyAir += unit.count;
      }
    }
    let ownInterceptor = 0;
    let ownAntiAir = 0;
    for (const army of campaign.armies.filter((item) => item.isFriendly)) {
      for (const unit of army.units) {
        if (unit.unit === "Interceptor" || unit.unit === "Rocket Fighter") ownInterceptor += unit.count;
        if (unit.unit === "Anti Air" || unit.unit === "SP Anti Air") ownAntiAir += unit.count;
      }
    }
    if (enemyAir > 0 && ownInterceptor + ownAntiAir === 0) {
      findings.push(FINDING("Air Command", `${enemyAir} enemy aircraft with no answer on file`,
        "Enemy air is on record, and nothing in your order of battle is built to meet it. Interceptors deal with aircraft; Anti-Air covers an army in place. Without either, enemy bombers attack with impunity.",
        "critical", 0.7, campaign.armies.filter((item) => !item.isFriendly).map((army) => army.id),
        PROPOSAL("Establish air defence: Interceptors for reach, Anti-Air for the cities they will bomb.",
          `air.defence.${enemyAir}`, {
            estimatedMinutes: 300,
            expectedBenefit: "Turn enemy air strikes from free damage into a cost.",
            risk: "Interceptors need an Aircraft Factory and an airbase in range. Anti-Air is slower to move but needs no runway.",
            steps: STEPS([
              ["Check which cities have an Aircraft Factory.", "Map", "Eligible cities are identified."],
              ["Queue Interceptors there, and Anti-Air in the cities nearest the enemy air.", "Build menu", "Both appear in production queues."],
              ["Set an aircraft to Patrol over the threatened city once it is built.", "Army interface", "A patrol circle appears on the map."],
            ]),
          })));
    }
    if (ownInterceptor === 0 && ownAntiAir > 0) {
      findings.push(FINDING("Air Command", "Anti-Air only, no interceptors",
        "Anti-Air defends where it stands. Without interceptors there is nothing that can reach an enemy bomber before it strikes or chase one that has struck.",
        "caution", 0.6, [], null));
    }
    return findings;
  },
};

export const NavalAdvisor = {
  findings(campaign) {
    const findings = [];
    const friendly = campaign.armies.filter((army) => army.isFriendly);
    const has = (army, names) => army.units.some((unit) => names.includes(unit.unit));
    const transports = friendly.filter((army) => has(army, ["Transport Ship"]));
    const escorts = friendly.filter((army) => has(army, ["Destroyer", "Cruiser", "Battleship", "Submarine"]));
    if (transports.length > 0 && escorts.length === 0) {
      findings.push(FINDING("Naval Command", "Landings are unescorted",
        "Transport ships in use with no warship on file. Transports have almost no damage of their own; a single submarine can end a landing.",
        "critical", 0.65, transports.map((army) => army.id),
        PROPOSAL("Escort every transport group with at least one Destroyer, and keep it with them for the whole crossing.",
          `naval.escort.${transports.length}`, {
            affectedTargets: transports.map((army) => army.name), estimatedMinutes: 240,
            expectedBenefit: "Turns a defenceless convoy into one that can survive contact.",
            risk: "Destroyers are the anti-submarine answer; a landing facing surface ships needs a Cruiser or Battleship instead.",
            steps: STEPS([
              ["Check which city has a Naval Base that can build Destroyers.", "Build menu", "A production source is identified."],
              ["Queue a Destroyer and set its destination to the transport group's landing province.", "Map", "The warship's course joins the convoy's."],
            ]),
          })));
    }
    return findings;
  },
};

// MARK: - Diplomacy

export const DiplomacyAdvisor = {
  findings(campaign) {
    const findings = [];
    const diplomacy = campaign.diplomacy ?? [];
    const diplomaticIntel = (campaign.intel ?? []).filter((report) => report.source === "Espionage Report" || report.source === "Shared Intelligence");
    if (diplomaticIntel.length === 0 && diplomacy.length === 0) {
      findings.push(FINDING("Diplomacy", "No diplomatic picture on file",
        "Coalition membership, treaties and neighbours are not recorded. Any alliance advice would be guesswork, so none is offered until the diplomacy screen has been imported.",
        "unknown", 1.0, [],
        PROPOSAL("Import the diplomacy screen so the cabinet can see who is aligned with whom.",
          "diplomacy.import", {
            estimatedMinutes: 5,
            expectedBenefit: "Unlocks coalition and treaty advice grounded in the game rather than assumption.",
            risk: "None. Reading the diplomacy screen changes nothing in the game.",
            steps: STEPS([
              ["Open the diplomacy list from the More menu.", "Diplomacy", "Every nation is listed with its relation to you."],
              ["Screenshot the list and import it with Collect All Intelligence.", "War Cabinet", "Relations appear in the Intelligence tab."],
            ]),
          })));
    }
    if (diplomacy.length > 0) findings.push(...relationFindings(diplomacy));
    if (diplomaticIntel.length > 0) {
      findings.push(FINDING("Diplomacy", `${diplomaticIntel.length} diplomatic report${diplomaticIntel.length === 1 ? "" : "s"} on file`,
        "Treaties and relations from espionage and shared intelligence. Read these before accepting any offensive plan that assumes a quiet border.",
        "sound", 0.8, diplomaticIntel.map((report) => report.id), null));
    }
    return findings;
  },
};

function relationFindings(relations) {
  const findings = [];
  const wars = relations.filter((entry) => entry.relation === "War").sort((a, b) => a.nation.localeCompare(b.nation));
  if (wars.length > 0) {
    const names = wars.map((entry) => entry.nation).join(", ");
    findings.push(FINDING("Diplomacy", `At war with ${names}`,
      `The diplomacy list shows ${wars.length === 1 ? "a war" : "wars"} with ${names}. Check the front with each before assuming a quiet border.`,
      "critical", 0.9, wars.map((entry) => entry.id), null));
  }
  const allies = relations.filter((entry) => entry.relation === "Coalition" || entry.relation === "Alliance").sort((a, b) => a.nation.localeCompare(b.nation));
  if (allies.length > 0) {
    const names = allies.map((entry) => entry.nation).join(", ");
    findings.push(FINDING("Diplomacy", `Aligned with ${names}`,
      `The diplomacy list shows coalition or alliance with ${names}. Their wars are yours to weigh before you commit to a front.`,
      "sound", 0.9, allies.map((entry) => entry.id), null));
  }
  const others = relations.filter((entry) => !["War", "Coalition", "Alliance"].includes(entry.relation));
  if (others.length > 0) {
    const list = [...others].sort((a, b) => a.nation.localeCompare(b.nation)).map((entry) => `${entry.nation} (${entry.relation})`).join(", ");
    findings.push(FINDING("Diplomacy", `${others.length} further relation${others.length === 1 ? "" : "s"} on file`,
      `The diplomacy list also shows ${list}.`, "sound", 0.9, others.map((entry) => entry.id), null));
  }
  return findings;
}

// MARK: - Strategic planning

export const PlanningAdvisor = {
  findings(campaign) {
    const findings = [];
    const day = campaign.nation.dayOfGame;
    let phase;
    let advice;
    if (day <= 5) {
      phase = "Opening";
      advice = "Rounds are decided by the shape of the economy, not by battles. Industry levels and research started now compound for every day that follows.";
    } else if (day <= 20) {
      phase = "Consolidation";
      advice = "Production is running. This is the window to convert surplus into formations before the first serious offensives, and to garrison what is worth holding.";
    } else if (day <= 45) {
      phase = "Contest";
      advice = "Coalitions have formed and fronts are active. Momentum matters more than breadth: take and hold, rather than raid widely.";
    } else {
      phase = "Endgame";
      advice = "Victory points decide this. Every province you hold at the end counts the same whether it was won in week one or week nine.";
    }
    findings.push(FINDING("Strategic Planning", `Day ${day}: ${phase} phase`, advice, "sound", 0.8, [], null));
    const objectives = campaign.objectives ?? [];
    if (objectives.length === 0) {
      findings.push(FINDING("Strategic Planning", "No campaign objective declared",
        "Without a stated objective the departments optimise against each other: Industry builds, Army attacks, Logistics complains. Set one under Supreme Command.",
        "caution", 1.0, [], null));
    } else {
      findings.push(FINDING("Strategic Planning", `Standing objective: ${objectives[0]}`,
        objectives.length > 1
          ? `Plus ${objectives.length - 1} further objective${objectives.length === 2 ? "" : "s"} in force.`
          : "Every department is reading this before it advises.",
        "sound", 1.0, [], null));
    }
    return findings;
  },
};

// MARK: - Decision history and ranking

export class DecisionHistory {
  constructor(orders) {
    this.actions = {};
    this.departments = {};
    this.outcomes = {};
    for (const order of orders ?? []) {
      let approved;
      if (["Approved", "In Progress", "Completed"].includes(order.status)) approved = true;
      else if (["Rejected", "Failed"].includes(order.status)) approved = false;
      else continue;
      const action = (this.actions[order.dedupeKey] ??= { approved: 0, rejected: 0 });
      const department = (this.departments[order.department] ??= { approved: 0, rejected: 0 });
      if (approved) { action.approved += 1; department.approved += 1; }
      else { action.rejected += 1; department.rejected += 1; }

      if (order.status !== "Completed") continue;
      if (order.outcome !== "Achieved" && order.outcome !== "Not Achieved") continue;
      const outcome = (this.outcomes[order.department] ??= { achieved: 0, missed: 0 });
      if (order.outcome === "Achieved") outcome.achieved += 1;
      else outcome.missed += 1;
    }
  }

  get isEmpty() {
    return Object.keys(this.actions).length === 0 && Object.keys(this.departments).length === 0 && Object.keys(this.outcomes).length === 0;
  }

  tallyForAction(key) {
    const tally = this.actions[key] ?? { approved: 0, rejected: 0 };
    return { ...tally, total: tally.approved + tally.rejected, balance: tally.approved - tally.rejected };
  }

  tallyForDepartment(department) {
    const tally = this.departments[department] ?? { approved: 0, rejected: 0 };
    return { ...tally, total: tally.approved + tally.rejected, balance: tally.approved - tally.rejected };
  }

  outcomesFor(department) {
    const tally = this.outcomes[department] ?? { achieved: 0, missed: 0 };
    return { ...tally, total: tally.achieved + tally.missed, balance: tally.achieved - tally.missed };
  }
}

export const DecisionRanking = {
  actionStep: 0.05,
  actionLimit: 0.15,
  departmentLimit: 0.10,
  outcomeLimit: 0.10,

  adjustment(actionKey, department, history) {
    const actionTally = history.tallyForAction(actionKey);
    const actionPart = clamp(actionTally.balance * this.actionStep, -this.actionLimit, this.actionLimit);

    const departmentTally = history.tallyForDepartment(department);
    let departmentPart = 0;
    if (departmentTally.total > 0) {
      departmentPart = (departmentTally.balance / departmentTally.total) * this.departmentLimit;
    }
    // Completed advice recorded as achieved weighs above advice recorded as
    // missed. Unknown outcomes, and orders with none recorded, count neither way.
    const outcomes = history.outcomesFor(department);
    if (outcomes.total > 0) {
      departmentPart += (outcomes.balance / outcomes.total) * this.outcomeLimit;
    }
    return actionPart + departmentPart;
  },

  confidence(proposed, actionKey, department, history) {
    if (history.isEmpty) return proposed;
    const adjusted = proposed + this.adjustment(actionKey, department, history);
    return clamp(Math.round(adjusted * 1000) / 1000, 0, 1);
  },

  rank(drafted, history) {
    const adjusted = drafted.map((order) => ({ ...order }));
    if (!history.isEmpty) {
      for (const order of adjusted) {
        order.confidence = this.confidence(order.confidence, order.dedupeKey, order.department, history);
      }
    }
    return adjusted
      .map((order, index) => ({ order, index }))
      .sort((a, b) => {
        if (a.order.status !== b.order.status) return a.order.status === "Pending" ? -1 : 1;
        if (a.order.confidence !== b.order.confidence) return b.order.confidence - a.order.confidence;
        return a.index - b.index;
      })
      .map(({ order }) => order);
  },
};

// MARK: - Cabinet

export const Cabinet = {
  convene(campaign, now = Date.now(), catalogue) {
    let findings = [];
    findings.push(...ArmyAdvisor.findings(campaign, now, catalogue));
    findings.push(...AirAdvisor.findings(campaign, catalogue));
    findings.push(...NavalAdvisor.findings(campaign));
    findings.push(...IndustryAdvisor.findings(campaign));
    findings.push(...ProductionAdvisor.findings(campaign, catalogue, now));
    findings.push(...ResearchAdvisor.findings(campaign, catalogue));
    findings.push(...IntelligenceAdvisor.findings(campaign, now));
    findings.push(...DiplomacyAdvisor.findings(campaign));
    findings.push(...LogisticsAdvisor.findings(campaign, now));
    findings.push(...PlanningAdvisor.findings(campaign));

    const conflicts = detectConflicts(findings);
    const priorities = rankPriorities(findings, conflicts);
    const nationalStatus = StrategyRules.worst(findings.map((finding) => finding.severity));

    let observed = 0;
    let estimated = 0;
    let unreadable = 0;
    const tally = (provenance) => {
      if (provenance === "observed" || provenance === "derived") observed += 1;
      else if (provenance === "estimated") estimated += 1;
      else if (provenance === "unreadable") unreadable += 1;
    };
    for (const province of campaign.provinces ?? []) tally(province.provenance);
    for (const army of campaign.armies ?? []) tally(army.provenance);
    for (const entry of campaign.research ?? []) tally(entry.provenance);
    for (const entry of campaign.diplomacy ?? []) tally(entry.provenance);
    for (const offer of campaign.market ?? []) tally(offer.provenance);
    if (campaign.economy) tally(campaign.economy.provenance);

    const total = observed + estimated + unreadable;
    return {
      id: newId(), campaignID: campaign.id, generatedAt: isoTime(now),
      findings, conflicts, priorities, nationalStatus,
      evidenceQuality: {
        observed, estimated, unreadable, total,
        summary: total === 0 ? "No observations" : unreadable === total ? "Nothing readable" : `${observed} observed · ${estimated} estimated`,
      },
    };
  },

  draftOrders(briefing, existing, settings, now = Date.now()) {
    if (settings.emergencyStopEngaged) return [];
    const liveKeys = new Set((existing ?? []).filter((order) => isOpenStatus(order.status)).map((order) => order.dedupeKey));
    const drafted = [];
    const expiryMinutes = settings.orderExpiryMinutes ?? 480;

    for (const finding of briefing.findings ?? []) {
      const proposal = finding.proposal;
      if (!proposal) continue;
      if (liveKeys.has(proposal.dedupeKey)) continue;
      if (drafted.some((order) => order.dedupeKey === proposal.dedupeKey)) continue;
      drafted.push({
        id: newId(),
        campaignID: briefing.campaignID,
        dedupeKey: proposal.dedupeKey,
        title: finding.title,
        department: finding.department,
        objective: proposal.objective,
        affectedTargets: [...(proposal.affectedTargets ?? [])],
        requiredResources: { ...(proposal.requiredResources ?? {}) },
        estimatedMinutes: proposal.estimatedMinutes ?? 0,
        expectedBenefit: proposal.expectedBenefit ?? "",
        risk: proposal.risk ?? "",
        confidence: clamp(finding.confidence, 0, 1),
        reasoning: finding.detail,
        evidence: [...(finding.evidence ?? [])],
        status: "Pending",
        createdAt: isoTime(now),
        expiresAt: isoTime(now + expiryMinutes * 60000),
        decidedAt: null,
        commanderNote: null,
        guidedSteps: proposal.steps ?? [],
        completedAt: null,
        failureReason: null,
        outcome: null,
      });
    }
    const history = new DecisionHistory(existing ?? []);
    return DecisionRanking.rank(drafted, history);
  },
};

function detectConflicts(findings) {
  const conflicts = [];
  const proposing = findings.filter((finding) => finding.proposal);
  const industrySpend = proposing.some((finding) => finding.department === "Industry");
  const productionSpend = proposing.some((finding) => finding.department === "Production");
  if (industrySpend && productionSpend) {
    const critical = findings.some((finding) => finding.severity === "critical" && finding.department === "Army Command");
    conflicts.push({
      id: newId(),
      title: "Industry and Production are competing for the same resources",
      detail: "Industry proposes construction while Production proposes units. Both draw on the same stock, and starting both risks finishing neither.",
      departments: ["Industry", "Production"],
      resolution: critical
        ? "Army Command has a critical finding. Fund the military proposal first and defer construction until the line is stable."
        : "Fund construction first if the round has more than ten days left; its return compounds. Fund units first if a front is already active.",
    });
  }
  const armyOffensive = proposing.some((finding) => finding.department === "Army Command");
  const logisticsWarning = findings.some((finding) => finding.department === "Logistics" && finding.severity !== "sound");
  if (armyOffensive && logisticsWarning) {
    conflicts.push({
      id: newId(),
      title: "Army Command proposes movement while Logistics reports exposure",
      detail: "An offensive is being proposed at the same time as a supply or exposure warning. Advancing now widens the gap Logistics is already flagging.",
      departments: ["Army Command", "Logistics"],
      resolution: "Sequence them: secure the route first, then advance. An attack that outruns its supply is a gift to the defender.",
    });
  }
  const researchSpend = proposing.some((finding) => finding.department === "Research");
  if (researchSpend && findings.some((finding) => finding.department === "Army Command" && finding.severity === "critical")) {
    conflicts.push({
      id: newId(),
      title: "Research investment against an immediate military emergency",
      detail: "Research pays back over days. The Army finding is about the next few hours.",
      departments: ["Research", "Army Command"],
      resolution: "Meet the emergency with what exists. Keep research running in its slot — it costs a slot, not the units you already have.",
    });
  }
  const airNeed = proposing.some((finding) => finding.department === "Air Command");
  const navalNeed = proposing.some((finding) => finding.department === "Naval Command");
  if (airNeed && navalNeed) {
    conflicts.push({
      id: newId(),
      title: "Air and Naval both need dedicated production",
      detail: "Aircraft need an Aircraft Factory; ships need a Naval Base. Both are expensive buildings and both compete with Industry upgrades.",
      departments: ["Air Command", "Naval Command"],
      resolution: "Build the one that answers a threat you can currently see. If neither threat is confirmed, defer both.",
    });
  }
  return conflicts;
}

function rankPriorities(findings, conflicts) {
  const lines = [];
  const critical = findings.filter((finding) => finding.severity === "critical");
  const caution = findings.filter((finding) => finding.severity === "caution");
  if (critical.length === 0 && caution.length === 0) {
    lines.push("Nothing requires your decision. The cabinet has no findings above advisory level.");
  }
  for (const finding of critical.slice(0, 3)) {
    lines.push(`${DEPARTMENT_SHORT[finding.department] ?? finding.department}: ${finding.title}`);
  }
  if (critical.length < 3) {
    for (const finding of caution.slice(0, 3)) {
      lines.push(`${DEPARTMENT_SHORT[finding.department] ?? finding.department}: ${finding.title}`);
    }
  }
  if (conflicts.length > 0) {
    lines.push(`${conflicts.length} departmental conflict${conflicts.length === 1 ? "" : "s"} to resolve — see the cabinet meeting.`);
  }
  return lines;
}

// MARK: - Campaign digest

export function buildDigest(campaign, orders, briefing = null) {
  let approved = 0;
  let rejected = 0;
  let failed = 0;
  for (const order of orders ?? []) {
    if (["Approved", "In Progress", "Completed"].includes(order.status)) approved += 1;
    else if (order.status === "Rejected") rejected += 1;
    else if (order.status === "Failed") failed += 1;
  }

  const history = new DecisionHistory(orders ?? []);
  const departments = [];
  for (const department of DEPARTMENTS) {
    const tally = history.tallyForDepartment(department);
    if (tally.total === 0) continue;
    departments.push({ department, approved: tally.approved, total: tally.total });
  }
  departments.sort((a, b) => {
    const accuracyA = a.total > 0 ? a.approved / a.total : 0;
    const accuracyB = b.total > 0 ? b.approved / b.total : 0;
    if (accuracyA !== accuracyB) return accuracyB - accuracyA;
    if (a.total !== b.total) return b.total - a.total;
    return DEPARTMENTS.indexOf(a.department) - DEPARTMENTS.indexOf(b.department);
  });
  const withAccuracy = departments.map((entry) => {
    const accuracy = entry.total > 0 ? entry.approved / entry.total : 0;
    const status = accuracy >= 0.7 ? "sound" : accuracy >= 0.4 ? "caution" : "critical";
    return { ...entry, accuracy, status };
  });

  const attention = (campaign.provinces ?? [])
    .filter((province) => province.isOwned && typeof province.morale === "number"
      && province.morale < StrategyRules.watchMorale)
    .sort((a, b) => a.morale - b.morale);

  return {
    approved, rejected, failed,
    departments: withAccuracy,
    openOrders: (orders ?? []).filter((order) => isOpenStatus(order.status)),
    provincesNeedingAttention: attention,
    briefing,
    lastCollection: campaign.lastCollection?.endedAt ?? null,
    lastBriefing: briefing?.generatedAt ?? null,
  };
}

// MARK: - Province dossier

export function buildDossier(province, orders, briefing = null) {
  const name = province.name.toLowerCase();
  const namedOrders = (orders ?? []).filter((order) => {
    if (!isOpenStatus(order.status)) return false;
    if ((order.affectedTargets ?? []).some((target) => String(target).toLowerCase() === name)) return true;
    return String(order.title ?? "").toLowerCase().includes(name) || String(order.objective ?? "").toLowerCase().includes(name);
  });
  const namedFindings = (briefing?.findings ?? []).filter((finding) =>
    (finding.evidence ?? []).includes(province.id)
    || String(finding.title ?? "").toLowerCase().includes(name)
    || String(finding.detail ?? "").toLowerCase().includes(name));
  return {
    province,
    buildings: province.buildings ?? [],
    openOrders: namedOrders,
    findings: namedFindings,
    briefingAt: briefing?.generatedAt ?? null,
  };
}

// MARK: - Army dossier

export function buildArmyDossier(army, orders, briefing = null) {
  const name = String(army?.name ?? "").toLowerCase();
  const namedOrders = (orders ?? []).filter((order) => {
    if (!isOpenStatus(order.status)) return false;
    if ((order.affectedTargets ?? []).some((target) => String(target).toLowerCase() === name)) return true;
    if (!name) return false;
    return String(order.title ?? "").toLowerCase().includes(name) || String(order.objective ?? "").toLowerCase().includes(name);
  });
  const namedFindings = (briefing?.findings ?? []).filter((finding) =>
    (finding.evidence ?? []).includes(army?.id)
    || (name && (String(finding.title ?? "").toLowerCase().includes(name)
      || String(finding.detail ?? "").toLowerCase().includes(name))));
  const units = army?.units ?? [];
  return {
    army,
    units,
    totalUnits: units.reduce((sum, unit) => sum + (Number(unit.count) || 0), 0),
    openOrders: namedOrders,
    findings: namedFindings,
    briefingAt: briefing?.generatedAt ?? null,
  };
}

// MARK: - Change review

const changeKey = (value) => String(value ?? "").trim().toLowerCase();

function changeEntry(kind, id, title, label, detail, provenance, observedAt) {
  const at = toMs(observedAt);
  return {
    kind,
    id,
    title: String(title ?? "").trim() || "Unnamed",
    label,
    detail,
    provenance: provenance ?? "unreadable",
    observedAt: observedAt ?? null,
    at: Number.isFinite(at) ? at : null,
  };
}

function buildingSummary(province) {
  return (province?.buildings ?? [])
    .map((building) => `${building.name} L${building.level}`)
    .sort()
    .join(", ");
}

function provinceChanges(previous, latest) {
  const before = new Map();
  for (const province of previous) {
    const key = changeKey(province?.name);
    if (key) before.set(key, province);
  }
  const changes = [];
  for (const province of latest) {
    const key = changeKey(province?.name);
    const earlier = key ? before.get(key) : null;
    if (!earlier) continue;
    const parts = [];
    const was = Number.isFinite(earlier.morale) ? Math.round(earlier.morale) : null;
    const now = Number.isFinite(province.morale) ? Math.round(province.morale) : null;
    if (was !== null && now !== null && was !== now) parts.push(`Morale ${was}% → ${now}%`);
    if (Boolean(earlier.isOwned) !== Boolean(province.isOwned)) {
      parts.push(`Owner: ${earlier.isOwned ? "held" : "not held"} → ${province.isOwned ? "held" : "not held"}`);
    }
    const buildingsWas = buildingSummary(earlier);
    const buildingsNow = buildingSummary(province);
    if (buildingsWas !== buildingsNow) {
      parts.push(`Buildings: ${buildingsWas || "none"} → ${buildingsNow || "none"}`);
    }
    if (parts.length === 0) continue;
    changes.push(changeEntry("province", province.id, province.name, "Province changed",
      parts.join(" · "), province.provenance, province.observedAt));
  }
  return changes;
}

function armyChanges(previous, latest) {
  const before = new Map();
  for (const army of previous) {
    const key = changeKey(army?.name);
    if (key) before.set(key, army);
  }
  const changes = [];
  const seen = new Set();
  for (const army of latest) {
    const key = changeKey(army?.name);
    if (!key) continue;
    seen.add(key);
    const earlier = before.get(key);
    if (!earlier) {
      const units = (army.units ?? []).reduce((total, unit) => total + (Number(unit.count) || 0), 0);
      changes.push(changeEntry("army", army.id, army.name, "Army appeared",
        `${army.owner || "Owner not recorded"}${army.provinceName ? ` at ${army.provinceName}` : ""} · ${units} unit${units === 1 ? "" : "s"}`,
        army.provenance, army.observedAt));
      continue;
    }
    const parts = [];
    if (changeKey(earlier.provinceName) !== changeKey(army.provinceName)) {
      parts.push(`From ${earlier.provinceName || "unknown"} to ${army.provinceName || "unknown"}`);
    }
    if (changeKey(earlier.destination) !== changeKey(army.destination)) {
      parts.push(`Heading ${army.destination || "nowhere recorded"}`);
    }
    if (parts.length === 0) continue;
    changes.push(changeEntry("army", army.id, army.name, "Army moved",
      parts.join(" · "), army.provenance, army.observedAt));
  }
  for (const army of previous) {
    const key = changeKey(army?.name);
    if (!key || seen.has(key)) continue;
    changes.push(changeEntry("army", army.id, army.name, "Army vanished",
      `Not in the latest collection${army.provinceName ? `; last seen at ${army.provinceName}` : ""}`,
      army.provenance, army.observedAt));
  }
  return changes;
}

function recordChanges(previous, latest) {
  const beforeKeys = new Set();
  const beforeBySubject = new Map();
  for (const record of previous) {
    const subject = changeKey(record?.subject);
    beforeKeys.add(`${subject}|${changeKey(record?.summary)}`);
    if (!subject) continue;
    const list = beforeBySubject.get(subject) ?? [];
    list.push(record);
    beforeBySubject.set(subject, list);
  }
  const changes = [];
  for (const record of latest) {
    const subject = changeKey(record?.subject);
    if (beforeKeys.has(`${subject}|${changeKey(record?.summary)}`)) continue;
    const earlier = beforeBySubject.get(subject) ?? [];
    const provenance = record.isConfirmed ? "observed" : "estimated";
    if (earlier.length > 0) {
      const replaced = earlier.slice().sort((a, b) => toMs(b.recordedAt) - toMs(a.recordedAt))[0];
      changes.push(changeEntry("record", record.id, record.subject, "Report superseded",
        `Was: ${replaced.summary} · Now: ${record.summary}`, provenance, record.recordedAt));
    } else {
      changes.push(changeEntry("record", record.id, record.subject, "Report added",
        record.summary, provenance, record.recordedAt));
    }
  }
  return changes;
}

/**
 * Compares the active round's latest collection with the one before it, using
 * only the observations those two collections left on the round.
 */
export function buildChangeReview(campaign) {
  const latest = campaign?.lastCollection ?? null;
  const earlier = campaign?.previousCollection ?? null;
  const latestAt = latest?.endedAt ?? null;
  const previousAt = earlier?.endedAt ?? null;
  const review = {
    round: String(campaign?.name ?? ""),
    latestAt,
    previousAt,
    status: latestAt === null ? "no-collection" : (previousAt === null ? "one-collection" : "ready"),
    provinceChanges: [],
    armyChanges: [],
    recordChanges: [],
    changes: [],
    counts: { provinces: 0, armies: 0, records: 0 },
  };
  if (review.status !== "ready") return review;

  const list = (value) => (Array.isArray(value) ? value : []);
  review.provinceChanges = provinceChanges(list(earlier.provinces), list(campaign.provinces));
  review.armyChanges = armyChanges(list(earlier.armies), list(campaign.armies));
  review.recordChanges = recordChanges(list(earlier.intel), list(campaign.intel));
  review.changes = [...review.provinceChanges, ...review.armyChanges, ...review.recordChanges]
    .sort((a, b) => {
      if (a.at === null && b.at === null) return a.title.localeCompare(b.title);
      if (a.at === null) return 1;
      if (b.at === null) return -1;
      return a.at - b.at || a.title.localeCompare(b.title);
    });
  review.counts = {
    provinces: review.provinceChanges.length,
    armies: review.armyChanges.length,
    records: review.recordChanges.length,
  };
  return review;
}

/**
 * Keeps the observations a round held at its previous collection, so the Change
 * Review has two collections to compare. Called with the stored round and the
 * incoming one before the incoming replaces it.
 */
export function carryPreviousCollection(stored, incoming) {
  if (!incoming || typeof incoming !== "object") return incoming;
  const storedAt = stored?.lastCollection?.endedAt ?? null;
  const incomingAt = incoming?.lastCollection?.endedAt ?? null;
  if (!incomingAt) return incoming;
  if (storedAt && storedAt !== incomingAt) {
    const provinces = Array.isArray(stored.provinces) ? stored.provinces : [];
    const armies = Array.isArray(stored.armies) ? stored.armies : [];
    const intel = Array.isArray(stored.intel) ? stored.intel : [];
    if (provinces.length + armies.length + intel.length > 0) {
      incoming.previousCollection = { endedAt: storedAt, provinces, armies, intel };
    }
    return incoming;
  }
  if (!incoming.previousCollection && stored?.previousCollection) {
    incoming.previousCollection = stored.previousCollection;
  }
  return incoming;
}

// MARK: - Briefing text

/**
 * The latest cabinet briefing as plain text, to paste into notes or a message:
 * the headline, each finding with its department and confidence, and the
 * proposed orders with their objective and required resources. It reads only the
 * briefing the round already holds and creates no order.
 */
export function briefingText(briefing, roundName = "") {
  if (!briefing) return "";
  const lines = [];
  const round = String(roundName ?? "").trim();
  const status = String(briefing.nationalStatus ?? "unknown");
  const headline = status.charAt(0).toUpperCase() + status.slice(1);

  lines.push(round ? `WAR CABINET BRIEFING - ${round}` : "WAR CABINET BRIEFING");
  lines.push(`Headline: national status ${headline}`);
  if (briefing.generatedAt) lines.push(`Made: ${isoTime(briefing.generatedAt)}`);
  lines.push("");

  const findings = (Array.isArray(briefing.findings) ? briefing.findings : []);
  lines.push(`FINDINGS (${findings.length})`);
  if (findings.length === 0) lines.push("None.");
  findings.forEach((finding, index) => {
    const confidence = Number.isFinite(finding.confidence)
      ? ` (confidence ${Math.round(finding.confidence * 100)}%)` : "";
    lines.push(`${index + 1}. [${finding.department}] ${finding.title}${confidence}`);
    if (finding.detail) lines.push(`   ${finding.detail}`);
  });
  lines.push("");

  const proposals = findings.filter((finding) => finding.proposal);
  lines.push(`PROPOSED ORDERS (${proposals.length})`);
  if (proposals.length === 0) lines.push("None.");
  proposals.forEach((finding, index) => {
    const proposal = finding.proposal;
    lines.push(`${index + 1}. ${proposal.objective || finding.title}`);
    const resources = Object.entries(proposal.requiredResources ?? {})
      .filter(([, amount]) => Number(amount) !== 0)
      .map(([resource, amount]) => `${resourceName(resource)} ${amount}`);
    lines.push(`   Required: ${resources.length ? resources.join(", ") : "none recorded"}`);
  });
  return lines.join("\n");
}
