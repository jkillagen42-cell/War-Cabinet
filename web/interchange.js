// Versioned campaign interchange shared with the native SwiftUI and WPF apps.
// The portable document is one campaign plus its orders; web-only settings and
// briefings are deliberately kept out of it.

export const CURRENT_INTERCHANGE_SCHEMA = 1;
const EMPTY_DATE = "0001-01-01T00:00:00Z";

const ENUMS = {
  doctrine: {
    allies: "Allies", axis: "Axis", comintern: "Comintern", panAsian: "Pan-Asian",
    "Pan-Asian": "Pan-Asian",
  },
  intelSource: {
    directObservation: "Direct Observation", "Direct Observation": "Direct Observation",
    espionageReport: "Espionage Report", "Espionage Report": "Espionage Report",
    sharedIntelligence: "Shared Intelligence", "Shared Intelligence": "Shared Intelligence",
    inference: "Inference",
  },
  diplomacy: {
    war: "War", peace: "Peace", rightOfWay: "Right of Way", "Right of Way": "Right of Way",
    sharedMap: "Shared Map", "Shared Map": "Shared Map",
    sharedIntelligence: "Shared Intelligence", "Shared Intelligence": "Shared Intelligence",
    coalition: "Coalition", alliance: "Alliance", unknown: "Unknown",
  },
  marketDirection: { buy: "Buy", Buy: "Buy", sell: "Sell", Sell: "Sell" },
  department: {
    chiefOfStaff: "Chief of Staff", "Chief of Staff": "Chief of Staff",
    army: "Army Command", "Army Command": "Army Command",
    air: "Air Command", "Air Command": "Air Command",
    naval: "Naval Command", "Naval Command": "Naval Command",
    industry: "Industry", production: "Production", research: "Research",
    intelligence: "Intelligence", diplomacy: "Diplomacy", logistics: "Logistics",
    strategicPlanning: "Strategic Planning", "Strategic Planning": "Strategic Planning",
  },
  orderStatus: {
    pending: "Pending", awaitingInformation: "Awaiting Information",
    "Awaiting Information": "Awaiting Information", approved: "Approved",
    inProgress: "In Progress", "In Progress": "In Progress", completed: "Completed",
    rejected: "Rejected", failed: "Failed", expired: "Expired",
  },
  orderOutcome: {
    achieved: "Achieved", Achieved: "Achieved", notAchieved: "Not Achieved",
    "Not Achieved": "Not Achieved", unknown: "Unknown", Unknown: "Unknown",
  },
};

const isObject = (value) => value !== null && typeof value === "object" && !Array.isArray(value);
const asObject = (value) => isObject(value) ? value : {};
const enumValue = (value, values) => typeof value === "string" ? (values[value] ?? value) : value;
const WIRE_DATE = /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z$/;

// Swift's ISO-8601 date strategy writes and reads whole seconds without a
// fractional part ("2024-01-01T10:00:00Z"). Normalize dates to that wire shape
// so a round exported by the web app always decodes in the native apps.
function isoDate(value) {
  if (value === undefined || value === null || value === "") return null;
  if (typeof value === "string" && WIRE_DATE.test(value)) return value;
  const ms = typeof value === "number" ? value
    : value instanceof Date ? value.getTime()
      : typeof value === "string" ? Date.parse(value) : NaN;
  if (!Number.isFinite(ms)) return null;
  return new Date(ms).toISOString().replace(/\.\d{3}Z$/, "Z");
}

function setDate(record, key) {
  if (!Object.hasOwn(record, key)) return record;
  if (record[key] === null || record[key] === undefined) return record;
  const normalized = isoDate(record[key]);
  if (normalized === null) delete record[key];
  else record[key] = normalized;
  return record;
}

function newId() {
  if (typeof globalThis.crypto?.randomUUID === "function") return globalThis.crypto.randomUUID();
  return "xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx".replace(/[xy]/g, (character) => {
    const random = Math.floor(Math.random() * 16);
    return (character === "x" ? random : (random & 0x3) | 0x8).toString(16);
  });
}

function records(value, map = (item) => ({ ...item })) {
  if (value == null) return [];
  if (!Array.isArray(value) || value.some((item) => !isObject(item))) {
    throw new Error("The campaign file could not be read.");
  }
  return value.map(map);
}

function normalizeCampaign(source, { preserveBriefing = false } = {}) {
  if (!isObject(source)) throw new Error("The campaign file could not be read.");
  const campaign = {
    ...source,
    id: source.id ?? newId(),
    name: source.name ?? "Imported Round",
    createdAt: isoDate(source.createdAt) ?? EMPTY_DATE,
    updatedAt: isoDate(source.updatedAt) ?? EMPTY_DATE,
    nation: {
      name: "Unnamed Nation", doctrine: "Allies", dayOfGame: 0,
      victoryPoints: 0, provinceCount: 0, isPremium: false,
      ...asObject(source.nation),
    },
  };
  campaign.nation.doctrine = enumValue(campaign.nation.doctrine, ENUMS.doctrine);
  campaign.provinces = records(source.provinces, (province) => ({
    id: newId(), name: "", isCapital: false, isUrban: false, morale: 0, produces: null,
    terrain: "plains", buildings: [], isOwned: false, provenance: "unreadable", observedAt: EMPTY_DATE,
    ...province,
    buildings: records(province.buildings, (building) => ({ id: newId(), name: "", level: 0, maxLevel: 0, ...building })),
    observedAt: isoDate(province.observedAt) ?? EMPTY_DATE,
  }));
  campaign.armies = records(source.armies, (army) => ({
    id: newId(), name: "", owner: "", doctrine: "Allies", isFriendly: false, units: [],
    terrain: "plains", provinceName: null, destination: null, arrivalAt: null,
    provenance: "unreadable", observedAt: EMPTY_DATE,
    ...army,
    doctrine: enumValue(army.doctrine ?? "Allies", ENUMS.doctrine),
    units: records(army.units, (unit) => ({
      id: newId(), unit: "", level: 0, count: 0, healthFraction: 0, ...unit,
    })),
    arrivalAt: isoDate(army.arrivalAt),
    observedAt: isoDate(army.observedAt) ?? EMPTY_DATE,
  }));
  campaign.intel = records(source.intel, (report) => ({
    id: newId(), subject: "", summary: "", isConfirmed: false,
    source: "Inference", dayOfGame: 0, recordedAt: EMPTY_DATE,
    ...report,
    source: enumValue(report.source ?? "Inference", ENUMS.intelSource),
    recordedAt: isoDate(report.recordedAt) ?? EMPTY_DATE,
  }));
  campaign.economy = source.economy == null ? null : {
    stock: {}, hourlyIncome: {}, provenance: "unreadable", observedAt: EMPTY_DATE,
    ...asObject(source.economy),
    observedAt: isoDate(source.economy.observedAt) ?? EMPTY_DATE,
  };
  campaign.production = records(source.production, (item) => ({
    id: newId(), itemName: "", cityName: "", completesAt: null, quantity: 0, isBuilding: false, ...item,
    completesAt: isoDate(item.completesAt),
  }));
  campaign.research = records(source.research, (entry) => ({
    id: newId(), unit: "", level: 0, dayOfAvailability: 0, cost: {},
    provenance: "unreadable", observedAt: EMPTY_DATE, ...entry,
    observedAt: isoDate(entry.observedAt) ?? EMPTY_DATE,
  }));
  campaign.diplomacy = records(source.diplomacy, (entry) => ({
    id: newId(), nation: "", relation: "Unknown", provenance: "unreadable", observedAt: EMPTY_DATE,
    ...entry,
    relation: enumValue(entry.relation ?? "Unknown", ENUMS.diplomacy),
    observedAt: isoDate(entry.observedAt) ?? EMPTY_DATE,
  }));
  campaign.market = records(source.market, (offer) => ({
    id: newId(), resource: "food", quantity: 0, price: 0, direction: "Buy",
    provenance: "unreadable", observedAt: EMPTY_DATE,
    ...offer,
    direction: enumValue(offer.direction ?? "Buy", ENUMS.marketDirection),
    observedAt: isoDate(offer.observedAt) ?? EMPTY_DATE,
  }));
  campaign.objectives = Array.isArray(source.objectives) ? source.objectives : [];
  campaign.lastCollection = isObject(source.lastCollection)
    ? {
      framesRead: 0, framesUnreadable: 0, recordsCreated: 0, recordsUpdated: 0,
      ...source.lastCollection,
      startedAt: isoDate(source.lastCollection.startedAt) ?? EMPTY_DATE,
      endedAt: isoDate(source.lastCollection.endedAt) ?? EMPTY_DATE,
    }
    : null;
  campaign.briefing = preserveBriefing ? (source.briefing ?? null) : null;
  return campaign;
}

function normalizeOrder(source) {
  const order = {
    id: newId(), campaignID: null, dedupeKey: "", title: "", department: "Chief of Staff",
    objective: "", affectedTargets: [], requiredResources: {}, estimatedMinutes: 0,
    expectedBenefit: "", risk: "", confidence: 0.5, reasoning: "", evidence: [],
    status: "Pending", createdAt: EMPTY_DATE, expiresAt: null, decidedAt: null,
    commanderNote: null, guidedSteps: [], completedAt: null, failureReason: null, outcome: null,
    ...source,
  };
  if (order.campaignID == null && source.campaignId !== undefined) order.campaignID = source.campaignId;
  delete order.campaignId;
  order.department = enumValue(order.department ?? "Chief of Staff", ENUMS.department);
  order.status = enumValue(order.status ?? "Pending", ENUMS.orderStatus);
  if (order.outcome !== undefined && order.outcome !== null) {
    order.outcome = enumValue(order.outcome, ENUMS.orderOutcome);
  }
  order.affectedTargets = Array.isArray(order.affectedTargets) ? order.affectedTargets : [];
  order.requiredResources = asObject(order.requiredResources);
  order.evidence = Array.isArray(order.evidence) ? order.evidence : [];
  order.createdAt = isoDate(order.createdAt) ?? EMPTY_DATE;
  order.expiresAt = isoDate(order.expiresAt);
  order.decidedAt = isoDate(order.decidedAt);
  order.completedAt = isoDate(order.completedAt);
  order.guidedSteps = records(order.guidedSteps, (step) => ({
    id: newId(), instruction: "", location: "", expectedResult: "", ...step,
  }));
  return order;
}

function fieldSet(source, fields, optional = []) {
  const result = {};
  for (const field of fields) {
    if (!Object.hasOwn(source, field) || source[field] === undefined) continue;
    if (optional.includes(field) && source[field] === null) continue;
    result[field] = source[field];
  }
  return result;
}

function nativeBuilding(source) {
  return fieldSet(source, ["id", "name", "level", "maxLevel"]);
}

function nativeProvince(source) {
  const result = fieldSet(source, [
    "id", "name", "isCapital", "isUrban", "morale", "produces", "terrain", "buildings",
    "isOwned", "provenance", "observedAt",
  ], ["produces"]);
  result.buildings = records(source.buildings, nativeBuilding);
  return setDate(result, "observedAt");
}

function nativeArmyUnit(source) {
  return fieldSet(source, ["id", "unit", "level", "count", "healthFraction"]);
}

function nativeArmy(source) {
  const result = fieldSet(source, [
    "id", "name", "owner", "doctrine", "isFriendly", "units", "terrain", "provinceName",
    "destination", "arrivalAt", "provenance", "observedAt",
  ], ["provinceName", "destination", "arrivalAt"]);
  result.doctrine = enumValue(result.doctrine, ENUMS.doctrine);
  result.units = records(source.units, nativeArmyUnit);
  setDate(result, "arrivalAt");
  return setDate(result, "observedAt");
}

function nativeIntel(source) {
  const result = fieldSet(source, [
    "id", "subject", "summary", "isConfirmed", "source", "dayOfGame", "recordedAt",
  ]);
  result.source = enumValue(result.source, ENUMS.intelSource);
  return setDate(result, "recordedAt");
}

function nativeEconomy(source) {
  const value = asObject(source);
  return setDate({
    stock: asObject(value.stock),
    hourlyIncome: asObject(value.hourlyIncome),
    provenance: value.provenance ?? "unreadable",
    observedAt: value.observedAt ?? EMPTY_DATE,
  }, "observedAt");
}

function nativeProduction(source) {
  return setDate(
    fieldSet(source, ["id", "itemName", "cityName", "completesAt", "quantity", "isBuilding"], ["completesAt"]),
    "completesAt");
}

function nativeResearch(source) {
  return setDate(fieldSet(source, [
    "id", "unit", "level", "dayOfAvailability", "cost", "provenance", "observedAt",
  ]), "observedAt");
}

function nativeDiplomacy(source) {
  const result = fieldSet(source, ["id", "nation", "relation", "provenance", "observedAt"]);
  result.relation = enumValue(result.relation, ENUMS.diplomacy);
  return setDate(result, "observedAt");
}

function nativeMarket(source) {
  const result = fieldSet(source, [
    "id", "resource", "quantity", "price", "direction", "provenance", "observedAt",
  ]);
  result.direction = enumValue(result.direction, ENUMS.marketDirection);
  return setDate(result, "observedAt");
}

function nativeCollection(source) {
  const result = fieldSet(source, [
    "startedAt", "endedAt", "framesRead", "framesUnreadable", "recordsCreated", "recordsUpdated",
  ]);
  setDate(result, "startedAt");
  return setDate(result, "endedAt");
}

function nativeCampaign(source) {
  const campaign = asObject(source);
  const nation = fieldSet(asObject(campaign.nation), [
    "name", "doctrine", "dayOfGame", "victoryPoints", "provinceCount", "isPremium",
  ]);
  nation.doctrine = enumValue(nation.doctrine, ENUMS.doctrine);
  const result = fieldSet(campaign, ["id", "name", "createdAt", "updatedAt"]);
  setDate(result, "createdAt");
  setDate(result, "updatedAt");
  return {
    ...result,
    nation,
    provinces: records(campaign.provinces, nativeProvince),
    armies: records(campaign.armies, nativeArmy),
    intel: records(campaign.intel, nativeIntel),
    economy: nativeEconomy(campaign.economy),
    production: records(campaign.production, nativeProduction),
    research: records(campaign.research, nativeResearch),
    diplomacy: records(campaign.diplomacy, nativeDiplomacy),
    market: records(campaign.market, nativeMarket),
    objectives: Array.isArray(campaign.objectives) ? campaign.objectives : [],
    ...(campaign.lastCollection ? { lastCollection: nativeCollection(campaign.lastCollection) } : {}),
  };
}

function nativeGuidedStep(source) {
  return fieldSet(source, ["id", "instruction", "location", "expectedResult"]);
}

function nativeOrder(source) {
  const order = normalizeOrder(asObject(source));
  const result = fieldSet(order, [
    "id", "campaignID", "dedupeKey", "title", "department", "objective", "affectedTargets",
    "requiredResources", "estimatedMinutes", "expectedBenefit", "risk", "confidence", "reasoning",
    "evidence", "status", "createdAt", "expiresAt", "decidedAt", "commanderNote", "guidedSteps",
    "completedAt", "failureReason", "outcome",
  ], ["campaignID", "expiresAt", "decidedAt", "commanderNote", "completedAt", "failureReason", "outcome"]);
  result.department = enumValue(result.department, ENUMS.department);
  result.status = enumValue(result.status, ENUMS.orderStatus);
  result.guidedSteps = records(order.guidedSteps, nativeGuidedStep);
  setDate(result, "createdAt");
  setDate(result, "expiresAt");
  setDate(result, "decidedAt");
  return setDate(result, "completedAt");
}

/** Builds the native one-campaign InterchangeDocument shape. */
export function createInterchangeDocument(campaign, orders = [], exportedAt = new Date()) {
  const timestamp = isoDate(exportedAt) ?? isoDate(new Date());
  const normalizedCampaign = normalizeCampaign(campaign);
  const campaignId = normalizedCampaign.id ?? null;
  const exportedOrders = records(orders, (order) => {
    const result = nativeOrder(order);
    if (campaignId) result.campaignID = campaignId;
    return result;
  });
  return {
    schemaVersion: CURRENT_INTERCHANGE_SCHEMA,
    exportedAt: timestamp,
    campaign: nativeCampaign(normalizedCampaign),
    orders: exportedOrders,
  };
}

/** Parses native interchange JSON, while still accepting older full web exports/backups. */
export function parseCampaignImport(input) {
  let parsed = input;
  if (typeof input === "string") {
    try { parsed = JSON.parse(input); } catch { throw new Error("The campaign file could not be read."); }
  }
  if (!isObject(parsed)) throw new Error("The campaign file could not be read.");
  if (parsed.schemaVersion !== undefined) {
    if (!Number.isInteger(parsed.schemaVersion) || parsed.schemaVersion < 0) {
      throw new Error("The campaign file has an invalid schema version.");
    }
    if (parsed.schemaVersion > CURRENT_INTERCHANGE_SCHEMA) {
      throw new Error(`This campaign file was written by a newer version of War Cabinet (schema ${parsed.schemaVersion}) and cannot be read.`);
    }
  }
  if (isObject(parsed.campaign)) {
    return {
      format: "interchange",
      entries: [{
        campaign: normalizeCampaign(parsed.campaign),
        orders: records(parsed.orders, normalizeOrder),
      }],
      settings: null,
    };
  }
  if (Array.isArray(parsed.campaigns)) {
    return {
      format: "store",
      entries: parsed.campaigns.map((campaign) => {
        const originalId = campaign?.id;
        return {
          campaign: normalizeCampaign(campaign, { preserveBriefing: true }),
          orders: records(parsed.orders?.[originalId], normalizeOrder),
        };
      }),
      settings: isObject(parsed.settings) ? parsed.settings : null,
    };
  }
  throw new Error("This is not a War Cabinet campaign file.");
}
