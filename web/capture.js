// War Cabinet Capture Intelligence sessions
//
// Manual capture sessions for scrolling game panels. Each frame is analysed
// asynchronously by the shared engine; overlapping rows across frames are
// deduplicated, screenshots and timestamps are kept, corrections are recorded
// without losing the original reading, and a session ends with a summary.
//
// Windows-only screen capture lives in the desktop shell; this module is pure
// and runs in the browser PWA, the Windows desktop app and Node tests.

import {
  classifyPanel, extract, newId, isoTime, toMs, mergeHeraldHistory, RESOURCE_KEYS,
} from "./engine.js";

/** Default maximum number of OCR jobs kept waiting in the background queue. */
export const MAX_QUEUED_OCR_JOBS = 3;

export function createCaptureSession({
  campaignId = null, panel = "Auto", title = "", heraldDate = null, now = Date.now(),
} = {}) {
  return {
    id: newId(),
    campaignId,
    panel,
    title: title || `${panel === "Auto" ? "Auto" : panel} capture session`,
    heraldDate,
    startedAt: isoTime(now),
    endedAt: null,
    state: "active",
    frames: [],
    facts: [],
    duplicatesRemoved: 0,
    corrections: 0,
    seenFingerprints: [],
  };
}

function provenanceOf(panel, item) {
  return item?.provenance ?? (panel === "World Herald" ? "observed" : "observed");
}

/**
 * Turns one extraction result into flat, deduplicable facts. Each fact keeps
 * the frame id and timestamp so Action Review can link back to the screenshot.
 */
export function factsFromExtraction(result, { frameId = null, capturedAt = Date.now(), session = null } = {}) {
  if (!result) return [];
  const at = isoTime(capturedAt);
  const facts = [];
  const add = (kind, subject, attribute, value, text, extra = {}) => {
    const fact = {
      id: newId(), kind, subject, attribute, value,
      text: text || `${subject}${attribute ? ` ${attribute}` : ""}: ${value}`,
      observedAt: at, frameId,
      provenance: extra.provenance ?? "observed",
      corrected: false, originalValue: null, correctionNote: "", removed: false,
      ...extra,
    };
    facts.push(fact);
  };
  const heraldDate = session?.heraldDate || null;
  const stampHerald = (entry) => ({
    ...entry,
    date: session?.heraldDate && !entry.date ? session.heraldDate : entry.date,
    day: session?.heraldDate && /^day/i.test(session.heraldDate) && !entry.day ? session.heraldDate : entry.day,
    heraldDate: session?.heraldDate || null,
  });

  for (const province of result.provinces ?? []) {
    add("province", province.name, "morale", province.morale, `${province.name}: morale ${province.morale}%`, { provenance: province.provenance, raw: province });
    add("province", province.name, "terrain", province.terrain, `${province.name}: ${province.terrain}`, { provenance: province.provenance });
    for (const building of province.buildings ?? []) {
      add("building", province.name, building.name, building.level, `${province.name}: ${building.name} level ${building.level}`);
    }
  }
  for (const army of result.armies ?? []) {
    for (const unit of army.units ?? []) {
      add("army", army.name, `${unit.unit} L${unit.level}`, unit.count, `${army.name}: ${unit.unit} L${unit.level} ×${unit.count}`, { provenance: army.provenance, raw: { army, unit } });
    }
  }
  if (result.economy) {
    for (const resource of RESOURCE_KEYS) {
      if (result.economy.stock?.[resource] !== undefined) {
        add("resource", resource, "stock", result.economy.stock[resource], `${resource} stock ${result.economy.stock[resource]}`, { provenance: result.economy.provenance });
      }
      if (result.economy.hourlyIncome?.[resource] !== undefined) {
        add("resource", resource, "income", result.economy.hourlyIncome[resource], `${resource} income ${result.economy.hourlyIncome[resource]}/h`, { provenance: result.economy.provenance });
      }
    }
  }
  for (const item of result.production ?? []) {
    add("production", item.itemName, item.isBuilding ? "construction" : "production", item.quantity ?? 1, `${item.cityName}: ${item.itemName}${item.completesAt ? ` completes ${isoTime(item.completesAt)}` : ""}`, { raw: item });
  }
  for (const report of result.intel ?? []) {
    add("espionage", report.subject, "report", report.summary, report.summary, { provenance: report.provenance });
  }
  for (const entry of result.research ?? []) {
    add("research", entry.unit, `L${entry.level}`, `day ${entry.dayOfAvailability}`, `${entry.unit} L${entry.level} available day ${entry.dayOfAvailability}`, { provenance: entry.provenance, raw: entry });
  }
  for (const entry of result.diplomacy ?? []) {
    add("diplomacy", entry.nation, "relation", entry.relation, `${entry.nation}: ${entry.relation}`, { provenance: entry.provenance });
  }
  for (const offer of result.market ?? []) {
    add("market", offer.resource, offer.direction, offer.price, `${offer.direction} ${offer.resource} ${offer.quantity} @ ${offer.price}`, { provenance: offer.provenance, raw: offer });
  }
  for (const entry of result.herald ?? []) {
    const stamped = stampHerald(entry);
    add("herald", stamped.subject ?? stamped.kind, stamped.kind, stamped.text, stamped.text, {
      provenance: stamped.provenance, raw: stamped,
      date: stamped.date ?? null, day: stamped.day ?? null,
    });
  }
  for (const coalition of result.coalitions ?? []) {
    add("coalition", coalition.name, "leader", coalition.leader ?? "unknown", `${coalition.name}: leader ${coalition.leader ?? "unknown"}`, { raw: coalition });
    for (const member of coalition.members ?? []) {
      add("coalition", coalition.name, "member", member, `${coalition.name}: member ${member}`, { raw: { coalition, member } });
    }
  }
  return facts;
}

/** Stable key used to remove overlapping rows captured in more than one frame. */
export function factKey(fact) {
  const value = fact.value;
  return [fact.kind, String(fact.subject ?? "").trim().toLowerCase(), String(fact.attribute ?? "").trim().toLowerCase(), String(value ?? "").trim().toLowerCase()].join("|");
}

/** Adds facts not already in the session; returns how many were new and duplicate. */
export function addFacts(session, incoming) {
  const existing = new Set(session.facts.filter((fact) => !fact.removed).map(factKey));
  let added = 0;
  let duplicates = 0;
  for (const fact of incoming) {
    const key = factKey(fact);
    if (existing.has(key)) { duplicates += 1; continue; }
    existing.add(key);
    session.facts.push(fact);
    added += 1;
  }
  session.duplicatesRemoved += duplicates;
  return { added, duplicates };
}

/**
 * Analyses one frame's recognised text and adds it to the session.
 * Returns { frame, kind, result, added, duplicates }.
 */
export function analyzeCaptureText(session, {
  lines = [], screenshot = null, capturedAt = Date.now(), doctrine = "Allies",
  catalogue = null, panelOverride = null, source = "Capture", unreadableFields = [],
} = {}) {
  if (session.state !== "active") throw new Error("Start a capture session before adding frames.");
  const tokens = lines.map((line) => String(line).trim()).filter(Boolean);
  // An identical frame (same text and same screenshot) is skipped only when
  // both are present; scrolling panels usually change at least the text.
  const fingerprint = `${tokens.join(" ")}|${screenshot ? screenshot.length : 0}`;
  if (tokens.length > 0 && session.seenFingerprints.includes(fingerprint)) {
    session.duplicatesRemoved += 1;
    return { frame: null, kind: session.panel === "Auto" ? "Unrecognised" : session.panel, result: null, added: 0, duplicates: 1, skipped: true };
  }
  const classification = tokens.length ? classifyPanel(tokens) : { kind: "Unrecognised", score: 0 };
  const forced = panelOverride || (session.panel !== "Auto" ? session.panel : null);
  const kind = forced || classification.kind;
  const result = kind !== "Unrecognised" && tokens.length
    ? extract(tokens, kind, doctrine, capturedAt, catalogue)
    : null;
  const frame = {
    id: newId(), capturedAt: isoTime(capturedAt), screenshot: screenshot || null,
    lineCount: tokens.length, panel: kind, classifier: classification.kind,
    text: tokens.join("\n"), source,
    classificationScore: classification.score, ambiguous: Boolean(classification.isAmbiguous),
    unreadableFields: [...(result?.unreadableFields ?? []), ...unreadableFields],
    recordCount: result?.recordCount ?? 0, added: 0, duplicates: 0,
  };
  session.frames.push(frame);
  session.seenFingerprints.push(fingerprint);
  if (session.seenFingerprints.length > 80) session.seenFingerprints.shift();
  const facts = factsFromExtraction(result, { frameId: frame.id, capturedAt, session });
  const { added, duplicates } = addFacts(session, facts);
  frame.added = added;
  frame.duplicates = duplicates;
  return { frame, kind, result, added, duplicates, skipped: false };
}

/** Records a correction while keeping the original reading. */
export function correctFact(session, factId, changes = {}) {
  const fact = session.facts.find((item) => item.id === factId);
  if (!fact) return null;
  if (!fact.corrected) fact.originalValue = fact.value;
  if (changes.value !== undefined) fact.value = changes.value;
  if (changes.subject !== undefined) fact.subject = String(changes.subject);
  if (changes.attribute !== undefined) fact.attribute = String(changes.attribute);
  if (changes.date !== undefined) fact.date = changes.date;
  fact.correctionNote = String(changes.note ?? fact.correctionNote ?? "");
  fact.corrected = true;
  fact.correctedAt = new Date().toISOString();
  session.corrections = session.facts.filter((item) => item.corrected && !item.removed).length;
  return fact;
}

export function removeFact(session, factId) {
  const fact = session.facts.find((item) => item.id === factId);
  if (!fact) return false;
  fact.removed = true;
  return true;
}

export function endCaptureSession(session, now = Date.now()) {
  session.state = "ended";
  session.endedAt = isoTime(now);
  return summaryOf(session);
}

export function summaryOf(session) {
  const frames = session.frames ?? [];
  const facts = (session.facts ?? []).filter((fact) => !fact.removed);
  const byKind = {};
  for (const fact of facts) byKind[fact.kind] = (byKind[fact.kind] ?? 0) + 1;
  const panels = {};
  for (const frame of frames) panels[frame.panel] = (panels[frame.panel] ?? 0) + 1;
  return {
    sessionId: session.id,
    title: session.title,
    state: session.state,
    startedAt: session.startedAt,
    endedAt: session.endedAt,
    frames: frames.length,
    screenshots: frames.filter((frame) => frame.screenshot).length,
    facts: facts.length,
    duplicatesRemoved: session.duplicatesRemoved ?? 0,
    corrections: facts.filter((fact) => fact.corrected).length,
    unreadable: frames.flatMap((frame) => frame.unreadableFields ?? []).length,
    panels,
    kinds: byKind,
    heraldEntries: facts.filter((fact) => fact.kind === "herald").length,
  };
}

/**
 * Applies a session's surviving (and corrected) facts to the campaign. Herald
 * entries go to campaign.herald only, keeping historical losses separate from
 * current army strength. Returns the number of records applied.
 */
export function applySessionToCampaign(session, campaign, { now = Date.now() } = {}) {
  if (!campaign) return 0;
  const facts = (session.facts ?? []).filter((fact) => !fact.removed);
  const observedAt = isoTime(now);
  let applied = 0;
  campaign.herald = Array.isArray(campaign.herald) ? campaign.herald : [];
  campaign.provinces = Array.isArray(campaign.provinces) ? campaign.provinces : [];
  campaign.armies = Array.isArray(campaign.armies) ? campaign.armies : [];
  campaign.intel = Array.isArray(campaign.intel) ? campaign.intel : [];
  campaign.research = Array.isArray(campaign.research) ? campaign.research : [];
  campaign.diplomacy = Array.isArray(campaign.diplomacy) ? campaign.diplomacy : [];
  campaign.market = Array.isArray(campaign.market) ? campaign.market : [];
  campaign.production = Array.isArray(campaign.production) ? campaign.production : [];

  // Provinces: group facts by subject so one province is written once.
  const provinceNames = [...new Set(facts.filter((fact) => fact.kind === "province" || fact.kind === "building").map((fact) => fact.subject))];
  for (const name of provinceNames) {
    const moraleFact = facts.find((fact) => fact.kind === "province" && fact.subject === name && fact.attribute === "morale");
    const terrainFact = facts.find((fact) => fact.kind === "province" && fact.subject === name && fact.attribute === "terrain");
    const morale = moraleFact ? Number(moraleFact.value) : null;
    if (moraleFact && !Number.isFinite(morale)) continue;
    const incoming = {
      id: newId(), name, isCapital: false, isUrban: terrainFact?.value === "urban",
      morale: Number.isFinite(morale) ? morale : null, produces: null,
      terrain: terrainFact?.value || "plains",
      buildings: facts.filter((fact) => fact.kind === "building" && fact.subject === name).map((fact) => ({
        id: newId(), name: fact.attribute, level: Number(fact.value) || 0, maxLevel: 5,
      })),
      isOwned: true, provenance: "observed", observedAt: moraleFact?.observedAt ?? observedAt,
    };
    const index = campaign.provinces.findIndex((province) => province.name.toLowerCase() === name.toLowerCase());
    if (index >= 0) campaign.provinces[index] = { ...incoming, id: campaign.provinces[index].id };
    else campaign.provinces.push(incoming);
    applied += 1;
  }
  // Armies: one record per captured army name.
  const armyFacts = facts.filter((fact) => fact.kind === "army" && fact.raw?.army);
  const armyNames = [...new Set(armyFacts.map((fact) => fact.raw.army.name))];
  for (const name of armyNames) {
    const first = armyFacts.find((fact) => fact.raw.army.name === name);
    const units = armyFacts.filter((fact) => fact.raw.army.name === name).map((fact) => ({
      ...fact.raw.unit, id: newId(), count: Number(fact.value) || fact.raw.unit.count,
    }));
    const army = { ...first.raw.army, id: newId(), name, units, observedAt: first.observedAt };
    if (!campaign.armies.some((existing) => existing.name === army.name && existing.observedAt === army.observedAt)) {
      campaign.armies.push(army);
      applied += 1;
    }
  }
  // Resources: merge into one economy snapshot.
  const resourceFacts = facts.filter((fact) => fact.kind === "resource");
  if (resourceFacts.length) {
    const stock = {}; const income = {};
    for (const fact of resourceFacts) {
      if (fact.attribute === "stock") stock[fact.subject] = Number(fact.value);
      if (fact.attribute === "income") income[fact.subject] = Number(fact.value);
    }
    campaign.economy = { stock, hourlyIncome: income, provenance: "observed", observedAt: resourceFacts[0].observedAt };
    applied += 1;
  }
  for (const fact of facts.filter((item) => item.kind === "production" && item.raw)) {
    campaign.production.push({ ...fact.raw, id: newId() });
    applied += 1;
  }
  for (const fact of facts.filter((item) => item.kind === "espionage")) {
    campaign.intel.push({ id: newId(), subject: fact.subject, summary: String(fact.value), isConfirmed: true, source: "Capture", dayOfGame: 0, recordedAt: fact.observedAt });
    applied += 1;
  }
  for (const fact of facts.filter((item) => item.kind === "research" && item.raw)) {
    const entry = { ...fact.raw, id: newId() };
    campaign.research = campaign.research.filter((existing) => !(existing.unit.toLowerCase() === entry.unit.toLowerCase() && existing.level === entry.level));
    campaign.research.push(entry);
    applied += 1;
  }
  for (const fact of facts.filter((item) => item.kind === "diplomacy")) {
    const entry = { id: newId(), nation: fact.subject, relation: String(fact.value), provenance: fact.provenance, observedAt: fact.observedAt };
    campaign.diplomacy = campaign.diplomacy.filter((existing) => existing.nation.toLowerCase() !== entry.nation.toLowerCase());
    campaign.diplomacy.push(entry);
    applied += 1;
  }
  for (const fact of facts.filter((item) => item.kind === "market" && item.raw)) {
    const offer = { ...fact.raw, id: newId(), price: Number(fact.value) || fact.raw.price };
    campaign.market.push(offer);
    applied += 1;
  }
  // World Herald: history only, never current army strength.
  const heraldEntries = facts.filter((fact) => fact.kind === "herald" && fact.raw).map((fact) => ({
    ...fact.raw,
    date: fact.date ?? fact.raw.date ?? session.heraldDate ?? null,
    day: fact.day ?? fact.raw.day ?? (/^day/i.test(session.heraldDate || "") ? session.heraldDate : null),
    corrected: Boolean(fact.corrected),
    correctionNote: fact.correctionNote || "",
  }));
  const heraldAdded = mergeHeraldHistory(campaign, heraldEntries);
  applied += heraldAdded;
  campaign.captureSessions = Array.isArray(campaign.captureSessions) ? campaign.captureSessions : [];
  const existingSession = campaign.captureSessions.find((item) => item.id === session.id);
  const stored = JSON.parse(JSON.stringify(session));
  if (existingSession) Object.assign(existingSession, stored);
  else campaign.captureSessions.push(stored);
  campaign.updatedAt = observedAt;
  return applied;
}

/**
 * A small bounded background OCR queue: one job runs at a time and only
 * MAX_QUEUED_OCR_JOBS wait, so scrolling does not pile up unread frames.
 */
export function createOcrQueue({ analyze, onChange = () => {}, maxQueue = MAX_QUEUED_OCR_JOBS, maxActive = 1 } = {}) {
  const pending = [];
  let active = 0;
  let dropped = 0;
  let completed = 0;
  let failed = 0;
  const state = () => ({ active, pending: pending.length, dropped, completed, failed, maxQueue });
  const pump = () => {
    while (active < maxActive && pending.length) {
      const job = pending.shift();
      active += 1;
      onChange(state());
      Promise.resolve()
        .then(() => analyze(job.payload))
        .then((value) => { completed += 1; job.resolve(value); }, (error) => { failed += 1; job.reject(error); })
        .finally(() => { active -= 1; pump(); onChange(state()); });
    }
  };
  return {
    enqueue(payload) {
      if (pending.length >= maxQueue) {
        dropped += 1;
        onChange(state());
        return Promise.reject(new Error("The capture queue is full. Wait for the current analysis to finish."));
      }
      return new Promise((resolve, reject) => {
        pending.push({ payload, resolve, reject });
        pump();
        onChange(state());
      });
    },
    state,
    clear() { pending.length = 0; onChange(state()); },
  };
}
