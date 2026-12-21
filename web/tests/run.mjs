// War Cabinet web tests
//
// Dependency-free Node checks on the shared web engine and its shipped files,
// run on every push and before every deployment and desktop package. All data
// here is synthetic: no campaign or intelligence record from a real game is in
// this repository. Usage: node tests/run.mjs

import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";
import * as engine from "../engine.js";
import * as capture from "../capture.js";
import * as rulesAudit from "../rules-audit.js";
import { createInterchangeDocument, parseCampaignImport } from "../interchange.js";
import { buildDiagnosticsExport, diagnosticsFilename } from "../diagnostics.js";

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");

let checks = 0;
const failures = [];
function check(condition, message) {
  checks += 1;
  if (!condition) failures.push(message ?? `check ${checks}`);
}
function section(name) { console.log(`• ${name}`); }

function makeArmy(name, units, doctrine = "Allies", terrain = "plains", core = false, fortification = 0) {
  return {
    name, doctrine, terrain, inCoreProvince: core, fortificationReduction: fortification,
    units: units.map(([unit, level, count]) => ({ id: engine.newId(), unit, level, count, healthFraction: 1 })),
  };
}

function makeOrder(key, department, status, extra = {}) {
  return {
    id: engine.newId(), campaignID: null, dedupeKey: key, title: `T-${key}`, department,
    objective: `Objective ${key}`, affectedTargets: [], requiredResources: {}, estimatedMinutes: 0,
    expectedBenefit: "", risk: "", confidence: 0.6, reasoning: "Reasoning", evidence: [],
    status, createdAt: new Date().toISOString(), expiresAt: null, decidedAt: null,
    commanderNote: null, guidedSteps: [], completedAt: null, failureReason: null, outcome: null,
    ...extra,
  };
}

function makeCampaign(name = "Test Round") {
  return {
    id: engine.newId(), name,
    nation: { name: "Unnamed Nation", doctrine: "Allies", dayOfGame: 10, victoryPoints: 0, provinceCount: 0, isPremium: false },
    createdAt: new Date().toISOString(), updatedAt: new Date().toISOString(),
    provinces: [], armies: [], intel: [], economy: null, production: [],
    research: [], diplomacy: [], market: [], objectives: [], lastCollection: null, briefing: null,
  };
}

// MARK: Shipped files

section("Shipped files");
const version = JSON.parse(fs.readFileSync(path.join(root, "version.json"), "utf8")).version;
const sw = fs.readFileSync(path.join(root, "sw.js"), "utf8");
const manifest = JSON.parse(fs.readFileSync(path.join(root, "manifest.webmanifest"), "utf8"));
const packageJson = JSON.parse(fs.readFileSync(path.join(root, "package.json"), "utf8"));
const indexHtml = fs.readFileSync(path.join(root, "index.html"), "utf8");
check(/\d+\.\d+\.\d+/.test(version), "version.json carries a version");
check(sw.includes(`const VERSION = "${version}"`), "service worker version matches version.json");
check(packageJson.version === version, "package.json version matches version.json");
check(manifest.display === "standalone", "manifest is standalone");
check(manifest.start_url === "./index.html", "manifest start_url is the app shell");
check(manifest.icons.some((icon) => icon.src.endsWith("icon-192.png")), "manifest lists the 192 icon");
check(manifest.icons.some((icon) => icon.src.endsWith("icon-512.png")), "manifest lists the 512 icon");
check(indexHtml.includes('rel="manifest"'), "index links the manifest");
check(indexHtml.includes("apple-touch-icon"), "index links the Apple touch icon");
check(indexHtml.includes('type="module"'), "index loads the app as a module");
check(indexHtml.includes('id="sidebar"') && indexHtml.includes('id="rail"'), "index provides the desktop sidebar and command rail");
check(sw.includes("./engine.js") && sw.includes("./unit-catalogue.txt") && sw.includes("./native.js"), "service worker caches the shell and catalogue");
const shipped = fs.readdirSync(root).filter((name) => name !== "tests" && !name.startsWith("."));
const forbidden = shipped.filter((name) => /\.env|secret|private|key|ENCRYPTED|\.pem|\.p12/i.test(name));
check(forbidden.length === 0, `no credential-looking files are shipped: ${forbidden.join(", ")}`);

// MARK: Campaign interchange

section("Campaign interchange");
{
  const campaign = makeCampaign("Interchange Round");
  campaign.nation.doctrine = "panAsian";
  campaign.provinces = [{
    id: engine.newId(), name: "Bavaria", isCapital: true, isUrban: false, morale: 72,
    produces: "rareMaterials", terrain: "plains", buildings: [], isOwned: true,
    provenance: "observed", observedAt: "2024-01-01T00:00:00Z",
  }];
  campaign.briefing = { generatedAt: "2024-01-01T00:00:00Z", priorities: ["web-only"] };
  const order = makeOrder("carry-round", "Army Command", "In Progress", {
    campaignId: campaign.id, outcome: "Not Achieved",
  });
  order.guidedSteps = [{ id: engine.newId(), instruction: "Advance", location: "Map", expectedResult: "Position held" }];
  const document = createInterchangeDocument(campaign, [order], "2024-01-02T03:04:05Z");
  check(document.schemaVersion === 1 && document.exportedAt === "2024-01-02T03:04:05Z", "exports the versioned native document header");
  check(document.campaign.id === campaign.id && document.campaign.nation.doctrine === "Pan-Asian", "exports one campaign with native enum labels");
  check(!Object.hasOwn(document.campaign, "briefing") && !Object.hasOwn(document, "campaigns"), "native export omits web-only data and full-store wrappers");
  check(document.orders.length === 1 && document.orders[0].campaignID === campaign.id && !Object.hasOwn(document.orders[0], "campaignId"), "exports orders attached with the native campaignID key");
  check(document.orders[0].department === "Army Command" && document.orders[0].status === "In Progress" && document.orders[0].outcome === "Not Achieved", "exports native order enum labels");

  const imported = parseCampaignImport(JSON.stringify(document));
  check(imported.format === "interchange" && imported.entries.length === 1, "imports a native single-campaign document");
  check(imported.entries[0].campaign.id === campaign.id && imported.entries[0].orders[0].campaignID === campaign.id, "round trips the campaign and its orders");
  check(/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z$/.test(document.campaign.createdAt)
    && /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z$/.test(document.campaign.updatedAt)
    && !/\.\d{3}Z$/.test(document.campaign.updatedAt), "exports timestamps in the native whole-second ISO-8601 shape");
}
{
  const campaign = makeCampaign("Observed Round");
  campaign.createdAt = Date.UTC(2024, 0, 2, 3, 4, 5, 678);
  campaign.provinces = [{
    id: engine.newId(), name: "Bavaria", isCapital: false, isUrban: true, morale: 72,
    produces: null, terrain: "plains", buildings: [], isOwned: true, provenance: "observed",
    observedAt: Date.UTC(2024, 0, 1, 0, 0, 0, 500),
  }];
  campaign.economy = { stock: { food: 100 }, hourlyIncome: { food: 5 }, provenance: "observed", observedAt: Date.UTC(2024, 0, 1, 1, 2, 3, 4) };
  campaign.production = [{
    id: engine.newId(), itemName: "Infantry", cityName: "Bavaria", completesAt: Date.UTC(2024, 0, 1, 2, 0, 0, 1),
    quantity: 1, isBuilding: false,
  }];
  const order = makeOrder("numeric-dates", "Army Command", "Approved", {
    createdAt: Date.UTC(2024, 0, 1, 3, 4, 5, 6), decidedAt: Date.UTC(2024, 0, 1, 4, 0, 0, 7), campaignID: null,
  });
  const document = createInterchangeDocument(campaign, [order], new Date(Date.UTC(2024, 0, 2, 3, 4, 5, 999)));
  check(/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z$/.test(document.exportedAt) && !document.exportedAt.includes("."),
    "exportedAt drops fractional seconds");
  check(document.campaign.createdAt === "2024-01-02T03:04:05Z"
    && document.campaign.provinces[0].observedAt === "2024-01-01T00:00:00Z"
    && document.campaign.economy.observedAt === "2024-01-01T01:02:03Z"
    && document.campaign.production[0].completesAt === "2024-01-01T02:00:00Z",
    "campaign and observation timestamps are normalized to the native wire format");
  check(document.orders[0].createdAt === "2024-01-01T03:04:05Z"
    && document.orders[0].decidedAt === "2024-01-01T04:00:00Z"
    && document.orders[0].campaignID === campaign.id,
    "order timestamps are normalized and orders are attached to the exported round");
  check(!Object.hasOwn(document.campaign.provinces[0], "produces"), "absent optional fields stay omitted");
}
{
  const imported = parseCampaignImport({
    schemaVersion: 1,
    campaign: { nation: {} },
    orders: [{ department: "army", status: "inProgress", outcome: "notAchieved", campaignId: "old-id" }],
  });
  const campaign = imported.entries[0].campaign;
  const order = imported.entries[0].orders[0];
  check(Boolean(campaign.id) && campaign.name === "Imported Round" && campaign.nation.doctrine === "Allies", "missing older-file identity and nation fields receive safe defaults");
  check(campaign.provinces.length === 0 && campaign.armies.length === 0 && campaign.research.length === 0 && campaign.diplomacy.length === 0, "missing older-file collections stay empty");
  check(order.affectedTargets.length === 0 && Object.keys(order.requiredResources).length === 0 && order.campaignID === "old-id", "missing order fields stay empty and legacy campaignId is accepted");
  check(order.department === "Army Command" && order.status === "In Progress" && order.outcome === "Not Achieved", "older camel-case enum values normalize to native wire labels");
}
{
  const legacyCampaign = makeCampaign("Legacy Round");
  legacyCampaign.briefing = { generatedAt: "2024-01-01T00:00:00Z", priorities: ["kept"] };
  const legacy = parseCampaignImport({
    schema: 1,
    settings: { emergencyStopEngaged: true },
    campaigns: [legacyCampaign],
    orders: { [legacyCampaign.id]: [{ ...makeOrder("legacy", "army", "inProgress"), campaignId: legacyCampaign.id }] },
  });
  check(legacy.format === "store" && legacy.entries.length === 1, "legacy full-store exports remain importable");
  check(legacy.settings.emergencyStopEngaged && legacy.entries[0].campaign.briefing.priorities[0] === "kept", "legacy settings and web briefing data are preserved");
  check(legacy.entries[0].orders[0].campaignID === legacyCampaign.id && legacy.entries[0].orders[0].department === "Army Command", "legacy orders are normalized for import");
}
{
  let error = null;
  try { parseCampaignImport({ schemaVersion: 2, campaign: {}, orders: [] }); } catch (caught) { error = caught; }
  check(error?.message.includes("newer version") && error?.message.includes("schema 2"), "newer schema versions are rejected with a plain explanation");
}
{
  const appSource = fs.readFileSync(path.join(root, "app.js"), "utf8");
  check(appSource.includes('from "./interchange.js"') && sw.includes("./interchange.js"), "the app imports and service worker precaches interchange support");
  check(appSource.includes("createInterchangeDocument(campaign, activeOrders())") && appSource.includes("parseCampaignImport(text)"), "the active round export and native/legacy import are wired into the app");
}

// MARK: Diagnostics export and first-run flow

section("Diagnostics export and first-run flow");
{
  const diagnostics = buildDiagnosticsExport({
    app: { version: "1.2.1", platform: "windows-desktop", rulesVersion: "cow-1.0" },
    nativeInfo: { version: "1.2.1", dataFolder: "C:\\Users\\player\\AppData\\Local\\WarCabinet\\Desktop" },
    capturedAt: new Date("2026-01-02T03:04:05Z"),
    health: {
      version: "0.2.1", apiVersion: "0.1.0", schema: 11, dataFolder: "C:\\Users\\player\\AppData\\Local\\LocalWarCabinet",
      ruleset: { id: "cow-2.0-2026.12" }, token: "secret-token-value",
    },
    backend: { connected: true, status: "connected", error: "token=abc123 exploded at C:\\Users\\player\\secret" },
    workspace: { state: "attached", window: { title: "Call of War", process: "chrome.exe" } },
    live: { running: true, state: "observing", session: "s1", captures: 7, analyzed: 5, unreadable: 1, queue_depth: 2 },
    diagnostics: {
      capture: { method: "client area", captures: 7, framesSeen: 8, analyzed: 5, unreadable: 1, duplicates: 2, captureErrors: 0 },
      counts: { intel: 12, orders: 3, provinces: 4 },
      database: { schema: 11, sizeBytes: 2048, backups: 2, folder: "C:\\Users\\player\\AppData\\Local\\LocalWarCabinet" },
      dependencies: { pillow: true, pytesseract: true, tesseractFound: true, tesseractPath: "C:\\Program Files\\Tesseract-OCR\\tesseract.exe" },
      timings: { ocr: { ocrAverageMs: 120 }, api: { averageMs: 3.5 }, database: { averageMs: 1.2 } },
      errors: ["X-LWC-Token: topsecret failed", "Bearer abc.def.ghi could not connect"],
    },
  });
  check(diagnostics.schemaVersion === 1 && diagnostics.exportedAt === "2026-01-02T03:04:05Z", "diagnostics export has a version and timestamp");
  check(diagnostics.backend.version === "0.2.1" && diagnostics.backend.apiVersion === "0.1.0"
    && diagnostics.backend.ruleset === "cow-2.0-2026.12", "diagnostics carry backend, API and ruleset versions");
  check(diagnostics.window.selected && diagnostics.window.title === "Call of War"
    && diagnostics.capture.captures === 7 && diagnostics.capture.analyzed === 5
    && diagnostics.liveRecon.running && diagnostics.liveRecon.queueDepth === 2, "diagnostics carry the selected window, capture and LiveRecon state");
  check(diagnostics.ocr.pillow && diagnostics.ocr.pytesseract && diagnostics.ocr.tesseractFound, "diagnostics record OCR availability");
  check(diagnostics.database.schema === 11 && diagnostics.database.sizeBytes === 2048
    && diagnostics.timings.ocr.ocrAverageMs === 120 && diagnostics.timings.api.averageMs === 3.5, "diagnostics carry database details and timing data");
  const text = JSON.stringify(diagnostics);
  check(!text.includes("topsecret") && !text.includes("abc123") && !text.includes("secret-token-value")
    && !text.includes("<redacted>\\") && !/C:\\\\Users/.test(text) && !text.includes("Program Files"),
    "diagnostics omit tokens, credentials and local paths by default");
  check(diagnostics.errors.length === 2 && diagnostics.errors.every((item) => item.includes("redacted")),
    "diagnostic errors redact tokens and paths without removing the finding");
  const withPaths = buildDiagnosticsExport({
    health: { version: "0.2.1", apiVersion: "0.1.0", dataFolder: "C:\\Users\\player\\LocalWarCabinet" },
    diagnostics: { database: { folder: "C:\\Users\\player\\LocalWarCabinet" } },
  }, { includePaths: true });
  check(withPaths.backend.dataFolder === "C:\\Users\\player\\LocalWarCabinet"
    && withPaths.database.path === "C:\\Users\\player\\LocalWarCabinet" && withPaths.includeLocalPaths === true,
    "local paths are included only when explicitly requested");
  check(diagnosticsFilename(new Date("2026-01-02T03:04:05Z")) === "war-cabinet-diagnostics-2026-01-02.json",
    "diagnostics export has a dated filename");
}
{
  const appSource = fs.readFileSync(path.join(root, "app.js"), "utf8");
  const webWorkflow = fs.readFileSync(path.join(root, "../.github/workflows/web.yml"), "utf8");
  const desktopWorkflow = fs.readFileSync(path.join(root, "../.github/workflows/desktop.yml"), "utf8");
  check(sw.includes("./diagnostics.js") && appSource.includes('from "./diagnostics.js"'), "the app imports and service worker precaches diagnostics export");
  check(appSource.includes("Export diagnostics") && appSource.includes("Include local folder paths in the export")
    && appSource.includes("buildDiagnosticsExport"), "diagnostics can be exported from the Diagnostics view with paths opt-in");
  check(appSource.includes("function firstRunView") && appSource.includes("First Run")
    && appSource.includes("Start backend") && appSource.includes("Detect window")
    && appSource.includes("Passive monitoring") && appSource.includes("warCabinet.firstRun.done"),
    "first-run flow covers backend, window, campaign and passive monitoring");
  check(appSource.includes("function lastRunStatusLine") && appSource.includes("rejected unreadable"),
    "first-run flow shows a status line for captured, analysed and rejected frames");
  check(webWorkflow.includes("node --check web/diagnostics.js") && desktopWorkflow.includes("node --check web/diagnostics.js"),
    "CI parse-checks the diagnostics module");
}

// MARK: Catalogue

section("Catalogue");
const catalogue = engine.ingestCatalogue(fs.readFileSync(path.join(root, "unit-catalogue.txt"), "utf8"));
check(catalogue.loadError === null, `catalogue loads: ${catalogue.loadError}`);
check(catalogue.records.length === 174, `174 records expected, got ${catalogue.records.length}`);
check(catalogue.unitNames.length === 38, `38 unit types expected, got ${catalogue.unitNames.length}`);
for (const category of engine.CATEGORIES) check(catalogue.unitNamesIn(category).length > 0, `no units in ${category}`);
check(engine.DOCTRINES.length === 4, "four doctrines");

let resolved = 0;
for (const unit of catalogue.unitNames) {
  for (const level of catalogue.describedLevels(unit)) {
    for (const doctrine of engine.DOCTRINES) {
      const lookup = catalogue.resolve(unit, level, doctrine);
      if (lookup.kind !== "found") { check(false, `unresolved ${doctrine}|${unit}|${level}`); continue; }
      resolved += 1;
      const record = lookup.record;
      check(record.hitpoints > 0, `no hp ${doctrine}|${unit}|${level}`);
      if (doctrine === "Allies") check(record.provenance === "observed", `Allies must be observed: ${unit} L${level}`);
      else check(record.provenance === "estimated", `derived doctrines must be estimated: ${doctrine} ${unit}`);
    }
  }
}
check(resolved === 696, `696 combinations expected, got ${resolved}`);

let monotonic = true;
for (const unit of catalogue.unitNames) {
  const levels = catalogue.describedLevels(unit);
  const records = levels.map((level) => catalogue.record(unit, level, "Allies"));
  for (let i = 1; i < records.length; i += 1) {
    if (records[i].hitpoints < records[i - 1].hitpoints) monotonic = false;
  }
}
check(monotonic, "hitpoints never fall as level rises");
for (const record of catalogue.records) {
  let total = 0;
  for (const armor of engine.ARMOR_CLASSES) total += engine.attackAgainst(record, armor);
  check(total > 0, `record without attack ${record.genericName} L${record.level}`);
}
check(catalogue.categoryOf("Infantry") === "Infantry", "category lookup infantry");
check(catalogue.categoryOf("Heavy Tank") === "Tanks", "category lookup tanks");
check(catalogue.categoryOf("Interceptor") === "Aircraft", "category lookup aircraft");
check(catalogue.categoryOf("Not A Unit") === null, "category lookup unknown");
check(catalogue.resolve("Nonexistent Tank", 1, "Allies").kind === "unknownUnit", "unknown unit is reported");
check(catalogue.resolve("Infantry", 99, "Allies").kind === "levelNotPublished", "unpublished level is reported");
check(engine.scaleBy(100, -30) === 70, "scale -30%");
check(engine.scaleBy(100, 15) === 115, "scale +15%");

// MARK: Combat engine

section("Combat engine");
{
  const army = makeArmy("A", [["Infantry", 3, 10]]);
  const result = engine.resolveBattle(army, army, "mutual", 42n, 400, catalogue);
  check(result.exchangeCount > 0, "exchanges should be positive");
  check(result.rounds.length === result.exchangeCount, "rounds match exchanges");
}
{
  const attacker = makeArmy("A", [["Infantry", 4, 10]]);
  const defender = makeArmy("D", [["Militia", 2, 8]]);
  const a = engine.resolveBattle(attacker, defender, "mutual", 7n, 400, catalogue);
  const b = engine.resolveBattle(attacker, defender, "mutual", 7n, 400, catalogue);
  check(a.exchangeCount === b.exchangeCount, "seeded runs match");
  check(JSON.stringify(a.attackerAfter.counts) === JSON.stringify(b.attackerAfter.counts), "seeded attacker counts");
  check(JSON.stringify(a.defenderAfter.counts) === JSON.stringify(b.defenderAfter.counts), "seeded defender counts");
}
{
  const attacker = () => makeArmy("A", [["Infantry", 4, 20]]);
  const defender = () => makeArmy("D", [["Infantry", 4, 20]]);
  const one = engine.resolveBattle(attacker(), defender(), "mutual", 1n, 400, catalogue);
  const two = engine.resolveBattle(attacker(), defender(), "mutual", 2n, 400, catalogue);
  const differs = one.exchangeCount !== two.exchangeCount
    || one.rounds.some((round, index) => !two.rounds[index] || round.randomFactor !== two.rounds[index].randomFactor);
  check(differs, "the ±20% roll varies across seeds");
}
{
  let wins = 0;
  for (let seed = 1; seed <= 10; seed += 1) {
    const attacker = makeArmy("A", [["Heavy Tank", 4, 40]]);
    const defender = makeArmy("D", [["Militia", 1, 2]]);
    if (engine.resolveBattle(attacker, defender, "mutual", BigInt(seed), 400, catalogue).attackerWon) wins += 1;
  }
  check(wins >= 9, `40 heavy tanks should beat 2 militia (wins: ${wins})`);
}
{
  let losses = 0;
  for (let seed = 1; seed <= 10; seed += 1) {
    const attacker = makeArmy("A", [["Militia", 1, 2]]);
    const defender = makeArmy("D", [["Heavy Tank", 4, 40]]);
    if (!engine.resolveBattle(attacker, defender, "mutual", BigInt(seed), 400, catalogue).attackerWon) losses += 1;
  }
  check(losses >= 9, `2 militia should lose to 40 heavy tanks (losses: ${losses})`);
}
{
  const attacker = makeArmy("A", [["Heavy Tank", 4, 20]]);
  const openDefender = makeArmy("D", [["Infantry", 3, 20]]);
  const fortified = makeArmy("D", [["Infantry", 3, 20]], "Allies", "plains", false, 0.5);
  let openLosses = 0;
  let fortifiedLosses = 0;
  for (let seed = 1; seed <= 20; seed += 1) {
    const a = engine.resolveBattle(attacker, openDefender, "attackerOnly", BigInt(seed), 400, catalogue);
    const b = engine.resolveBattle(attacker, fortified, "attackerOnly", BigInt(seed), 400, catalogue);
    openLosses += engine.totalUnitsOf(a.defenderBefore) - engine.totalUnitsOf(a.defenderAfter);
    fortifiedLosses += engine.totalUnitsOf(b.defenderBefore) - engine.totalUnitsOf(b.defenderAfter);
  }
  check(fortifiedLosses <= openLosses, `fortification reduces losses (${fortifiedLosses} vs ${openLosses})`);
}
check(engine.stanceIntervalMinutes("airPatrol") === 15, "air patrol 15 minute intervals");
check(engine.stanceIntervalMinutes("mutual") === 30, "mutual 30 minute intervals");
check(engine.stanceDamageMultiplier("airPatrol") === 0.5, "air patrol halves damage");
check(engine.healthEfficiency(1.0) === 1.0, "health efficiency at full");
check(Math.abs(engine.healthEfficiency(0.0) - 0.2) < 1e-9, "health efficiency at zero");
check(Math.abs(engine.healthEfficiency(0.5) - 0.6) < 1e-9, "health efficiency at half");
{
  const plain = engine.potentialFor(makeArmy("A", [["Infantry", 4, 10]]), catalogue);
  const core = engine.potentialFor(makeArmy("A", [["Infantry", 4, 10]], "Allies", "plains", true), catalogue);
  check(core.attack.Unarmored > plain.attack.Unarmored, "core province raises damage potential");
  const big = engine.potentialFor(makeArmy("A", [["Infantry", 3, 30]]), catalogue);
  const small = engine.potentialFor(makeArmy("A", [["Infantry", 3, 10]]), catalogue);
  check(big.attackEfficiency.Unarmored < 0.5, "30 units below full efficiency");
  check(Math.abs(small.attackEfficiency.Unarmored - 1.0) < 1e-9, "10 units at full efficiency");
  const uniform = engine.potentialFor(makeArmy("A", [["Infantry", 3, 30]]), catalogue);
  const mixed = engine.potentialFor(makeArmy("A", [["Infantry", 3, 10], ["Light Tank", 3, 10], ["Anti Tank", 3, 10]]), catalogue);
  check(mixed.attackEfficiency.Unarmored > uniform.attackEfficiency.Unarmored, "mixed composition raises efficiency");
}
{
  const army = makeArmy("A", [["Infantry", 3, 10], ["Light Tank", 3, 10], ["Heavy Tank", 3, 5]]);
  const state = engine.initialState(army, catalogue);
  const composition = engine.compositionOf(state, army, catalogue);
  const sum = Object.values(composition).reduce((total, share) => total + share, 0);
  check(Math.abs(sum - 1) < 1e-9, "composition shares sum to 1");
  check(composition.Unarmored !== undefined && composition.LightArmor !== undefined && composition.HeavyArmor !== undefined, "composition classes present");
}
{
  const random = new engine.SeededRandom(0x1234_5678);
  let inRange = true;
  for (let i = 0; i < 100; i += 1) { const value = random.unit(); if (value < 0 || value >= 1) inRange = false; }
  check(inRange, "seeded random stays in range");
  const a = new engine.SeededRandom(99);
  const b = new engine.SeededRandom(99);
  let same = true;
  for (let i = 0; i < 50; i += 1) if (a.next() !== b.next()) same = false;
  check(same, "seeded random is reproducible");
}

// MARK: Simulation

section("Simulation");
{
  const result = engine.simulate(makeArmy("A", [["Infantry", 3, 20]]), makeArmy("D", [["Infantry", 3, 10]]), "mutual", 100, 0x5EEDn, catalogue);
  check(result.iterations === 100, "iteration count");
  const total = result.winProbability + result.lossProbability + result.drawProbability;
  check(Math.abs(total - 1) < 0.02, `probabilities sum to 1, got ${total}`);
}
{
  const a = engine.simulate(makeArmy("A", [["Infantry", 3, 15]]), makeArmy("D", [["Militia", 2, 10]]), "mutual", 50, 99n, catalogue);
  const b = engine.simulate(makeArmy("A", [["Infantry", 3, 15]]), makeArmy("D", [["Militia", 2, 10]]), "mutual", 50, 99n, catalogue);
  check(a.attackerWins === b.attackerWins, "simulation reproducible");
}
{
  const strong = engine.simulate(makeArmy("A", [["Heavy Tank", 4, 30]]), makeArmy("D", [["Infantry", 1, 5]]), "mutual", 100, 0x5EEDn, catalogue);
  check(strong.winProbability > 0.9, `strong army should win (${strong.winProbability})`);
  const weak = engine.simulate(makeArmy("A", [["Militia", 1, 3]]), makeArmy("D", [["Heavy Tank", 4, 30]]), "mutual", 100, 0x5EEDn, catalogue);
  check(weak.winProbability < 0.1, `weak army should lose (${weak.winProbability})`);
  check(!engine.verdictFor(weak.winProbability).toLowerCase().includes("guarantee"), "verdict never claims certainty");
  check(engine.certaintyNote(strong.winProbability).length > 0, "certainty note is present");
}
{
  const defender = makeArmy("D", [["Infantry", 3, 10]]);
  const candidates = [makeArmy("weak", [["Militia", 1, 5]]), makeArmy("strong", [["Heavy Tank", 4, 20]])];
  const ranked = engine.compareCompositions(candidates, defender, "mutual", 60, 0x5EEDn, catalogue);
  check(ranked.length === 2, "comparison keeps every candidate");
  check(ranked[0].army.name === "strong", "comparison ranks by win probability");
  check(ranked[0].result.winProbability >= ranked[1].result.winProbability, "ranked descending");
  const ties = engine.compareCompositions([makeArmy("first", [["Infantry", 3, 10]]), makeArmy("second", [["Infantry", 3, 10]])], defender, "mutual", 30, 0x5EEDn, catalogue);
  check(ties[0].army.name === "first", "ties keep the candidates' own order");
  const again = engine.compareCompositions(candidates, defender, "mutual", 60, 0x5EEDn, catalogue);
  check(again[0].result.winProbability === ranked[0].result.winProbability, "comparison is reproducible at the same seed");
}

// MARK: Classification and extraction

section("Classification and extraction");
check(engine.classifyPanel(["Food", "Goods", "Metal", "Oil", "Rare Materials", "Manpower"]).kind === "Resource Bar", "resource bar");
check(engine.classifyPanel(["Damage Potential", "Damage Efficiency", "Protection", "Vs Unarmored", "Vs Heavy Armor"]).kind === "Army Info", "army info");
check(engine.classifyPanel(["Espionage", "Spies", "Agents", "Report"]).kind === "Espionage Report", "espionage");
check(engine.classifyPanel(["Diplomacy", "Coalition", "Right of Way", "Shared Intelligence"]).kind === "Diplomacy", "diplomacy");
check(engine.classifyPanel(["Research", "Technology", "Blueprint", "Day of Availability"]).kind === "Research", "research");
check(engine.classifyPanel(["Market", "Offer", "Sell", "Buy", "Price"]).kind === "Market", "market");
check(engine.classifyPanel(["hello world", "nothing relevant here"]).kind === "Unrecognised", "unknown content");
check(engine.classifyPanel([]).kind === "Unrecognised", "empty text");
check(engine.parseCompactNumber("12") === 12, "parse 12");
check(engine.parseCompactNumber("1.2k") === 1200, "parse 1.2k");
check(engine.parseCompactNumber("1,200") === 1200, "parse 1,200");
check(engine.parseCompactNumber("abc") === null, "parse abc");
check(JSON.stringify(engine.extractIntegers("L2 8")) === "[2,8]", "extract integers");
check(engine.firstPercentage("62%") === 62, "percentage");
check(engine.firstPercentage("62") === null, "a number without % is not a percentage");
check(engine.parseDurationIn("2h 30m") === 9000, "duration 2h 30m");
check(engine.parseDurationIn("45m") === 2700, "duration 45m");
check(engine.parseDurationIn("nothing") === null, "duration none");
{
  const result = engine.extract(["Food", "1.2k", "Goods", "800", "Metal", "500"], "Resource Bar", "Allies", Date.now(), catalogue);
  check(result.economy && result.economy.stock.food === 1200 && result.economy.stock.goods === 800, "resource bar economy");
  check(result.economy.provenance === "observed", "resource bar provenance");
}
{
  const result = engine.extract(["Food", "Goods"], "Resource Bar", "Allies", Date.now(), catalogue);
  check(result.economy === null && result.unreadableFields.length > 0, "resource bar without figures records nothing");
}
{
  const result = engine.extract(["Infantry", "12", "Light Tank", "8"], "Army Composition", "Allies", Date.now(), catalogue);
  check(result.armies.length === 1, "army panel records one army");
  const units = result.armies[0].units;
  check(units.length === 2 && units.some((unit) => unit.unit === "Infantry" && unit.count === 12), "army units and counts");
}
{
  const result = engine.extract(["Infantry", "Light Tank"], "Army Composition", "Allies", Date.now(), catalogue);
  check(result.armies.length === 0, "army without counts records nothing");
}
{
  const withMorale = engine.extract(["Bavaria", "Morale", "62%"], "Province", "Allies", Date.now(), catalogue);
  check(withMorale.provinces.length === 1 && withMorale.provinces[0].morale === 62, "province morale");
  const without = engine.extract(["Bavaria", "Some text"], "Province", "Allies", Date.now(), catalogue);
  check(without.provinces.length === 0 && without.unreadableFields.length > 0, "province without morale is not invented");
}
{
  const result = engine.extract(["Infantry", "Level 3", "Day of availability 12", "f1200,o800"], "Research", "Allies", Date.now(), catalogue);
  check(result.research.length === 1 && result.research[0].level === 3 && result.research[0].dayOfAvailability === 12, "research entry");
  check(result.research[0].cost.food === 1200 && result.research[0].cost.oil === 800, "research cost");
  const missingDay = engine.extract(["Infantry", "Level 3", "f1200,o800"], "Research", "Allies", Date.now(), catalogue);
  check(missingDay.research.length === 0 && missingDay.unreadableFields.some((field) => field.includes("day of availability")), "research without day is reported");
  const missingCost = engine.extract(["Infantry", "Level 3", "Day of availability 12"], "Research", "Allies", Date.now(), catalogue);
  check(missingCost.research.length === 0 && missingCost.unreadableFields.some((field) => field.includes("cost")), "research without cost is reported");
}
{
  const result = engine.extract(["Germany", "War", "France", "Coalition", "Italy", "Shared Intelligence"], "Diplomacy", "Allies", Date.now(), catalogue);
  check(result.diplomacy.length === 3, "diplomacy entries recorded");
  check(result.diplomacy.some((entry) => entry.nation === "Germany" && entry.relation === "War"), "war recorded");
  check(result.diplomacy.some((entry) => entry.nation === "France" && entry.relation === "Coalition"), "coalition recorded");
  const lonely = engine.extract(["War"], "Diplomacy", "Allies", Date.now(), catalogue);
  check(lonely.diplomacy.length === 0 && lonely.unreadableFields.length > 0, "relation without a nation is not guessed");
}
{
  const result = engine.extract(["Food", "10,000", "1,200", "Buy"], "Market", "Allies", Date.now(), catalogue);
  check(result.market.length === 1 && result.market[0].resource === "food" && result.market[0].quantity === 10000 && result.market[0].price === 1200 && result.market[0].direction === "Buy", "market offer");
  const noPrice = engine.extract(["Food", "10,000", "Buy"], "Market", "Allies", Date.now(), catalogue);
  check(noPrice.market.length === 0 && noPrice.unreadableFields.some((field) => field.includes("price")), "market offer without a price is reported");
  const inline = engine.extract(["Sell 10,000 Food for 1,200 Money"], "Market", "Allies", Date.now(), catalogue);
  check(inline.market.length === 1 && inline.market[0].direction === "Sell" && inline.market[0].quantity === 10000 && inline.market[0].price === 1200, "inline market row");
}
{
  const result = engine.extract(["Market", "Offer", "Sell", "Buy", "Price"], "Market", "Allies", Date.now(), catalogue);
  check(result.market.length === 0 && result.isEmpty && result.unreadableFields.length > 0, "market with no offers records nothing");
}

// MARK: Advisors, cabinet, ranking

section("Advisors and cabinet");
function sampleCampaign() {
  const campaign = makeCampaign();
  campaign.provinces = [
    { id: engine.newId(), name: "Bavaria", isCapital: true, isUrban: true, morale: 62, produces: "food", terrain: "plains", buildings: [], isOwned: true, provenance: "observed", observedAt: new Date().toISOString() },
    { id: engine.newId(), name: "Saxony", isCapital: false, isUrban: true, morale: 30, produces: "metal", terrain: "urban", buildings: [], isOwned: true, provenance: "observed", observedAt: new Date().toISOString() },
  ];
  campaign.armies = [
    { id: engine.newId(), name: "1st Army", owner: "Me", doctrine: "Allies", isFriendly: true, units: [{ id: engine.newId(), unit: "Infantry", level: 2, count: 10, healthFraction: 1 }], terrain: "plains", provinceName: "Saxony", destination: null, arrivalAt: null, provenance: "observed", observedAt: new Date().toISOString() },
  ];
  return campaign;
}
{
  const briefing = engine.Cabinet.convene(sampleCampaign(), Date.now(), catalogue);
  check(briefing.findings.length > 0, "cabinet produces findings");
  check(briefing.findings.some((finding) => finding.title.includes("Saxony") && finding.title.toLowerCase().includes("morale")), "critical morale is flagged");
  check(briefing.findings.some((finding) => finding.department === "Diplomacy"), "diplomacy reports");
  check(briefing.evidenceQuality.observed > 0, "evidence quality counted");
  check(briefing.nationalStatus === "critical" || briefing.nationalStatus === "caution", "national status reflects the worst finding");
  const settings = { emergencyStopEngaged: true, orderExpiryMinutes: 480 };
  check(engine.Cabinet.draftOrders(briefing, [], settings, Date.now()).length === 0, "emergency stop drafts no orders");
  const drafted = engine.Cabinet.draftOrders(briefing, [], { emergencyStopEngaged: false, orderExpiryMinutes: 480 }, Date.now());
  check(drafted.length > 0, "drafting produces orders");
  for (const order of drafted) {
    check(order.objective.length > 0 && order.reasoning.length > 0 && order.risk.length > 0, `${order.title} has every field`);
    check(order.guidedSteps.length > 0, `${order.title} has guided steps`);
    check(order.expiresAt !== null, `${order.title} has an expiry`);
    check(order.status === "Pending", `${order.title} is pending`);
  }
  check(engine.Cabinet.draftOrders(briefing, drafted, { emergencyStopEngaged: false, orderExpiryMinutes: 480 }, Date.now()).length === 0, "re-running the cabinet duplicates nothing");
  drafted[0].status = "Rejected";
  check(engine.Cabinet.draftOrders(briefing, drafted, { emergencyStopEngaged: false, orderExpiryMinutes: 480 }, Date.now()).some((order) => order.dedupeKey === drafted[0].dedupeKey), "a rejected action may be proposed again");
}
{
  const empty = engine.Cabinet.convene(makeCampaign("Empty"), Date.now(), catalogue);
  check(empty.findings.length > 0, "even an empty campaign is briefed");
  for (const conflict of empty.conflicts) check(conflict.departments.length >= 2 && conflict.resolution.length > 0, "conflict is complete");
}

{
  const campaign = sampleCampaign();
  campaign.provinces = [
    { id: engine.newId(), name: "Unknownia", isCapital: false, isUrban: false, morale: null, produces: null, terrain: "plains", buildings: [], isOwned: true, provenance: "observed", observedAt: new Date().toISOString() },
    { id: engine.newId(), name: "Saxony", isCapital: false, isUrban: true, morale: 30, produces: "metal", terrain: "urban", buildings: [], isOwned: true, provenance: "observed", observedAt: new Date().toISOString() },
  ];
  const industry = engine.IndustryAdvisor.findings(campaign);
  check(industry.some((finding) => finding.title.includes("Saxony")) && !industry.some((finding) => finding.title.includes("Unknownia")), "unknown morale is not treated as zero");
  const briefing = engine.Cabinet.convene(campaign, Date.now(), catalogue);
  const digest = engine.buildDigest(campaign, [], briefing);
  check(digest.provincesNeedingAttention.length === 1 && digest.provincesNeedingAttention[0].name === "Saxony", "unknown morale is not flagged as critical");
}

// MARK: Ranking, outcomes, digest, dossier

section("Ranking, outcomes, digest and dossier");
{
  const history = new engine.DecisionHistory([
    makeOrder("a", "Army Command", "Approved"), makeOrder("a", "Army Command", "Approved"),
    makeOrder("b", "Army Command", "Rejected"), makeOrder("c", "Air Command", "Failed"),
    makeOrder("d", "Naval Command", "Pending"), makeOrder("e", "Naval Command", "Completed"),
    makeOrder("f", "Naval Command", "Expired"),
  ]);
  check(history.tallyForAction("a").approved === 2, "history counts approvals by action");
  check(history.tallyForAction("b").rejected === 1, "history counts rejections by action");
  check(history.tallyForAction("d").total === 0, "pending is not a decision");
  check(history.tallyForDepartment("Army Command").total === 3, "history counts by department");
}
{
  const history = new engine.DecisionHistory([
    makeOrder("a", "Army Command", "Approved", { dedupeKey: "a" }),
    makeOrder("a", "Army Command", "Approved", { dedupeKey: "a" }),
    makeOrder("a", "Army Command", "Approved", { dedupeKey: "a" }),
    makeOrder("a", "Army Command", "Approved", { dedupeKey: "a" }),
  ]);
  check(engine.DecisionRanking.confidence(1.0, "a", "Army Command", history) === 1.0, "confidence clamped at one");
  check(engine.DecisionRanking.confidence(0.0, "z", "Naval Command", history) === 0.0, "confidence clamped at zero");
}
{
  const history = new engine.DecisionHistory([
    makeOrder("c", "Army Command", "Completed", { outcome: "Achieved" }),
    makeOrder("e", "Air Command", "Completed", { outcome: "Unknown" }),
    makeOrder("f", "Air Command", "Completed", { outcome: null }),
  ]);
  check(history.outcomesFor("Army Command").achieved === 1 && history.outcomesFor("Army Command").missed === 0, "achieved outcome counted");
  check(history.outcomesFor("Air Command").total === 0, "unknown and missing outcomes count neither way");
  const achieved = engine.DecisionRanking.adjustment("a", "Army Command", history);
  const unknown = engine.DecisionRanking.adjustment("b", "Air Command", history);
  check(achieved > unknown, "achieved advice outweighs unjudged advice");
}
{
  const campaign = sampleCampaign();
  campaign.lastCollection = { startedAt: new Date(Date.now() - 4000_000).toISOString(), endedAt: new Date(Date.now() - 3600_000).toISOString(), framesRead: 3, framesUnreadable: 0, recordsCreated: 2, recordsUpdated: 0 };
  const briefing = engine.Cabinet.convene(campaign, Date.now(), catalogue);
  campaign.briefing = briefing;
  const orders = [
    makeOrder("p", "Army Command", "Pending", { affectedTargets: ["Saxony"] }),
    makeOrder("c", "Army Command", "Completed"),
    makeOrder("r", "Air Command", "Rejected"),
    makeOrder("f", "Industry", "Failed"),
  ];
  const digest = engine.buildDigest(campaign, orders, briefing);
  check(digest.approved === 1 && digest.rejected === 1 && digest.failed === 1, "digest counts decisions");
  check(digest.departments.length === 3 && digest.departments[0].department === "Army Command", "digest ranks departments");
  check(digest.openOrders.length === 1 && digest.openOrders[0].dedupeKey === "p", "digest lists open orders only");
  check(digest.provincesNeedingAttention.length === 1 && digest.provincesNeedingAttention[0].name === "Saxony", "digest lists provinces needing attention");
  check(digest.lastBriefing === briefing.generatedAt && digest.lastCollection !== null, "digest carries freshness");
  const dossier = engine.buildDossier(campaign.provinces[1], orders, briefing);
  check(dossier.province.name === "Saxony" && dossier.openOrders.length === 1, "dossier names the open orders that touch the province");
  check(dossier.findings.length > 0, "dossier carries the briefing findings that name the province");
  check(dossier.briefingAt === briefing.generatedAt, "dossier carries the briefing time");
  const bare = engine.buildDossier({ id: engine.newId(), name: "Nowhere", morale: 80, buildings: [], isOwned: true, provenance: "observed", terrain: "plains", observedAt: new Date().toISOString() }, [], null);
  check(bare.briefingAt === null && bare.findings.length === 0 && bare.openOrders.length === 0, "dossier without a briefing is honest");
}
{
  const marketCampaign = sampleCampaign();
  marketCampaign.provinces[0].morale = 80;
  marketCampaign.provinces[1].morale = 80;
  marketCampaign.economy = { stock: { food: 400, goods: 9000, metal: 9000, oil: 9000, rareMaterials: 9000 }, hourlyIncome: { food: 100, goods: 100, metal: 100, oil: 100, rareMaterials: 100 }, provenance: "observed", observedAt: new Date().toISOString() };
  marketCampaign.market = [
    { id: engine.newId(), resource: "food", quantity: 10000, price: 1200, direction: "Buy", provenance: "observed", observedAt: new Date().toISOString() },
    { id: engine.newId(), resource: "metal", quantity: 5000, price: 900, direction: "Sell", provenance: "observed", observedAt: new Date().toISOString() },
  ];
  const production = engine.ProductionAdvisor.findings(marketCampaign, catalogue, Date.now());
  check(production.some((finding) => finding.title.includes("Buy Food on the market") && finding.proposal && finding.proposal.dedupeKey === "market.buy.food"), "production advises buying from a real offer");
  const logistics = engine.LogisticsAdvisor.findings(marketCampaign, Date.now());
  check(logistics.some((finding) => finding.title.includes("Sell surplus Metal on the market") && finding.proposal && finding.proposal.dedupeKey === "market.sell.metal"), "logistics advises selling from a real offer");
  const emptyMarket = { ...marketCampaign, market: [] };
  check(!engine.ProductionAdvisor.findings(emptyMarket, catalogue, Date.now()).some((finding) => finding.title.includes("market")), "no market offers means no market advice");
}
{
  const campaign = makeCampaign("Dossier Round");
  const province = { id: engine.newId(), name: "Bavaria", isCapital: false, isUrban: true, morale: 62, produces: "metal", terrain: "plains", buildings: [{ id: engine.newId(), name: "Industry", level: 2, maxLevel: 5 }], isOwned: true, provenance: "observed", observedAt: new Date().toISOString() };
  campaign.provinces = [province];
  const cited = { id: engine.newId(), department: "Industry", title: "Industry at level 2", detail: "A building in a province.", severity: "caution", confidence: 0.7, evidence: [province.id], proposal: null };
  const named = { id: engine.newId(), department: "Army Command", title: "Capital Bavaria appears ungarrisoned", detail: "No friendly army.", severity: "caution", confidence: 0.55, evidence: [], proposal: null };
  const other = { id: engine.newId(), department: "Research", title: "Infantry is still at level 2", detail: "Research is available.", severity: "caution", confidence: 0.7, evidence: [], proposal: null };
  const briefing = { id: engine.newId(), campaignID: campaign.id, generatedAt: new Date().toISOString(), findings: [cited, named, other], conflicts: [], priorities: [], nationalStatus: "caution", evidenceQuality: { observed: 1, estimated: 0, unreadable: 0, total: 1, summary: "1 observed · 0 estimated" } };
  const dossier = engine.buildDossier(province, [], briefing);
  check(dossier.findings.length === 2, "dossier names findings by evidence or name");
  check(dossier.findings.some((finding) => finding.title.includes("Industry at level 2")) && dossier.findings.some((finding) => finding.title.includes("ungarrisoned")), "dossier keeps the matching findings");
  check(dossier.buildings.length === 1 && dossier.buildings[0].level === 2, "dossier lists buildings with levels");
}
{
  const campaign = makeCampaign("Army Dossier Round");
  const army = { id: engine.newId(), name: "7th Panzer", owner: "Saxony", doctrine: "Axis", isFriendly: false, units: [{ id: engine.newId(), unit: "Light Tank", level: 3, count: 12, healthFraction: 1 }, { id: engine.newId(), unit: "Infantry", level: 2, count: 8, healthFraction: 1 }], terrain: "urban", provinceName: "Saxony", destination: "Bavaria", arrivalAt: new Date().toISOString(), provenance: "observed", observedAt: new Date().toISOString() };
  const cited = { id: engine.newId(), department: "Army Command", title: "A formation is massing", detail: "An enemy stack was observed.", severity: "caution", confidence: 0.7, evidence: [army.id], proposal: null };
  const named = { id: engine.newId(), department: "Logistics", title: "7th Panzer has a long march", detail: "Arrival is close to the cut-off.", severity: "caution", confidence: 0.6, evidence: [], proposal: null };
  const other = { id: engine.newId(), department: "Research", title: "Infantry is still at level 2", detail: "Research is available.", severity: "caution", confidence: 0.7, evidence: [], proposal: null };
  const briefing = { id: engine.newId(), campaignID: campaign.id, generatedAt: new Date().toISOString(), findings: [cited, named, other], conflicts: [], priorities: [], nationalStatus: "caution", evidenceQuality: { observed: 1, estimated: 0, unreadable: 0, total: 1, summary: "1 observed" } };
  const orders = [
    makeOrder("x", "Army Command", "Pending", { title: "Strike 7th Panzer", affectedTargets: ["7th Panzer"] }),
    makeOrder("y", "Army Command", "Completed", { title: "Strike 7th Panzer again", affectedTargets: ["7th Panzer"] }),
    makeOrder("z", "Research", "Approved", { title: "Research light tanks" }),
  ];
  const dossier = engine.buildArmyDossier(army, orders, briefing);
  check(dossier.totalUnits === 20, "army dossier totals the observed units");
  check(dossier.units.length === 2 && dossier.units[0].unit === "Light Tank", "army dossier carries the unit list with levels and counts");
  check(dossier.openOrders.length === 1 && dossier.openOrders[0].dedupeKey === "x", "army dossier lists only the open orders that name the army");
  check(dossier.findings.length === 2, "army dossier names findings by evidence or name");
  check(dossier.findings.some((finding) => finding.title === "A formation is massing") && dossier.findings.some((finding) => finding.title.includes("long march")), "army dossier keeps the matching findings");
  check(dossier.briefingAt === briefing.generatedAt, "army dossier carries the briefing time");
  const bareArmy = { id: engine.newId(), name: "Scout Group", owner: "Unknown", doctrine: "Allies", isFriendly: true, units: [], terrain: "plains", provinceName: null, destination: null, arrivalAt: null, provenance: "observed", observedAt: new Date().toISOString() };
  const bare = engine.buildArmyDossier(bareArmy, [], null);
  check(bare.totalUnits === 0 && bare.briefingAt === null && bare.findings.length === 0 && bare.openOrders.length === 0, "army dossier without units, orders or a briefing is honest");
}

// MARK: Change review

section("Change review");
{
  const appSource = fs.readFileSync(path.join(root, "app.js"), "utf8");
  const round = makeCampaign("Home Front");
  const none = engine.buildChangeReview(round);
  check(none.status === "no-collection" && none.changes.length === 0
    && none.counts.provinces === 0 && none.counts.armies === 0 && none.counts.records === 0,
    "no collection on file leaves the change review empty and says so");

  round.lastCollection = {
    startedAt: "2026-12-20T05:50:00Z", endedAt: "2026-12-20T06:00:00Z",
    framesRead: 3, framesUnreadable: 0, recordsCreated: 2, recordsUpdated: 1,
  };
  const single = engine.buildChangeReview(round);
  check(single.status === "one-collection" && single.changes.length === 0 && single.previousAt === null,
    "a single collection on file has nothing to compare against");

  const previousAt = "2026-12-20T02:00:00Z";
  const observedAt = "2026-12-20T07:30:00Z";
  round.previousCollection = {
    endedAt: previousAt,
    provinces: [
      { id: "p1", name: "Saxony", morale: 80, isOwned: true, buildings: [{ id: "b1", name: "Industry", level: 2, maxLevel: 5 }], provenance: "observed", observedAt: "2026-12-20T01:50:00Z" },
      { id: "p2", name: "Bavaria", morale: 75, isOwned: true, buildings: [], provenance: "observed", observedAt: "2026-12-20T01:50:00Z" },
      { id: "p3", name: "Bohemia", morale: 60, isOwned: false, buildings: [], provenance: "observed", observedAt: "2026-12-20T01:50:00Z" },
    ],
    armies: [
      { id: "a1", name: "12th Army", owner: "France", provinceName: "Saxony", destination: null, arrivalAt: null, units: [{ id: "u1", unit: "Infantry", level: 2, count: 6 }], provenance: "observed", observedAt: "2026-12-20T01:50:00Z" },
      { id: "a2", name: "3rd Corps", owner: "France", provinceName: "Bavaria", destination: null, arrivalAt: null, units: [], provenance: "observed", observedAt: "2026-12-20T01:50:00Z" },
      { id: "a3", name: "Border Watch", owner: "Axis", provinceName: "Bohemia", destination: null, arrivalAt: null, units: [], provenance: "observed", observedAt: "2026-12-20T01:50:00Z" },
    ],
    intel: [
      { id: "i1", subject: "Reims garrison", summary: "Two infantry divisions seen in the city.", isConfirmed: true, source: "directObservation", dayOfGame: 10, recordedAt: "2026-12-20T01:50:00Z" },
      { id: "i2", subject: "Naval patrols", summary: "Destroyer sightings off the coast.", isConfirmed: false, source: "espionageReport", dayOfGame: 10, recordedAt: "2026-12-20T01:50:00Z" },
    ],
  };
  round.provinces = [
    { id: "p1", name: "Saxony", morale: 62, isOwned: true, buildings: [{ id: "b1", name: "Industry", level: 3, maxLevel: 5 }], provenance: "observed", observedAt },
    { id: "p2", name: "Bavaria", morale: 75, isOwned: true, buildings: [], provenance: "observed", observedAt },
    { id: "p3", name: "Bohemia", morale: 60, isOwned: true, buildings: [], provenance: "observed", observedAt },
  ];
  round.armies = [
    { id: "a1", name: "12th Army", owner: "France", provinceName: "Bavaria", destination: "Bohemia", arrivalAt: null, units: [{ id: "u1", unit: "Infantry", level: 2, count: 6 }], provenance: "observed", observedAt },
    { id: "a4", name: "Reserve Army", owner: "France", provinceName: "Saxony", destination: null, arrivalAt: null, units: [{ id: "u2", unit: "Militia", level: 1, count: 4 }], provenance: "estimated", observedAt },
  ];
  round.intel = [
    { id: "i1", subject: "Reims garrison", summary: "Three infantry divisions seen in the city.", isConfirmed: true, source: "directObservation", dayOfGame: 10, recordedAt: observedAt },
    { id: "i2", subject: "Naval patrols", summary: "Destroyer sightings off the coast.", isConfirmed: false, source: "espionageReport", dayOfGame: 10, recordedAt: "2026-12-20T01:50:00Z" },
    { id: "i3", subject: "Airfield at Metz", summary: "Two interceptor wings at the airfield.", isConfirmed: false, source: "espionageReport", dayOfGame: 10, recordedAt: observedAt },
  ];

  const review = engine.buildChangeReview(round);
  check(review.status === "ready" && review.round === "Home Front", "two collections on the round are compared");
  check(review.latestAt === round.lastCollection.endedAt && review.previousAt === previousAt, "the review carries both collection times");
  check(review.counts.provinces === 2 && review.provinceChanges.length === 2, "province morale, owner and building changes are counted once per province");
  const saxony = review.provinceChanges.find((change) => change.title === "Saxony");
  check(saxony && saxony.detail.includes("Morale 80% → 62%") && saxony.detail.includes("Industry L3") && saxony.provenance === "observed" && saxony.observedAt === observedAt,
    "a province reports its morale and building changes with provenance and when it was observed");
  const bohemia = review.provinceChanges.find((change) => change.title === "Bohemia");
  check(bohemia && bohemia.detail.includes("Owner") && bohemia.detail.includes("not held") && bohemia.detail.includes("held"), "a province reports a change of owner");
  check(!review.provinceChanges.some((change) => change.title === "Bavaria"), "a province that did not change is not listed");

  check(review.counts.armies === 4 && review.armyChanges.length === 4, "armies that appeared, moved or vanished are counted");
  check(review.armyChanges.find((change) => change.title === "Reserve Army")?.label === "Army appeared", "an army new to the latest collection is reported as appeared");
  const moved = review.armyChanges.find((change) => change.title === "12th Army");
  check(moved && moved.label === "Army moved" && moved.detail.includes("From Saxony to Bavaria") && moved.detail.includes("Bohemia"), "an army that moved is reported with where it went");
  check(review.armyChanges.filter((change) => change.label === "Army vanished").map((change) => change.title).sort().join(", ") === "3rd Corps, Border Watch",
    "an army missing from the latest collection is reported as vanished");
  check(review.armyChanges.every((change) => change.provenance && change.observedAt), "every army change keeps its provenance and when it was observed");

  check(review.counts.records === 2 && review.recordChanges.length === 2, "intelligence records added or superseded are counted");
  const superseded = review.recordChanges.find((change) => change.title === "Reims garrison");
  check(superseded && superseded.label === "Report superseded" && superseded.detail.includes("Two infantry divisions") && superseded.detail.includes("Three infantry divisions") && superseded.provenance === "observed",
    "a report replaced by a newer one is reported as superseded");
  const added = review.recordChanges.find((change) => change.title === "Airfield at Metz");
  check(added && added.label === "Report added" && added.detail.includes("Two interceptor wings") && added.provenance === "estimated" && added.observedAt === observedAt,
    "a report new to the latest collection is reported as added");
  check(!review.recordChanges.some((change) => change.title === "Naval patrols"), "an unchanged report is not listed");

  check(review.changes.length === 8, "the timeline lists every change once");
  check(review.changes[0].at <= review.changes[review.changes.length - 1].at, "the timeline is in chronological order");
  check(review.changes.slice(0, 2).every((change) => change.label === "Army vanished"), "changes are ordered by when they were observed");
  check(review.changes.every((change) => change.kind && change.title && change.label && change.detail && change.provenance),
    "every change names its kind, what it is about, what changed and its provenance");

  const stored = makeCampaign("Home Front");
  stored.id = round.id;
  stored.lastCollection = round.previousCollection;
  stored.provinces = round.previousCollection.provinces;
  stored.armies = round.previousCollection.armies;
  stored.intel = round.previousCollection.intel;
  const incoming = makeCampaign("Home Front");
  incoming.id = round.id;
  incoming.lastCollection = round.lastCollection;
  incoming.provinces = round.provinces;
  const carried = engine.carryPreviousCollection(stored, incoming);
  check(carried === incoming && incoming.previousCollection?.endedAt === previousAt
    && incoming.previousCollection.provinces.length === 3 && incoming.previousCollection.armies.length === 3
    && incoming.previousCollection.intel.length === 2,
    "a new collection keeps the observations the round held at the one before it");

  const sameStored = { ...stored, previousCollection: { endedAt: "2026-12-19T14:00:00Z", provinces: [], armies: [], intel: [] } };
  const sameIncoming = { ...makeCampaign("Home Front"), id: round.id, lastCollection: stored.lastCollection };
  engine.carryPreviousCollection(sameStored, sameIncoming);
  check(sameIncoming.previousCollection?.endedAt === "2026-12-19T14:00:00Z",
    "the same collection keeps the earlier one the round already holds");

  const blank = makeCampaign("Home Front");
  engine.carryPreviousCollection(stored, blank);
  check(!blank.previousCollection, "a round with no collection on file keeps no earlier collection");

  const emptyStored = makeCampaign("Home Front");
  emptyStored.id = round.id;
  emptyStored.lastCollection = stored.lastCollection;
  const arriving = { ...makeCampaign("Home Front"), id: round.id, lastCollection: round.lastCollection };
  engine.carryPreviousCollection(emptyStored, arriving);
  check(!arriving.previousCollection, "a round that held no observations carries nothing forward");

  check(appSource.includes("changes: changesView") && appSource.includes("engine.buildChangeReview(") && appSource.includes('go("changes")'),
    "the Change Review screen is wired into the command centre");
  check(appSource.includes("engine.carryPreviousCollection(") && appSource.includes("store.campaigns = campaigns.map("),
    "each new collection keeps the one before it on the round");
  check(appSource.includes("No earlier collection on file yet") && appSource.includes("Provinces changed")
    && appSource.includes("Armies changed") && appSource.includes("Records added"),
    "the review shows the three figures and says plainly when only one collection is on file");
  check(appSource.includes("CHANGE_GLYPHS") && appSource.includes("provenanceBadge(change.provenance)"),
    "each change carries an icon for its kind and a provenance badge");
}

// MARK: Briefing text

section("Briefing text");
{
  const appSource = fs.readFileSync(path.join(root, "app.js"), "utf8");
  check(engine.briefingText(null) === "", "with no briefing there is nothing to copy");

  const briefing = {
    id: "b1", campaignID: "c1", generatedAt: "2026-12-20T08:00:00Z",
    nationalStatus: "critical",
    findings: [
      { id: "f1", department: "Army Command", title: "A formation is massing", detail: "Enemy armour is massing near Reims.", severity: "caution", confidence: 0.82, evidence: [], proposal: { objective: "Reinforce Reims before the next day change.", dedupeKey: "army.reims", requiredResources: { food: 600, metal: 800 }, affectedTargets: ["Reims"] } },
      { id: "f2", department: "Industry", title: "Saxony morale at 35%", detail: "Province output scales with morale.", severity: "critical", confidence: 0.55, evidence: [], proposal: null },
    ],
    conflicts: [], priorities: [],
    evidenceQuality: { observed: 0, estimated: 0, unreadable: 0, total: 0, summary: "No observations" },
  };
  const before = JSON.stringify(briefing);
  const text = engine.briefingText(briefing, "Home Front");
  check(JSON.stringify(briefing) === before, "copying the briefing creates no order and changes nothing on the round");
  check(text.startsWith("WAR CABINET BRIEFING - Home Front\n"), "the text is headed by the round");
  check(text.includes("Headline: national status Critical"), "the text carries the headline");
  check(text.includes("Made: 2026-12-20T08:00:00.000Z"), "the text says when the briefing was made");
  check(text.includes("FINDINGS (2)"), "the text counts the findings");
  check(text.includes("1. [Army Command] A formation is massing (confidence 82%)"), "each finding names its department and confidence");
  check(text.includes("   Enemy armour is massing near Reims."), "each finding keeps its detail");
  check(text.includes("2. [Industry] Saxony morale at 35% (confidence 55%)"), "a finding with no proposal is copied as it is");
  check(text.includes("PROPOSED ORDERS (1)"), "the text lists only the findings that propose an order");
  check(text.includes("1. Reinforce Reims before the next day change."), "a proposed order carries its objective");
  check(text.includes("   Required: Food 600, Metal 800"), "a proposed order carries its required resources");
  check(!/["<>]/.test(text), "the text is plain, with nothing to render or escape");

  const empty = engine.briefingText({ ...briefing, findings: [] }, "Home Front");
  check(empty.includes("FINDINGS (0)\nNone.") && empty.includes("PROPOSED ORDERS (0)\nNone."),
    "a briefing with no findings or proposals says so plainly");
  const unrecorded = engine.briefingText({
    ...briefing,
    findings: [{ ...briefing.findings[0], proposal: { objective: "Hold the line.", dedupeKey: "x", requiredResources: {} } }],
  }, "Home Front");
  check(unrecorded.includes("   Required: none recorded"), "a proposed order with no resources says none are recorded");
  const unnamed = engine.briefingText(briefing, "");
  check(unnamed.startsWith("WAR CABINET BRIEFING\n"), "a briefing without a round name still carries the heading");

  check(appSource.includes("engine.briefingText(briefing, campaign.name)") && appSource.includes("Copy briefing as text"),
    "the Cabinet tab offers copying the briefing as text");
  check(appSource.includes("async function copyText(") && appSource.includes("navigator.clipboard")
    && appSource.includes('execCommand?.("copy")'),
    "copying uses the clipboard with a selection fallback so it pastes into notes or a message");
}

// MARK: Backend client

section("Backend client");
{
  const backendSource = fs.readFileSync(path.join(root, "backend.js"), "utf8");
  const appSource = fs.readFileSync(path.join(root, "app.js"), "utf8");
  const nativeSource = fs.readFileSync(path.join(root, "native.js"), "utf8");
  const appCss = fs.readFileSync(path.join(root, "app.css"), "utf8");
  const desktopSource = fs.readFileSync(path.join(root, "../windows/WarCabinet.Desktop/Program.cs"), "utf8");
  check(appSource.includes('from "./backend.js"'), "the app imports the backend client");
  check(sw.includes("./backend.js"), "the service worker caches the backend client");
  check(nativeSource.includes("backendInfo") && nativeSource.includes("backendStart"), "the native bridge exposes the backend");
  check(!/localStorage|sessionStorage/.test(backendSource), "the backend client keeps the token out of storage");
  const {
    BackendClient, BackendError, DEFAULT_TIMEOUT_MS, REQUIRED_BACKEND_VERSION,
    REQUIRED_BACKEND_API_VERSION, connectFromHost,
  } = await import("../backend.js");
  check(DEFAULT_TIMEOUT_MS >= 20000, "the backend client allows for slower local OCR and ministry passes");
  check(REQUIRED_BACKEND_VERSION === "0.2.1" && REQUIRED_BACKEND_API_VERSION === "0.1.0",
    "the shared client pins the minimum backend package and exact API versions");
  check(desktopSource.includes('MinimumBackendVersion = "0.2.1"')
    && desktopSource.includes('BackendApiVersion = "0.1.0"')
    && desktopSource.includes("backendVersionCompatible")
    && desktopSource.includes("apiVersionCompatible"),
    "the Windows host enforces both the backend package minimum and exact API version");
  check(!desktopSource.includes("config.UpdatesToken") && desktopSource.includes("await GithubTokenAsync()"),
    "Update Center reuses GitHub authentication without reading plaintext tokens from config");
  check(appCss.includes(".intel-review-actions > button") && appCss.includes(".intel-value"),
    "intelligence review uses readable values and contained action buttons");
  check(appSource.includes('class: "intel-review-actions"')
    && appSource.includes('kind.startsWith("liverecon")')
    && appSource.includes("refreshCollection(false)"),
    "LiveRecon events sync campaign memory and collection progress");
  const calls = [];
  let reply = { ok: true, status: 200, body: { ok: true, version: "0.2.1", apiVersion: "0.1.0" } };
  const fakeFetch = async (url, init) => {
    calls.push({ url, init });
    return { ok: reply.ok, status: reply.status, text: async () => JSON.stringify(reply.body ?? {}) };
  };
  const last = () => calls[calls.length - 1];
  const client = new BackendClient({ baseUrl: "http://127.0.0.1:4567/", token: "tok-123", fetchImpl: fakeFetch });
  check(client.connected === true && client.baseUrl === "http://127.0.0.1:4567", "the base url is normalised");
  await client.health();
  check(last().url === "http://127.0.0.1:4567/health" && last().init.method === "GET" && last().init.headers["X-LWC-Token"] === "tok-123", "health carries the token");
  check(last().init.cache === "no-store" && last().init.body === undefined, "GET requests carry no body and no cache");
  await client.createCampaign({ name: "Europe 22" });
  check(last().url === "http://127.0.0.1:4567/v1/campaigns" && last().init.method === "POST" && last().init.headers["Content-Type"] === "application/json" && JSON.parse(last().init.body).name === "Europe 22", "campaign creation sends JSON");
  await client.snapshot("uid with space");
  check(last().url.endsWith("/v1/campaigns/uid%20with%20space/snapshot"), "snapshot encodes the campaign id");
  await client.intelText("u", { text: "Springfield 63%" });
  check(last().url.endsWith("/v1/campaigns/u/intel/text") && last().init.method === "POST", "intel text posts to the backend");
  await client.reviewIntel("u", 12, { confirmed: true });
  check(last().url.endsWith("/v1/campaigns/u/intel/12/confirm") && JSON.parse(last().init.body).confirmed === true, "review posts to the confirm endpoint");
  await client.resolveConflict("u", 3, false);
  check(last().url.endsWith("/v1/campaigns/u/conflicts/3/resolve") && JSON.parse(last().init.body).accept_new === false, "conflict resolution carries accept_new");
  await client.briefing("u", "short");
  check(last().url.endsWith("/v1/campaigns/u/briefing?level=short") && last().init.method === "GET", "briefing asks for the level");
  await client.chat("u", "Why Springfield?");
  check(last().url.endsWith("/v1/campaigns/u/advisor/chat") && JSON.parse(last().init.body).question === "Why Springfield?", "advisor chat sends the question");
  await client.orders("u");
  check(last().url.endsWith("/v1/campaigns/u/orders"), "orders are read per campaign");
  await client.decideOrder("u", "order-1", { decision: "approve" });
  check(last().url.endsWith("/v1/campaigns/u/orders/order-1/decision") && JSON.parse(last().init.body).decision === "approve", "order decisions post to the order");
  await client.records("u", "player");
  check(last().url.endsWith("/v1/campaigns/u/records/player"), "the player dossier has its own route");
  await client.records("u", "province", "New York");
  check(last().url.endsWith("/v1/campaigns/u/records/province/New%20York"), "record names are url-encoded");
  await client.windows();
  check(last().url.endsWith("/v1/windows"), "the visible window list is requested");
  await client.detectWindow();
  check(last().url.endsWith("/v1/workspace/detect") && last().init.method === "POST", "window detection is a POST");
  await client.selectWindow(101);
  check(last().url.endsWith("/v1/workspace/select") && JSON.parse(last().init.body).handle === 101, "window selection sends the handle");
  await client.launchBrowser("edge");
  check(last().url.endsWith("/v1/workspace/launch") && JSON.parse(last().init.body).browser === "edge", "browser launch sends the browser");
  await client.workspaceLayout({ sidebarWidth: 460 });
  check(last().url.endsWith("/v1/workspace/layout") && JSON.parse(last().init.body).sidebarWidth === 460, "layout requests carry the sidebar width");
  await client.liveStart({ campaign: "u" });
  check(last().url.endsWith("/v1/liverecon/start") && JSON.parse(last().init.body).campaign === "u", "LiveRecon start names the campaign");
  await client.livePause();
  check(last().url.endsWith("/v1/liverecon/pause"), "LiveRecon pauses");
  await client.liveResume();
  check(last().url.endsWith("/v1/liverecon/resume"), "LiveRecon resumes");
  await client.liveStop();
  check(last().url.endsWith("/v1/liverecon/stop"), "LiveRecon stops");
  await client.liveStatus();
  check(last().url.endsWith("/v1/liverecon/status"), "LiveRecon status is read");
  await client.events(12, "u", 0);
  check(last().url.endsWith("/v1/events?since=12&campaign=u"), "events carry since and campaign");
  await client.events(12, "u", 5);
  check(last().url.endsWith("/v1/events?since=12&campaign=u&wait=5"), "events carry the long-poll wait");
  await client.diagnostics("u");
  check(last().url.endsWith("/v1/campaigns/u/diagnostics"), "diagnostics are read for the campaign");
  await client.cycleReport("u");
  check(last().url.endsWith("/v1/campaigns/u/cycle"), "the continuous cycle report is read");
  await client.setClock("u", { gameDay: 12, gameSpeed: 2 });
  check(last().url.endsWith("/v1/campaigns/u/clock") && JSON.parse(last().init.body).gameDay === 12, "the game clock is recorded");
  await client.collection("u");
  check(last().url.endsWith("/v1/campaigns/u/collection") && last().init.method === "GET", "the collection checklist is read for the campaign");
  await client.missingIntelligence("u");
  check(last().url.endsWith("/v1/campaigns/u/collection/missing"), "missing intelligence has its own read route");
  await client.startCollection("u", { mode: "quick" });
  check(last().url.endsWith("/v1/campaigns/u/collection/start") && JSON.parse(last().init.body).mode === "quick", "Quick Update starts in quick mode");
  await client.startCollection("u", { mode: "full" });
  check(last().url.endsWith("/v1/campaigns/u/collection/start") && JSON.parse(last().init.body).mode === "full", "Collect All Intelligence starts in full mode");
  await client.pauseCollection("u");
  check(last().url.endsWith("/v1/campaigns/u/collection/pause"), "the collection can be paused");
  await client.resumeCollection("u");
  check(last().url.endsWith("/v1/campaigns/u/collection/resume"), "the collection can be resumed");
  await client.cancelCollection("u");
  check(last().url.endsWith("/v1/campaigns/u/collection/cancel"), "the collection can be cancelled");
  await client.analyzeCabinet("u");
  check(last().url.endsWith("/v1/campaigns/u/cabinet/analyze") && last().init.method === "POST", "Deep Cabinet Analysis is queued on the backend");
  await client.cabinetAnalysis("u");
  check(last().url.endsWith("/v1/campaigns/u/cabinet/analysis"), "the deep Cabinet analysis status is read");
  check(appSource.includes("Collect All Intelligence") && appSource.includes("Quick Update") && appSource.includes("Deep Cabinet Analysis") && appSource.includes("Missing Intelligence"), "the app has the five primary collection controls");
  check(appSource.includes("sidebar") && appSource.includes("rail") && appSource.includes("mapView"), "the app builds the desktop command centre, map and rail");
  check(appSource.includes("dayLabel(campaign)") && appSource.includes("Day —"), "unknown campaign days are shown as unknown, never as Day 1");
  check(nativeSource.includes("notify"), "the native bridge can show a completion notification");
  check(appSource.includes("Update Center") && appSource.includes("Diagnostics"), "the app has diagnostics and update center panels");
  check(nativeSource.includes("checkUpdates") && nativeSource.includes("environment"), "the native bridge exposes environment and updates");
  reply = { ok: false, status: 404, body: { error: "Not found." } };
  let routeFailure = null;
  try { await client.startCollection("u", { mode: "full" }); } catch (error) { routeFailure = error; }
  check(routeFailure instanceof BackendError && routeFailure.status === 404
    && routeFailure.method === "POST"
    && routeFailure.endpoint === "/v1/campaigns/u/collection/start"
    && routeFailure.message.includes("HTTP 404")
    && routeFailure.message.includes("backend 0.2.1, API 0.1.0")
    && routeFailure.message.includes("requires backend >=0.2.1 and API 0.1.0"),
    "a missing collection route reports method, endpoint, status, running version and compatibility requirement");
  reply = { ok: false, status: 400, body: { error: "A campaign name is required." } };
  let failed = null;
  try { await client.createCampaign({}); } catch (error) { failed = error; }
  check(failed instanceof BackendError && failed.message.includes("A campaign name is required.")
    && failed.message.includes("POST /v1/campaigns returned HTTP 400") && failed.status === 400,
    "backend errors keep their cause and add endpoint, status and version context");
  reply = { ok: true, status: 200, body: { ok: true, version: "0.2.0", apiVersion: "0.1.0" } };
  let mismatch = null;
  try {
    await connectFromHost({
      hasNativeHost: true,
      backendInfo: async () => ({ baseUrl: "http://127.0.0.1:9998", token: "old-token" }),
    }, { fetchImpl: fakeFetch });
  } catch (error) { mismatch = error; }
  check(mismatch instanceof BackendError && mismatch.status === 200
    && mismatch.message.includes("backend 0.2.0 / API 0.1.0 is incompatible")
    && mismatch.message.includes("Required: backend >=0.2.1, API 0.1.0"),
    "an out-of-range backend version is rejected with actionable compatibility details");
  const broken = new BackendClient({ baseUrl: "http://127.0.0.1:1", token: "t", fetchImpl: async () => { throw new Error("connect ECONNREFUSED"); } });
  let network = null;
  try { await broken.health(); } catch (error) { network = error; }
  check(network instanceof BackendError && network.message.includes("Cannot reach the Python backend"), "network failures become a plain message");
  const offline = new BackendClient({});
  let missing = null;
  try { await offline.health(); } catch (error) { missing = error; }
  check(missing instanceof BackendError && missing.message.includes("not connected"), "an unconfigured client reports not connected");
  check((await connectFromHost({ hasNativeHost: false })) === null, "no connection without the desktop shell");
  reply = { ok: true, status: 200, body: { ok: true, version: "0.2.1", apiVersion: "0.1.0" } };
  let starts = 0;
  const starter = { hasNativeHost: true, backendInfo: async () => null, backendStart: async () => { starts += 1; return { baseUrl: "http://127.0.0.1:9999", token: "tok-999" }; } };
  const started = await connectFromHost(starter, { start: true, fetchImpl: fakeFetch });
  check(started && started.client instanceof BackendClient && started.client.token === "tok-999" && started.health.version === "0.2.1" && starts === 1, "connectFromHost starts the sidecar when asked");
  const running = { hasNativeHost: true, backendInfo: async () => ({ baseUrl: "http://127.0.0.1:9999", token: "tok-999" }), backendStart: async () => { starts += 1; return null; } };
  const attached = await connectFromHost(running, { start: true, fetchImpl: fakeFetch });
  check(attached && attached.client.token === "tok-999" && starts === 1, "connectFromHost uses the running backend without restarting it");
}

// MARK: Stale intelligence reminder

section("Stale intelligence reminder");
{
  const appSource = fs.readFileSync(path.join(root, "app.js"), "utf8");
  const nativeSource = fs.readFileSync(path.join(root, "native.js"), "utf8");
  const desktopSource = fs.readFileSync(path.join(root, "../windows/WarCabinet.Desktop/Program.cs"), "utf8");
  check(engine.StrategyRules.intelligenceFreshnessSeconds === 12 * 3600, "the freshness window is twelve hours");

  const round = makeCampaign("Eastern Front");
  check(engine.StaleReminder.dueAt(round) === null, "a round with no collection on file has no reminder due");
  check(engine.StaleReminder.isStale(round) === false, "a round with no collection on file is not called stale");
  check(engine.StaleReminder.notice(round) === null, "no notification is built without a collection on file");
  check(engine.StaleReminder.schedule(round) === null, "nothing is scheduled without a collection on file");

  const collectedAt = Date.parse("2026-12-20T08:00:00Z");
  round.lastCollection = {
    startedAt: new Date(collectedAt - 4_000_000).toISOString(),
    endedAt: new Date(collectedAt).toISOString(),
    framesRead: 3, framesUnreadable: 0, recordsCreated: 2, recordsUpdated: 0,
  };
  const dueAt = collectedAt + engine.StrategyRules.intelligenceFreshnessSeconds * 1000;
  check(engine.StaleReminder.dueAt(round) === dueAt, "the reminder falls due one freshness window after the collection ended");
  check(engine.StaleReminder.isStale(round, dueAt - 1000) === false, "the round is still fresh just before the window ends");
  check(engine.StaleReminder.isStale(round, dueAt) === true, "the round is stale once the freshness window has passed");

  const notice = engine.StaleReminder.notice(round, "20 Dec, 08:00");
  check(notice && notice.dueAt === dueAt, "the notification carries the moment it falls due");
  check(notice.title.includes("Eastern Front"), "the notification names the round");
  check(notice.message.includes("Last collected 20 Dec, 08:00"), "the notification says when the round was last collected");
  check(notice.message.includes("12-hour freshness window"), "the notification names the freshness window it passed");
  const unnamed = { ...round, name: "   " };
  check(engine.StaleReminder.notice(unnamed).title.includes("Untitled round"), "an unnamed round is still named in the notification");

  const withLabel = engine.StaleReminder.schedule(round, { enabled: true, collectedLabel: "20 Dec, 08:00" });
  check(withLabel && withLabel.dueAt === dueAt && withLabel.title === notice.title && withLabel.message === notice.message,
    "the schedule carries the notification for the desktop shell");
  check(engine.StaleReminder.schedule(round, { enabled: false, collectedLabel: "20 Dec, 08:00" }) === null,
    "nothing is scheduled while the reminder is turned off");

  check(appSource.includes("engine.StaleReminder.schedule(") && appSource.includes("native.staleReminder(schedule)"),
    "the app hands the stale reminder to the desktop shell");
  check(appSource.includes("staleReminder: true"), "the stale reminder is on by default");
  check(appSource.includes('store.settings.staleReminder = event.target.checked')
    && appSource.includes("Remind me when intelligence goes stale"),
    "the Settings toggle turns the stale reminder on and off");
  check(appSource.includes('store.settings.staleReminder !== false'),
    "the app schedules nothing while the reminder is switched off");
  check(nativeSource.includes("staleReminder:") && nativeSource.includes('call("staleReminder"'),
    "the native bridge exposes the stale reminder");
  check(desktopSource.includes('case "staleReminder"')
    && desktopSource.includes("ScheduleStaleReminder(")
    && desktopSource.includes("new System.Threading.Timer("),
    "the Windows host schedules the reminder with a timer of its own");
  check(desktopSource.includes("NotifyUser(title, message)") && desktopSource.includes("ShowBalloonTip"),
    "the Windows host shows the reminder as a Windows notification");
  check(desktopSource.includes("reminder.json")
    && desktopSource.includes("lastRemindedDueAtMs"),
    "the Windows host remembers the collection it already reminded so it does not repeat it");
  const scheduler = desktopSource.slice(
    desktopSource.indexOf("// MARK: Stale-intelligence reminder"),
    desktopSource.lastIndexOf("private async Task PrepareBackendFromMenuAsync()"));
  check(scheduler.length > 0 && !/HttpClient|http:\/\//.test(scheduler),
    "the reminder scheduler talks to no server");
}

// MARK: Native bridge protocol

section("Native bridge protocol");
{
  const sent = [];
  let listener = null;
  globalThis.window = {
    chrome: {
      webview: {
        postMessage(message) {
          sent.push(JSON.parse(message));
          queueMicrotask(() => listener({ data: JSON.stringify({ id: sent[sent.length - 1].id, result: { ok: true } }) }));
        },
        addEventListener(type, callback) { if (type === "message") listener = callback; },
      },
    },
  };
  const nativeModule = await import("../native.js");
  check(nativeModule.native.hasNativeHost === true, "native host detected when chrome.webview is present");
  const result = await nativeModule.native.exportText("test.json", "{}");
  check(result.ok === true, "bridge resolves with the host's answer");
  check(sent.length === 1 && sent[0].type === "export" && sent[0].suggestedName === "test.json" && sent[0].text === "{}", "export message carries name and text");
  await nativeModule.native.staleReminder({ dueAt: 1893456000000, title: "Intelligence is stale — Eastern Front", message: "Last collected 20 Dec, 08:00." });
  const reminderMessage = sent[sent.length - 1];
  check(reminderMessage.type === "staleReminder" && reminderMessage.dueAt === 1893456000000
    && reminderMessage.title.startsWith("Intelligence is stale") && reminderMessage.message.includes("20 Dec, 08:00"),
    "the stale reminder schedule reaches the desktop shell");
  await nativeModule.native.staleReminder(null);
  check(sent[sent.length - 1].type === "staleReminder" && sent[sent.length - 1].dueAt === null,
    "clearing the stale reminder sends a null due time");
  delete globalThis.window;
  const browserModule = await import("../native.js?browser=1");
  check(browserModule.native.hasNativeHost === false, "no native host in the browser");
}

// MARK: Capture Intelligence, World Herald and rules audit

section("Capture Intelligence and World Herald");
{
  check(engine.classifyPanel(["World Herald", "Day 14", "Battle of Reims", "France lost 120 Infantry"]).kind === "World Herald", "World Herald panel is recognised");
  check(engine.classifyPanel(["Coalition members", "Coalition leader: Germany", "Shared Map"]).kind === "Coalition", "Coalition panel is recognised");
  check(engine.classifyPanel(["Province Administration", "Bavaria", "Governor", "Resistance", "Morale 72%"]).kind === "Province Administration", "Province Administration panel is recognised");
  check(engine.classifyPanel(["Diplomacy", "Coalition", "Right of Way", "Shared Intelligence"]).kind === "Diplomacy", "the existing Diplomacy signature still wins");
  check(engine.classifyPanel(["Province", "Bavaria", "Morale", "62%"]).kind === "Province", "the existing Province signature still wins");

  const heraldLines = [
    "World Herald",
    "Day 14 - 1941-06-22",
    "Battle of Reims",
    "France lost 120 Infantry, 30 Light Tank",
    "Germany lost 45 Infantry",
    "France captured Reims",
    "Germany declared war on Soviet Union",
    "Casualties: 1,250",
  ];
  const herald = engine.extract(heraldLines, "World Herald", "Allies", Date.parse("2026-12-21T10:00:00Z"), catalogue);
  check(herald.herald.length >= 7 && herald.recordCount === herald.herald.length, "World Herald rows are extracted and counted");
  check(herald.herald.some((row) => row.kind === "battle" && row.province === "Reims"), "battle is extracted");
  check(herald.herald.some((row) => row.kind === "losses" && row.countries.includes("France") && row.unitLosses.Infantry === 120 && row.unitLosses["Light Tank"] === 30), "unit losses are extracted per country");
  check(herald.herald.some((row) => row.kind === "capture" && row.countries.includes("France") && row.province === "Reims"), "province capture is extracted");
  check(herald.herald.some((row) => row.kind === "declaration" && row.countries.includes("Germany") && row.target === "Soviet Union"), "war declaration is extracted");
  check(herald.herald.some((row) => row.kind === "casualty" && row.casualties === 1250), "casualty total is extracted");
  check(herald.armies.length === 0, "World Herald losses never become current army records");
  check(herald.herald.some((row) => row.date === "1941-06-22" || row.day === "Day 14"), "visible date is extracted");
  const emptyHerald = engine.extract(["World Herald", "nothing here"], "World Herald", "Allies", Date.now(), catalogue);
  check(emptyHerald.herald.length === 0 && emptyHerald.unreadableFields.length > 0, "an empty World Herald records nothing and says so");

  const coalition = engine.extract(["Coalition members", "Coalition leader: Germany", "France", "Italy", "Shared Map", "Shared Intelligence"], "Coalition", "Allies", Date.now(), catalogue);
  check(coalition.coalitions.length === 1 && coalition.coalitions[0].leader === "Germany", "coalition leader is extracted");
  check(coalition.coalitions[0].members.includes("France") && coalition.coalitions[0].members.includes("Italy"), "coalition members are extracted");
  check(coalition.coalitions[0].sharedMap && coalition.coalitions[0].sharedIntelligence, "coalition shared settings are extracted");
  check(coalition.diplomacy.every((entry) => entry.relation === "Coalition"), "coalition members link to Coalition relations");

  const admin = engine.extract(["Province Administration", "Bavaria", "Morale 72%", "Industry Level 3", "Infrastructure 2"], "Province Administration", "Allies", Date.now(), catalogue);
  check(admin.provinces.length === 1 && admin.provinces[0].morale === 72 && admin.provinces[0].buildings.length >= 2, "Province Administration extracts morale and buildings");

  const campaign = makeCampaign("Capture Round");
  const session = capture.createCaptureSession({ campaignId: campaign.id, panel: "Auto", title: "Herald scroll" });
  const tinyPng = "data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==";
  const first = capture.analyzeCaptureText(session, { lines: heraldLines, screenshot: tinyPng, capturedAt: Date.parse("2026-12-21T10:00:00Z"), doctrine: "Allies", catalogue, source: "Test window" });
  check(first.kind === "World Herald" && first.frame.screenshot === tinyPng, "frame keeps its screenshot and recognised panel");
  check(first.frame.capturedAt === "2026-12-21T10:00:00.000Z", "frame keeps its timestamp");
  const beforeFacts = session.facts.length;
  const second = capture.analyzeCaptureText(session, {
    lines: ["World Herald", "Germany lost 45 Infantry", "France captured Reims", "Italy declared war on Greece"],
    screenshot: "data:image/png;base64,AAAA", capturedAt: Date.parse("2026-12-21T10:01:00Z"), doctrine: "Allies", catalogue,
  });
  check(second.duplicates >= 2 && session.duplicatesRemoved >= 2, "overlapping rows across scrolled frames are deduplicated");
  check(session.facts.length === beforeFacts + second.added, "only new facts are added to the session");
  const duplicateFrame = capture.analyzeCaptureText(session, { lines: ["World Herald", "Germany lost 45 Infantry", "France captured Reims", "Italy declared war on Greece"], screenshot: "data:image/png;base64,AAAA", capturedAt: Date.parse("2026-12-21T10:02:00Z"), doctrine: "Allies", catalogue });
  check(duplicateFrame.skipped === true, "an identical frame is skipped");
  const mutable = session.facts.find((fact) => fact.kind === "herald" && fact.attribute === "casualty");
  const original = mutable.value;
  capture.correctFact(session, mutable.id, { value: "1,500", note: "Fiend re-read" });
  check(mutable.corrected === true && mutable.originalValue === original && mutable.value === "1,500" && mutable.correctionNote === "Fiend re-read", "a correction keeps the original reading and note");
  const summary = capture.endCaptureSession(session, Date.parse("2026-12-21T10:05:00Z"));
  check(summary.frames === 2 && summary.screenshots === 2 && summary.corrections === 1 && summary.duplicatesRemoved >= 2, "session summary counts frames, screenshots, duplicates and corrections");
  check(session.endedAt === "2026-12-21T10:05:00.000Z" && summary.heraldEntries > 0, "session summary keeps the end timestamp and herald count");

  const applied = capture.applySessionToCampaign(session, campaign, { now: Date.parse("2026-12-21T10:06:00Z") });
  check(applied > 0 && campaign.herald.length > 0, "applying a session adds World Herald history");
  check(campaign.armies.length === 0, "applying World Herald history leaves current army strength untouched");
  check(campaign.captureSessions.some((item) => item.id === session.id && item.frames[0].screenshot === tinyPng), "the session and its screenshots are preserved on the round");
  const merged = engine.mergeHeraldHistory(campaign, campaign.herald.map((entry) => ({ ...entry })));
  check(merged === 0 && campaign.herald.length > 0, "re-applying the same herald history adds no duplicates");

  const provinceSession = capture.createCaptureSession({ campaignId: campaign.id, panel: "Province" });
  capture.analyzeCaptureText(provinceSession, { lines: ["Province", "Bavaria", "Morale", "62%"], screenshot: tinyPng, capturedAt: Date.now(), doctrine: "Allies", catalogue });
  const provinceSummary = capture.endCaptureSession(provinceSession);
  check(provinceSummary.facts >= 1 && provinceSummary.panels.Province === 1, "manual capture works for province panels");
  campaign.captureSessions.push(JSON.parse(JSON.stringify(provinceSession)));
  capture.applySessionToCampaign(provinceSession, campaign);
  check(campaign.provinces.some((province) => province.name === "Bavaria" && province.morale === 62), "applying a province session writes the observed province");

  // Action Review links records, captured facts, screenshots, rules and gaps.
  const provinceId = campaign.provinces[0].id;
  const order = makeOrder("link", "Army Command", "Pending", { evidence: [provinceId], affectedTargets: ["Bavaria"] });
  const review = engine.buildActionReview(campaign, order);
  check(review.records.some((record) => record.id === provinceId), "Action Review resolves supporting records");
  check(review.capturedCount > 0 && review.screenshots.length > 0, "Action Review links captured facts and screenshots");
  check(review.rules.length > 0 && review.rules.every((rule) => rule.title && rule.official), "Action Review lists applicable rules");
  check(review.uncertainty.label && review.uncertainty.note && review.missing.length > 0, "Action Review shows uncertainty and missing information");

  // Background OCR jobs are bounded: one active, three waiting, the rest dropped.
  let release = null;
  let activeSeen = 0;
  const queue = capture.createOcrQueue({ analyze: (job) => new Promise((resolve) => { activeSeen += 1; release = () => resolve(job); }), maxQueue: 3, maxActive: 1 });
  const jobs = [1, 2, 3, 4].map((value) => queue.enqueue(value).catch((error) => error));
  await Promise.resolve();
  check(queue.state().active === 1 && queue.state().pending === 3, "only one OCR job runs and the waiting list is bounded");
  let rejected = null;
  try { await queue.enqueue(5); } catch (error) { rejected = error; }
  check(rejected && /queue is full/i.test(rejected.message) && queue.state().dropped === 1, "a full background OCR queue is refused");
  while (queue.state().active > 0 || queue.state().pending > 0) {
    await Promise.resolve();
    if (release) { const run = release; release = null; run(); }
    await new Promise((resolve) => setTimeout(resolve, 0));
  }
  const results = await Promise.all(jobs);
  check(results.every((value) => [1, 2, 3, 4].includes(value)) && activeSeen === 4, "queued OCR jobs finish one at a time");
}

section("Combat rules audit");
{
  check(rulesAudit.AUDIT_VERIFIED_DATE === "2026-12-21", "the audit records its verification date");
  check(rulesAudit.OFFICIAL_SOURCES.every((source) => source.url.startsWith("https://wiki.callofwar.com/") && source.verifiedAt), "every official source is a verified Call of War wiki URL");
  const sourceIds = new Set(rulesAudit.OFFICIAL_SOURCES.map((source) => source.id));
  check(rulesAudit.COMBAT_AUDIT.every((item) => item.sourceIds.every((id) => sourceIds.has(id))), "every audit item cites a recorded source");
  const byId = Object.fromEntries(rulesAudit.COMBAT_AUDIT.map((item) => [item.id, item]));
  check(byId["combat-interval"].status === "verified" && byId["randomness"].status === "verified" && byId["ten-strongest"].status === "verified", "verified rules are marked verified");
  check(byId["damage-efficiency-hp"].status === "verified" && byId["home-defense"].status === "verified" && byId["damage-distribution"].status === "verified", "health efficiency, home defence and distribution are checked");
  check(byId.fortification.status === "unknown" && byId["unit-stat-values"].status === "unknown" && byId.terrain.status === "unknown" && byId.doctrine.status === "unknown", "unpublished values are marked unknown, not filled in");
  check(byId["unit-destruction"].status === "mismatch" && byId["unit-destruction"].engine.includes("perUnitRemaining"), "the destruction-threshold divergence is recorded");
  check(byId["speed-range"].status === "not-modelled" && byId["supremacy-1914"].official.includes("Supremacy 1914"), "Supremacy 1914 is kept separate and unmodelled scope is marked");
  check(rulesAudit.applicableRules("Army Command").includes("ten-strongest") && rulesAudit.applicableRules("Research").includes("doctrine"), "departments map to applicable rules");
  check(engine.COMBAT_AUDIT.length === rulesAudit.COMBAT_AUDIT.length && engine.AUDIT_SUMMARY.verified >= 7, "the engine re-exports the audit for the interface");
  const appSource = fs.readFileSync(path.join(root, "app.js"), "utf8");
  const nativeSource = fs.readFileSync(path.join(root, "native.js"), "utf8");
  const desktopSource = fs.readFileSync(path.join(root, "../windows/WarCabinet.Desktop/Program.cs"), "utf8");
  const windowCaptureSource = fs.readFileSync(path.join(root, "../windows/WarCabinet.Desktop/WindowCapture.cs"), "utf8");
  check(appSource.includes("Capture Intelligence") && appSource.includes("captureView") && appSource.includes("World Herald"), "the app has Capture Intelligence in the sidebar and World Herald support");
  check(appSource.includes("capture.js") && appSource.includes("buildActionReview") && appSource.includes("Combat Rules Audit"), "the app wires capture, Action Review evidence and the audit panel");
  check(nativeSource.includes("captureWindows") && nativeSource.includes("captureWindow") && nativeSource.includes("ocrImage"), "the native bridge exposes window capture and image OCR");
  check(desktopSource.includes('case "captureWindows"') && desktopSource.includes('case "captureWindow"') && desktopSource.includes('case "ocrImage"') && desktopSource.includes("ReadDataUrlWithOcrAsync"), "the Windows host handles capture and OCR requests");
  check(windowCaptureSource.includes("CopyFromScreen") && windowCaptureSource.includes("EnumWindows") && windowCaptureSource.includes("SetForegroundWindow"), "window capture takes a screenshot of the selected window only");
  check(!/SendInput|mouse_event|keybd_event|PostMessage|WebView2.*ExecuteScript.*game/i.test(windowCaptureSource), "window capture never sends input or scripts to the game");
  check(appSource.includes("Autopilot") === false, "Autopilot is not enabled");
}

console.log("");
if (failures.length === 0) console.log(`PASS ${checks} checks`);
else {
  for (const failure of failures) console.log(`  FAIL: ${failure}`);
  console.log(`${failures.length} of ${checks} checks failed`);
  process.exitCode = 1;
}
