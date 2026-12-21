// War Cabinet web app
//
// The one interface shared by the installable PWA (GitHub Pages) and the
// Windows 11 desktop shell. It is a plain ES module with no dependencies.
// Campaign data lives in this browser's localStorage; nothing is sent anywhere.

import * as engine from "./engine.js";
import * as capture from "./capture.js";
import { connectFromHost } from "./backend.js";
import { native } from "./native.js";
import { createInterchangeDocument, parseCampaignImport } from "./interchange.js";
import { buildDiagnosticsExport, diagnosticsFilename } from "./diagnostics.js";

const STORE_KEY = "warCabinet.web.v1";
const PUBLIC_URL = "https://jkillagen42-cell.github.io/war-cabinet-app/";
const RELEASES_URL = "https://github.com/jkillagen42-cell/war-cabinet-app/releases";

let APP_VERSION = "1.4.0";
let catalogue = new engine.UnitCatalogue();

const TABS = [
  { id: "command", label: "Command", glyph: "★" },
  { id: "cabinet", label: "Cabinet", glyph: "♟" },
  { id: "orders", label: "Action Review", glyph: "☰" },
  { id: "intel", label: "Intel", glyph: "◉" },
  { id: "combat", label: "Combat", glyph: "⚔" },
  { id: "digest", label: "Digest", glyph: "▤" },
];

const NAV_ITEMS = [
  ...TABS,
  { id: "capture", label: "Capture Intelligence", glyph: "◈" },
  { id: "changes", label: "Change Review", glyph: "⇄" },
  { id: "map", label: "Strategic Map", glyph: "◇" },
  { id: "settings", label: "Settings", glyph: "⚙" },
  { id: "diagnostics", label: "Diagnostics", glyph: "⌁" },
];

const ui = {
  tab: "command",
  selectedDepartment: "Chief of Staff",
  orderDetailId: null,
  checkedSteps: new Set(),
  dossierProvinceId: null,
  dossierArmyId: null,
  pasteText: "",
  pastePanel: "Auto",
  pasteResult: null,
  pasteSource: "",
  combat: {
    stance: "mutual",
    iterations: 400,
    seed: "24557",
    attackerUnits: [],
    defenderUnits: [],
    defenderTerrain: "plains",
    defenderCore: false,
    fortification: 0,
    candidates: [],
    result: null,
    comparison: null,
  },
  capture: {
    windows: [], selectedHandle: null, windowError: "", busy: false, refreshing: false,
    queue: null, queueState: null, session: null, lastFrame: null,
    text: "", panelOverride: "Auto", heraldDate: "", editingFactId: null,
    editValue: "", editSubject: "", editNote: "", message: "",
  },
  toastTimer: null,
  backend: {
    status: "offline", client: null, health: null, error: "",
    eventsSince: 0, pollTimer: null, polling: false, workspace: null, live: null,
    review: null, windows: [], lastSyncAt: null, wantLive: true, startingLive: false,
    busy: false, browser: "chrome", pasteOutcome: null, chatQuestion: "", chatReply: null,
    chatBusy: false, layout: null, campaignCount: 0, cycle: null, clock: null,
    cycleAt: null,
    diagnostics: null, diagnosticsAt: null, diagnosticsBusy: false,
  diagnosticsIncludePaths: false,
  firstRunOpen: true,
    collection: null, collectionAt: null, collectionBusy: false, missing: null,
    missingOpen: false, analysis: null, analysisAt: null, analysisBusy: false,
    analysisApplied: null,
  },
  updates: { info: null, error: "", busy: false, installBusy: false, result: null },
  environment: { info: null, error: "", busy: false },
};

let store = defaultStore();

function defaultStore() {
  return {
    schema: 1,
    activeCampaignId: null,
    settings: { emergencyStopEngaged: false, orderExpiryMinutes: 480, staleReminder: true },
    campaigns: [],
    orders: {},
  };
}

// MARK: - DOM helper

function h(tag, attrs = {}, ...children) {
  const el = document.createElement(tag);
  for (const [key, value] of Object.entries(attrs ?? {})) {
    if (value === null || value === undefined || value === false) continue;
    if (key.startsWith("on") && typeof value === "function") el.addEventListener(key.slice(2), value);
    else if (key === "class") el.className = value;
    else if (key === "text") el.textContent = value;
    else if (key === "checked") el.checked = Boolean(value);
    else if (key === "value") el.value = value;
    else if (key === "selected") el.selected = Boolean(value);
    else if (key === "disabled") el.disabled = Boolean(value);
    else el.setAttribute(key, value === true ? "" : String(value));
  }
  for (const child of children.flat(Infinity)) {
    if (child === null || child === undefined || child === false) continue;
    el.append(child instanceof Node ? child : document.createTextNode(String(child)));
  }
  return el;
}

function selectFrom(options, value, onChange, attrs = {}) {
  const select = h("select", { ...attrs, onchange: (event) => onChange(event.target.value) });
  for (const option of options) {
    const [optionValue, optionLabel] = Array.isArray(option) ? option : [option, option];
    const node = h("option", { value: optionValue, text: optionLabel, selected: optionValue === value });
    select.append(node);
  }
  return select;
}

// MARK: - Persistence

function loadStore() {
  try {
    const raw = localStorage.getItem(STORE_KEY);
    if (!raw) return defaultStore();
    const parsed = JSON.parse(raw);
    if (!parsed || !Array.isArray(parsed.campaigns)) return defaultStore();
    return {
      schema: 1,
      activeCampaignId: parsed.activeCampaignId ?? null,
      settings: { ...defaultStore().settings, ...(parsed.settings ?? {}) },
      campaigns: parsed.campaigns,
      orders: parsed.orders ?? {},
    };
  } catch {
    return defaultStore();
  }
}

function saveStore() {
  try {
    localStorage.setItem(STORE_KEY, JSON.stringify(store));
  } catch (error) {
    toast("Could not save: storage is full or blocked.");
  }
  if (native.hasNativeHost) native.dataChanged(JSON.stringify(store)).catch(() => {});
}

function persistAndRender() {
  saveStore();
  render();
}

function toast(message) {
  const node = document.getElementById("toast");
  if (!node) return;
  node.textContent = message;
  node.classList.add("show");
  clearTimeout(ui.toastTimer);
  ui.toastTimer = setTimeout(() => node.classList.remove("show"), 2600);
}

/** Copies plain text to the clipboard, for pasting into notes or a message. */
async function copyText(text, message) {
  const done = message || "Copied to the clipboard.";
  try {
    if (navigator.clipboard?.writeText) {
      await navigator.clipboard.writeText(text);
      toast(done);
      return true;
    }
  } catch {
    // Fall through to the selection copy when the clipboard is refused.
  }
  try {
    const area = document.createElement("textarea");
    area.value = text;
    area.setAttribute("readonly", "");
    area.style.position = "fixed";
    area.style.opacity = "0";
    document.body.append(area);
    area.select();
    const copied = document.execCommand?.("copy");
    area.remove();
    toast(copied === false ? "Could not copy. Select the text and copy it." : done);
    return copied !== false;
  } catch {
    toast("Could not copy on this device.");
    return false;
  }
}

const activeCampaign = () => store.campaigns.find((campaign) => campaign.id === store.activeCampaignId) ?? null;
const activeOrders = () => (activeCampaign() ? store.orders[activeCampaign().id] ?? [] : []);

function setOrders(orders) {
  const campaign = activeCampaign();
  if (!campaign) return;
  store.orders[campaign.id] = orders;
}

function newCampaign(name, doctrine) {
  const now = new Date().toISOString();
  const trimmed = String(name ?? "").trim();
  return {
    id: engine.newId(),
    name: trimmed === "" ? "Untitled Round" : trimmed,
    nation: {
      name: "Unnamed Nation", doctrine, dayOfGame: 0, victoryPoints: 0,
      provinceCount: 0, isPremium: false,
    },
    createdAt: now, updatedAt: now,
    provinces: [], armies: [], intel: [], economy: null, production: [],
    research: [], diplomacy: [], market: [], objectives: [], lastCollection: null,
    herald: [], captureSessions: [], briefing: null,
  };
}

// MARK: - Lookups and shared views

const STATUS_CLASS = {
  sound: "sound", caution: "caution", critical: "critical", unknown: "unknown",
};
function statusBadge(status) {
  return h("span", { class: `status ${STATUS_CLASS[status] ?? "unknown"}` },
    h("span", { class: "dot" }), (status ?? "unknown").toUpperCase());
}
function severityPanelClass(severity) {
  if (severity === "critical") return "panel tinted-critical";
  if (severity === "caution") return "panel tinted-caution";
  if (severity === "sound") return "panel tinted-sound";
  return "panel";
}
function provenanceBadge(provenance) {
  return h("span", { class: `badge ${provenance ?? "unreadable"}` }, (provenance ?? "unreadable").toUpperCase());
}
function statusOfOrder(status) {
  if (status === "Pending") return "pending";
  if (status === "Awaiting Information") return "awaiting";
  if (status === "Approved") return "brass2";
  if (status === "In Progress") return "inprogress";
  if (status === "Completed") return "completed";
  if (status === "Rejected") return "rejected";
  if (status === "Failed") return "failed";
  return "expired";
}
function panel(title, overline, attrs, ...children) {
  const cls = attrs?.class ?? "panel";
  const status = attrs?.status;
  const head = (title || overline || status) ? h("div", { class: "panel-head" },
    h("div", {}, overline ? h("div", { class: "overline", text: overline }) : null, title ? h("h2", { text: title }) : null),
    status ? statusBadge(status) : null) : null;
  return h("section", { class: cls }, head, ...children);
}
function figure(label, value, detail, status) {
  return h("div", { class: "figure" },
    h("div", { class: "label", text: label }),
    h("div", { class: `value ${status ?? ""}`, text: String(value) }),
    detail ? h("div", { class: "detail", text: detail }) : null);
}
function labelled(label, value) {
  return h("div", { class: "labelled" }, h("div", { class: "label", text: label }), h("div", { class: "value", text: value }));
}
function divider() { return h("hr", { class: "divider" }); }
function relativeTime(value) {
  const ms = engine.toMs(value);
  if (!Number.isFinite(ms)) return "unknown";
  const seconds = Math.max(0, Math.trunc((Date.now() - ms) / 1000));
  if (seconds < 60) return "just now";
  if (seconds < 3600) return `${Math.trunc(seconds / 60)}m ago`;
  if (seconds < 86400) return `${Math.trunc(seconds / 3600)}h ago`;
  return `${Math.trunc(seconds / 86400)}d ago`;
}
function formatDate(value) {
  const ms = engine.toMs(value);
  if (!Number.isFinite(ms)) return "—";
  return new Date(ms).toLocaleString(undefined, { dateStyle: "medium", timeStyle: "short" });
}
function emptyState(glyph, title, detail) {
  return h("div", { class: "empty-state" }, h("div", { class: "big", text: glyph }),
    h("div", { class: "title", text: title }), h("div", { class: "small secondary", text: detail }));
}
function moraleStatus(morale) {
  if (typeof morale !== "number" || !Number.isFinite(morale)) return "unknown";
  if (morale < engine.StrategyRules.criticalMorale) return "critical";
  if (morale < engine.StrategyRules.watchMorale) return "caution";
  return "sound";
}

// MARK: - Shell (top bar and tabs)

function renderShell() {
  const picker = document.getElementById("round-picker");
  picker.replaceChildren();
  if (store.campaigns.length > 0) {
    const select = selectFrom(
      store.campaigns.map((campaign) => [campaign.id, `${campaign.name} · ${dayLabel(campaign)}`]),
      store.activeCampaignId,
      (value) => {
        store.activeCampaignId = value;
        ui.orderDetailId = null;
        ui.dossierProvinceId = null;
        ui.dossierArmyId = null;
        ui.backend.missingOpen = false;
        ui.backend.collection = null;
        ui.backend.missing = null;
        ui.backend.analysis = null;
        ui.backend.analysisApplied = null;
        ui.backend.cycle = null;
        ui.backend.clock = null;
        ui.backend.cycleAt = null;
        persistAndRender();
        if (isBackendConnected()) {
          refreshCollection(false).then(() => quietRender()).catch(() => {});
          refreshContinuousCycle().catch(() => {});
          refreshDeepAnalysis(false).catch(() => {});
        }
      },
      { "aria-label": "Active round" },
    );
    picker.append(select);
  } else {
    picker.append(h("div", { class: "small secondary", text: "No round yet" }));
  }

  const actions = document.getElementById("top-actions");
  actions.replaceChildren();
  const connected = isBackendConnected();
  const backendTitle = connected
    ? `Backend: connected (${ui.backend.health?.version || "?"}, ${ui.backend.health?.ruleset?.id || "rules"})`
    : (ui.backend.status === "error" ? `Backend: error — ${ui.backend.error}` : "Backend: Offline preview");
  actions.append(
    h("button", { class: "icon-button", title: backendTitle, "aria-label": "Backend status", onclick: () => go("diagnostics") }, connected ? (ui.backend.error ? "!" : "PY") : "OFF"),
    h("button", { class: "icon-button", title: "Digest", "aria-label": "Campaign digest", onclick: () => go("digest") }, "▤"),
    h("button", { class: "icon-button", title: "Settings", "aria-label": "Settings", onclick: () => go("settings") }, "⚙"),
  );

  const sidebar = document.getElementById("sidebar");
  if (sidebar) {
    sidebar.replaceChildren();
    sidebar.append(
      h("div", { class: "sidebar-brand" },
        h("div", { class: "wordmark", text: "WAR CABINET" }),
        h("div", { class: "tiny", text: "Command centre" })),
    );
    const pending = activeOrders().filter((order) => order.status === "Pending").length;
    const collectionState = ui.backend.collection?.state;
    for (const item of NAV_ITEMS) {
      const badge = item.id === "orders" && pending > 0 ? String(pending)
        : item.id === "command" && ["collecting", "paused"].includes(collectionState)
          ? `${ui.backend.collection?.progress?.percent ?? 0}%` : null;
      sidebar.append(h("button", {
        class: `nav-item ${ui.tab === item.id ? "active" : ""}`,
        "aria-current": ui.tab === item.id ? "page" : null,
        onclick: () => go(item.id),
      }, h("span", { class: "nav-glyph", text: item.glyph }),
        h("span", { class: "nav-label", text: item.label }),
        badge ? h("span", { class: "nav-badge", text: badge }) : null));
    }
    // Capture Intelligence in the Game Sidebar: a quick card that always
    // shows the selected window and the active manual session.
    const captureState = ui.capture;
    const activeSession = captureState.session;
    sidebar.append(h("div", { class: "sidebar-capture" },
      h("div", { class: "overline", text: "Capture Intelligence" }),
      h("div", { class: "tiny", text: native.hasNativeHost
        ? (captureState.selectedHandle ? `Window selected · ${activeSession ? `${activeSession.frames.length} frame(s)` : "no session"}` : "Choose a game window")
        : "Manual text sessions available" }),
      h("button", { class: "brass", onclick: () => go("capture") }, "Open Capture"),
      activeSession ? h("button", { class: "quiet", onclick: () => captureSelectedWindow() }, "Capture Window") : null));
    sidebar.append(h("div", { class: "sidebar-foot tiny", text: `War Cabinet ${APP_VERSION}` }));
  }

  const tabbar = document.getElementById("tabbar");
  tabbar.replaceChildren();
  const pending = activeOrders().filter((order) => order.status === "Pending").length;
  for (const tab of TABS) {
    tabbar.append(h("button", {
      class: ui.tab === tab.id ? "active" : "", "aria-label": tab.label,
      onclick: () => go(tab.id),
    }, h("span", { class: "glyph", text: tab.glyph }),
      h("span", {}, tab.label, tab.id === "orders" && pending > 0 ? h("span", { class: "dot" }) : null)));
  }
}

function go(tab) {
  ui.tab = tab;
  if (tab !== "orders") ui.orderDetailId = null;
  if (tab !== "intel") { ui.dossierProvinceId = null; ui.dossierArmyId = null; }
  if (tab === "capture" && native.hasNativeHost && ui.capture.windows.length === 0 && !ui.capture.refreshing) refreshCaptureWindows();
  if (tab === "command" && isBackendConnected()) refreshCollection(false).catch(() => {});
  render();
  window.scrollTo(0, 0);
  const view = document.getElementById("view");
  if (view) view.scrollTop = 0;
}

function render() {
  syncStaleReminder();
  renderShell();
  const view = document.getElementById("view");
  view.replaceChildren();
  if (!store.campaigns.length) {
    view.append(onboardingView());
    renderRail(null);
    return;
  }
  if (!activeCampaign()) store.activeCampaignId = store.campaigns[0].id;
  const campaign = activeCampaign();
  const renderers = {
    command: commandView, cabinet: cabinetView, orders: ordersView,
    intel: intelView, combat: combatView, digest: digestView, settings: settingsView,
    map: mapView, diagnostics: diagnosticsView, changes: changesView, capture: captureView,
  };
  view.append((renderers[ui.tab] ?? commandView)());
  renderRail(campaign);
}

// MARK: - Onboarding and new rounds

const FIRST_RUN_KEY = "warCabinet.firstRun.done";

function firstRunDismissed() {
  try { return localStorage.getItem(FIRST_RUN_KEY) === "1"; } catch { return false; }
}

function dismissFirstRun() {
  ui.firstRunOpen = false;
  try { localStorage.setItem(FIRST_RUN_KEY, "1"); } catch {}
  render();
}

/** Shared step for the first-run flow: one plain label, state and action. */
function setupStep(number, title, state, detail, action) {
  const tone = state === "done" ? "sound" : state === "fail" ? "critical" : state === "waiting" ? "caution" : "unknown";
  const badgeClass = tone === "sound" ? "sound" : tone === "critical" ? "critical" : tone === "caution" ? "caution" : "unknown";
  return h("div", { class: "setup-step" },
    h("div", { class: "setup-number", text: String(number) }),
    h("div", { class: "grow" },
      h("div", { class: "setup-title", text: title }),
      h("div", { class: "tiny", text: detail })),
    h("span", { class: `badge ${badgeClass}`, text: String(state).toUpperCase() }),
    action || null);
}

/**
 * First-run flow: backend → game window → campaign → passive monitoring.
 * Every step reports what is actually known; a missing step says so and offers
 * the same button the full screens use rather than pretending it passed.
 */
function firstRunView() {
  const campaign = activeCampaign();
  const connected = isBackendConnected();
  const health = ui.backend.health || {};
  const workspace = ui.backend.workspace || {};
  const gameWindow = workspace.window || null;
  const live = ui.backend.live || {};
  const diagnostics = ui.backend.diagnostics || {};
  const capture = diagnostics.capture || {};
  const environment = ui.environment.info || {};
  const desktop = native.hasNativeHost;

  const backendState = connected ? "done" : ui.backend.status === "error" ? "fail" : "pending";
  const backendDetail = connected
    ? `Python ${health.version || "?"} · API ${health.apiVersion || "?"} · schema ${health.schema ?? "?"} · loopback only.`
    : (ui.backend.error || (desktop
      ? "Not connected. Start the Python backend or connect to the existing one."
      : "The Python backend runs beside the Windows 11 desktop app. In the browser PWA the offline engine is used instead."));
  const backendAction = desktop
    ? (!connected
      ? h("div", { class: "row-buttons" },
        h("button", { class: "primary", disabled: ui.backend.busy, onclick: () => connectBackend(true) }, ui.backend.busy ? "Starting…" : "Start backend"),
        h("button", { class: "quiet", disabled: ui.backend.busy, onclick: () => connectBackend(false) }, "Connect"))
      : h("button", { class: "quiet", onclick: () => stopPythonBackend() }, "Stop backend"))
    : (!connected && ui.backend.status !== "offline"
      ? h("button", { class: "quiet", onclick: () => connectBackend(false) }, "Connect")
      : null);

  const windowState = gameWindow ? "done" : connected ? "waiting" : "pending";
  const windowDetail = gameWindow
    ? `${gameWindow.title || "Selected window"}${gameWindow.process ? ` · ${gameWindow.process}` : ""} — passive capture of the client area only.`
    : connected
      ? (workspace.message || "No Call of War window detected yet. Open the game, or press Detect window.")
      : "Connect the backend first; window detection and passive capture run there.";
  const windowAction = connected
    ? h("div", { class: "row-buttons" },
      h("button", { class: "brass", onclick: () => backendDetectWindow() }, gameWindow ? "Detect again" : "Detect window"),
      h("button", { class: "quiet", onclick: () => backendListWindows() }, "List windows"))
    : null;

  const campaignState = campaign ? "done" : "pending";
  const campaignDetail = campaign
    ? `${campaign.name}${connected ? " in the Python backend" : " in this device's local store"}.`
    : connected
      ? "Create a round below or import a native War Cabinet interchange file."
      : "Create a round below or import a native War Cabinet interchange file. It is kept on this device.";
  const campaignAction = h("div", { class: "row-buttons" },
    h("button", { class: "brass", onclick: () => go("settings") }, "Import / export"),
    campaign ? null : h("button", { class: "quiet", onclick: () => { document.getElementById("new-round-form")?.scrollIntoView?.(); } }, "Create below"));

  const monitoringState = live.running
    ? (live.state === "paused" ? "waiting" : "done")
    : (campaign && gameWindow && connected ? "pending" : "pending");
  const captureText = (capture.captures ?? capture.framesSeen ?? live.frames_captured ?? live.frames_seen ?? 0);
  const analyzedText = (capture.analyzed ?? live.analyzed ?? 0);
  const unreadableText = (capture.unreadable ?? live.unreadable ?? 0);
  const monitoringDetail = live.running
    ? `LiveRecon ${live.state || "observing"} · ${captureText} frame(s) captured · ${analyzedText} analysed · ${unreadableText} unreadable.`
    : (connected && campaign && gameWindow
      ? "Live monitoring is off. Start it to read the visible game panels passively."
      : "Start passive monitoring once the backend, game window and a round are ready.");
  const monitoringAction = connected
    ? h("button", { class: live.running && live.state !== "paused" ? "quiet" : "green", onclick: toggleLiveMonitoring }, liveControlLabel(live))
    : null;

  const steps = [
    setupStep(1, "Backend", backendState, backendDetail, backendAction),
    setupStep(2, "Call of War window", windowState, windowDetail, windowAction),
    setupStep(3, "Campaign", campaignState, campaignDetail, campaignAction),
    setupStep(4, "Passive monitoring", monitoringState, monitoringDetail, monitoringAction),
  ];
  const allDone = backendState === "done" && windowState === "done" && campaignState === "done"
    && Boolean(live.running) && live.state !== "paused";

  const status = lastRunStatusLine();
  const children = [
    h("div", { class: "small secondary", text: "A short first-run check: start or verify the backend, pick the Call of War window, open a round and start passive monitoring. Every step reports its real state; nothing here clicks, types or reads game memory." }),
    ...steps,
    status ? h("div", { class: "tiny", text: status }) : null,
    divider(),
    h("div", { class: "row-buttons" },
      connected ? h("button", { class: "quiet", onclick: () => go("diagnostics") }, "Open diagnostics") : null,
      desktop ? h("button", { class: "quiet", onclick: () => checkEnvironment().then(() => installEnvironment()) }, "Check / install dependencies") : null,
      h("button", { class: "quiet", onclick: dismissFirstRun }, "Done")),
    environment.note ? h("div", { class: "tiny", style: "color:var(--signal-amber)", text: environment.note }) : null,
  ];
  if (!native.hasNativeHost) {
    children.push(h("div", { class: "tiny", text: "The browser PWA keeps rounds in localStorage and uses the offline engine; export a round to carry it to the desktop app." }));
  }
  return panel("First Run", "Getting started", { status: allDone ? "sound" : connected ? "caution" : "unknown" }, ...children);
}

/** One plain line about what happened to the last captured frame. */
function lastRunStatusLine() {
  const diagnostics = ui.backend.diagnostics || {};
  const capture = diagnostics.capture || {};
  const live = ui.backend.live || {};
  const parts = [];
  const captured = capture.captures ?? capture.framesSeen ?? live.frames_captured ?? live.frames_seen ?? 0;
  const analyzed = capture.analyzed ?? live.analyzed ?? 0;
  const unreadable = capture.unreadable ?? live.unreadable ?? 0;
  if (live.running || captured > 0) {
    parts.push(`${captured} captured`);
    parts.push(`${analyzed} analyzed`);
    parts.push(`${unreadable} rejected unreadable`);
  }
  if (capture.lastSuccess) parts.push(String(capture.lastSuccess));
  else if (capture.lastObservation) parts.push(String(capture.lastObservation));
  else if (live.last_observation) parts.push(String(live.last_observation));
  else if (live.lastError) parts.push(String(live.lastError));
  return parts.length ? `Last status: ${parts.join(" · ")}` : "";
}

function onboardingView() {
  const fragment = document.createDocumentFragment();
  if (ui.firstRunOpen && !firstRunDismissed()) fragment.append(firstRunView());
  fragment.append(h("div", { class: "panel", id: "new-round-form" },
    h("div", { class: "overline", text: "Opening" }),
    h("h2", { text: "War Cabinet" }),
    h("p", { class: "small secondary", text: "A strategic command centre for Call of War. It reads what you show it, advises, and hands you a checklist — it never acts in the game on its own." }),
    newRoundForm()));
  return fragment;
}

function newRoundForm() {
  const nameInput = h("input", { type: "text", placeholder: "e.g. Europe 22, round 4", "aria-label": "Round name" });
  let doctrine = "Allies";
  const doctrineSelect = selectFrom(engine.DOCTRINES, doctrine, (value) => { doctrine = value; });
  return h("div", { class: "panel" },
    h("div", { class: "overline", text: "New round" }),
    h("label", { class: "field" }, "Round name", nameInput),
    h("label", { class: "field" }, "Doctrine", doctrineSelect),
    h("button", {
      class: "primary", onclick: () => {
        if (isBackendConnected()) { backendCreateRound(nameInput.value, doctrine); return; }
        const campaign = newCampaign(nameInput.value, doctrine);
        store.campaigns.unshift(campaign);
        store.orders[campaign.id] = [];
        store.activeCampaignId = campaign.id;
        saveStore();
        ui.tab = "command";
        render();
        toast(`Opened ${campaign.name}`);
      },
    }, isBackendConnected() ? "Open Round in Python" : "Open Round"));
}

// MARK: - Command

function collectionStateLabel(state) {
  if (state === "collecting") return "Collecting — open the next panel shown";
  if (state === "paused") return "Paused";
  if (state === "complete") return "Complete — Cabinet analysis is convening";
  if (state === "cancelled") return "Cancelled — progress kept";
  return "Ready — no session yet";
}

function collectionRequirementStatus(status) {
  if (status === "current") return "sound";
  if (status === "partial" || status === "stale") return "caution";
  return "unknown";
}

function liveControlLabel(live) {
  if (live?.running) return live.state === "paused" ? "Resume Live Monitoring" : "Pause Live Monitoring";
  return "Start Live Monitoring";
}

function toggleLiveMonitoring() {
  const live = ui.backend.live || {};
  if (live.running) backendLive(live.state === "paused" ? "resume" : "pause");
  else backendLive("start");
}

function collectionControlPanel(campaign) {
  const data = ui.backend.collection;
  const progress = data?.progress || { completed: 0, total: 15, percent: 0, remaining: 15 };
  const state = data?.state || "idle";
  const live = ui.backend.live || {};
  const analysis = ui.backend.analysis || {};
  const busy = ui.backend.collectionBusy;
  const active = state === "collecting" || state === "paused";
  const percent = Math.max(0, Math.min(100, Number(progress.percent) || 0));
  const current = data?.current || data?.next;
  const analysisBusy = ui.backend.analysisBusy || analysis.state === "running" || analysis.state === "queued";
  const analysisLabel = analysisBusy ? (analysis.state === "queued" ? "Deep Analysis queued…" : "Deep Analysis running…") : "Deep Cabinet Analysis";
  const children = [
    h("div", { class: "small secondary", text: "Guided, passive collection: you open each panel, LiveRecon reads what is visible, and the checklist moves forward by itself. It never clicks, scrolls or reads game memory." }),
    h("button", {
      class: "primary collection-primary", disabled: busy,
      onclick: () => backendCollectionStart("full"),
    }, busy ? "Starting…" : "Collect All Intelligence"),
    h("div", { class: "row-buttons collection-actions" },
      h("button", { class: "brass", disabled: busy, onclick: () => backendCollectionStart("quick") }, "Quick Update"),
      h("button", { class: live.running && live.state !== "paused" ? "quiet" : "green", disabled: busy, onclick: toggleLiveMonitoring }, liveControlLabel(live)),
      h("button", { class: "quiet", disabled: analysisBusy, onclick: backendDeepAnalysis }, analysisLabel),
      h("button", { class: "quiet", onclick: showMissingIntelligence }, `Missing Intelligence${data?.missingCount ? ` (${data.missingCount})` : ""}`)),
  ];
  if (ui.backend.error) children.push(h("div", { class: "small", style: "color:var(--signal-amber)", text: ui.backend.error }));
  if (data?.warning) children.push(h("div", { class: "small", style: "color:var(--signal-amber)", text: data.warning }));
  if (analysis.state === "error" && analysis.error) children.push(h("div", { class: "small", style: "color:var(--signal-red)", text: `Deep analysis: ${analysis.error}` }));
  children.push(divider());
  children.push(h("div", { class: "row collection-progress-head" },
    h("div", { class: "grow" },
      h("div", { class: "overline", text: "Collection progress" }),
      h("div", { class: "title", text: collectionStateLabel(state) }),
      h("div", { class: "small secondary", text: current
        ? `Current operation: open ${current.panel} — ${current.title}.`
        : data?.guidance || "No operation is running. Collect All Intelligence builds the checklist and guides you through it." })),
    h("div", { class: "collection-percent", text: `${percent}%` })));
  children.push(h("div", { class: "bar-track" }, h("div", { class: `bar-fill ${state === "complete" ? "sound" : "caution"}`, style: `width:${percent}%` })));
  children.push(h("div", { class: "row small collection-stats" },
    h("div", { class: "grow", text: `${progress.completed} of ${progress.total} requirements current` }),
    h("div", { class: "tiny", text: `${data?.missingCount ?? 0} missing · ${data?.estimatedLabel || "ready now"}` })));
  children.push(h("div", { class: "tiny", text: data?.estimateNote || "The estimate is rough; each panel takes as long as it takes you to open it." }));
  if (active) {
    children.push(h("div", { class: "row-buttons" },
      state === "collecting"
        ? h("button", { class: "quiet", disabled: busy, onclick: () => backendCollectionAction("pause") }, "Pause collection")
        : h("button", { class: "green", disabled: busy, onclick: () => backendCollectionAction("resume") }, "Resume collection"),
      h("button", { class: "danger", disabled: busy, onclick: () => backendCollectionAction("cancel") }, "Cancel collection")));
  }
  const requirements = data?.requirements || [];
  if (requirements.length) {
    children.push(h("details", { class: "checklist-details", open: true },
      h("summary", {}, `Progress checklist · ${progress.completed}/${progress.total} current`),
      h("div", { class: "collection-checklist" }, ...requirements.map((item) => {
        const status = item.status || "missing";
        const icon = status === "current" ? "✓" : status === "partial" ? "◐" : status === "stale" ? "!" : "○";
        return h("div", { class: `check-row ${status}` },
          h("div", { class: "check-icon", text: icon }),
          h("div", { class: "grow" },
            h("div", { class: "check-title", text: item.title }),
            h("div", { class: "tiny", text: `${item.panel} · ${item.summary}` }),
            item.complete ? null : h("div", { class: "tiny check-missing", text: `Next: ${item.guidance}` })));
      }))));
  }
  return panel("Collect All Intelligence", "Guided campaign collection", {
    status: state === "complete" ? "sound" : state === "collecting" ? "caution" : "unknown",
  }, ...children);
}

function missingIntelligencePanel(campaign) {
  const data = ui.backend.missing || ui.backend.collection;
  const missing = (data?.missing || []).filter((item) => !item.complete);
  const node = panel("Missing Intelligence", `${missing.length} requirement${missing.length === 1 ? "" : "s"} outstanding`, {
    status: missing.length ? "caution" : "sound",
  },
    h("div", { class: "small secondary", text: "Only the groups that are missing, stale or partial are listed. Open the panel shown for the first item; Quick Update tracks just these gaps." }),
    missing.length === 0
      ? h("div", { class: "small", style: "color:var(--signal-green)", text: "Every intelligence group is current." })
      : h("div", { class: "missing-list" }, ...missing.slice(0, 10).map((item, index) => h("div", { class: "missing-row" },
        h("div", { class: "mono small", style: "color:var(--brass);width:18px", text: String(index + 1) }),
        h("div", { class: "grow" },
          h("div", { class: "title", text: item.title }),
          h("div", { class: "tiny", text: `${item.panel} · ${item.status}` }),
          h("div", { class: "small secondary", text: item.guidance }),
          item.missing?.length ? h("div", { class: "tiny check-missing", text: `Missing: ${item.missing.join(", ")}` }) : null)))),
    h("div", { class: "row-buttons" },
      h("button", { class: "brass", disabled: ui.backend.collectionBusy, onclick: () => backendCollectionStart("quick") }, "Collect these gaps"),
      h("button", { class: "quiet", onclick: () => { ui.backend.missingOpen = false; render(); } }, "Hide")));
  node.id = "collection-missing";
  return node;
}

function commandView() {
  const campaign = activeCampaign();
  const orders = activeOrders();
  const briefing = campaign.briefing;
  const provinces = campaign.provinces.filter((province) => province.isOwned);
  const friendly = campaign.armies.filter((army) => army.isFriendly);
  const units = friendly.reduce((sum, army) => sum + army.units.reduce((total, unit) => total + unit.count, 0), 0);
  const withMorale = provinces.filter((province) => typeof province.morale === "number");
  const morale = withMorale.length ? withMorale.reduce((sum, province) => sum + province.morale, 0) / withMorale.length : null;
  const critical = provinces.filter((province) => typeof province.morale === "number" && province.morale < engine.StrategyRules.criticalMorale);

  const fragment = document.createDocumentFragment();

  if (ui.firstRunOpen && !firstRunDismissed()) fragment.append(firstRunView());

  if (isBackendConnected()) {
    fragment.append(collectionControlPanel(campaign));
    if (ui.backend.missingOpen) {
      fragment.append(missingIntelligencePanel(campaign));
    }
  }

  const day = campaignDay(campaign);
  fragment.append(panel("National Status", day === null ? "Campaign" : `Day ${day}`, {
    status: briefing?.nationalStatus ?? "unknown",
  },
    h("div", { class: "figures" },
      figure("Provinces", provinces.length > 0 ? provinces.length : "—", provinces.length > 0 ? "held" : null),
      figure("Units", units > 0 ? units : "—", units > 0 ? "in the field" : null),
      figure("Morale", morale !== null ? `${Math.trunc(morale)}%` : "—", null, morale !== null ? moraleStatus(morale) : null),
      figure("Victory", campaign.nation.victoryPoints, "VP"),
    ),
    critical.length > 0 ? divider() : null,
    critical.length > 0 ? h("div", { class: "small", style: "color:var(--signal-red)" },
      `⚠ ${critical.length} province${critical.length === 1 ? "" : "s"} below ${Math.trunc(engine.StrategyRules.criticalMorale)}% morale: ${critical.slice(0, 3).map((province) => province.name).join(", ")}`) : null,
    provinces.length === 0 && campaign.armies.length === 0 ? divider() : null,
    provinces.length === 0 && campaign.armies.length === 0
      ? h("div", { class: "small muted", text: "No observations yet. Add them under Intel — type them in, or paste text copied from a game screenshot with iOS Live Text." })
      : null,
  ));

  if (isBackendConnected()) fragment.append(continuousCyclePanel(campaign));

  fragment.append(panel("Cabinet", `${engine.DEPARTMENTS.length} departments`, {},
    h("button", { class: "primary", onclick: () => conveneCabinet() }, "Convene the Cabinet"),
    h("div", { class: "tiny", text: store.settings.emergencyStopEngaged
      ? "Emergency stop is engaged. The cabinet will advise but propose no orders."
      : (isBackendConnected()
        ? "The Python backend computes the briefing from stored records. It cannot move a unit or spend a resource."
        : "The cabinet reads your campaign and submits orders. It cannot move a unit or spend a resource.") }),
  ));

  if (briefing) {
    fragment.append(panel("Chief of Staff", "Latest briefing", { status: briefing.nationalStatus },
      briefing.priorities.length === 0
        ? h("div", { class: "small secondary", text: "Nothing to report." })
        : briefing.priorities.slice(0, 5).map((line, index) => h("div", { class: "row" },
          h("div", { class: "mono small", style: "color:var(--brass-dim);width:18px", text: `${index + 1}.` }),
          h("div", { class: "grow small", text: line }))),
      briefing.conflicts.length > 0 ? divider() : null,
      briefing.conflicts.length > 0 ? h("div", { class: "small", style: "color:var(--signal-amber)" },
        `⚠ ${briefing.conflicts.length} departmental conflict${briefing.conflicts.length === 1 ? "" : "s"} resolved in the cabinet meeting.`) : null,
      divider(),
      h("div", { class: "row" },
        h("div", { class: "tiny", text: briefing.evidenceQuality.summary }),
        h("div", { class: "tiny", text: `${briefing.source === "python" ? "Python · " : ""}${relativeTime(briefing.generatedAt)}` })),
    ));
  }

  // Objectives
  fragment.append(objectivesPanel(campaign));

  // Reports
  fragment.append(h("h3", { class: "section-heading", text: "Reports" }),
    h("div", { class: "row-buttons" },
      h("button", { onclick: () => go("digest") }, "Campaign digest"),
      h("button", { onclick: () => go("changes") }, "Change review"),
      h("button", { onclick: () => go("orders") }, "Order Centre"),
      h("button", { onclick: () => go("intel") }, "Intelligence"),
      h("button", { onclick: () => go("settings") }, "Settings & backups"),
    ));

  if (!isStandalone() && !native.hasNativeHost) {
    fragment.append(h("div", { class: "install-tip" },
      "Install on iPhone: tap Share → Add to Home Screen in Safari. ",
      "Or install the Windows 11 desktop app from ",
      h("a", { href: RELEASES_URL, target: "_blank", rel: "noreferrer", style: "color:var(--brass)", text: "GitHub Releases" }),
      "."));
  }
  return fragment;
}

function isStandalone() {
  return window.matchMedia?.("(display-mode: standalone)")?.matches || window.navigator.standalone === true;
}

function continuousCyclePanel(campaign) {
  const cycle = ui.backend.cycle;
  const live = ui.backend.live || {};
  const fresh = freshnessLabel();
  const clock = ui.backend.clock || {};
  const observed = clock.lastObservationAt ? relativeTime(clock.lastObservationAt) : "never";
  const children = [
    h("div", { class: "small secondary", text: "Call of War runs in real time: there are no turns to wait for. LiveRecon reads what you show it, campaign memory is updated, and the ministries meet again whenever the picture changes." }),
    h("div", { class: "figures" },
      figure("Game day", clock.gameDay ?? "—", "in game"),
      figure("Speed", clock.gameSpeed ? `${clock.gameSpeed}×` : "—", "game speed"),
      figure("Read", observed, "last observation"),
      figure("Fresh", fresh.status === "sound" ? "yes" : fresh.status === "caution" ? "aging" : "stale", null, fresh.status)),
    h("div", { class: "tiny", text: fresh.text }),
    observedClockForm(clock),
    h("div", { class: "row" },
      h("div", { class: "grow small", text: live.running
        ? `Live observation is ${String(live.state || "observing")}${live.screen_label ? ` on ${live.screen_label}` : ""}.`
        : "Live observation is off. Start it to collect continuously while you play." }),
      h("button", { class: "quiet", onclick: () => { ui.tab = "intel"; render(); } }, "Open collection")),
  ];

  if (cycle) {
    const chief = cycle.chief || {};
    const verification = cycle.verification || {};
    children.push(divider());
    children.push(h("div", { class: "overline", text: "Chief of Staff — continuous report" }));
    children.push(h("div", { class: "small", text: chief.summary || "Nothing reported yet." }));
    const developments = chief.developments || [];
    if (developments.length) {
      for (const item of developments.slice(0, 4)) {
        children.push(h("div", { class: "row" },
          h("div", { class: "grow" },
            h("div", { class: "title", text: item.title }),
            h("div", { class: "tiny", text: `${engine.DEPARTMENT_SHORT[item.department] ?? item.department} · ${item.severity}${item.verified ? " · verified" : ""}` }))));
      }
    } else {
      children.push(h("div", { class: "small muted", text: "No new verified development since the previous pass." }));
    }
    children.push(h("div", { class: "tiny", text: `Inspector General: ${verification.verdict || "not run"} — ${verification.verified ?? 0} verified of ${verification.checked ?? 0} checked${verification.downgraded ? `, ${verification.downgraded} downgraded` : ""}.` }));
    children.push(h("div", { class: "tiny", text: `Pass finished ${relativeTime(cycle.createdAt)}. Every finding is advisory and changes no record.` }));
  } else {
    children.push(divider());
    children.push(h("div", { class: "small muted", text: "No analysis pass has run yet. It runs by itself as soon as campaign memory changes." }));
  }

  children.push(divider());
  children.push(h("div", { class: "row-buttons" },
    h("button", { class: "quiet", onclick: () => refreshContinuousCycle().then(() => render()) }, "Refresh report"),
    live.running
      ? h("button", { class: "quiet", onclick: () => backendLive("pause") }, "Pause observation")
      : h("button", { class: "green", onclick: () => backendLive("start") }, "Start observation")));
  return panel("Continuous Operations", "Real time", { status: cycle ? "sound" : "unknown" }, ...children);
}

function objectivesPanel(campaign) {
  if (isBackendConnected()) {
    return panel("Standing Objectives", "Python campaign profile", {},
      campaign.objectives.length
        ? campaign.objectives.map((objective) => h("div", { class: "row" }, h("div", { class: "grow small", text: objective })))
        : h("div", { class: "small muted", text: "None declared." }),
      h("div", { class: "tiny", text: "Read from the Python campaign profile. Every department reads these before it advises." }));
  }
  const input = h("input", { type: "text", placeholder: "e.g. Hold the Rhine line until day 30", "aria-label": "New objective" });
  const rows = campaign.objectives.map((objective, index) => h("div", { class: "row" },
    h("div", { class: "grow small", text: objective }),
    h("button", {
      class: "link", "aria-label": "Remove objective", onclick: () => {
        campaign.objectives.splice(index, 1);
        persistAndRender();
      },
    }, "✕")));
  return panel("Standing Objectives", "Supreme Commander", {},
    h("div", { class: "small secondary", text: "Every department reads these before it advises. Without one, they optimise against each other." }),
    rows.length ? rows : h("div", { class: "small muted", text: "None declared." }),
    h("div", { class: "form-row" }, input,
      h("button", {
        class: "brass", onclick: () => {
          const trimmed = input.value.trim();
          if (!trimmed) return;
          campaign.objectives.push(trimmed);
          persistAndRender();
        },
      }, "Add")),
  );
}

function conveneCabinet() {
  const campaign = activeCampaign();
  if (!campaign) return;
  if (isBackendConnected()) { refreshBackendBriefing(); return; }
  const briefing = engine.Cabinet.convene(campaign, Date.now(), catalogue);
  campaign.briefing = briefing;
  const drafted = engine.Cabinet.draftOrders(briefing, activeOrders(), store.settings, Date.now());
  if (drafted.length > 0) setOrders([...drafted, ...activeOrders()]);
  campaign.updatedAt = new Date().toISOString();
  persistAndRender();
  toast(store.settings.emergencyStopEngaged
    ? "Cabinet met. Emergency stop is engaged — no orders drafted."
    : `Cabinet met: ${briefing.findings.filter((finding) => finding.severity !== "sound").length} findings, ${drafted.length} new orders.`);
}



// MARK: - Cabinet

function cabinetView() {
  const campaign = activeCampaign();
  const briefing = campaign.briefing;
  const fragment = document.createDocumentFragment();
  if (isBackendConnected() && ui.backend.cycle) fragment.append(ministryPassPanel());
  if (!briefing) {
    fragment.append(emptyState("♟", "The cabinet has not met",
      "Convene the cabinet to have all eleven departments read your campaign and submit findings."));
    fragment.append(panel(null, null, {}, h("button", { class: "primary", onclick: conveneCabinet }, "Convene the Cabinet")));
    return fragment;
  }

  const strip = h("div", { class: "pill-row" });
  for (const department of engine.DEPARTMENTS) {
    strip.append(h("button", {
      class: `tab ${ui.selectedDepartment === department ? "active" : ""}`,
      onclick: () => { ui.selectedDepartment = department; render(); },
    }, engine.DEPARTMENT_SHORT[department] ?? department));
  }
  fragment.append(strip);

  if (ui.selectedDepartment === "Chief of Staff") {
    fragment.append(panel("Chief of Staff", "Briefing", { status: briefing.nationalStatus },
      h("div", { class: "small secondary", text: `Coordinating ${engine.DEPARTMENTS.length - 1} departments. ${briefing.findings.length} findings on file, ${briefing.findings.filter((finding) => finding.severity !== "sound").length} requiring attention.` }),
      h("button", {
        class: "brass", onclick: () => {
          const text = engine.briefingText(briefing, campaign.name);
          if (!text) { toast("No briefing on file yet. Convene the Cabinet first."); return; }
          copyText(text, "Briefing copied as text.");
        },
      }, "Copy briefing as text"),
      briefing.priorities.length ? divider() : null,
      briefing.priorities.length ? h("h3", { class: "section-heading", text: "Priority" }) : null,
      briefing.priorities.map((line, index) => h("div", { class: "row" },
        h("div", { class: "mono small", style: "color:var(--brass);width:16px", text: String(index + 1) }),
        h("div", { class: "grow small", text: line }))),
    ));
    if (briefing.conflicts.length === 0) {
      fragment.append(panel("Cabinet Discipline", "No conflicts", {},
        h("div", { class: "small secondary", text: "No two departments are proposing incompatible courses of action." })));
    } else {
      for (const conflict of briefing.conflicts) {
        fragment.append(panel(conflict.title, "Conflict", { status: "caution" },
          h("div", { class: "small secondary", text: conflict.detail }),
          h("div", { class: "pill-row" }, conflict.departments.map((department) => h("span", { class: "badge unknown", text: department }))),
          divider(),
          h("div", { class: "small", text: conflict.resolution }),
        ));
      }
    }
    const quality = briefing.evidenceQuality;
    fragment.append(panel("Evidence on File", "Provenance", {},
      h("div", { class: "figures" },
        figure("Observed", quality.observed, null, quality.observed > 0 ? "sound" : null),
        figure("Estimated", quality.estimated, null, quality.estimated > 0 ? "caution" : null),
        figure("Unreadable", quality.unreadable, null, quality.unreadable > 0 ? "critical" : null),
      ),
      h("div", { class: "tiny", text: "Observed figures came from your screen or an in-game report. Estimated figures are doctrine-adjusted from the published Allies tables. Unreadable panels are recorded as unreadable and never filled in." }),
    ));
  } else {
    const department = ui.selectedDepartment;
    const findings = briefing.findings.filter((finding) => finding.department === department);
    fragment.append(panel(department, "Department", {},
      h("div", { class: "small secondary", text: findings.length ? `${findings.length} finding${findings.length === 1 ? "" : "s"} from the latest briefing.` : "This department has nothing to report from the intelligence on file." })));
    if (findings.length === 0) {
      fragment.append(panel("No findings", null, {},
        h("div", { class: "small secondary", text: "That is not the same as a clean bill of health: it may mean the department lacks the observations to judge." })));
    }
    for (const finding of findings) {
      fragment.append(panel(finding.title, finding.severity === "sound" ? "Report" : finding.severity, { status: finding.severity, class: severityPanelClass(finding.severity) },
        h("div", { class: "small secondary", text: finding.detail }),
        h("div", { class: "row" },
          h("span", { class: "tiny", text: `CONFIDENCE ${confidenceLabel(finding.confidence).toUpperCase()}` }),
          h("span", { class: "tiny", text: finding.proposal ? `PROPOSAL · ${finding.evidence.length} EVIDENCE` : `${finding.evidence.length} EVIDENCE` })),
      ));
    }
  }
  return fragment;
}

function confidenceLabel(confidence) {
  if (confidence < 0.4) return "Low";
  if (confidence < 0.7) return "Moderate";
  return "High";
}

// MARK: - Orders

function newOrderForm() {
  const titleInput = h("input", { type: "text", placeholder: "e.g. Fortify the eastern border", "aria-label": "Order title" });
  const objectiveInput = h("input", { type: "text", placeholder: "What should be done, and where", "aria-label": "Order objective" });
  let department = "Chief of Staff";
  const departmentSelect = selectFrom(engine.DEPARTMENTS, department, (value) => { department = value; });
  return panel("Draft an Order", "Supreme Commander · advisory only", {},
    h("div", { class: "small secondary", text: "An order is advice for you: nothing here moves a unit until you approve it, and even then you carry it out yourself in the game." }),
    h("label", { class: "field" }, "Title", titleInput),
    h("label", { class: "field" }, "Objective", objectiveInput),
    h("label", { class: "field" }, "Department", departmentSelect),
    h("button", {
      class: "brass", onclick: () => {
        const title = titleInput.value.trim();
        if (!title) { toast("Give the order a title."); return; }
        const objective = objectiveInput.value.trim() || title;
        const draft = {
          id: engine.newId(),
          campaignID: activeCampaign()?.id ?? null,
          dedupeKey: `manual.${title.toLowerCase().replace(/[^a-z0-9]+/g, ".").slice(0, 60)}.${Date.now()}`,
          title, department, objective, affectedTargets: [], requiredResources: {},
          estimatedMinutes: 0, expectedBenefit: "", risk: "", confidence: 0.5,
          reasoning: "Written by the Supreme Commander.", evidence: [], status: "Pending",
          createdAt: new Date().toISOString(), expiresAt: null, decidedAt: null,
          commanderNote: null, guidedSteps: [], completedAt: null, failureReason: null, outcome: null,
        };
        if (isBackendConnected()) {
          const client = ui.backend.client;
          const campaign = activeCampaign();
          if (!client || !campaign) return;
          backendAction(() => client.createOrder(campaign.id, draft), "Order drafted. It waits for your decision.")
            .then((result) => { if (result?.order) { setOrders([result.order, ...activeOrders()]); saveStore(); render(); } });
          return;
        }
        setOrders([draft, ...activeOrders()]);
        persistAndRender();
        toast("Order drafted. It waits for your decision.");
      },
    }, "Add Order"));
}

function ordersView() {
  const fragment = document.createDocumentFragment();
  const orders = activeOrders();
  if (ui.orderDetailId) {
    const order = orders.find((item) => item.id === ui.orderDetailId);
    if (order) { fragment.append(orderDetailView(order)); return fragment; }
    ui.orderDetailId = null;
  }
  fragment.append(newOrderForm());
  if (orders.length === 0) {
    fragment.append(emptyState("☰", "No orders on file",
      isBackendConnected()
        ? "The Python backend has no order for this round yet. Orders are shared through its order memory; nothing here moves a unit until you approve it, and even then it is you who carries it out."
        : "The cabinet drafts orders when it meets. Nothing here moves a unit until you approve it, and even then it is you who carries it out."));
    return fragment;
  }
  if (store.settings.emergencyStopEngaged) {
    fragment.append(h("div", { class: "banner critical", text: "Emergency stop engaged. No order can be approved until it is released." }));
  }
  for (const status of engine.ORDER_STATUSES) {
    const group = orders.filter((order) => order.status === status);
    if (group.length === 0) continue;
    fragment.append(h("h3", { class: "section-heading", text: `${status} · ${group.length}` }));
    for (const order of group) {
      fragment.append(h("button", {
        class: "panel", style: "text-align:left",
        onclick: () => { ui.orderDetailId = order.id; render(); window.scrollTo(0, 0); },
      },
        h("div", { class: "row", style: "width:100%" },
          h("div", { class: "grow" },
            h("div", { class: "title", text: order.title }),
            h("div", { class: "tiny", text: `${order.department} · ${confidenceLabel(order.confidence)} · ${estimatedDuration(order.estimatedMinutes)}` })),
          h("span", { class: `badge ${statusOfOrder(order.status)}`, text: order.status.toUpperCase() })),
      ));
    }
  }
  return fragment;
}

function estimatedDuration(minutes) {
  if (!minutes || minutes <= 0) return "Immediate";
  const hours = Math.trunc(minutes / 60);
  const rest = minutes % 60;
  if (hours === 0) return `${rest}m`;
  if (rest === 0) return `${hours}h`;
  return `${hours}h ${rest}m`;
}

function orderById(id) { return activeOrders().find((order) => order.id === id) ?? null; }

function patchOrder(id, change, message) {
  const orders = activeOrders().map((order) => (order.id === id ? { ...order, ...change(order) } : order));
  setOrders(orders);
  persistAndRender();
  if (message) toast(message);
}

function approveOrder(id) {
  if (store.settings.emergencyStopEngaged) { toast("Emergency stop is engaged. Release it under Settings to approve orders."); return; }
  if (isBackendConnected()) { backendDecideOrder(id, { decision: "approve" }, "Order approved. Follow the guided steps to carry it out."); return; }
  patchOrder(id, () => ({ status: "Approved", decidedAt: new Date().toISOString() }), "Order approved. Follow the guided steps to carry it out.");
}
function rejectOrder(id, note) {
  if (isBackendConnected()) { backendDecideOrder(id, { decision: "reject", note: note.trim() }, "Order rejected."); return; }
  patchOrder(id, () => ({ status: "Rejected", decidedAt: new Date().toISOString(), commanderNote: note.trim() ? note : null }), "Order rejected.");
}
function modifyAndApprove(id, objective, note) {
  if (store.settings.emergencyStopEngaged) { toast("Emergency stop is engaged. Release it under Settings to approve orders."); return; }
  if (isBackendConnected()) { backendDecideOrder(id, { decision: "approve", objective: objective.trim(), note: note.trim() }, "Order modified and approved."); return; }
  patchOrder(id, () => ({ objective: objective.trim() || orderById(id)?.objective, commanderNote: note.trim() ? note : null, status: "Approved", decidedAt: new Date().toISOString() }), "Order modified and approved.");
}
function deferOrder(id) {
  if (isBackendConnected()) { backendDecideOrder(id, { decision: "defer" }, "Order deferred, awaiting more intelligence."); return; }
  patchOrder(id, () => ({ status: "Awaiting Information" }), "Order deferred, awaiting more intelligence.");
}
function markInProgress(id) {
  if (isBackendConnected()) { backendDecideOrder(id, { decision: "start" }, "Order marked in progress."); return; }
  patchOrder(id, () => ({ status: "In Progress" }), "Order marked in progress.");
}
function markCompleted(id) {
  if (isBackendConnected()) { backendDecideOrder(id, { decision: "complete" }, "Order recorded as completed."); return; }
  patchOrder(id, () => ({ status: "Completed", completedAt: new Date().toISOString() }), "Order recorded as completed.");
}
function markFailed(id, reason) {
  if (isBackendConnected()) { backendDecideOrder(id, { decision: "fail", reason: reason.trim() || "Reported failed by the Supreme Commander." }, "Order recorded as failed."); return; }
  patchOrder(id, () => ({ status: "Failed", failureReason: reason.trim() || "Reported failed by the Supreme Commander.", completedAt: new Date().toISOString() }), "Order recorded as failed.");
}
function recordOutcome(id, outcome) {
  const order = orderById(id);
  if (!order) return;
  if (order.status !== "Approved" && order.status !== "Completed") { toast("An outcome can be recorded on an approved or completed order."); return; }
  const message = outcome === "Achieved" ? "Outcome recorded as achieved."
    : outcome === "Not Achieved" ? "Outcome recorded as not achieved."
      : "Outcome recorded as unknown: the benefit could not be told.";
  if (isBackendConnected()) { backendDecideOrder(id, { outcome }, message); return; }
  patchOrder(id, () => ({ outcome }), message);
}

function orderDetailView(order) {
  const campaign = activeCampaign();
  const fragment = document.createDocumentFragment();
  const expired = order.status === "Pending" && order.expiresAt && Date.now() > engine.toMs(order.expiresAt);
  fragment.append(panel(order.title, order.status, {},
    h("button", { class: "link", style: "text-align:left", onclick: () => { ui.orderDetailId = null; render(); } }, "← Orders"),
    h("div", { class: "small", text: order.objective }),
  ));

  const rows = [
    ["Responsible", order.department],
    order.affectedTargets.length ? ["Affected", order.affectedTargets.join(", ")] : null,
    ["Duration", estimatedDuration(order.estimatedMinutes)],
    ["Confidence", confidenceLabel(order.confidence)],
    order.status === "Pending" && order.expiresAt ? ["Expires", formatDate(order.expiresAt)] : null,
  ].filter(Boolean);
  fragment.append(panel("The Cabinet's Case", null, {}, rows.map(([label, value]) => labelled(label, value))));

  fragment.append(panel("Expected Benefit", null, {},
    h("div", { class: "small secondary", text: order.expectedBenefit || "Not stated." })));
  fragment.append(panel("Risk", null, {},
    h("div", { class: "small secondary", text: order.risk || "Not stated." })));
  fragment.append(panel("Reasoning", null, {},
    h("div", { class: "small secondary", text: order.reasoning || "Not stated." }),
    h("div", { class: "tiny", text: order.evidence.length ? `Rests on ${order.evidence.length} recorded observation${order.evidence.length === 1 ? "" : "s"}.` : "No specific observation is cited for this order." })));

  const review = engine.buildActionReview(campaign, order);
  fragment.append(panel("Supporting Records", "Action Review", { status: review.records.length ? "sound" : "unknown" },
    h("div", { class: "tiny", text: "Records, captured facts and screenshots behind this recommendation. Read-only: nothing here changes an observation." }),
    review.records.length === 0
      ? h("div", { class: "small muted", text: "No record or captured fact supports this recommendation yet. Capture the relevant game panel or collect intelligence first." })
      : review.records.slice(0, 12).map((record) => h("div", { class: "row" },
        h("div", { class: "grow" },
          h("div", { class: "title" }, `${record.title} `, h("span", { class: "badge unknown", text: record.kind.toUpperCase() })),
          h("div", { class: "tiny", text: String(record.detail ?? "").slice(0, 220) }),
          h("div", { class: "tiny", text: record.observedAt ? `Observed ${formatDate(record.observedAt)}` : "Observation time not recorded" })))),
    review.screenshots.length ? divider() : null,
    review.screenshots.length ? h("div", { class: "overline", text: "Screenshots" }) : null,
    review.screenshots.length ? h("div", { class: "capture-thumbs" }, ...review.screenshots.slice(0, 6).map((shot) => h("figure", { class: "capture-thumb" },
      h("img", { src: shot.image, alt: `Captured ${shot.panel} at ${formatDate(shot.capturedAt)}`, loading: "lazy" }),
      h("figcaption", { class: "tiny", text: `${shot.panel} · ${formatDate(shot.capturedAt)}` })))) : null));
  fragment.append(panel("Uncertainty and Missing Information", "Action Review", { status: review.missing.length ? "caution" : "sound" },
    labelled("Confidence", `${review.uncertainty.label} (${Math.round(review.uncertainty.confidence * 100)}%)`),
    h("div", { class: "small secondary", text: review.uncertainty.note }),
    review.missing.length
      ? h("div", { class: "missing-list" }, ...review.missing.slice(0, 10).map((item) => h("div", { class: "missing-row tiny", text: item })))
      : h("div", { class: "tiny", text: "No missing information was detected for this recommendation." }),
    divider(),
    h("div", { class: "overline", text: "Applicable Rules" }),
    ...review.rules.map((rule) => h("div", { class: "row" },
      h("div", { class: "grow" },
        h("div", { class: "title" }, `${rule.title} `, h("span", { class: `badge ${rule.status === "verified" ? "sound" : rule.status === "mismatch" ? "critical" : "caution"}`, text: rule.status.toUpperCase() })),
        h("div", { class: "tiny", text: String(rule.official).slice(0, 220) }))))));

  if (order.commanderNote) {
    fragment.append(panel("Your Note", "Supreme Commander", {}, h("div", { class: "small", text: order.commanderNote })));
  }

  if (order.status === "Failed" && order.failureReason) {
    fragment.append(panel("Recorded Failure", null, { status: "critical" }, h("div", { class: "small secondary", text: order.failureReason })));
  }

  // Guided execution
  if ((order.status === "Approved" || order.status === "In Progress") && order.guidedSteps?.length) {
    fragment.append(panel("Guided Execution", "You carry this out", { status: "caution" },
      h("div", { class: "small secondary", text: "War Cabinet cannot act in the game. Work through these steps yourself, then record the outcome." }),
      order.guidedSteps.map((step, index) => {
        const checked = ui.checkedSteps.has(step.id);
        return h("button", {
          class: "step", onclick: () => {
            if (checked) ui.checkedSteps.delete(step.id); else ui.checkedSteps.add(step.id);
            render();
          },
        },
          h("span", { class: `box ${checked ? "checked" : ""}`, text: checked ? "✓" : "" }),
          h("span", { class: "grow" },
            h("span", { class: "instruction", text: `${index + 1}. ${step.instruction}` }), h("br"),
            h("span", { class: "where", text: step.location }), h("br"),
            h("span", { class: "expect", text: `Expect: ${step.expectedResult}` })));
      }),
    ));
  }

  if (order.status === "Approved" || order.status === "Completed") {
    fragment.append(panel("Outcome", "Supreme Commander", { status: order.outcome === "Achieved" ? "sound" : order.outcome === "Not Achieved" ? "caution" : "unknown" },
      h("div", { class: "small secondary", text: "Record whether this order achieved the benefit it promised. This is your judgement, kept on the order — it is not an observation, and an order left without one counts neither way." }),
      order.outcome ? labelled("Recorded", order.outcome) : null,
      h("div", { class: "row-buttons" }, engine.ORDER_OUTCOMES.map((outcome) => h("button", {
        class: outcome === order.outcome ? "brass" : "quiet",
        onclick: () => recordOutcome(order.id, outcome),
      }, outcome))),
    ));
  }

  // Decisions
  if (order.status === "Pending") {
    const disabled = store.settings.emergencyStopEngaged || Boolean(expired);
    if (expired) fragment.append(h("div", { class: "banner critical", text: "This order has passed its expiry and can no longer be approved." }));
    fragment.append(panel("Decision", null, {},
      h("button", { class: "green", disabled, onclick: () => approveOrder(order.id) }, "Approve"),
      h("button", { class: "quiet", onclick: () => { deferOrder(order.id); } }, "Defer"),
    ));

    const objectiveInput = h("textarea", { "aria-label": "Revised objective" });
    objectiveInput.value = order.objective;
    const noteInput = h("input", { type: "text", placeholder: "Your note (optional)", "aria-label": "Your note" });
    fragment.append(panel("Modify and Approve", null, {},
      h("label", { class: "field" }, "Objective", objectiveInput),
      noteInput,
      h("button", { class: "brass", disabled, onclick: () => modifyAndApprove(order.id, objectiveInput.value, noteInput.value) }, "Modify and Approve"),
    ));

    const rejectNote = h("input", { type: "text", placeholder: "Reason (optional)", "aria-label": "Reject reason" });
    fragment.append(panel("Reject", null, {},
      h("div", { class: "small secondary", text: "Rejecting keeps the order on file so the cabinet can learn what you will not accept." }),
      rejectNote,
      h("button", { class: "danger", onclick: () => rejectOrder(order.id, rejectNote.value) }, "Reject Order"),
    ));
  } else if (order.status === "Awaiting Information") {
    fragment.append(h("div", { class: "panel" },
      h("div", { class: "small muted", text: "Re-convene the cabinet once you have the intelligence this order needed." })));
  } else if (order.status === "Approved" || order.status === "In Progress") {
    const failureInput = h("input", { type: "text", placeholder: "What happened?", "aria-label": "Failure reason" });
    fragment.append(panel("Record the Result", null, {},
      h("div", { class: "row-buttons" },
        h("button", { class: "green", onclick: () => markCompleted(order.id) }, "Completed"),
        order.status === "Approved" ? h("button", { class: "quiet", onclick: () => markInProgress(order.id) }, "Mark as In Progress") : null,
      ),
      failureInput,
      h("button", { class: "danger", onclick: () => markFailed(order.id, failureInput.value) }, "Failed"),
    ));
  }
  return fragment;
}

// MARK: - Intelligence

function intelView() {
  const campaign = activeCampaign();
  const fragment = document.createDocumentFragment();
  if (ui.dossierProvinceId) {
    const province = campaign.provinces.find((item) => item.id === ui.dossierProvinceId);
    if (province) return dossierView(province);
    ui.dossierProvinceId = null;
  }
  if (ui.dossierArmyId) {
    const army = campaign.armies.find((item) => item.id === ui.dossierArmyId);
    if (army) return armyDossierView(army);
    ui.dossierArmyId = null;
  }
  const orders = activeOrders();
  fragment.append(backendPanel());
  if (isBackendConnected()) fragment.append(diagnosticsPanel());

  // Provinces
  if (campaign.provinces.length) {
    fragment.append(panel("Provinces", `${campaign.provinces.length} on file`, {},
      campaign.provinces.map((province) => h("button", {
        class: "row", style: "width:100%;border:0;background:none;text-align:left;min-height:0;padding:6px 0",
        onclick: () => { ui.dossierProvinceId = province.id; render(); window.scrollTo(0, 0); },
      },
        h("span", { class: "grow" },
          h("span", { class: "title" }, province.name, province.isCapital ? " ★ " : " ", provenanceBadge(province.provenance)), h("br"),
          h("span", { class: "tiny", text: `${engine.TERRAIN_DISPLAY[province.terrain] ?? province.terrain} · ${typeof province.morale === "number" ? `${Math.trunc(province.morale)}% morale` : "morale not observed"}${province.produces ? ` · ${engine.resourceName(province.produces)}` : ""}` })),
        h("span", { class: "status", style: `color:var(--signal-${moraleColorName(province.morale)});padding-top:4px`, text: "●" }),
        h("span", { class: "tiny", style: "padding-top:3px", text: "›" }),
      )),
      h("button", { class: "danger", onclick: () => { campaign.provinces = []; ui.dossierProvinceId = null; persistAndRender(); } }, "Clear Province Records"),
    ));
  }

  // Armies
  if (campaign.armies.length) {
    fragment.append(panel("Armies", `${campaign.armies.length} on file`, {},
      campaign.armies.map((army) => {
        const total = army.units.reduce((sum, unit) => sum + unit.count, 0);
        return h("button", {
          class: "row", style: "width:100%;border:0;background:none;text-align:left;min-height:0;padding:6px 0",
          onclick: () => { ui.dossierArmyId = army.id; render(); window.scrollTo(0, 0); },
        },
          h("div", { class: "grow" },
            h("div", { class: "title", text: army.name }),
            h("div", { class: "tiny", text: army.units.length ? army.units.map((unit) => `${unit.unit} ×${unit.count}`).join(", ") : "No units on file" })),
          h("div", { class: "mono small", style: "color:var(--brass)", text: `${total} units` }),
          h("span", { class: "tiny", style: "padding-top:3px", text: "›" }),
        );
      }),
      h("button", { class: "danger", onclick: () => { campaign.armies = []; ui.dossierArmyId = null; persistAndRender(); } }, "Clear Army Records"),
    ));
  }

  fragment.append(pasteTextPanel());

  if ((campaign.intel ?? []).length) {
    fragment.append(panel("Reports", `${campaign.intel.length} on file`, {},
      campaign.intel.map((report) => h("div", { class: "row" },
        h("div", { class: "grow" },
          h("div", { class: "title", text: report.subject }),
          h("div", { class: "small secondary", text: report.summary }),
          h("div", { class: "tiny", text: `${report.source} · ${report.isConfirmed ? "confirmed" : "inference"}` }))))));
  }

  if (campaign.economy && engine.isUsableProvenance(campaign.economy.provenance)) {
    const economy = campaign.economy;
    fragment.append(panel("Resources", "Observed", { status: "sound" },
      engine.RESOURCE_KEYS.map((resource) => {
        const stock = economy.stock?.[resource];
        const income = economy.hourlyIncome?.[resource];
        return h("div", { class: "row" },
          h("div", { class: "grow small", text: engine.resourceName(resource) }),
          h("div", { class: "mono small", text: stock == null ? "—" : engine.StrategyRules.compactFigure(stock) }),
          income == null ? null : h("div", { class: "mono tiny", style: `width:74px;text-align:right;color:var(--signal-${income >= 0 ? "green" : "red"})`, text: `${income >= 0 ? "+" : ""}${engine.StrategyRules.compactFigure(income)}/h` }));
      })));
  }

  if ((campaign.research ?? []).length) {
    fragment.append(panel("Research Tree", `${campaign.research.length} entries on file`, {},
      [...campaign.research].sort((a, b) => a.dayOfAvailability - b.dayOfAvailability || a.unit.localeCompare(b.unit)).map((entry) => h("div", { class: "row" },
        h("div", { class: "grow" },
          h("div", { class: "title" }, `${entry.unit} L${entry.level} `, provenanceBadge(entry.provenance)),
          h("div", { class: "tiny", text: `Available day ${entry.dayOfAvailability} · ${Object.entries(entry.cost).map(([resource, value]) => `${engine.resourceName(resource)} ${Math.trunc(value)}`).join(", ")}` })),
        h("div", { class: "mono small", style: "color:var(--brass)", text: `D${entry.dayOfAvailability}` }))),
      h("button", { class: "danger", onclick: () => { campaign.research = []; persistAndRender(); } }, "Clear Research Records"),
    ));
  }

  if ((campaign.diplomacy ?? []).length) {
    fragment.append(panel("Diplomacy", `${campaign.diplomacy.length} nations on file`, {},
      [...campaign.diplomacy].sort((a, b) => a.nation.localeCompare(b.nation)).map((entry) => h("div", { class: "row" },
        h("div", { class: "grow" }, h("span", { class: "title", text: entry.nation }), " ", provenanceBadge(entry.provenance)),
        h("span", { class: `badge ${relationClass(entry.relation)}`, text: entry.relation.toUpperCase() }))),
      h("button", { class: "danger", onclick: () => { campaign.diplomacy = []; persistAndRender(); } }, "Clear Diplomacy Records"),
    ));
  }

  if ((campaign.market ?? []).length) {
    fragment.append(panel("Market", `${campaign.market.length} offers on file`, {},
      campaign.market.map((offer) => h("div", { class: "row" },
        h("div", { class: "grow" },
          h("div", { class: "title" }, `${offer.direction} ${engine.resourceName(offer.resource)} `, provenanceBadge(offer.provenance)),
          h("div", { class: "tiny", text: `${engine.StrategyRules.compactFigure(offer.quantity)} for ${engine.StrategyRules.compactFigure(offer.price)}` })),
        h("span", { class: `badge ${offer.direction === "Buy" ? "buy" : "sell"}`, text: offer.direction.toUpperCase() }))),
      h("button", { class: "danger", onclick: () => { campaign.market = []; persistAndRender(); } }, "Clear Market Offers"),
    ));
  }

  fragment.append(manualProvinceForm(campaign));
  fragment.append(manualArmyForm(campaign, orders));
  fragment.append(manualEconomyForm(campaign));
  fragment.append(manualResearchForm(campaign));
  fragment.append(manualDiplomacyForm(campaign));
  fragment.append(manualMarketForm(campaign));
  return fragment;
}

function moraleColorName(morale) {
  const status = moraleStatus(morale);
  if (status === "critical") return "red";
  if (status === "caution") return "amber";
  if (status === "unknown") return "slate";
  return "green";
}
function relationClass(relation) {
  if (relation === "War") return "critical";
  if (relation === "Coalition" || relation === "Alliance") return "sound";
  return "caution";
}

function pasteTextPanel() {
  const campaign = activeCampaign();
  const textarea = h("textarea", {
    placeholder: "Paste text copied from a game screenshot (e.g. iPhone Live Text: select the text in Photos → Copy). One text block per line.",
    oninput: (event) => { ui.pasteText = event.target.value; },
  });
  textarea.value = ui.pasteText;
  const sourceSelect = selectFrom(["Auto", ...engine.PANEL_KINDS], ui.pastePanel, (value) => { ui.pastePanel = value; });
  const readButton = h("button", {
    class: "brass", onclick: () => readPastedText(),
  }, "Read Text");

  const children = [
    h("div", { class: "small secondary", text: isBackendConnected()
      ? "Read a game panel from text you copied off a screenshot. While connected, the text goes to the local Python backend on loopback; nothing leaves this PC."
      : "Read a game panel from text you copied off a screenshot. Nothing is uploaded: classification and extraction run on this device." }),
    textarea,
    h("div", { class: "form-row" }, sourceSelect, readButton),
  ];
  if (native.hasNativeHost) {
    children.push(h("button", {
      class: "quiet", onclick: () => {
        native.readScreenshot().then((file) => {
          if (!file) return;
          ui.pasteText = file.lines.join("\n");
          ui.pastePanel = "Auto";
          ui.pasteSource = file.name;
          readPastedText();
        }).catch((error) => toast(String(error.message || error)));
      },
    }, "Read Screenshot with Windows OCR (native)"));
  }
  if (ui.pasteSource) {
    children.push(h("div", { class: "tiny", text: `Text came from ${ui.pasteSource}.` }));
  }
  if (ui.pasteResult) {
    const { kind, result, classification } = ui.pasteResult;
    const lines = [];
    if (kind === "Unrecognised") {
      lines.push(h("div", { class: "small secondary", text: "The text matched no known panel. Choose the panel yourself from the menu above, then read it again." }));
    } else {
      if (classification?.kind !== kind && classification?.kind !== "Unrecognised") {
        lines.push(h("div", { class: "tiny", text: `Classifier read this as ${classification.kind}; read as ${kind}${classification.isAmbiguous ? " (ambiguous)" : ""}.` }));
      }
      const counts = [
        result.provinces.length ? `${result.provinces.length} province${result.provinces.length === 1 ? "" : "s"}` : null,
        result.armies.length ? `${result.armies.length} arm${result.armies.length === 1 ? "y" : "ies"}` : null,
        result.economy ? "resources" : null,
        result.production.length ? `${result.production.length} queue entr${result.production.length === 1 ? "y" : "ies"}` : null,
        result.intel.length ? `${result.intel.length} report${result.intel.length === 1 ? "" : "s"}` : null,
        result.research.length ? `${result.research.length} research entr${result.research.length === 1 ? "y" : "ies"}` : null,
        result.diplomacy.length ? `${result.diplomacy.length} relation${result.diplomacy.length === 1 ? "" : "s"}` : null,
        result.market.length ? `${result.market.length} market offer${result.market.length === 1 ? "" : "s"}` : null,
      ].filter(Boolean);
      lines.push(h("div", { class: "small", text: `${kind}: ${counts.length ? counts.join(", ") : "nothing readable"}.` }));
      if (result.provinces.length) lines.push(h("div", { class: "tiny", text: result.provinces.map((province) => `${province.name} (${Math.trunc(province.morale)}% morale)`).join(" · ") }));
      if (result.armies.length) lines.push(h("div", { class: "tiny", text: result.armies.flatMap((army) => army.units.map((unit) => `${unit.unit} L${unit.level} ×${unit.count}`)).join(" · ") }));
      if (result.research.length) lines.push(h("div", { class: "tiny", text: result.research.map((entry) => `${entry.unit} L${entry.level} day ${entry.dayOfAvailability}`).join(" · ") }));
      if (result.diplomacy.length) lines.push(h("div", { class: "tiny", text: result.diplomacy.map((entry) => `${entry.nation}: ${entry.relation}`).join(" · ") }));
      if (result.market.length) lines.push(h("div", { class: "tiny", text: result.market.map((offer) => `${offer.direction} ${engine.resourceName(offer.resource)} ${engine.StrategyRules.compactFigure(offer.quantity)} @ ${engine.StrategyRules.compactFigure(offer.price)}`).join(" · ") }));
    }
    for (const field of result.unreadableFields) {
      lines.push(h("div", { class: "small", style: "color:var(--signal-amber)", text: field }));
    }
    lines.push(h("div", { class: "row-buttons" },
      h("button", {
        class: "green", disabled: !result || result.recordCount === 0, onclick: () => {
          const applied = applyExtraction(result);
          ui.pasteResult = null;
          ui.pasteText = "";
          ui.pasteSource = "";
          campaign.updatedAt = new Date().toISOString();
          persistAndRender();
          toast(`Applied ${applied} record${applied === 1 ? "" : "s"}.`);
        },
      }, "Apply to Round"),
      h("button", { class: "quiet", onclick: () => { ui.pasteResult = null; render(); } }, "Discard"),
    ));
    children.push(divider(), ...lines);
  }
  if (ui.backend.pasteOutcome) {
    const outcome = ui.backend.pasteOutcome;
    const lines = [];
    lines.push(h("div", { class: "small", text: `${outcome.label || outcome.screen}: ${outcome.status === "stored"
      ? `${outcome.added} new, ${outcome.matched} matched, ${outcome.conflicts} conflict(s)`
      : (outcome.note || "nothing stored")}` }));
    if ((outcome.records || []).length) {
      lines.push(h("div", { class: "tiny", text: outcome.records.slice(0, 6).map((item) => `${item.subject}${item.attribute ? ` ${item.attribute}` : ""}: ${item.value ?? "—"}`).join(" · ") }));
    }
    if (outcome.status === "stored") {
      lines.push(h("div", { class: "tiny", text: `${outcome.provisional ?? 0} provisional reading(s) and ${outcome.openConflicts ?? 0} open conflict(s) are now in the Python database.` }));
    }
    lines.push(h("div", { class: "row-buttons" },
      h("button", { class: "green", onclick: () => { ui.backend.pasteOutcome = null; ui.pasteResult = null; ui.pasteText = ""; ui.pasteSource = ""; render(); } }, "Clear"),
      h("button", { class: "quiet", onclick: () => { ui.backend.pasteOutcome = null; render(); } }, "Dismiss")));
    children.push(divider(), ...lines);
  }
  return panel("Read Pasted Text", isBackendConnected() ? "Intelligence · Python" : "Intelligence", {}, ...children);
}

function readPastedText() {
  if (isBackendConnected()) { backendReadPastedText(); return; }
  const campaign = activeCampaign();
  const lines = ui.pasteText.split(/\r?\n/).map((line) => line.trim()).filter((line) => line.length > 0);
  if (lines.length === 0) { toast("Paste some text first."); return; }
  const classification = engine.classifyPanel(lines);
  const kind = ui.pastePanel === "Auto" ? classification.kind : ui.pastePanel;
  const result = kind === "Unrecognised" ? null : engine.extract(lines, kind, campaign.nation.doctrine, Date.now(), catalogue);
  ui.pasteResult = { kind, result, classification };
  render();
}

function applyExtraction(result) {
  const campaign = activeCampaign();
  let applied = 0;
  if (!result) return 0;
  if (result.economy) { campaign.economy = result.economy; applied += 1; }
  if (result.provinces.length) {
    for (const incoming of result.provinces) {
      const index = campaign.provinces.findIndex((province) => province.name.toLowerCase() === incoming.name.toLowerCase());
      if (index >= 0) campaign.provinces[index] = { ...incoming, id: campaign.provinces[index].id };
      else campaign.provinces.push(incoming);
    }
    applied += result.provinces.length;
  }
  if (result.armies.length) { campaign.armies.push(...result.armies); applied += result.armies.length; }
  if (result.production.length) { campaign.production.push(...result.production); applied += result.production.length; }
  if (result.intel.length) { campaign.intel.push(...result.intel); applied += result.intel.length; }
  if (result.research.length) {
    for (const entry of result.research) {
      campaign.research = (campaign.research ?? []).filter((existing) => !(existing.unit.toLowerCase() === entry.unit.toLowerCase() && existing.level === entry.level));
      campaign.research.push(entry);
    }
    applied += result.research.length;
  }
  if (result.diplomacy.length) {
    for (const entry of result.diplomacy) {
      campaign.diplomacy = (campaign.diplomacy ?? []).filter((existing) => existing.nation.toLowerCase() !== entry.nation.toLowerCase());
      campaign.diplomacy.push(entry);
    }
    applied += result.diplomacy.length;
  }
  if (result.market.length) {
    for (const offer of result.market) {
      campaign.market = (campaign.market ?? []).filter((existing) => !(existing.resource === offer.resource && existing.direction === offer.direction && existing.quantity === offer.quantity && existing.price === offer.price));
      campaign.market.push(offer);
    }
    applied += result.market.length;
  }
  return applied;
}

// MARK: - Province dossier

function dossierView(province) {
  const campaign = activeCampaign();
  const dossier = engine.buildDossier(province, activeOrders(), campaign.briefing);
  const fragment = document.createDocumentFragment();
  const status = moraleStatus(province.morale);
  const moraleText = typeof province.morale === "number" ? `${Math.trunc(province.morale)}%` : "—";
  fragment.append(panel(province.name, "Province", { status },
    h("button", { class: "link", style: "text-align:left", onclick: () => { ui.dossierProvinceId = null; render(); } }, "← Intelligence"),
    h("div", { class: "row" },
      h("div", { class: "mono", style: `font-size:28px;font-weight:500;color:var(--signal-${moraleColorName(province.morale)})`, text: moraleText }),
      h("div", { class: "grow", style: "padding-left:10px" },
        h("div", { class: "overline", text: "Morale" }),
        h("div", { class: "small", text: engine.TERRAIN_DISPLAY[province.terrain] ?? province.terrain })),
      province.isCapital ? h("span", { style: "color:var(--brass)", text: "★" }) : null,
      provenanceBadge(province.provenance)),
    divider(),
    h("div", { class: "figures" },
      figure("Buildings", dossier.buildings.length, "known"),
      figure("Open Orders", dossier.openOrders.length, "name it"),
      dossier.briefingAt === null ? figure("Findings", "—", "no briefing") : figure("Findings", dossier.findings.length, "name it", dossier.findings.length ? "caution" : null),
    ),
    divider(),
    labelled("Produces", province.produces ? engine.resourceName(province.produces) : "Nothing recorded"),
    labelled("Confirmed", formatDate(province.observedAt)),
    labelled("Source", province.provenance),
  ));

  fragment.append(panel("Buildings", dossier.buildings.length ? `${dossier.buildings.length} known` : "None known", {},
    dossier.buildings.length === 0
      ? h("div", { class: "small muted", text: "No building has been recorded in this province. That is an absence of observation, not a statement that the province is empty." })
      : dossier.buildings.map((building) => h("div", { class: "row" },
        h("div", { class: "grow small", text: building.name }),
        h("div", { class: "mono small", style: `color:var(--signal-${building.level >= building.maxLevel ? "green" : "amber"})`, text: building.level > 0 ? `Level ${building.level} of ${building.maxLevel}` : "Level not recorded" })))));

  fragment.append(panel("Open Orders", dossier.openOrders.length ? `${dossier.openOrders.length} name it` : "None name it", {},
    dossier.openOrders.length === 0
      ? h("div", { class: "small muted", text: "No open order names this province. Pending, approved and in-progress orders are checked; decided orders are not listed here." })
      : dossier.openOrders.map((order) => h("div", { class: "row" },
        h("span", { class: `badge ${statusOfOrder(order.status)}`, text: order.status.toUpperCase() }),
        h("div", { class: "grow" },
          h("div", { class: "title", text: order.title }),
          h("div", { class: "tiny", text: order.department }))))));

  const findingStatus = dossier.briefingAt === null ? "unknown" : dossier.findings.length === 0 ? "sound" : engine.StrategyRules.worst(dossier.findings.map((finding) => finding.severity));
  fragment.append(panel("Findings", dossier.briefingAt === null ? "Cabinet has not met" : "Latest briefing", { status: findingStatus },
    dossier.briefingAt !== null ? h("div", { class: "tiny", text: `From the briefing of ${formatDate(dossier.briefingAt)}.` }) : null,
    dossier.briefingAt === null
      ? h("div", { class: "small muted", text: "The cabinet has not met in this session, so there are no findings to show. Convene it from the Command tab." })
      : dossier.findings.length === 0
        ? h("div", { class: "small muted", text: "No finding in the latest briefing names this province." })
        : dossier.findings.map((finding) => h("div", { class: "row" },
          h("div", { class: "grow" },
            h("div", { class: "title", text: finding.title }),
            h("div", { class: "tiny", text: `${engine.DEPARTMENT_SHORT[finding.department] ?? finding.department} · ${finding.severity}` }))))));
  return fragment;
}

// MARK: - Army dossier

function armyDossierView(army) {
  const campaign = activeCampaign();
  const dossier = engine.buildArmyDossier(army, activeOrders(), campaign.briefing);
  const fragment = document.createDocumentFragment();
  fragment.append(panel(army.name, army.isFriendly ? "Army · friendly" : "Army · enemy", {},
    h("button", { class: "link", style: "text-align:left", onclick: () => { ui.dossierArmyId = null; render(); } }, "← Intelligence"),
    h("div", { class: "row" },
      h("div", { class: "mono", style: "font-size:28px;font-weight:500;color:var(--brass)", text: String(dossier.totalUnits) }),
      h("div", { class: "grow", style: "padding-left:10px" },
        h("div", { class: "overline", text: "Units" }),
        h("div", { class: "small", text: army.owner || "Owner not recorded" })),
      provenanceBadge(army.provenance)),
    divider(),
    h("div", { class: "figures" },
      figure("Units", dossier.totalUnits, "on file"),
      figure("Types", dossier.units.length, "listed"),
      figure("Open Orders", dossier.openOrders.length, "name it"),
      dossier.briefingAt === null ? figure("Findings", "—", "no briefing") : figure("Findings", dossier.findings.length, "name it", dossier.findings.length ? "caution" : null),
    ),
    divider(),
    labelled("Doctrine", army.doctrine || "Not recorded"),
    labelled("Terrain", engine.TERRAIN_DISPLAY[army.terrain] ?? army.terrain ?? "Not recorded"),
    labelled("Province", army.provinceName || "Not recorded"),
    labelled("Destination", army.destination || "Not recorded"),
    labelled("Arrival", army.arrivalAt ? formatDate(army.arrivalAt) : "Not recorded"),
    labelled("Confirmed", formatDate(army.observedAt)),
    labelled("Source", army.provenance),
  ));

  fragment.append(panel("Units", dossier.units.length ? `${dossier.units.length} type${dossier.units.length === 1 ? "" : "s"}` : "None on file", {},
    dossier.units.length === 0
      ? h("div", { class: "small muted", text: "No unit has been recorded in this army. That is an absence of observation, not a statement that the army is empty." })
      : dossier.units.map((unit) => h("div", { class: "row" },
        h("div", { class: "grow small", text: unit.unit }),
        h("div", { class: "mono small", style: "color:var(--brass)", text: `L${unit.level} ×${unit.count}` })))));

  fragment.append(panel("Open Orders", dossier.openOrders.length ? `${dossier.openOrders.length} name it` : "None name it", {},
    dossier.openOrders.length === 0
      ? h("div", { class: "small muted", text: "No open order names this army. Pending, approved and in-progress orders are checked; decided orders are not listed here." })
      : dossier.openOrders.map((order) => h("div", { class: "row" },
        h("span", { class: `badge ${statusOfOrder(order.status)}`, text: order.status.toUpperCase() }),
        h("div", { class: "grow" },
          h("div", { class: "title", text: order.title }),
          h("div", { class: "tiny", text: order.department }))))));

  const findingStatus = dossier.briefingAt === null ? "unknown" : dossier.findings.length === 0 ? "sound" : engine.StrategyRules.worst(dossier.findings.map((finding) => finding.severity));
  fragment.append(panel("Findings", dossier.briefingAt === null ? "Cabinet has not met" : "Latest briefing", { status: findingStatus },
    dossier.briefingAt !== null ? h("div", { class: "tiny", text: `From the briefing of ${formatDate(dossier.briefingAt)}.` }) : null,
    dossier.briefingAt === null
      ? h("div", { class: "small muted", text: "The cabinet has not met in this session, so there are no findings to show. Convene it from the Command tab." })
      : dossier.findings.length === 0
        ? h("div", { class: "small muted", text: "No finding in the latest briefing names this army." })
        : dossier.findings.map((finding) => h("div", { class: "row" },
          h("div", { class: "grow" },
            h("div", { class: "title", text: finding.title }),
            h("div", { class: "tiny", text: `${engine.DEPARTMENT_SHORT[finding.department] ?? finding.department} · ${finding.severity}` }))))));
  return fragment;
}

// MARK: - Manual entry

function manualProvinceForm(campaign) {
  const nameInput = h("input", { type: "text", placeholder: "Province name", "aria-label": "Province name" });
  const moraleInput = h("input", { type: "number", min: "0", max: "100", value: "80", "aria-label": "Morale" });
  let terrain = "plains";
  let produces = "";
  let capital = false;
  return panel("Add a Province", "By hand", {},
    h("label", { class: "field" }, "Name", nameInput),
    h("div", { class: "form-grid three" },
      h("label", { class: "field" }, "Morale %", moraleInput),
      h("label", { class: "field" }, "Terrain", selectFrom(engine.LAND_TERRAINS.map((value) => [value, engine.TERRAIN_DISPLAY[value]]), terrain, (value) => { terrain = value; })),
      h("label", { class: "field" }, "Produces", selectFrom([["", "Nothing"], ...engine.STOCKPILED.map((value) => [value, engine.resourceName(value)])], produces, (value) => { produces = value; })),
    ),
    h("label", { class: "checkline" }, (() => { const box = h("input", { type: "checkbox", onchange: (event) => { capital = event.target.checked; } }); return box; })(), "Capital province"),
    h("button", {
      class: "brass", onclick: () => {
        const name = nameInput.value.trim();
        if (!name) { toast("Give the province a name."); return; }
        const record = {
          id: engine.newId(), name, isCapital: capital, isUrban: terrain === "urban",
          morale: engine.clamp(Number(moraleInput.value) || 0, 0, 100), produces: produces || null,
          terrain, buildings: [], isOwned: true, provenance: "observed", observedAt: new Date().toISOString(),
        };
        const index = campaign.provinces.findIndex((province) => province.name.toLowerCase() === name.toLowerCase());
        if (index >= 0) campaign.provinces[index] = { ...record, id: campaign.provinces[index].id };
        else campaign.provinces.push(record);
        campaign.updatedAt = new Date().toISOString();
        persistAndRender();
        toast(`Recorded ${name}.`);
      },
    }, "Add Province"));
}

function manualArmyForm(campaign) {
  const nameInput = h("input", { type: "text", placeholder: "Army name", value: "My Army", "aria-label": "Army name" });
  let unit = catalogue.unitNames[0] ?? "";
  let level = catalogue.describedLevels(unit)[0] ?? 1;
  let friendly = true;
  let terrain = "plains";
  const countInput = h("input", { type: "number", min: "1", value: "10", "aria-label": "Count" });
  const provinceInput = h("input", { type: "text", placeholder: "Province (optional)", "aria-label": "Province" });
  const unitSelect = selectFrom(catalogue.unitNames, unit, (value) => { unit = value; level = catalogue.describedLevels(value)[0] ?? 1; render(); });
  const levelSelect = selectFrom(catalogue.describedLevels(unit).map(String), String(level), (value) => { level = Number(value); });
  return panel("Add an Army", "By hand", {},
    h("label", { class: "field" }, "Name", nameInput),
    h("div", { class: "form-grid two" },
      h("label", { class: "field" }, "Unit", unitSelect),
      h("label", { class: "field" }, "Level", levelSelect),
    ),
    h("div", { class: "form-grid three" },
      h("label", { class: "field" }, "Count", countInput),
      h("label", { class: "field" }, "Side", selectFrom([["friendly", "Friendly"], ["enemy", "Enemy"]], friendly ? "friendly" : "enemy", (value) => { friendly = value === "friendly"; })),
      h("label", { class: "field" }, "Terrain", selectFrom(engine.LAND_TERRAINS.map((value) => [value, engine.TERRAIN_DISPLAY[value]]), terrain, (value) => { terrain = value; })),
    ),
    h("label", { class: "field" }, "Province", provinceInput),
    h("button", {
      class: "brass", onclick: () => {
        if (!unit) { toast("The unit catalogue has not loaded."); return; }
        const count = Math.max(1, Math.trunc(Number(countInput.value) || 1));
        const army = {
          id: engine.newId(), name: nameInput.value.trim() || "My Army",
          owner: friendly ? campaign.nation.name : "Unknown", doctrine: friendly ? campaign.nation.doctrine : campaign.nation.doctrine,
          isFriendly: friendly, units: [{ id: engine.newId(), unit, level, count, healthFraction: 1 }],
          terrain, provinceName: provinceInput.value.trim() || null, destination: null, arrivalAt: null,
          provenance: "observed", observedAt: new Date().toISOString(),
        };
        campaign.armies.push(army);
        campaign.updatedAt = new Date().toISOString();
        persistAndRender();
        toast(`Added ${army.name}.`);
      },
    }, "Add Army"));
}

function manualEconomyForm(campaign) {
  const inputs = {};
  for (const resource of engine.STOCKPILED) {
    inputs[resource] = {
      stock: h("input", { type: "number", placeholder: "0", "aria-label": `${resource} stock` }),
      income: h("input", { type: "number", placeholder: "0", "aria-label": `${resource} income per hour` }),
    };
    const existing = campaign.economy;
    if (existing?.stock?.[resource] !== undefined) inputs[resource].stock.value = String(existing.stock[resource]);
    if (existing?.hourlyIncome?.[resource] !== undefined) inputs[resource].income.value = String(existing.hourlyIncome[resource]);
  }
  return panel("Set Resources", "By hand", {},
    h("div", { class: "small secondary", text: "Stock and hourly income from the resource bar. Every stockpiled resource needs a figure; blanks are left out rather than guessed." }),
    engine.STOCKPILED.map((resource) => h("div", { class: "form-row" },
      h("div", { class: "small", style: "flex:0 0 96px;align-self:center", text: engine.resourceName(resource) }),
      h("label", { class: "field", style: "flex:1" }, "Stock", inputs[resource].stock),
      h("label", { class: "field", style: "flex:1" }, "Per hour", inputs[resource].income))),
    h("button", {
      class: "brass", onclick: () => {
        const stock = {};
        const hourlyIncome = {};
        for (const resource of engine.STOCKPILED) {
          const stockValue = Number(inputs[resource].stock.value);
          const incomeValue = Number(inputs[resource].income.value);
          if (inputs[resource].stock.value !== "" && Number.isFinite(stockValue)) stock[resource] = stockValue;
          if (inputs[resource].income.value !== "" && Number.isFinite(incomeValue)) hourlyIncome[resource] = incomeValue;
        }
        if (Object.keys(stock).length === 0) { toast("Enter at least one stock figure."); return; }
        campaign.economy = { stock, hourlyIncome, provenance: "observed", observedAt: new Date().toISOString() };
        persistAndRender();
        toast("Resources recorded.");
      },
    }, "Save Resources"));
}

function manualResearchForm(campaign) {
  let unit = catalogue.unitNames[0] ?? "";
  let level = 1;
  const dayInput = h("input", { type: "number", min: "1", value: "1", "aria-label": "Day of availability" });
  const costInput = h("input", { type: "text", placeholder: "e.g. f1200,o800", "aria-label": "Cost" });
  return panel("Add Research Entry", "By hand", {},
    h("div", { class: "form-grid three" },
      h("label", { class: "field" }, "Unit", selectFrom(catalogue.unitNames, unit, (value) => { unit = value; })),
      h("label", { class: "field" }, "Level", (() => {
        const input = h("input", { type: "number", min: "1", value: String(level), oninput: (event) => { level = Number(event.target.value) || 1; } });
        return input;
      })()),
      h("label", { class: "field" }, "Day", dayInput),
    ),
    h("label", { class: "field" }, "Cost", costInput),
    h("button", {
      class: "brass", onclick: () => {
        const cost = engine.resourceCosts(costInput.value);
        const day = Math.trunc(Number(dayInput.value) || 0);
        if (!unit || !cost || !(day > 0)) { toast("Give a unit, a day and a cost such as f1200,o800."); return; }
        const entry = { id: engine.newId(), unit, level: Math.max(1, Math.trunc(level)), dayOfAvailability: day, cost, provenance: "observed", observedAt: new Date().toISOString() };
        campaign.research = (campaign.research ?? []).filter((existing) => !(existing.unit.toLowerCase() === unit.toLowerCase() && existing.level === entry.level));
        campaign.research.push(entry);
        persistAndRender();
        toast(`Recorded ${unit} L${entry.level}.`);
      },
    }, "Add Research Entry"));
}

function manualDiplomacyForm(campaign) {
  const nationInput = h("input", { type: "text", placeholder: "Nation name", "aria-label": "Nation" });
  let relation = "War";
  return panel("Add a Relation", "By hand", {},
    h("div", { class: "form-grid two" },
      h("label", { class: "field" }, "Nation", nationInput),
      h("label", { class: "field" }, "Relation", selectFrom(["War", "Peace", "Right of Way", "Shared Map", "Shared Intelligence", "Coalition", "Alliance", "Unknown"], relation, (value) => { relation = value; })),
    ),
    h("button", {
      class: "brass", onclick: () => {
        const nation = nationInput.value.trim();
        if (!nation) { toast("Name the nation."); return; }
        campaign.diplomacy = (campaign.diplomacy ?? []).filter((existing) => existing.nation.toLowerCase() !== nation.toLowerCase());
        campaign.diplomacy.push({ id: engine.newId(), nation, relation, provenance: "observed", observedAt: new Date().toISOString() });
        persistAndRender();
        toast(`Recorded ${nation}: ${relation}.`);
      },
    }, "Add Relation"));
}

function manualMarketForm(campaign) {
  let resource = "food";
  let direction = "Buy";
  const quantityInput = h("input", { type: "number", min: "1", placeholder: "Quantity", "aria-label": "Quantity" });
  const priceInput = h("input", { type: "number", min: "0", placeholder: "Price", "aria-label": "Price" });
  return panel("Add a Market Offer", "By hand", {},
    h("div", { class: "form-grid four" },
      h("label", { class: "field" }, "Resource", selectFrom(engine.STOCKPILED.map((value) => [value, engine.resourceName(value)]), resource, (value) => { resource = value; })),
      h("label", { class: "field" }, "Direction", selectFrom(["Buy", "Sell"], direction, (value) => { direction = value; })),
      h("label", { class: "field" }, "Quantity", quantityInput),
      h("label", { class: "field" }, "Price", priceInput),
    ),
    h("button", {
      class: "brass", onclick: () => {
        const quantity = Number(quantityInput.value);
        const price = Number(priceInput.value);
        if (!(quantity > 0) || !Number.isFinite(price) || price < 0) { toast("Give a quantity and a price."); return; }
        campaign.market = (campaign.market ?? []).filter((existing) => !(existing.resource === resource && existing.direction === direction && existing.quantity === quantity && existing.price === price));
        campaign.market.push({ id: engine.newId(), resource, quantity, price, direction, provenance: "observed", observedAt: new Date().toISOString() });
        persistAndRender();
        toast(`Recorded ${direction} ${engine.resourceName(resource)}.`);
      },
    }, "Add Market Offer"));
}



// MARK: - Combat calculator

function unitEditor(key, units, title, doctrine) {
  const combat = ui.combat;
  const rows = units.map((unit, index) => h("div", { class: "row" },
    h("div", { class: "grow small", text: `${unit.unit} L${unit.level} × ${unit.count}` }),
    h("button", { class: "link", "aria-label": "Remove unit", onclick: () => { units.splice(index, 1); combat.result = null; render(); } }, "✕")));
  const pendingUnit = combat[`${key}Unit`] ?? catalogue.unitNames[0] ?? "";
  const levels = catalogue.describedLevels(pendingUnit);
  const pendingLevel = Number(combat[`${key}Level`] ?? levels[0] ?? 1);
  const countInput = h("input", { type: "number", min: "1", step: "1", value: String(combat[`${key}Count`] ?? 10), "aria-label": "Count" });
  return panel(title, `Doctrine ${doctrine}`, {},
    rows.length ? rows : h("div", { class: "small muted", text: "No units added yet." }),
    h("div", { class: "form-grid three" },
      selectFrom(catalogue.unitNames, pendingUnit, (value) => {
        combat[`${key}Unit`] = value;
        combat[`${key}Level`] = catalogue.describedLevels(value)[0] ?? 1;
        render();
      }, { "aria-label": "Unit" }),
      selectFrom((levels.length ? levels : [1]).map(String), String(pendingLevel), (value) => { combat[`${key}Level`] = Number(value); }, { "aria-label": "Level" }),
      countInput),
    h("button", {
      class: "brass", onclick: () => {
        if (!pendingUnit) { toast("The unit catalogue has not loaded."); return; }
        const count = Math.max(1, Math.trunc(Number(countInput.value) || 1));
        units.push({ id: engine.newId(), unit: pendingUnit, level: pendingLevel, count, healthFraction: 1 });
        combat[`${key}Count`] = count;
        combat.result = null;
        render();
      },
    }, "Add Unit"));
}

function combatArmy(name, units, terrain, inCoreProvince, fortificationReduction, doctrine) {
  return {
    name, doctrine, units: units.map((unit) => ({ ...unit })),
    terrain, inCoreProvince, fortificationReduction,
  };
}

function combatView() {
  const campaign = activeCampaign();
  const combat = ui.combat;
  const doctrine = campaign.nation.doctrine;
  const fragment = document.createDocumentFragment();

  fragment.append(h("div", { class: "tiny", text: `Rules ${engine.RULES_VERSION} · every run is seeded and reproducible · outcomes are a distribution, not a guarantee.` }));

  fragment.append(unitEditor("attacker", combat.attackerUnits, "Attacker", doctrine));
  const attackerCore = h("input", { type: "checkbox", checked: combat.attackerCore, onchange: (event) => { combat.attackerCore = event.target.checked; combat.result = null; } });
  fragment.append(panel("Attacker Conditions", null, {},
    h("label", { class: "checkline" }, attackerCore, "Core province (+15% damage potential and defence)")));

  fragment.append(unitEditor("defender", combat.defenderUnits, "Defender", doctrine));
  const defenderCore = h("input", { type: "checkbox", checked: combat.defenderCore, onchange: (event) => { combat.defenderCore = event.target.checked; combat.result = null; } });
  const fortificationInput = h("input", {
    type: "number", min: "0", max: "0.95", step: "0.05", value: String(combat.fortification ?? 0), "aria-label": "Fortification reduction",
    oninput: (event) => { combat.fortification = engine.clamp(Number(event.target.value) || 0, 0, 0.95); },
  });
  fragment.append(panel("Defender Conditions", null, {},
    h("div", { class: "form-grid two" },
      h("label", { class: "field" }, "Terrain", selectFrom(engine.LAND_TERRAINS.map((value) => [value, engine.TERRAIN_DISPLAY[value]]), combat.defenderTerrain, (value) => { combat.defenderTerrain = value; combat.result = null; })),
      h("label", { class: "field" }, "Fortification reduction (0–0.95)", fortificationInput)),
    h("label", { class: "checkline" }, defenderCore, "Core province (+15% damage potential and defence)")));

  const iterationsInput = h("input", { type: "number", min: "50", step: "50", value: String(combat.iterations), "aria-label": "Iterations" });
  const seedInput = h("input", { type: "number", min: "0", step: "1", value: String(combat.seed), "aria-label": "Seed" });

  fragment.append(panel("Battle", null, {},
    h("div", { class: "form-grid three" },
      h("label", { class: "field" }, "Stance", selectFrom(engine.COMBAT_STANCES.map((stance) => [stance, engine.STANCE_DISPLAY[stance]]), combat.stance, (value) => { combat.stance = value; combat.result = null; })),
      h("label", { class: "field" }, "Iterations", iterationsInput),
      h("label", { class: "field" }, "Seed", seedInput)),
    h("div", { class: "tiny", text: engine.STANCE_DETAIL[combat.stance] }),
    h("div", { class: "row-buttons" },
      h("button", {
        class: "green", onclick: () => {
          combat.iterations = Math.max(50, Math.trunc(Number(iterationsInput.value) || 400));
          combat.seed = String(Math.max(0, Math.trunc(Number(seedInput.value) || 0)));
          runSimulation();
        },
      }, "Simulate"),
      h("button", {
        class: "brass", onclick: () => {
          if (!combat.attackerUnits.length) { toast("Add attacker units first."); return; }
          combat.candidates.push(combatArmy(`Candidate ${combat.candidates.length + 1}`, combat.attackerUnits, "plains", combat.attackerCore, 0, doctrine));
          combat.comparison = null;
          render();
          toast(`Added candidate ${combat.candidates.length}.`);
        },
      }, "Add Attacker as Candidate"),
    )));

  if (combat.result) {
    const result = combat.result;
    fragment.append(panel("Result", `${Math.trunc(result.winProbability * 100)}% win probability`, { status: result.winProbability >= 0.7 ? "sound" : result.winProbability >= 0.45 ? "caution" : "critical" },
      h("div", { class: "figures" },
        figure("Win", `${Math.trunc(result.winProbability * 100)}%`, null),
        figure("Loss", `${Math.trunc(result.lossProbability * 100)}%`, null),
        figure("Draws", `${Math.trunc(result.drawProbability * 100)}%`, null)),
      h("div", { class: "figures" },
        figure("Attacker Survivors", result.expectedAttackerSurvivors.toFixed(1), "expected"),
        figure("Defender Survivors", result.expectedDefenderSurvivors.toFixed(1), "expected"),
        figure("Attacker Losses", `${Math.trunc(result.attackerLossLow)}–${Math.trunc(result.attackerLossHigh)}`, "central band")),
      divider(),
      h("div", { class: "small", text: `${engine.verdictFor(result.winProbability)}. ${engine.certaintyNote(result.winProbability)}` }),
      h("div", { class: "tiny", text: `Seeded run: ${result.iterations} iterations · seed ${combat.seed} · ${engine.STANCE_DISPLAY[combat.stance]}. These are a distribution, not a guarantee.` }),
      h("button", { class: "quiet", onclick: () => { combat.result = null; render(); } }, "Clear Result"),
    ));
  }

  if (combat.candidates.length) {
    const candidateRows = combat.candidates.map((candidate, index) => h("div", { class: "row" },
      h("div", { class: "grow small", text: `${index + 1}. ${candidate.units.map((unit) => `${unit.unit} L${unit.level} ×${unit.count}`).join(", ")}` }),
      h("button", { class: "link", "aria-label": "Remove candidate", onclick: () => { combat.candidates.splice(index, 1); combat.comparison = null; render(); } }, "✕")));
    const comparisonRows = combat.comparison ? combat.comparison.map(({ army, result }, index) => h("div", { class: "row" },
      h("div", { class: "grow" },
        h("div", { class: "title", text: `${index + 1}. ${army.name} — ${Math.trunc(result.winProbability * 100)}%` }),
        h("div", { class: "tiny", text: `Loss band ${Math.trunc(result.attackerLossLow)}–${Math.trunc(result.attackerLossHigh)} · survivors ${result.expectedAttackerSurvivors.toFixed(1)} · defender survivors ${result.expectedDefenderSurvivors.toFixed(1)}` })),
      h("span", { class: `badge ${result.winProbability >= 0.7 ? "sound" : result.winProbability >= 0.45 ? "caution" : "critical"}`, text: engine.verdictFor(result.winProbability).toUpperCase() }))) : null;
    fragment.append(panel("Candidate Comparison", `${combat.candidates.length} candidate${combat.candidates.length === 1 ? "" : "s"}`, {},
      candidateRows,
      h("div", { class: "row-buttons" },
        h("button", {
          class: "green", onclick: () => compareCandidates(),
        }, "Compare Candidates"),
        h("button", { class: "quiet", onclick: () => { combat.candidates = []; combat.comparison = null; render(); } }, "Clear Candidates"),
      ),
      comparisonRows,
      combat.comparison ? h("div", { class: "tiny", text: `Same defender, stance, 400 iterations and seed ${engine.COMPARISON_SEED} for every candidate, so the comparison can be re-run and audited.` }) : null    ));
  }

  const audit = engine.COMBAT_AUDIT ?? [];
  fragment.append(panel("Combat Rules Audit", `Official Call of War wiki · verified ${engine.AUDIT_VERIFIED_DATE}`, { status: audit.some((item) => item.status === "mismatch") ? "caution" : "unknown" },
    h("div", { class: "small secondary", text: "Checked against wiki.callofwar.com COMBAT, UNITS, DOCTRINES and TERRAIN. Unknown official values are marked unknown and are not filled in. Supremacy 1914 rules are kept separate." }),
    h("div", { class: "figures" },
      figure("Verified", engine.AUDIT_SUMMARY?.verified ?? 0, "rules"),
      figure("Mismatch", engine.AUDIT_SUMMARY?.mismatch ?? 0, "known", (engine.AUDIT_SUMMARY?.mismatch ?? 0) > 0 ? "caution" : null),
      figure("Unknown", engine.AUDIT_SUMMARY?.unknown ?? 0, "official value", "unknown"),
      figure("Not modelled", engine.AUDIT_SUMMARY?.notModelled ?? 0, "scope")),
    ...audit.map((item) => h("div", { class: "row" },
      h("div", { class: "grow" },
        h("div", { class: "title" }, `${item.title} `, h("span", { class: `badge ${item.status === "verified" ? "sound" : item.status === "mismatch" ? "critical" : "caution"}`, text: item.status.toUpperCase() })),
        h("div", { class: "tiny", text: `Official: ${item.official}` }),
        h("div", { class: "tiny", text: `Engine: ${item.engine}` })))),
    divider(),
    h("div", { class: "overline", text: "Official sources" }),
    ...(engine.OFFICIAL_SOURCES ?? []).map((source) => h("div", { class: "tiny" },
      h("button", { class: "link", onclick: () => window.open(source.url, "_blank", "noopener") }, source.title),
      ` · verified ${source.verifiedAt}`))));
  return fragment;
}

function combatDefender(doctrine) {
  const combat = ui.combat;
  return combatArmy("Defender", combat.defenderUnits, combat.defenderTerrain, combat.defenderCore, engine.clamp(Number(combat.fortification) || 0, 0, 0.95), doctrine);
}

function runSimulation() {
  const campaign = activeCampaign();
  const combat = ui.combat;
  const doctrine = campaign.nation.doctrine;
  if (!combat.attackerUnits.length || !combat.defenderUnits.length) { toast("Add at least one unit to each side."); return; }
  if (!catalogue.records.length) { toast("The unit catalogue has not loaded."); return; }
  const attacker = combatArmy("Attacker", combat.attackerUnits, "plains", combat.attackerCore, 0, doctrine);
  const defender = combatDefender(doctrine);
  combat.result = engine.simulate(attacker, defender, combat.stance, combat.iterations, BigInt(Math.trunc(Number(combat.seed) || 0)), catalogue);
  render();
}

function compareCandidates() {
  const campaign = activeCampaign();
  const combat = ui.combat;
  const doctrine = campaign.nation.doctrine;
  if (!combat.candidates.length) { toast("Add at least one candidate attacker."); return; }
  if (!combat.defenderUnits.length) { toast("Add the defender's units first."); return; }
  if (!catalogue.records.length) { toast("The unit catalogue has not loaded."); return; }
  const defender = combatDefender(doctrine);
  combat.comparison = engine.compareCompositions(combat.candidates, defender, combat.stance, 400, engine.COMPARISON_SEED, catalogue);
  render();
}

// MARK: - Campaign digest

function digestView() {
  const campaign = activeCampaign();
  const digest = engine.buildDigest(campaign, activeOrders(), campaign.briefing);
  const fragment = document.createDocumentFragment();

  const collection = digest.lastCollection ? `Last collection ${relativeTime(digest.lastCollection)}` : "No collection on file";
  const briefingLine = digest.lastBriefing ? `last briefing ${relativeTime(digest.lastBriefing)}` : "no briefing yet";
  fragment.append(panel(campaign.name, dayLabel(campaign), {},
    h("div", { class: "figures" },
      figure("Approved", digest.approved, null, digest.approved > 0 ? "sound" : null),
      figure("Rejected", digest.rejected, null, digest.rejected > 0 ? "caution" : null),
      figure("Failed", digest.failed, null, digest.failed > 0 ? "critical" : null)),
    divider(),
    h("div", { class: "tiny", text: `${collection} · ${briefingLine}` })));

  fragment.append(panel("Department Accuracy", digest.departments.length ? `${digest.departments.length} ranked by decisions taken` : "No decisions on file", {},
    digest.departments.length === 0
      ? h("div", { class: "small muted", text: "No decision has been taken on an order yet. Approving, rejecting or failing an order records it against its department." })
      : [...digest.departments.map((entry, index) => h("div", { class: "accuracy-row" },
        h("div", { class: "accuracy-head" },
          h("span", { class: "rank", text: String(index + 1) }),
          h("span", { class: "name", text: entry.department }),
          h("span", { class: "count", text: `${entry.approved}/${entry.total}` }),
          h("span", { class: "pct", style: `color:var(--signal-${entry.status === "sound" ? "green" : entry.status === "caution" ? "amber" : "red"})`, text: `${Math.round(entry.accuracy * 100)}%` })),
        h("div", { class: "bar-track", role: "presentation" }, h("div", { class: `bar-fill ${entry.status}`, style: `width:${Math.max(4, Math.round(entry.accuracy * 100))}%` }))))],
    digest.departments.length ? divider() : null,
    digest.departments.length ? h("div", { class: "tiny", text: "Accuracy is the share of a department's decided orders that were approved. Rejected and failed orders count against it; pending and expired ones count neither way." }) : null));

  fragment.append(panel("Open Orders", digest.openOrders.length ? `${digest.openOrders.length} still open` : "None open", {},
    digest.openOrders.length === 0
      ? h("div", { class: "small muted", text: "No order is still open. Pending ones are drafted when the cabinet meets; approved ones are carried out in the game." })
      : digest.openOrders.map((order) => h("div", { class: "row" },
        h("span", { class: `badge ${statusOfOrder(order.status)}`, text: order.status.toUpperCase() }),
        h("div", { class: "grow" },
          h("div", { class: "title", text: order.title }),
          h("div", { class: "tiny", text: order.department }))))));

  const worstMorale = digest.provincesNeedingAttention[0]?.morale ?? null;
  const provinceStatus = worstMorale === null ? "unknown" : worstMorale < engine.StrategyRules.criticalMorale ? "critical" : "caution";
  fragment.append(panel("Provinces Needing Attention",
    digest.provincesNeedingAttention.length ? `${digest.provincesNeedingAttention.length} below ${Math.trunc(engine.StrategyRules.watchMorale)}% morale` : `None below ${Math.trunc(engine.StrategyRules.watchMorale)}% morale`,
    { status: provinceStatus },
    digest.provincesNeedingAttention.length === 0
      ? h("div", { class: "small muted", text: "No owned province is below the morale watch line. Provinces you do not hold are not judged here." })
      : digest.provincesNeedingAttention.map((province) => h("div", { class: "row" },
        h("div", { class: "grow small", text: `${province.morale < engine.StrategyRules.criticalMorale ? "⚠" : "△"} ${province.name}` }),
        h("div", { class: "mono small", style: `color:var(--signal-${moraleColorName(province.morale)})`, text: `${Math.trunc(province.morale)}%` })))));

  const briefing = digest.briefing;
  fragment.append(panel("Latest Briefing", briefing ? relativeTime(briefing.generatedAt) : "None", { status: briefing?.nationalStatus ?? "unknown" },
    briefing
      ? h("div", { class: "figures" },
        figure("Findings", briefing.findings.length, "on file"),
        figure("Attention", briefing.findings.filter((finding) => finding.severity !== "sound").length, "above advisory", briefing.findings.some((finding) => finding.severity !== "sound") ? "caution" : "sound"),
        figure("Conflicts", briefing.conflicts.length, null, briefing.conflicts.length ? "caution" : null))
      : h("div", { class: "small muted", text: "The cabinet has not met in this session. Convene it from the Command tab to produce a briefing." }),
    briefing && briefing.priorities.length ? divider() : null,
    briefing ? briefing.priorities.slice(0, 3).map((line, index) => h("div", { class: "row" },
      h("span", { class: "mono small", style: "color:var(--brass);width:12px", text: String(index + 1) }),
      h("div", { class: "grow small", text: line }))) : null));
  return fragment;
}

// MARK: - Change review

const CHANGE_GLYPHS = { province: "▦", army: "♟", record: "▤" };

function changesView() {
  const campaign = activeCampaign();
  const review = engine.buildChangeReview(campaign);
  const fragment = document.createDocumentFragment();

  const latestLine = review.latestAt ? `Latest collection ${formatDate(review.latestAt)}` : "No collection on file";
  const previousLine = review.previousAt ? `previous collection ${formatDate(review.previousAt)}` : "no earlier collection on file";
  fragment.append(panel(campaign.name, "Change review", {
    status: review.status === "ready" ? (review.changes.length ? "caution" : "sound") : "unknown",
  },
    h("div", { class: "tiny", text: `${latestLine} · ${previousLine}` }),
    divider(),
    h("div", { class: "figures" },
      figure("Provinces changed", review.counts.provinces, "morale, owner, buildings", review.counts.provinces ? "caution" : null),
      figure("Armies changed", review.counts.armies, "appeared, moved, vanished", review.counts.armies ? "caution" : null),
      figure("Records added", review.counts.records, "added or superseded", review.counts.records ? "caution" : null)),
    h("div", { class: "tiny", text: "Read-only. Compared only from the two collections the round holds; nothing here changes an observation or drafts an order." })));

  if (review.status === "no-collection") {
    fragment.append(emptyState("⇄", "No collection on file",
      "Collect intelligence first. A change review compares the latest collection with the one before it."));
    return fragment;
  }
  if (review.status === "one-collection") {
    fragment.append(emptyState("⇄", "No earlier collection on file yet",
      "Only one collection is on file for this round, so there is nothing to compare it with. The next collection will be reviewed against this one."));
    return fragment;
  }
  if (review.changes.length === 0) {
    fragment.append(emptyState("⇄", "Nothing changed between the two collections",
      "Morale, ownership and buildings are as they were, no army appeared, moved or vanished, and no report was added or superseded."));
    return fragment;
  }

  fragment.append(panel("Timeline", `${review.changes.length} change${review.changes.length === 1 ? "" : "s"}`, {},
    review.changes.map((change) => h("div", { class: "row" },
      h("span", { style: "color:var(--brass);width:18px", text: CHANGE_GLYPHS[change.kind] ?? "•" }),
      h("div", { class: "grow" },
        h("div", { class: "title" }, `${change.title} `, provenanceBadge(change.provenance)),
        h("div", { class: "tiny", text: `${change.label} · ${change.detail}` }),
        h("div", { class: "tiny", text: change.observedAt ? `Observed ${formatDate(change.observedAt)}` : "Observation time not on file" }))))));
  return fragment;
}

// MARK: - Dedicated strategic map and diagnostics views

function mapView() {
  const campaign = activeCampaign();
  const fragment = document.createDocumentFragment();
  const provinces = campaign?.provinces || [];
  const owned = provinces.filter((province) => province.isOwned);
  const hostile = provinces.filter((province) => !province.isOwned && typeof province.morale === "number" && province.morale < 50);
  const unknown = provinces.filter((province) => province.provenance === "estimated" || !province.observedAt);
  fragment.append(panel("Strategic Map", "Observed geography only", {
    status: provinces.length ? "sound" : "unknown",
  },
    h("div", { class: "small secondary", text: "A dedicated workspace for the provinces in campaign memory. Raw screenshot positions are never treated as world coordinates, and no unobserved position is drawn." }),
    h("div", { class: "figures" },
      figure("Observed", provinces.length, "provinces"),
      figure("Owned", owned.length, "held"),
      figure("Hostile", hostile.length, "marked", hostile.length ? "caution" : null),
      figure("Unknown", unknown.length, "provenance", unknown.length ? "unknown" : null)),
    h("div", { class: "row-buttons" },
      h("button", { class: "brass", onclick: () => go("intel") }, "Open intelligence"),
      h("button", { class: "quiet", disabled: !isBackendConnected(), onclick: () => backendCollectionStart("full") }, "Collect geography"),
      h("button", { class: "quiet", onclick: () => { ui.backend.missingOpen = true; render(); } }, "Missing intelligence"))));
  if (provinces.length === 0) {
    fragment.append(emptyState("◇", "No geography observed yet",
      "Open the Strategic Map in Call of War with several province labels visible and start Collect All Intelligence. Relative positions are learned only from labels seen together."));
    return fragment;
  }
  const board = h("div", { class: "strategic-board" });
  const ordered = [...provinces].sort((a, b) => {
    const left = `${a.isOwned ? "0" : "1"}${a.territory || a.provenance || ""}${a.name || ""}`;
    const right = `${b.isOwned ? "0" : "1"}${b.territory || b.provenance || ""}${b.name || ""}`;
    return left.localeCompare(right);
  });
  for (const province of ordered) {
    const territory = province.isOwned ? "owned" : (province.side || province.provenance || "unknown");
    board.append(h("div", { class: `map-province ${province.isOwned ? "owned" : "other"}` },
      h("div", { class: "row" },
        h("div", { class: "grow" },
          h("div", { class: "title", text: province.name || "Unknown province" }),
          h("div", { class: "tiny", text: `${province.owner || "owner not observed"} · ${province.terrain || "terrain unknown"}` })),
        provenanceBadge(province.provenance)),
      h("div", { class: "row" },
        h("div", { class: "grow small", text: province.isOwned ? "Held" : (territory === "hostile" ? "Hostile" : "Not marked as held") }),
        h("div", { class: "tiny", text: typeof province.morale === "number" ? `Morale ${Math.trunc(province.morale)}%` : "Morale unknown" })),
      h("div", { class: "tiny", text: province.produces ? `Produces ${province.produces}` : "Production not observed" }),
      province.observedAt ? h("div", { class: "tiny", text: `Observed ${relativeTime(province.observedAt)}` }) : null));
  }
  fragment.append(panel("Province board", `${provinces.length} observed`, {},
    h("div", { class: "tiny", text: "Province cards are grouped by ownership and provenance, not invented map coordinates." }),
    board));
  return fragment;
}

function exportDiagnostics() {
  const app = {
    version: APP_VERSION,
    platform: native.hasNativeHost ? "windows-desktop" : "web",
    rulesVersion: engine.RULES_VERSION,
  };
  const payload = buildDiagnosticsExport({
    app,
    nativeInfo: ui.nativeInfo || null,
    capturedAt: new Date(),
    health: ui.backend.health || {},
    backend: {
      connected: isBackendConnected(),
      status: ui.backend.status,
      error: ui.backend.error || "",
    },
    workspace: ui.backend.workspace || {},
    live: ui.backend.live || {},
    diagnostics: ui.backend.diagnostics || {},
    windowsOcr: native.hasNativeHost ? Boolean(ui.environment.info) : null,
  }, { includePaths: ui.diagnosticsIncludePaths });
  const json = JSON.stringify(payload, null, 2);
  const filename = diagnosticsFilename();
  if (native.hasNativeHost) {
    native.exportText(filename, json).then((saved) => toast(saved ? "Diagnostics exported." : "Diagnostics export cancelled."))
      .catch((error) => toast(String(error.message || error)));
    return;
  }
  const blob = new Blob([json], { type: "application/json" });
  const url = URL.createObjectURL(blob);
  const link = h("a", { href: url, download: filename });
  document.body.append(link);
  link.click();
  link.remove();
  setTimeout(() => URL.revokeObjectURL(url), 1000);
  toast("Diagnostics exported.");
}

function diagnosticsView() {
  const fragment = document.createDocumentFragment();
  fragment.append(diagnosticsPanel());
  fragment.append(backendPanel());
  return fragment;
}

// MARK: - Settings, backups and interchange

function staleReminderPanel(campaign) {
  const enabled = store.settings.staleReminder !== false;
  const hours = Math.round(engine.StrategyRules.intelligenceFreshnessSeconds / 3600);
  const dueAt = engine.StaleReminder.dueAt(campaign);
  const box = h("input", {
    type: "checkbox", checked: enabled,
    onchange: (event) => {
      store.settings.staleReminder = event.target.checked;
      saveStore();
      render();
      toast(event.target.checked
        ? "Stale-intelligence reminder on."
        : "Stale-intelligence reminder off. Nothing is scheduled.");
    },
  });
  const status = !enabled
    ? "Reminder is off; nothing is scheduled."
    : !campaign
      ? "No round is open, so no reminder is set."
      : dueAt === null
        ? "No collection on file for this round, so no reminder is set."
        : engine.StaleReminder.isStale(campaign)
          ? `The collection on file is already older than the ${hours}-hour window, so the reminder fires now (it fell due ${formatDate(dueAt)}).`
          : `Reminder set for ${formatDate(dueAt)}, one ${hours}-hour window after the last collection.`;
  return panel("Stale Intelligence Reminder", "Windows notification", {},
    h("label", { class: "checkline" }, box, "Remind me when intelligence goes stale"),
    h("div", { class: "tiny", text: `A Windows notification from the desktop app when the active round's latest collection is older than the ${hours}-hour freshness window. It names the round and when it was last collected, and is set only when the round has a collection on file. The timer runs on this PC: no server and no cloud push.` }),
    h("div", { class: "tiny", text: status }));
}

function settingsView() {
  const campaign = activeCampaign();
  const fragment = document.createDocumentFragment();

  fragment.append(panel("Version", `War Cabinet Web ${APP_VERSION}`, {},
    h("div", { class: "small secondary", text: `Rules ${engine.RULES_VERSION} · ${native.hasNativeHost ? "Windows 11 desktop app (WebView2)" : "Web app (PWA)"}` }),
    h("div", { class: "tiny", text: `Permanent URL: ${PUBLIC_URL}` }),
    native.hasNativeHost && ui.nativeInfo ? h("div", { class: "tiny", text: `Desktop version ${ui.nativeInfo.version} · data folder ${ui.nativeInfo.dataFolder}` }) : null,
    h("div", { class: "row-buttons" },
      h("button", { onclick: () => window.open(RELEASES_URL, "_blank", "noopener") }, "Releases & updates"),
      native.hasNativeHost ? h("button", { onclick: () => native.openDataFolder().catch(() => {}) }, "Open data folder") : null)));

  fragment.append(backendSettingsPanel());
  fragment.append(backendEnvironmentPanel());
  fragment.append(updateCenterPanel());
  if (native.hasNativeHost) fragment.append(staleReminderPanel(campaign));

  const stopBox = h("input", {
    type: "checkbox", checked: store.settings.emergencyStopEngaged,
    onchange: (event) => {
      store.settings.emergencyStopEngaged = event.target.checked;
      saveStore();
      toast(store.settings.emergencyStopEngaged
        ? "Emergency stop engaged. The cabinet can advise but not propose."
        : "Emergency stop released.");
    },
  });
  const expiryInput = h("input", { type: "number", min: "5", max: "10080", value: String(store.settings.orderExpiryMinutes ?? 480), "aria-label": "Order expiry minutes" });
  fragment.append(panel("Orders", "Settings", {},
    h("label", { class: "checkline" }, stopBox, "Engage the emergency stop"),
    h("div", { class: "tiny", text: "While engaged, no order can be approved and the cabinet drafts none: every recommendation becomes a note for the file." }),
    h("div", { class: "form-row" },
      h("label", { class: "field", style: "flex:1" }, "Order expiry (minutes)", expiryInput),
      h("button", {
        class: "brass", onclick: () => {
          store.settings.orderExpiryMinutes = engine.clamp(Math.trunc(Number(expiryInput.value) || 480), 5, 10080);
          persistAndRender();
          toast("Settings saved.");
        },
      }, "Save")),
  ));

  fragment.append(panel("Data Folder", "On this device", {},
    h("div", { class: "small secondary", text: native.hasNativeHost
      ? "Campaign data, orders and briefings are stored on this PC by the desktop app, and backups are written beside them. Nothing leaves the computer."
      : "Campaigns, orders and briefings are stored in this browser's local storage on this device. Nothing is uploaded; clearing Safari site data clears them, so export first." }),
    h("div", { class: "row-buttons" },
      h("button", { class: "brass", onclick: exportData }, "Export Campaign Data"),
      h("button", { class: "brass", onclick: importData }, "Import Campaign Data"),
    ),
    h("div", { class: "tiny", text: "Export carries the active round in the shared native JSON format. Import adds a round without replacing existing rounds; older full-store backups are still accepted." }),
  ));

  if (native.hasNativeHost) {
    fragment.append(panel("Backups", "Automatic and on demand", {},
      h("div", { class: "small secondary", text: "The desktop app writes a timestamped backup when data changes and keeps the last 10. Restoring one rolls the campaign data back; the installer and uninstaller never delete your data folder." }),
      h("div", { class: "row-buttons" },
        h("button", {
          class: "brass", onclick: () => {
            native.backup(JSON.stringify(store)).then((entry) => {
              toast(entry?.name ? `Backup written: ${entry.name}` : "Backup written.");
              return native.listBackups();
            }).then((list) => { ui.backupList = list; render(); }).catch((error) => toast(String(error.message || error)));
          },
        }, "Backup Now"),
        h("button", {
          class: "brass", onclick: () => {
            native.restore().then((file) => {
              if (file) applyImportedText(file.text, `Restored ${file.name}.`);
            }).catch((error) => toast(String(error.message || error)));
          },
        }, "Restore Backup…"),
      ),
      ui.backupList?.length ? h("div", {}, ui.backupList.map((entry) => h("div", { class: "row" },
        h("div", { class: "grow tiny", text: `${entry.name} · ${entry.size} bytes` })))) : null));
  }

  fragment.append(panel("Rounds", "Switching and creating", {},
    isBackendConnected()
      ? h("div", { class: "tiny", text: "Rounds are owned by the Python backend. Create one above; deleting and renaming are done in the Python desktop app for now." })
      : h("button", {
        class: "danger", onclick: () => {
          if (!campaign || !window.confirm(`Delete "${campaign.name}" and its orders? This cannot be undone.`)) return;
          store.campaigns = store.campaigns.filter((item) => item.id !== campaign.id);
          delete store.orders[campaign.id];
          store.activeCampaignId = store.campaigns[0]?.id ?? null;
          ui.orderDetailId = null;
          ui.dossierProvinceId = null;
          persistAndRender();
        },
      }, "Delete This Round"),
  ));
  fragment.append(newRoundForm());

  fragment.append(panel("Privacy and Limits", "About", {},
    h("div", { class: "small secondary", text: "No account, no subscription, no paid API, no cloud service. The cabinet is a set of rule engines running entirely on this device." }),
    h("div", { class: "small secondary", text: "Needs local or native machinery, and the free alternative in this app:" }),
    h("div", { class: "small muted", text: "• Screenshot OCR — on iPhone use Live Text (open the screenshot in Photos, select the text, Copy) and paste it into Intelligence → Read Pasted Text. On Windows, the desktop app adds Read Screenshot with the built-in Windows OCR." }),
    h("div", { class: "small muted", text: "• Live screen capture (ReplayKit) and the share-sheet import are features of the native iPhone app only; screenshots and Live Text are the free alternative here." }),
    h("div", { class: "small muted", text: "• The stale-intelligence reminder is a local Windows notification from the desktop app (Settings → Stale Intelligence Reminder, on by default). The browser PWA has no scheduler, so it relies on the digest and the briefing showing when the last collection and briefing were made." }),
    h("div", { class: "small muted", text: "• Live local-network sharing belongs to the Windows companion app; export/import files are the free alternative." }),
  ));

  fragment.append(panel("Reset", "All data", {},
    h("button", {
      class: "danger", onclick: () => {
        if (!window.confirm(isBackendConnected()
          ? "Erase every round, order and setting stored in this browser? The Python backend keeps its own campaign memory."
          : "Erase every round, order and setting on this device? Export first if unsure.")) return;
        store = defaultStore();
        try { localStorage.removeItem(STORE_KEY); } catch {}
        ui.orderDetailId = null;
        ui.dossierProvinceId = null;
        ui.pasteResult = null;
        render();
        toast("All data erased.");
      },
    }, "Erase All Data"),
  ));
  return fragment;
}

function exportData() {
  const campaign = activeCampaign();
  if (!campaign) { toast("Open a round before exporting."); return; }
  const document = createInterchangeDocument(campaign, activeOrders());
  const json = JSON.stringify(document, null, 2);
  const filename = `war-cabinet-${new Date().toISOString().slice(0, 10)}.warcabinet.json`;
  if (native.hasNativeHost) {
    native.exportText(filename, json).then((saved) => toast(saved ? "Exported." : "Export cancelled."))
      .catch((error) => toast(String(error.message || error)));
    return;
  }
  const blob = new Blob([json], { type: "application/json" });
  const url = URL.createObjectURL(blob);
  const link = h("a", { href: url, download: filename });
  document.body.append(link);
  link.click();
  link.remove();
  setTimeout(() => URL.revokeObjectURL(url), 1000);
  toast("Exported.");
}

function importData() {
  if (native.hasNativeHost) {
    native.importText().then((file) => { if (file) applyImportedText(file.text, `Imported ${file.name}.`); })
      .catch((error) => toast(String(error.message || error)));
    return;
  }
  const input = h("input", { type: "file", accept: ".json,application/json" });
  input.addEventListener("change", () => {
    const file = input.files?.[0];
    if (!file) return;
    file.text().then((text) => applyImportedText(text)).catch((error) => toast(`Import failed: ${error.message}`));
  });
  input.click();
}

function applyImportedText(text, okMessage) {
  try {
    const parsed = parseCampaignImport(text);
    let added = 0;
    let importedActiveId = null;
    for (const entry of parsed.entries) {
      const campaign = { ...entry.campaign };
      const originalName = campaign.name ?? "Imported Round";
      let orders = entry.orders;
      if (store.campaigns.some((existing) => existing.id === campaign.id)) {
        campaign.id = engine.newId();
        campaign.name = `${originalName} (imported)`;
      }
      orders = orders.map((order) => ({ ...order, campaignID: campaign.id }));
      store.campaigns.unshift(campaign);
      store.orders[campaign.id] = orders;
      importedActiveId = campaign.id;
      added += 1;
    }
    if (parsed.settings && typeof parsed.settings === "object") {
      store.settings = { ...store.settings, ...parsed.settings };
    }
    if (parsed.format === "interchange" && importedActiveId) {
      store.activeCampaignId = importedActiveId;
    } else if (!store.activeCampaignId || !store.campaigns.some((campaign) => campaign.id === store.activeCampaignId)) {
      store.activeCampaignId = store.campaigns[0]?.id ?? null;
    }
    saveStore();
    ui.orderDetailId = null;
    ui.dossierProvinceId = null;
    ui.tab = "command";
    render();
    toast(okMessage ?? `Imported ${added} round${added === 1 ? "" : "s"}.`);
  } catch (error) {
    toast(`Import failed: ${error.message}`);
  }
}

// MARK: - Python backend (loopback only)

const BACKEND_PANEL_NAMES = {
  "Province": "Province Administration",
  "Resource Bar": "Resource Overview",
  "Map": "Strategic Map",
  "Army Info": "Army Information",
  "Army Composition": "Army Information",
  "Production Queue": "Military Production",
  "Construction Queue": "Construction Queues",
  "Research": "Research",
  "Diplomacy": "Diplomacy",
  "Espionage Report": "Espionage Reports",
  "Market": "Stock Market",
};

function isBackendConnected() { return Boolean(ui.backend.client); }
function backendErrorMessage(error) { return String(error?.message || error || "The Python backend failed."); }
function backendLabel() {
  const health = ui.backend.health;
  if (isBackendConnected() && health) return `Python ${health.version || ""} · ${health.ruleset?.id || "rules"}`.trim();
  return ui.backend.status === "error" ? "Backend error" : "Offline preview";
}

/** Reads the continuous cycle report and the campaign clock for the active campaign. */
async function refreshContinuousCycle() {
  const client = ui.backend.client;
  const campaign = activeCampaign();
  if (!client || !campaign) return;
  try {
    const [cycleResult, clock] = await Promise.all([
      client.cycleReport(campaign.id),
      client.clock(campaign.id),
    ]);
    ui.backend.cycle = cycleResult?.cycle ?? null;
    ui.backend.clock = clock ?? null;
    ui.backend.cycleAt = Date.now();
    if (cycleResult?.cycle?.clock) ui.backend.clock = { ...(ui.backend.clock || {}), ...cycleResult.cycle.clock };
  } catch (error) {
    ui.backend.error = backendErrorMessage(error);
  }
}

/** Refreshes the guided collection checklist; returns true when it changed. */
async function refreshCollection(renderNow = true) {
  const client = ui.backend.client;
  const campaign = activeCampaign();
  if (!client || !campaign) return false;
  const before = JSON.stringify(ui.backend.collection);
  try {
    const data = await client.collection(campaign.id);
    ui.backend.collection = data ?? null;
    ui.backend.collectionAt = Date.now();
    if (ui.backend.collection?.state === "complete") ui.backend.missingOpen = false;
  } catch (error) {
    ui.backend.error = backendErrorMessage(error);
  }
  const changed = before !== JSON.stringify(ui.backend.collection);
  if (renderNow) render();
  return changed;
}

async function showMissingIntelligence() {
  const client = ui.backend.client;
  const campaign = activeCampaign();
  if (!client || !campaign) { toast("Connect the Python backend first."); return; }
  ui.backend.missingOpen = true;
  try {
    ui.backend.missing = await client.missingIntelligence(campaign.id);
  } catch (error) {
    ui.backend.error = backendErrorMessage(error);
  }
  await refreshCollection(false);
  render();
  const node = document.getElementById("collection-missing");
  if (node?.scrollIntoView) node.scrollIntoView({ behavior: "smooth", block: "start" });
}

// MARK: - Stale intelligence reminder

let staleReminderSent = null;

/**
 * Tells the desktop shell when the active round's intelligence goes stale. The
 * shell holds the timer and shows the notification itself, so it is local to
 * this PC: nothing is sent to a server and the browser PWA schedules nothing.
 */
function syncStaleReminder() {
  if (!native.hasNativeHost || typeof native.staleReminder !== "function") return;
  const campaign = activeCampaign();
  const schedule = engine.StaleReminder.schedule(campaign, {
    enabled: store.settings.staleReminder !== false,
    collectedLabel: campaign?.lastCollection ? formatDate(campaign.lastCollection.endedAt) : "",
  });
  const key = schedule ? `${schedule.dueAt}|${schedule.title}|${schedule.message}` : "none";
  if (key === staleReminderSent) return;
  staleReminderSent = key;
  native.staleReminder(schedule).catch(() => { staleReminderSent = null; });
}

function notifyDesktop(title, message) {
  if (native.hasNativeHost && typeof native.notify === "function") {
    native.notify(title, message).catch(() => {});
  }
}

async function backendCollectionStart(mode) {
  const client = ui.backend.client;
  const campaign = activeCampaign();
  if (!client || !campaign) { toast("Connect the Python backend first."); return; }
  if (ui.backend.collectionBusy) return;
  ui.backend.collectionBusy = true;
  render();
  try {
    const result = await client.startCollection(campaign.id, { mode: mode === "quick" ? "quick" : "full" });
    ui.backend.collection = result ?? null;
    ui.backend.collectionAt = Date.now();
    ui.backend.missing = null;
    if (result?.warning) toast(result.warning);
    else toast(mode === "quick"
      ? "Quick Update started — open the next panel shown."
      : "Collect All Intelligence started — open the next panel shown.");
    refreshContinuousCycle().catch(() => {});
  } catch (error) {
    ui.backend.error = backendErrorMessage(error);
    toast(ui.backend.error);
  } finally {
    ui.backend.collectionBusy = false;
    render();
  }
}

async function backendCollectionAction(action) {
  const client = ui.backend.client;
  const campaign = activeCampaign();
  if (!client || !campaign) return;
  if (ui.backend.collectionBusy) return;
  ui.backend.collectionBusy = true;
  render();
  try {
    const method = action === "pause" ? "pauseCollection"
      : action === "resume" ? "resumeCollection" : "cancelCollection";
    const result = await client[method](campaign.id);
    ui.backend.collection = result ?? null;
    ui.backend.collectionAt = Date.now();
    ui.backend.missing = null;
    if (result?.warning) toast(result.warning);
    else if (action === "pause") toast("Collection paused. Progress is kept.");
    else if (action === "resume") toast("Collection resumed — open the next panel shown.");
    else toast("Collection cancelled. Campaign memory is kept.");
  } catch (error) {
    ui.backend.error = backendErrorMessage(error);
    toast(ui.backend.error);
  } finally {
    ui.backend.collectionBusy = false;
    render();
  }
}

async function backendDeepAnalysis() {
  const client = ui.backend.client;
  const campaign = activeCampaign();
  if (!client || !campaign) { toast("Connect the Python backend first."); return; }
  if (ui.backend.analysisBusy) return;
  ui.backend.analysisBusy = true;
  render();
  try {
    const result = await client.analyzeCabinet(campaign.id);
    ui.backend.analysis = result?.analysis ?? null;
    ui.backend.analysisAt = Date.now();
    toast("Deep Cabinet Analysis queued. Live monitoring keeps running.");
    setTimeout(() => { refreshDeepAnalysis(false).catch(() => {}); }, 1400);
  } catch (error) {
    ui.backend.error = backendErrorMessage(error);
    toast(ui.backend.error);
  } finally {
    ui.backend.analysisBusy = false;
    render();
  }
}

async function refreshDeepAnalysis(renderNow = true) {
  const client = ui.backend.client;
  const campaign = activeCampaign();
  if (!client || !campaign) return false;
  const before = JSON.stringify(ui.backend.analysis);
  try {
    const result = await client.cabinetAnalysis(campaign.id);
    ui.backend.analysis = result?.analysis ?? null;
    ui.backend.analysisAt = Date.now();
    const analysis = ui.backend.analysis;
    ui.backend.analysisBusy = ["queued", "running"].includes(analysis?.state || "");
    if (analysis?.state === "done") {
      const key = `${analysis.startedAt || ""}:${analysis.finishedAt || ""}`;
      if (ui.backend.analysisApplied !== key) {
        ui.backend.analysisApplied = key;
        await refreshBackendBriefing("detailed", true);
        toast(`Deep Cabinet Analysis finished: ${analysis.findings ?? 0} finding(s), ${analysis.priorities ?? 0} priorit${analysis.priorities === 1 ? "y" : "ies"}.`);
      }
    } else if (analysis?.state === "error" && analysis.error) {
      toast(`Deep Cabinet Analysis: ${analysis.error}`);
    }
  } catch (error) {
    ui.backend.error = backendErrorMessage(error);
  }
  const changed = before !== JSON.stringify(ui.backend.analysis);
  if (renderNow) render();
  return changed;
}

/** The in-game day follows the observed clock. Unknown stays unknown, never Day 1. */
function campaignDay(campaign) {
  const clockDay = ui.backend.clock?.gameDay;
  if (typeof clockDay === "number" && clockDay > 0) return clockDay;
  const backendDay = campaign?.clock?.gameDay;
  if (typeof backendDay === "number" && backendDay > 0) return backendDay;
  if (isBackendConnected()) return null;
  const localDay = campaign?.nation?.dayOfGame;
  return typeof localDay === "number" && localDay > 0 ? localDay : null;
}

function dayLabel(campaign) {
  const day = campaignDay(campaign);
  return day === null ? "Day —" : `Day ${day}`;
}

function campaignSpeedLabel() {
  const speed = ui.backend.clock?.gameSpeed;
  if (typeof speed !== "number" || !(speed > 0)) return "not recorded";
  return `${speed}× speed`;
}

function freshnessLabel() {
  const age = ui.backend.clock?.lastObservationAgeSeconds;
  if (typeof age !== "number") return { text: "No observation on file yet", status: "unknown" };
  if (age < 300) return { text: "Intelligence is seconds old", status: "sound" };
  if (age < 3600) return { text: `Intelligence is ${Math.trunc(age / 60)} minutes old`, status: "sound" };
  if (age < 21600) return { text: `Intelligence is ${Math.trunc(age / 3600)} hours old`, status: "caution" };
  return { text: `Intelligence is ${Math.trunc(age / 3600)} hours old — stale`, status: "critical" };
}

function quietRender() {
  const active = document.activeElement;
  const tag = active?.tagName ?? "";
  if (tag === "INPUT" || tag === "TEXTAREA" || tag === "SELECT") return;
  render();
}

function startBackendPolling() {
  stopBackendPolling();
  ui.backend.pollTimer = setInterval(() => { pollBackend().catch(() => {}); }, 2500);
}

function stopBackendPolling() {
  if (ui.backend.pollTimer) clearInterval(ui.backend.pollTimer);
  ui.backend.pollTimer = null;
}

async function backendAction(task, okMessage) {
  try {
    const result = await task();
    if (okMessage) toast(typeof okMessage === "function" ? okMessage(result) : okMessage);
    return result;
  } catch (error) {
    ui.backend.error = backendErrorMessage(error);
    toast(ui.backend.error);
    return null;
  }
}

function applyBackendConnection(connection) {
  const client = connection?.client;
  if (!client) return;
  ui.backend.client = client;
  ui.backend.health = connection.health || null;
  ui.backend.status = "connected";
  ui.backend.error = "";
  ui.backend.eventsSince = 0;
  ui.backend.wantLive = true;
  ui.backend.startingLive = false;
  ui.backend.pasteOutcome = null;
  ui.backend.chatReply = null;
  ui.backend.workspace = null;
  ui.backend.live = null;
  ui.backend.review = null;
  ui.backend.windows = [];
  ui.backend.layout = null;
  ui.backend.campaignCount = 0;
  ui.backend.cycle = null;
  ui.backend.clock = null;
  ui.backend.diagnostics = null;
  ui.backend.diagnosticsAt = null;
  ui.backend.collection = null;
  ui.backend.collectionAt = null;
  ui.backend.missing = null;
  ui.backend.missingOpen = false;
  ui.backend.analysis = null;
  ui.backend.analysisAt = null;
  ui.backend.analysisApplied = null;
  startBackendPolling();
  toast(`Python backend connected${connection.health?.version ? ` (v${connection.health.version})` : ""}.`);
  render();
  syncBackendAll().then(() => {
    ensureBackendLive();
    refreshContinuousCycle().catch(() => {});
    refreshDiagnostics(false).catch(() => {});
    refreshCollection(false).then(() => quietRender()).catch(() => {});
    refreshDeepAnalysis(false).catch(() => {});
  }).catch((error) => {
    ui.backend.error = backendErrorMessage(error);
    render();
  });
}

async function connectBackend(start = false, silent = false) {
  if (!native.hasNativeHost) {
    if (!silent) toast("The Python backend runs beside the Windows 11 desktop app.");
    return;
  }
  if (ui.backend.busy) return;
  ui.backend.busy = true;
  try {
    const connection = await connectFromHost(native, { start: Boolean(start) });
    if (!connection) {
      if (!silent && start) toast("The Python backend could not be started. Check that Python 3 is installed and the core folder is set.");
      return;
    }
    applyBackendConnection(connection);
  } catch (error) {
    ui.backend.status = "error";
    ui.backend.error = backendErrorMessage(error);
    render();
    if (!silent) toast(ui.backend.error);
  } finally {
    ui.backend.busy = false;
  }
}

function disconnectBackend() {
  stopBackendPolling();
  ui.backend.client = null;
  ui.backend.health = null;
  ui.backend.status = "offline";
  ui.backend.error = "";
  ui.backend.workspace = null;
  ui.backend.live = null;
  ui.backend.review = null;
  ui.backend.windows = [];
  ui.backend.pasteOutcome = null;
  ui.backend.chatReply = null;
  ui.backend.layout = null;
  ui.backend.campaignCount = 0;
  ui.backend.cycle = null;
  ui.backend.clock = null;
  ui.backend.diagnostics = null;
  ui.backend.diagnosticsAt = null;
  ui.backend.collection = null;
  ui.backend.collectionAt = null;
  ui.backend.missing = null;
  ui.backend.missingOpen = false;
  ui.backend.analysis = null;
  ui.backend.analysisAt = null;
  ui.backend.analysisApplied = null;
  ui.backend.wantLive = true;
  ui.backend.busy = false;
  ui.backend.collectionBusy = false;
  ui.backend.analysisBusy = false;
  render();
  toast("Backend disconnected. Offline preview is in use.");
}

async function stopPythonBackend() {
  try {
    if (native.hasNativeHost) await native.backendStop();
  } catch (error) {
    toast(backendErrorMessage(error));
  }
  disconnectBackend();
}

async function syncBackendAll() {
  const client = ui.backend.client;
  if (!client) return;
  const listing = await client.campaigns();
  const summaries = Array.isArray(listing?.campaigns) ? listing.campaigns : [];
  ui.backend.campaignCount = summaries.length;
  const previousBriefings = {};
  for (const campaign of store.campaigns) {
    if (campaign?.briefing) previousBriefings[campaign.id] = campaign.briefing;
  }
  if (summaries.length === 0) {
    ui.backend.lastSyncAt = new Date().toISOString();
    ui.backend.error = "";
    render();
    return;
  }
  const campaigns = [];
  const orders = {};
  for (const summary of summaries) {
    try {
      const snapshot = await client.snapshot(summary.uid);
      if (!snapshot?.campaign) continue;
      if (previousBriefings[summary.uid] && snapshot.campaign.briefing === undefined) snapshot.campaign.briefing = previousBriefings[summary.uid];
      campaigns.push(snapshot.campaign);
      orders[summary.uid] = Array.isArray(snapshot.orders) ? snapshot.orders : [];
    } catch (error) {
      ui.backend.error = backendErrorMessage(error);
    }
  }
  if (campaigns.length === 0) { render(); return; }
  const stored = new Map(store.campaigns.map((campaign) => [campaign.id, campaign]));
  store.campaigns = campaigns.map((campaign) => engine.carryPreviousCollection(stored.get(campaign.id), campaign));
  store.orders = orders;
  if (!store.campaigns.some((campaign) => campaign.id === store.activeCampaignId)) {
    store.activeCampaignId = store.campaigns[0]?.id ?? null;
    ui.orderDetailId = null;
    ui.dossierProvinceId = null;
  }
  ui.backend.lastSyncAt = new Date().toISOString();
  saveStore();
  try {
    ui.backend.review = await client.intel(store.activeCampaignId);
  } catch (error) {
    ui.backend.error = backendErrorMessage(error);
  }
  render();
}

async function syncActiveFromBackend(uid = null) {
  const client = ui.backend.client;
  if (!client) return null;
  const target = uid || activeCampaign()?.id || null;
  if (!target) return null;
  const snapshot = await client.snapshot(target);
  if (!snapshot?.campaign) return null;
  const campaign = snapshot.campaign;
  const index = store.campaigns.findIndex((item) => item.id === target);
  if (index >= 0) {
    const old = store.campaigns[index];
    if (old?.briefing && campaign.briefing === undefined) campaign.briefing = old.briefing;
    store.campaigns[index] = campaign;
  } else {
    store.campaigns.unshift(campaign);
  }
  store.orders[target] = Array.isArray(snapshot.orders) ? snapshot.orders : [];
  if (ui.orderDetailId && !store.orders[target].some((order) => order.id === ui.orderDetailId)) ui.orderDetailId = null;
  ui.backend.lastSyncAt = new Date().toISOString();
  saveStore();
  return campaign;
}

async function refreshBackendIntel() {
  const client = ui.backend.client;
  const campaign = activeCampaign();
  if (!client || !campaign) { render(); return; }
  try {
    ui.backend.review = await client.intel(campaign.id);
  } catch (error) {
    ui.backend.error = backendErrorMessage(error);
  }
  try {
    await syncActiveFromBackend(campaign.id);
  } catch (error) {
    ui.backend.error = backendErrorMessage(error);
  }
  render();
}

async function refreshBackendBriefing(level = "medium", silent = false) {
  const client = ui.backend.client;
  const campaign = activeCampaign();
  if (!client || !campaign) return;
  try {
    const briefing = await client.briefing(campaign.id, level);
    campaign.briefing = briefing;
    campaign.updatedAt = new Date().toISOString();
    saveStore();
    render();
    if (!silent) toast(`Python briefing: ${(briefing.findings || []).length} finding(s), ${(briefing.conflicts || []).length} conflict(s). Advisory only.`);
  } catch (error) {
    if (!silent) toast(backendErrorMessage(error));
  }
}

async function ensureBackendLive() {
  const client = ui.backend.client;
  if (!client) return;
  try {
    const status = await client.workspaceStatus();
    let workspace = { ...(status || {}) };
    let live = workspace.live ?? null;
    delete workspace.live;
    if (!workspace.window) {
      const detected = await client.detectWindow();
      if (detected?.workspace) {
        workspace = { ...detected.workspace };
        live = detected.live ?? live;
        delete workspace.live;
      }
    }
    ui.backend.workspace = workspace;
    ui.backend.live = live;
    const campaign = activeCampaign();
    if (ui.backend.wantLive && campaign && ui.backend.campaignCount > 0
        && workspace.window && live?.running !== true && !ui.backend.startingLive) {
      ui.backend.startingLive = true;
      try {
        const started = await client.liveStart({ campaign: campaign.id });
        ui.backend.live = started?.live ?? ui.backend.live;
      } catch (error) {
        ui.backend.error = backendErrorMessage(error);
      } finally {
        ui.backend.startingLive = false;
      }
      quietRender();
    }
  } catch (error) {
    ui.backend.error = backendErrorMessage(error);
  }
  quietRender();
}

async function pollBackend() {
  const client = ui.backend.client;
  if (!client || ui.backend.polling) return;
  ui.backend.polling = true;
  let changed = false;
  try {
    const campaign = activeCampaign();
    const uid = campaign?.id ?? null;
    let changes = null;
    try {
      changes = await client.events(ui.backend.eventsSince, uid, 0);
    } catch (error) {
      ui.backend.error = backendErrorMessage(error);
    }
    let collectionComplete = false;
    let cabinetEvent = false;
    if (changes) {
      const revision = Number(changes.revision) || 0;
      const fresh = revision > ui.backend.eventsSince;
      ui.backend.eventsSince = Math.max(ui.backend.eventsSince, revision);
      if (fresh && changes.briefing && campaign) {
        campaign.briefing = changes.briefing;
        saveStore();
        changed = true;
      }
      const kinds = (changes.events || []).map((event) => String(event.kind || ""));
      collectionComplete = fresh && kinds.includes("collection_complete");
      cabinetEvent = fresh && kinds.includes("cabinet_analysis");
      const needsSync = kinds.some((kind) => kind.startsWith("intel") || kind.startsWith("liverecon")
        || kind === "orders" || kind === "import" || kind === "economy_text" || kind === "conflict_resolved");
      if (fresh && needsSync && uid) {
        try {
          await syncActiveFromBackend(uid);
          changed = true;
        } catch (error) {
          ui.backend.error = backendErrorMessage(error);
        }
      }
      if (collectionComplete) {
        await refreshCollection(false);
        changed = true;
        toast("Collection complete — the Cabinet is convening for deep analysis.");
        notifyDesktop("Collection complete", "All requested intelligence is current. The Cabinet is convening for a deep analysis.");
      } else if (cabinetEvent) {
        await refreshDeepAnalysis(false);
        changed = true;
      }
      if (cabinetEvent && ["queued", "running"].includes(ui.backend.analysis?.state || "")) {
        ui.backend.analysisBusy = true;
      }
      if (fresh) changed = true;
    }
    try {
      const status = await client.workspaceStatus();
      const workspace = { ...(status || {}) };
      const live = workspace.live ?? null;
      delete workspace.live;
      const before = JSON.stringify([ui.backend.workspace, ui.backend.live]);
      ui.backend.workspace = workspace;
      ui.backend.live = live;
      if (JSON.stringify([workspace, live]) !== before) changed = true;
      if (ui.backend.wantLive && campaign && ui.backend.campaignCount > 0
          && workspace.window && live?.running !== true && !ui.backend.startingLive) {
        ui.backend.startingLive = true;
        try {
          const started = await client.liveStart({ campaign: campaign.id });
          ui.backend.live = started?.live ?? ui.backend.live;
          changed = true;
        } catch (error) {
          ui.backend.error = backendErrorMessage(error);
        } finally {
          ui.backend.startingLive = false;
        }
      }
    } catch (error) {
      ui.backend.error = backendErrorMessage(error);
    }
    const nowMs = Date.now();
    const collectionActive = ["collecting", "paused"].includes(ui.backend.collection?.state || "");
    if (ui.backend.campaignCount > 0 && (collectionActive || !ui.backend.collectionAt
        || nowMs - ui.backend.collectionAt > 8000)) {
      if (await refreshCollection(false)) changed = true;
    }
    if (ui.backend.analysis && ["queued", "running"].includes(ui.backend.analysis.state || "")) {
      if (await refreshDeepAnalysis(false)) changed = true;
    }
    if (changed) quietRender();
    if (!ui.backend.cycleAt || nowMs - ui.backend.cycleAt > 5000) {
      refreshContinuousCycle().catch(() => {});
    }
    if (!ui.backend.diagnosticsAt || nowMs - ui.backend.diagnosticsAt > 10000) {
      refreshDiagnostics(false).catch(() => {});
    }
  } finally {
    ui.backend.polling = false;
  }
}

async function backendCreateRound(name, doctrine) {
  const client = ui.backend.client;
  if (!client) return;
  const roundName = String(name || "").trim() || "Untitled Round";
  try {
    const result = await client.createCampaign({ name: roundName, doctrine, game: "call_of_war" });
    const uid = result?.campaign?.uid;
    await syncBackendAll();
    if (uid) {
      store.activeCampaignId = uid;
      saveStore();
      ui.tab = "command";
      render();
    }
    toast(`Opened ${result?.campaign?.name || roundName} in Python.`);
  } catch (error) {
    toast(backendErrorMessage(error));
  }
}

async function backendSendRound() {
  const client = ui.backend.client;
  const campaign = activeCampaign();
  if (!client || !campaign) { toast("Open a round first."); return; }
  const document = {
    schemaVersion: 1,
    exportedAt: new Date().toISOString(),
    campaign,
    orders: activeOrders(),
  };
  const result = await backendAction(
    () => client.importCampaign(campaign.id, document),
    (response) => `Sent to Python: ${response?.imported?.provinces || 0} province(s), ${response?.imported?.armies || 0} army/ies, ${response?.imported?.orders || 0} order(s).`);
  if (result) await syncBackendAll();
}

async function backendLayout(apply) {
  const client = ui.backend.client;
  if (!client) return;
  const result = await backendAction(
    () => client.workspaceLayout({ sidebarWidth: 460, apply: Boolean(apply) }),
    (response) => response?.available ? (response.message || "Dock layout computed.") : (response?.message || "Dock layout is not available."));
  if (result) {
    ui.backend.layout = result;
    render();
  }
}

async function backendListWindows() {
  const client = ui.backend.client;
  if (!client) return;
  const result = await backendAction(() => client.windows(), "");
  if (result) {
    ui.backend.windows = Array.isArray(result.windows) ? result.windows : [];
    if (result.selected) ui.backend.workspace = { ...(ui.backend.workspace || {}), ...result.selected };
    if (result.live) ui.backend.live = result.live;
  }
  render();
}

async function backendDetectWindow() {
  const client = ui.backend.client;
  if (!client) return;
  const result = await backendAction(
    () => client.detectWindow(),
    (response) => response?.detected ? `Game window detected: ${response.window?.title || ""}` : "No Call of War window was found. Open it, or pick it from the window list.");
  if (result) {
    if (result.workspace) ui.backend.workspace = { ...result.workspace };
    if (result.live) ui.backend.live = result.live;
    ui.backend.busy = false;
  }
  render();
}

async function backendSelectWindow(handle) {
  const client = ui.backend.client;
  if (!client) return;
  const result = await backendAction(() => client.selectWindow(Number(handle)), "Window selected for passive observation.");
  if (result) {
    if (result.workspace) ui.backend.workspace = { ...result.workspace };
    if (result.live) ui.backend.live = result.live;
    ui.backend.wantLive = true;
    await ensureBackendLive();
  }
  render();
}

async function backendLaunchBrowser() {
  const client = ui.backend.client;
  if (!client) return;
  const workspace = ui.backend.workspace || {};
  const browser = ui.backend.browser || workspace.browser || "chrome";
  const result = await backendAction(
    () => client.launchBrowser(browser),
    (response) => response?.launched ? `Opening Call of War in ${browser}...` : (response?.message || "The browser could not be opened."));
  if (result) {
    if (result.workspace) ui.backend.workspace = { ...result.workspace };
    if (result.live) ui.backend.live = result.live;
  }
  render();
}

async function backendLive(action) {
  const client = ui.backend.client;
  const campaign = activeCampaign();
  if (!client) return;
  if (action === "start") {
    if (!campaign) { toast("Open a round first."); return; }
    ui.backend.wantLive = true;
    const result = await backendAction(() => client.liveStart({ campaign: campaign.id }), "LiveRecon started — passive observation only.");
    if (result?.live) ui.backend.live = result.live;
    if (result?.workspace) { const next = { ...result.workspace }; delete next.live; ui.backend.workspace = next; }
  } else if (action === "pause") {
    const result = await backendAction(() => client.livePause(), "LiveRecon paused.");
    if (result?.live) ui.backend.live = result.live;
  } else if (action === "resume") {
    const result = await backendAction(() => client.liveResume(), "LiveRecon resumed.");
    if (result?.live) ui.backend.live = result.live;
  } else if (action === "stop") {
    ui.backend.wantLive = false;
    const result = await backendAction(() => client.liveStop(), "LiveRecon stopped. Provisional findings are kept.");
    if (result?.live) ui.backend.live = result.live;
  }
  render();
}

async function backendDecideOrder(id, body, message) {
  const client = ui.backend.client;
  const campaign = activeCampaign();
  if (!client || !campaign) return;
  try {
    const result = await client.decideOrder(campaign.id, id, body);
    if (result?.order) {
      setOrders(activeOrders().map((order) => (order.id === id ? { ...order, ...result.order } : order)));
      saveStore();
      render();
    }
    if (message) toast(message);
  } catch (error) {
    toast(backendErrorMessage(error));
  }
}

async function backendReadPastedText() {
  const client = ui.backend.client;
  const campaign = activeCampaign();
  if (!client || !campaign) return;
  const lines = ui.pasteText.split(/\r?\n/).map((line) => line.trim()).filter((line) => line.length > 0);
  if (lines.length === 0) { toast("Paste some text first."); return; }
  const body = { text: lines.join("\n"), source: ui.pasteSource || "pasted text" };
  if (ui.pastePanel !== "Auto" && BACKEND_PANEL_NAMES[ui.pastePanel]) body.panel = BACKEND_PANEL_NAMES[ui.pastePanel];
  try {
    const result = await client.intelText(campaign.id, body);
    ui.backend.pasteOutcome = result;
    ui.pasteResult = null;
    await refreshBackendIntel();
    toast(result.status === "stored"
      ? `Python: ${result.added} new, ${result.matched} matched, ${result.conflicts} conflict(s).`
      : (result.note || "Nothing was stored."));
  } catch (error) {
    toast(backendErrorMessage(error));
  }
}

async function backendReviewRecord(recordId, data, message) {
  const client = ui.backend.client;
  const campaign = activeCampaign();
  if (!client || !campaign) return;
  await backendAction(() => client.reviewIntel(campaign.id, recordId, data), message);
  await refreshBackendIntel();
}

async function backendResolveConflict(conflict, acceptNew) {
  const client = ui.backend.client;
  const campaign = activeCampaign();
  if (!client || !campaign) return;
  const result = await backendAction(
    () => client.resolveConflict(campaign.id, conflict.id, acceptNew),
    acceptNew ? "Conflict resolved: the new reading replaced the confirmed one." : "Conflict resolved: the confirmed value was kept.");
  if (result) await refreshBackendIntel();
}

async function backendAsk(question) {
  const client = ui.backend.client;
  const campaign = activeCampaign();
  if (!client || !campaign) return;
  const text = String(question || "").trim();
  if (!text) { toast("Ask a question first."); return; }
  ui.backend.chatBusy = true;
  render();
  try {
    ui.backend.chatReply = await client.chat(campaign.id, text);
  } catch (error) {
    ui.backend.chatReply = { reply: backendErrorMessage(error), error: true, model_used: false };
  } finally {
    ui.backend.chatBusy = false;
    render();
  }
}

function backendPanel() {
  const connected = isBackendConnected();
  const children = [];
  if (connected) {
    const health = ui.backend.health || {};
    const workspace = ui.backend.workspace || {};
    const live = ui.backend.live || {};
    children.push(h("div", { class: "small secondary", text: `Connected to Python ${health.version || "?"} · API ${health.apiVersion || "?"} over loopback. Ruleset ${health.ruleset?.id || "?"} · schema ${health.schema ?? "?"}. One authoritative campaign memory; all advice is advisory.` }));
    if (ui.backend.error) children.push(h("div", { class: "small", style: "color:var(--signal-amber)", text: ui.backend.error }));

    const gameWindow = workspace.window || null;
    children.push(divider());
    children.push(h("div", { class: "overline", text: "Game window (passive only)" }));
    children.push(h("div", { class: "small", text: gameWindow ? `${gameWindow.title} — ${workspace.state || "attached"}` : "No game window selected. Open Call of War, or detect the game window." }));
    const browserSelect = selectFrom([["chrome", "Google Chrome"], ["edge", "Microsoft Edge"], ["steam", "Steam"]], ui.backend.browser || workspace.browser || "chrome", (value) => { ui.backend.browser = value; }, { "aria-label": "Browser" });
    children.push(h("div", { class: "row-buttons" },
      h("button", { class: "brass", onclick: () => backendDetectWindow() }, "Detect game window"),
      h("button", { class: "quiet", onclick: () => backendListWindows() }, "List windows"),
      browserSelect,
      h("button", { class: "quiet", onclick: () => backendLaunchBrowser() }, "Open Call of War"),
    ));
    if (ui.backend.windows.length) {
      children.push(h("div", { class: "pill-row" }, ...ui.backend.windows.slice(0, 12).map((item) => h("button", {
        class: `tab ${gameWindow && item.handle === gameWindow.handle ? "active" : ""}`,
        onclick: () => backendSelectWindow(item.handle),
      }, `${String(item.title || "").slice(0, 28)}${item.game ? " ★" : ""}`))));
    }

    children.push(divider());
    children.push(h("div", { class: "overline", text: "LiveRecon (continuous passive collection)" }));
    children.push(h("div", { class: "small", text: `State: ${String(live.state || (live.running ? "observing" : "off"))}${live.session ? ` · session ${live.session}` : ""}${live.campaign ? " · round attached" : ""}` }));
    children.push(h("div", { class: "figures" },
      figure("Captured", live.frames_captured ?? live.captures ?? live.frames_seen ?? 0, "attempts"),
      figure("Changed", live.frames_seen ?? 0, "frames"),
      figure("Analysed", live.analyzed ?? 0, "read"),
      figure("Duplicates", live.duplicates ?? 0, "skipped"),
    ));
    children.push(h("div", { class: "tiny", text: `Capture errors ${live.capture_errors ?? 0} · unreadable ${live.unreadable ?? 0} · queue replaced ${live.queue_replaced ?? live.dropped ?? 0} · inactive window ${live.inactive_window_skips ?? 0}` }));
    if (live.last_observation) children.push(h("div", { class: "tiny", text: String(live.last_observation).slice(0, 220) }));
    if (live.lastError) children.push(h("div", { class: "tiny", style: "color:var(--signal-amber)", text: String(live.lastError).slice(0, 220) }));
    children.push(h("div", { class: "row-buttons" },
      h("button", { class: live.running && live.state !== "paused" ? "quiet" : "green", onclick: toggleLiveMonitoring }, liveControlLabel(live)),
      h("button", { class: "danger", onclick: () => backendLive("stop") }, "Stop Live Monitoring"),
    ));
    children.push(h("div", { class: "tiny", text: "Capture reads only the visible game window (client area). It never clicks, types or reads game memory, and AI vision stays off." }));

    children.push(divider());
    const review = ui.backend.review || { records: [], conflicts: [], counts: {} };
    children.push(h("div", { class: "overline", text: "Python intelligence review" }));
    children.push(h("div", { class: "row-buttons" }, h("button", { class: "quiet", onclick: () => refreshBackendIntel() }, "Refresh review")));
    const conflicts = review.conflicts || [];
    if (conflicts.length) {
      children.push(h("div", { class: "small", text: `${conflicts.length} open conflict(s): a later reading disagrees with a confirmed record.` }));
      for (const conflict of conflicts.slice(0, 6)) {
        children.push(h("div", { class: "intel-review-row" },
          h("div", { class: "title", text: `${conflict.subject} · ${conflict.attribute || conflict.kind}` }),
          h("div", { class: "intel-value", text: `Confirmed ${conflict.confirmed_value ?? "—"} vs new ${conflict.new_value ?? "—"}` }),
          h("div", { class: "intel-review-actions" },
            h("button", { class: "quiet", onclick: () => backendResolveConflict(conflict, false) }, "Keep confirmed"),
            h("button", { class: "brass", onclick: () => backendResolveConflict(conflict, true) }, "Use new"))));
      }
    }
    const pending = (review.records || []).filter((record) => !record.confirmed && !record.stale && record.status === "provisional").slice(0, 6);
    if (pending.length) {
      children.push(h("div", { class: "small", text: `${pending.length} provisional reading(s) to review` }));
      for (const record of pending) {
        children.push(h("div", { class: "intel-review-row" },
          h("div", { class: "title", text: `${record.subject} · ${record.attribute || record.kind}` }),
          h("div", { class: "intel-value", text: `${record.value ?? "—"} · ${Math.round(Number(record.confidence || 0) * 100)}% confidence` }),
          h("div", { class: "intel-review-actions" },
            h("button", { class: "green", onclick: () => backendReviewRecord(record.id, { confirmed: true }, "Reading confirmed in Python.") }, "Confirm"),
            h("button", { class: "quiet", onclick: () => backendReviewRecord(record.id, { action: "retire", reason: "Retired in the app" }, "Reading retired in Python.") }, "Retire"))));
      }
    }
    if (!conflicts.length && !pending.length) children.push(h("div", { class: "small muted", text: "No provisional reading or conflict is waiting for review." }));
    children.push(h("div", { class: "tiny", text: "Confirming or retiring here changes the Python campaign memory; the browser copy is only a replica." }));

    children.push(divider());
    children.push(h("div", { class: "overline", text: "Ask the Cabinet (Python)" }));
    const question = h("input", { type: "text", placeholder: "e.g. What should I do about Springfield?", "aria-label": "Question for the Cabinet", value: ui.backend.chatQuestion || "" });
    question.addEventListener("input", (event) => { ui.backend.chatQuestion = event.target.value; });
    children.push(h("div", { class: "form-row" }, question,
      h("button", { class: "brass", disabled: ui.backend.chatBusy, onclick: () => backendAsk(question.value) }, ui.backend.chatBusy ? "Thinking…" : "Ask")));
    if (ui.backend.chatReply) {
      children.push(h("div", { class: "small secondary", style: "white-space:pre-wrap", text: ui.backend.chatReply.reply || "No answer." }));
      if (!ui.backend.chatReply.error) children.push(h("div", { class: "tiny", text: ui.backend.chatReply.model_used
        ? "Answered by the local text model from the stored records."
        : "Answered from the stored records (rules only; no model call)." }));
    }
  } else if (native.hasNativeHost) {
    children.push(h("div", { class: "small secondary", text: "The Python backend is not connected. The app is in Offline preview over its own store; nothing is uploaded." }));
    if (ui.backend.error) children.push(h("div", { class: "small", style: "color:var(--signal-amber)", text: ui.backend.error }));
    children.push(h("div", { class: "row-buttons" },
      h("button", { class: "primary", disabled: ui.backend.busy, onclick: () => connectBackend(false) }, "Connect backend"),
      h("button", { class: "quiet", disabled: ui.backend.busy, onclick: () => connectBackend(true) }, "Start Python backend"),
    ));
    children.push(h("div", { class: "tiny", text: "The desktop shell starts the Python sidecar on loopback with a per-launch token. No network or cloud service is used." }));
  } else {
    children.push(h("div", { class: "small secondary", text: "The Python backend runs beside the Windows 11 desktop app and is reached over loopback. This PWA stays offline-only; authenticated private iPhone pairing comes in a later phase." }));
  }
  return panel("Python Backend", backendLabel(), { status: connected ? (ui.backend.error ? "caution" : "sound") : "unknown" }, ...children);
}

function backendSettingsPanel() {
  const connected = isBackendConnected();
  const health = ui.backend.health || {};
  const children = [];
  if (connected) {
    children.push(h("div", { class: "small secondary", text: `Connected to Python ${health.version || "?"} · API ${health.apiVersion || "?"} on loopback. Ruleset ${health.ruleset?.id || "?"} · schema ${health.schema ?? "?"}. Data folder: ${health.dataFolder || "unknown"}.` }));
    if (ui.backend.error) children.push(h("div", { class: "small", style: "color:var(--signal-amber)", text: ui.backend.error }));
    children.push(h("div", { class: "row-buttons" },
      h("button", { class: "brass", onclick: () => backendSendRound() }, "Send Current Round to Python"),
      h("button", { class: "quiet", onclick: () => backendLayout(false) }, "Show Dock Layout"),
      h("button", { class: "quiet", onclick: () => disconnectBackend() }, "Disconnect"),
      native.hasNativeHost ? h("button", { class: "danger", onclick: () => stopPythonBackend() }, "Stop Python Backend") : null,
    ));
    if (ui.backend.layout) {
      children.push(h("div", { class: "tiny", text: ui.backend.layout.available
        ? `Game rectangle ${(ui.backend.layout.game || []).join(",")} · sidebar ${(ui.backend.layout.sidebar || []).join(",")}`
        : (ui.backend.layout.message || "Dock layout is computed on Windows.") }));
    }
    children.push(h("div", { class: "tiny", text: "The Python backend owns campaign memory. This browser copy is a synced replica; the offline JS engine remains the fallback when disconnected." }));
  } else if (native.hasNativeHost) {
    children.push(h("div", { class: "small secondary", text: `Not connected. The app is in Offline preview.${health.version ? ` Last connected version ${health.version}.` : ""}` }));
    if (ui.backend.error) children.push(h("div", { class: "small", style: "color:var(--signal-amber)", text: ui.backend.error }));
    children.push(h("div", { class: "row-buttons" },
      h("button", { class: "primary", disabled: ui.backend.busy, onclick: () => connectBackend(false) }, "Connect backend"),
      h("button", { class: "quiet", disabled: ui.backend.busy, onclick: () => connectBackend(true) }, "Start Python backend"),
    ));
  } else {
    children.push(h("div", { class: "small secondary", text: "The Python backend runs beside the Windows 11 desktop app and is reached over loopback with a per-launch token. The PWA stays offline-only until private iPhone pairing is added." }));
  }
  return panel("Python Backend", backendLabel(), { status: connected ? "sound" : "unknown" }, ...children);
}

// MARK: - Diagnostics, ministries, dependencies and Update Center

function observedClockForm(clock) {
  const dayInput = h("input", { type: "number", min: "1", max: "100000", "aria-label": "Observed game day", placeholder: "Game day", value: clock.gameDay != null ? String(clock.gameDay) : "" });
  const speedInput = h("input", { type: "number", min: "0.1", max: "100", step: "0.1", "aria-label": "Observed game speed", placeholder: "Speed, e.g. 2", value: clock.gameSpeed != null ? String(clock.gameSpeed) : "" });
  return h("div", { class: "form-row" }, dayInput, speedInput,
    h("button", { class: "quiet", onclick: () => saveObservedClock(dayInput.value, speedInput.value) }, "Record clock"));
}

async function saveObservedClock(dayValue, speedValue) {
  const client = ui.backend.client;
  const campaign = activeCampaign();
  if (!client || !campaign) return;
  const body = {};
  const day = Number(dayValue);
  if (Number.isFinite(day) && day >= 1) body.gameDay = Math.trunc(day);
  const speed = Number(speedValue);
  if (Number.isFinite(speed) && speed > 0) body.gameSpeed = speed;
  if (!Object.keys(body).length) { toast("Enter the game day or speed shown in the game."); return; }
  const result = await backendAction(() => client.setClock(campaign.id, body), "Game clock recorded.");
  if (result) { ui.backend.clock = result; render(); }
}

async function refreshDiagnostics(renderNow = true) {
  const client = ui.backend.client;
  const campaign = activeCampaign();
  if (!client || !campaign || ui.backend.diagnosticsBusy) return;
  ui.backend.diagnosticsBusy = true;
  try {
    ui.backend.diagnostics = await client.diagnostics(campaign.id);
    ui.backend.diagnosticsAt = Date.now();
  } catch (error) {
    ui.backend.error = backendErrorMessage(error);
  } finally {
    ui.backend.diagnosticsBusy = false;
  }
  if (renderNow) render();
}

function bytesLabel(value) {
  const bytes = Number(value) || 0;
  if (bytes < 1024) return `${bytes} B`;
  if (bytes < 1024 * 1024) return `${Math.round(bytes / 1024)} KB`;
  return `${(bytes / (1024 * 1024)).toFixed(1)} MB`;
}

function diagnosticsExportControls() {
  const includePathsBox = h("input", {
    type: "checkbox", checked: ui.diagnosticsIncludePaths,
    onchange: (event) => { ui.diagnosticsIncludePaths = event.target.checked; },
  });
  return [
    divider(),
    h("div", { class: "overline", text: "Export diagnostics" }),
    h("div", { class: "tiny", text: "Writes one JSON file with the backend and API versions, selected window, capture and LiveRecon state, OCR availability, database details, recent errors and timing data. Tokens and credentials are never included." }),
    h("label", { class: "checkline" }, includePathsBox, "Include local folder paths in the export"),
    h("div", { class: "row-buttons" },
      h("button", { class: "brass", onclick: exportDiagnostics }, "Export diagnostics"),
      h("button", { class: "quiet", onclick: () => refreshDiagnostics(true) }, "Refresh diagnostics"),
      h("button", { class: "quiet", onclick: () => { ui.tab = "settings"; render(); } }, "Update Center")),
  ];
}

function diagnosticsPanel() {
  const connected = isBackendConnected();
  const diag = ui.backend.diagnostics;
  const children = [];
  if (!connected && !diag) {
    children.push(h("div", { class: "small muted", text: "Connect the Python backend to see live capture, recognition, database and advisor diagnostics." }));
    children.push(...diagnosticsExportControls());
    return panel("Diagnostics", "Not connected", { status: "unknown" }, ...children);
  }
  if (!diag) {
    children.push(h("div", { class: "small muted", text: "No diagnostics have been read yet." }));
    children.push(...diagnosticsExportControls());
    return panel("Diagnostics", "Live system", { status: "unknown" }, ...children);
  }
  const capture = diag.capture || {};
  const windowInfo = capture.window || (diag.workspace || {}).window || null;
  const live = diag.live || {};
  const counts = diag.counts || {};
  const screens = (diag.recognition || {}).screens || [];
  const cycle = diag.cycle || null;
  const database = diag.database || {};
  const dependencies = diag.dependencies || {};
  const errors = diag.errors || [];

  const timings = diag.timings || {};
  const ocrTimings = timings.ocr || capture.timings || {};
  const apiTimings = timings.api || {};
  const ministryTimings = timings.ministry || {};
  const dbTimings = timings.database || database.operations || {};
  children.push(h("div", { class: "overline", text: "Game window and capture" }));
  children.push(h("div", { class: "small", text: windowInfo ? `${windowInfo.title} — ${windowInfo.process || ""} · ${capture.state || "attached"}` : "No Call of War window detected yet." }));
  children.push(h("div", { class: "small secondary", text: `Capture: ${capture.method || "client area"} · LiveRecon: ${String(live.state || "off")}${live.session ? ` · session ${live.session}` : ""}${capture.windowTitle ? ` · current title "${String(capture.windowTitle).slice(0, 80)}"` : ""}` }));
  children.push(h("div", { class: "figures" },
    figure("Captured", capture.captures ?? capture.framesSeen ?? 0, "attempts"),
    figure("Changed", capture.changedFrames ?? capture.framesSeen ?? 0, "frames"),
    figure("Analysed", capture.analyzed ?? 0, "read"),
    figure("Rate", `${capture.captureRatePerMinute ?? 0}/m`, "capture")));
  children.push(h("div", { class: "figures" },
    figure("Duplicates", capture.duplicates ?? 0, "skipped"),
    figure("Queue replaced", capture.queueReplaced ?? capture.dropped ?? 0, "newer frame"),
    figure("Capture errors", capture.captureErrors ?? 0, null, (capture.captureErrors ?? 0) > 0 ? "caution" : null),
    figure("Unreadable", capture.unreadable ?? 0, "screens", (capture.unreadable ?? 0) > 0 ? "caution" : null)));
  children.push(h("div", { class: "tiny", text: `Reader errors ${capture.readerErrors ?? 0} · inactive-window skips ${capture.inactiveWindowSkips ?? 0}${capture.activeWindow === false ? " · current window is not Call of War" : ""}` }));
  children.push(h("div", { class: "tiny", text: capture.lastSuccess ? `${capture.lastSuccess}${capture.lastSuccessAt ? ` · ${relativeTime(capture.lastSuccessAt)}` : ""}` : "No successful capture yet." }));
  if (capture.lastObservation) children.push(h("div", { class: "tiny", text: String(capture.lastObservation).slice(0, 200) }));
  children.push(h("div", { class: "overline", text: "Measured timings" }));
  children.push(h("div", { class: "tiny", text: `OCR ${ocrTimings.ocrAverageMs != null ? `${Number(ocrTimings.ocrAverageMs).toFixed(0)} ms avg` : "no sample"} / ${ocrTimings.ocrMaxMs != null ? `${Number(ocrTimings.ocrMaxMs).toFixed(0)} ms max` : "—"} · Queue wait ${ocrTimings.queueWaitAverageMs != null ? `${Number(ocrTimings.queueWaitAverageMs).toFixed(0)} ms avg` : "no sample"} · Processing ${ocrTimings.processingAverageMs != null ? `${Number(ocrTimings.processingAverageMs).toFixed(0)} ms avg` : "no sample"}` }));
  children.push(h("div", { class: "tiny", text: `Ministry analysis ${ministryTimings.lastMs != null ? `${Number(ministryTimings.lastMs).toFixed(0)} ms last` : "no completed pass"} · API ${apiTimings.averageMs != null ? `${Number(apiTimings.averageMs).toFixed(1)} ms avg / ${Number(apiTimings.maxMs).toFixed(1)} ms max` : "no sample"} · DB ${dbTimings.averageMs != null ? `${Number(dbTimings.averageMs).toFixed(1)} ms avg / ${Number(dbTimings.maxMs).toFixed(1)} ms max` : "no sample"} (${dbTimings.operations ?? 0} operations)` }));
  if (timings.capture) children.push(h("div", { class: "tiny", text: `Capture side: ${timings.capture.duplicates ?? 0} duplicate(s), ${timings.capture.queueReplaced ?? 0} replaced, ${timings.capture.captureErrors ?? 0} capture error(s), ${timings.capture.unreadable ?? 0} unreadable, ${timings.capture.inactiveWindowSkips ?? 0} inactive-window skip(s).` }));

  children.push(divider());
  children.push(h("div", { class: "overline", text: "Recognition results" }));
  if (screens.length) {
    for (const screen of screens.slice(0, 6)) {
      children.push(h("div", { class: "row" },
        h("div", { class: "grow" },
          h("div", { class: "title", text: `${screen.screen || "unknown"} · ${screen.status || "no_records"}` }),
          h("div", { class: "tiny", text: `${screen.note || screen.method || ""}${screen.observed_at ? ` · ${relativeTime(screen.observed_at)}` : ""}`.trim() }))));
    }
  } else {
    children.push(h("div", { class: "small muted", text: "No screen has been read yet." }));
  }

  children.push(divider());
  children.push(h("div", { class: "overline", text: "Saved intelligence and database" }));
  children.push(h("div", { class: "figures" },
    figure("Intel", counts.intel ?? 0, "records"),
    figure("Provisional", counts.provisional ?? 0, null),
    figure("Conflicts", counts.conflicts ?? 0, null, (counts.conflicts ?? 0) > 0 ? "caution" : null),
    figure("Armies", counts.armies ?? 0, "formations")));
  children.push(h("div", { class: "tiny", text: `Provinces ${counts.provinces ?? 0} · economy metrics ${counts.economyMetrics ?? 0} · screens logged ${counts.screensLogged ?? 0} · orders ${counts.orders ?? 0} (${counts.openOrders ?? 0} open)` }));
  children.push(h("div", { class: "tiny", text: `Database schema ${database.schema ?? "?"} · ${bytesLabel(database.sizeBytes)} · ${database.backups ?? 0} backup(s) · last report ${database.lastReportAt ? relativeTime(database.lastReportAt) : "none"}` }));

  children.push(divider());
  children.push(h("div", { class: "overline", text: "Ministry and advisor activity" }));
  if (cycle) {
    const verification = cycle.verification || {};
    children.push(h("div", { class: "small", text: cycle.chiefSummary || "No summary." }));
    children.push(h("div", { class: "tiny", text: `Inspector General: ${verification.verdict || "not run"} — ${verification.verified ?? 0} verified of ${verification.checked ?? 0} checked${verification.downgraded ? `, ${verification.downgraded} downgraded` : ""}.` }));
    children.push(h("div", { class: "tiny", text: `Last pass ${cycle.createdAt ? relativeTime(cycle.createdAt) : "unknown"} · ${(cycle.ministries || []).filter((item) => item.findings > 0).length} ministries with findings${cycle.advisoryOnly ? " · advisory only" : ""}.` }));
  } else {
    children.push(h("div", { class: "small muted", text: "No ministry pass has run yet." }));
  }

  children.push(divider());
  children.push(h("div", { class: "overline", text: "Dependencies and errors" }));
  const tesseract = dependencies.tesseractFound ? (dependencies.tesseractPath || "found") : `not found (configured: ${dependencies.tesseractConfigured || "tesseract"})`;
  children.push(h("div", { class: "tiny", text: `Python ${dependencies.python || "?"} · pillow ${dependencies.pillow ? "yes" : "no"} · pytesseract ${dependencies.pytesseract ? "yes" : "no"} · Tesseract ${tesseract}` }));
  children.push(h("div", { class: "tiny", text: `Local text model: ${dependencies.modelAvailable ? `available at ${dependencies.ollamaUrl}` : "not configured (rules-only chat)"}` }));
  if (ui.backend.error) children.push(h("div", { class: "small", style: "color:var(--signal-amber)", text: ui.backend.error }));
  if (errors.length) {
    for (const message of errors.slice(0, 4)) {
      children.push(h("div", { class: "tiny", style: "color:var(--signal-amber)", text: String(message).slice(0, 220) }));
    }
  } else {
    children.push(h("div", { class: "tiny", text: "No error reported." }));
  }
  children.push(...diagnosticsExportControls());
  return panel("Diagnostics", "Live system", { status: errors.length || ui.backend.error ? "caution" : "sound" }, ...children);
}

function ministryPassPanel() {
  const cycle = ui.backend.cycle;
  if (!cycle) return h("div", {});
  const verification = cycle.verification || {};
  const ministryRows = [];
  const findings = [];
  for (const ministry of cycle.ministries || []) {
    const items = ministry.findings || [];
    if (items.length) ministryRows.push({ department: ministry.department, count: items.length });
    for (const item of items) findings.push(item);
  }
  const rank = { critical: 0, caution: 1, unknown: 2, sound: 3 };
  const ordered = findings.slice().sort((a, b) => {
    const diff = (rank[a.severity] ?? 9) - (rank[b.severity] ?? 9);
    return diff !== 0 ? diff : Number(b.confidence || 0) - Number(a.confidence || 0);
  });
  return panel("Ministry Pass", "Continuous · event driven", { status: verification.verdict === "verified" ? "sound" : verification.verdict === "unsupported" ? "caution" : "unknown" },
    h("div", { class: "small secondary", text: "Every ministry reads campaign memory when new intelligence arrives. The Inspector General verifies the evidence before the Chief of Staff consolidates a report." }),
    h("div", { class: "tiny", text: `Inspector General: ${verification.verdict || "not run"} — ${verification.verified ?? 0} verified of ${verification.checked ?? 0} checked${verification.downgraded ? `, ${verification.downgraded} downgraded` : ""}.` }),
    ministryRows.length ? h("div", { class: "pill-row" }, ...ministryRows.map((item) => h("span", { class: "badge unknown", text: `${item.department} · ${item.count}` }))) : null,
    ordered.length ? divider() : null,
    ...ordered.slice(0, 6).map((item) => h("div", { class: "row" },
      h("div", { class: "grow" },
        h("div", { class: "title", text: item.title }),
        h("div", { class: "tiny", text: `${engine.DEPARTMENT_SHORT[item.department] ?? item.department} · ${item.severity} · ${item.verified ? "verified" : "not verified"}${item.verificationNote ? ` · ${item.verificationNote}` : ""}` })))),
    h("div", { class: "row-buttons" }, h("button", { class: "quiet", onclick: () => refreshContinuousCycle().then(() => render()) }, "Refresh pass")));
}

function backendEnvironmentPanel() {
  const env = ui.environment.info;
  const children = [];
  if (!native.hasNativeHost) {
    children.push(h("div", { class: "small secondary", text: "Python and OCR dependencies are managed by the Windows desktop app. In the browser PWA there is nothing to install." }));
    return panel("Backend Dependencies", "Automatic setup", {}, ...children);
  }
  if (env) {
    children.push(h("div", { class: "small secondary", text: `Python: ${env.python?.found ? `${env.python.version || "found"} (${env.python.file || ""})` : "not found"} · pillow/pytesseract: ${env.packages?.ready ? "ready" : "missing"} · Tesseract OCR: ${env.tesseract?.found ? env.tesseract.path : "not found"}` }));
    children.push(h("div", { class: "tiny", text: `Backend source: ${env.autoUpdateBackend === false ? "manual/installed fallback" : "automatic verified installation and update"}. ${env.backend?.core ? `Active folder: ${env.backend.core}` : ""}` }));
    if (env.sourceNote || env.backend?.sourceNote) children.push(h("div", { class: "tiny", text: env.sourceNote || env.backend.sourceNote }));
    if (env.note) children.push(h("div", { class: "tiny", style: "color:var(--signal-amber)", text: env.note }));
  } else {
    children.push(h("div", { class: "small secondary", text: "The desktop shell checks and installs Python, pillow, pytesseract and Tesseract OCR automatically, and installs or updates the verified private backend runtime from its GitHub release without exposing the source publicly." }));
  }
  if (ui.environment.error) children.push(h("div", { class: "small", style: "color:var(--signal-amber)", text: ui.environment.error }));
  children.push(h("div", { class: "row-buttons" },
    h("button", { class: "quiet", disabled: ui.environment.busy, onclick: () => checkEnvironment() }, "Check dependencies"),
    h("button", { class: "brass", disabled: ui.environment.busy, onclick: () => installEnvironment() }, ui.environment.busy ? "Installing…" : "Install / repair dependencies")));
  children.push(h("div", { class: "tiny", text: "Uses winget for missing Python or Tesseract OCR, pip --user for pillow and pytesseract, and the private backend repository release for the backend source. A verified backend version is kept beside previous versions for recovery." }));
  return panel("Backend Dependencies", "Automatic setup", { status: env?.packages?.ready ? "sound" : "unknown" }, ...children);
}

async function checkEnvironment() {
  if (!native.hasNativeHost) return;
  ui.environment.busy = true;
  ui.environment.error = "";
  render();
  try {
    ui.environment.info = await native.environment();
  } catch (error) {
    ui.environment.error = String(error?.message || error);
  } finally {
    ui.environment.busy = false;
    render();
  }
}

async function installEnvironment() {
  if (!native.hasNativeHost) return;
  ui.environment.busy = true;
  ui.environment.error = "";
  render();
  try {
    const result = await native.setupDependencies();
    ui.environment.info = result?.environment ?? null;
    if (result && !result.ok) ui.environment.error = result?.environment?.note || "Dependencies could not be installed.";
    if (result?.ok) toast("Backend dependencies are ready.");
  } catch (error) {
    ui.environment.error = String(error?.message || error);
  } finally {
    ui.environment.busy = false;
    render();
  }
}

function updateCenterPanel() {
  const info = ui.updates.info;
  const children = [];
  children.push(h("div", { class: "small secondary", text: `This build is War Cabinet ${APP_VERSION}. ${native.hasNativeHost ? "Updates are checked on GitHub and installed only when the SHA-256 checksum matches; campaign data is kept in the data folder." : "In the browser PWA, updates arrive through GitHub Pages; use the Releases page for desktop builds."}` }));
  if (ui.updates.error) children.push(h("div", { class: "small", style: "color:var(--signal-amber)", text: ui.updates.error }));
  if (ui.updates.result?.ok) children.push(h("div", { class: "small", style: "color:var(--signal-green)", text: ui.updates.result.message || "Update installer started." }));
  if (info?.ok) {
    children.push(h("div", { class: "tiny", text: `Latest release: ${info.name || info.latestTag || "unknown"}${info.prerelease ? " (pre-release)" : ""}${info.available ? " — update available" : " — up to date"}` }));
    if (info.notes) children.push(h("div", { class: "tiny", style: "white-space:pre-wrap", text: info.notes.split(/\r?\n/).slice(0, 8).join("\n").slice(0, 800) }));
    if (info.checksum === false) children.push(h("div", { class: "tiny", style: "color:var(--signal-amber)", text: "No SHA-256 checksum was published for this release, so automatic installation is disabled; use the release page." }));
  }
  if (native.hasNativeHost) {
    children.push(h("div", { class: "row-buttons" },
      h("button", { class: "brass", disabled: ui.updates.busy || ui.updates.installBusy, onclick: () => checkForUpdates() }, ui.updates.busy ? "Checking…" : "Check for updates"),
      info?.ok && info.available && info.checksum
        ? h("button", { class: "green", disabled: ui.updates.installBusy || ui.updates.busy, onclick: () => installUpdate() }, ui.updates.installBusy ? "Downloading and verifying…" : "Install verified update")
        : null,
      info?.ok && info.releaseUrl ? h("button", { class: "quiet", onclick: () => window.open(info.releaseUrl, "_blank", "noopener") }, "Open release page") : null));
    if (info?.ok && info.available && info.prerelease) children.push(h("div", { class: "tiny", text: "This verified pre-release development build can be installed here without a manual reinstall. The public 1.0.1 and earlier desktop releases remain available for rollback." }));
  } else {
    children.push(h("div", { class: "row-buttons" },
      h("button", { onclick: () => window.open(RELEASES_URL, "_blank", "noopener") }, "Open releases")));
  }
  return panel("Update Center", "Verified updates", { status: info?.ok ? (info.available ? "caution" : "sound") : "unknown" }, ...children);
}

async function checkForUpdates() {
  if (!native.hasNativeHost) return;
  ui.updates.busy = true;
  ui.updates.error = "";
  ui.updates.info = null;
  render();
  try {
    ui.updates.info = await native.checkUpdates();
  } catch (error) {
    ui.updates.error = String(error?.message || error);
  } finally {
    ui.updates.busy = false;
    render();
  }
}

async function installUpdate() {
  const info = ui.updates.info;
  if (!native.hasNativeHost || !info?.ok || !info.latestTag) return;
  ui.updates.installBusy = true;
  ui.updates.error = "";
  render();
  try {
    const result = await native.installUpdate(info.latestTag);
    ui.updates.result = result;
    if (result && !result.ok) ui.updates.error = result.error || "The update could not be installed.";
  } catch (error) {
    ui.updates.error = String(error?.message || error);
  } finally {
    ui.updates.installBusy = false;
    render();
  }
}

// MARK: - Desktop command rail

function railCard(title, overline, ...children) {
  return h("section", { class: "rail-card" },
    h("div", { class: "overline", text: overline }),
    h("h3", { text: title }),
    ...children);
}

function renderRail(campaign) {
  const rail = document.getElementById("rail");
  if (!rail) return;
  rail.replaceChildren();
  if (!campaign) {
    rail.append(railCard("No round selected", "Command rail",
      h("div", { class: "small secondary", text: "Open or create a round to see live monitoring, collection progress and Chief of Staff recommendations." })));
    return;
  }
  const live = ui.backend.live || {};
  const collection = ui.backend.collection;
  const progress = collection?.progress || { completed: 0, total: 15, percent: 0 };
  const percent = Math.max(0, Math.min(100, Number(progress.percent) || 0));
  const briefing = campaign.briefing;
  const analysis = ui.backend.analysis || {};
  const diag = ui.backend.diagnostics || {};
  const capture = diag.capture || {};
  const timings = diag.timings || {};
  const liveText = live.running
    ? `${String(live.state || "observing")}${live.screen_label ? ` · ${live.screen_label}` : ""}`
    : "Off";
  rail.append(
    h("div", { class: "rail-head" },
      h("div", { class: "overline", text: "Command rail" }),
      h("div", { class: "small secondary", text: campaign.name })),
    railCard("Live Monitoring", liveText,
      h("div", { class: "figures" },
        figure("Captured", live.frames_captured ?? live.captures ?? live.frames_seen ?? 0, "attempts"),
        figure("Analysed", live.analyzed ?? 0, "frames"),
        figure("Queue", live.queue_depth ?? 0, "waiting")),
      live.last_observation ? h("div", { class: "tiny", text: String(live.last_observation).slice(0, 160) }) : null,
      live.lastError ? h("div", { class: "tiny", style: "color:var(--signal-amber)", text: String(live.lastError).slice(0, 180) }) : null,
      h("div", { class: "row-buttons" },
        h("button", { class: live.running && live.state !== "paused" ? "quiet" : "green", onclick: toggleLiveMonitoring }, liveControlLabel(live)),
        h("button", { class: "quiet", onclick: () => go("diagnostics") }, "Diagnostics"))),
    railCard("Collection", collection?.state ? collectionStateLabel(collection.state) : "Not collecting",
      h("div", { class: "row" },
        h("div", { class: "grow small", text: `${progress.completed}/${progress.total} requirements current` }),
        h("div", { class: "collection-percent small", text: `${percent}%` })),
      h("div", { class: "bar-track" }, h("div", { class: `bar-fill ${collection?.state === "complete" ? "sound" : "caution"}`, style: `width:${percent}%` })),
      h("div", { class: "small secondary", text: collection?.current
        ? `Next: ${collection.current.panel} — ${collection.current.title}.`
        : (collection?.guidance || "Start Collect All Intelligence for a guided checklist.") }),
      h("div", { class: "tiny", text: `${collection?.missingCount ?? 15} missing · ${collection?.estimatedLabel || "ready now"}` }),
      h("div", { class: "row-buttons" },
        h("button", { class: "brass", onclick: () => go("command") }, "Collection controls"),
        h("button", { class: "quiet", onclick: showMissingIntelligence }, "Missing intelligence"))),
    railCard("Chief of Staff", briefing?.nationalStatus ? `National status: ${briefing.nationalStatus}` : "No briefing yet",
      briefing && briefing.priorities?.length
        ? h("div", {}, ...briefing.priorities.slice(0, 3).map((line, index) => h("div", { class: "row" },
          h("div", { class: "mono small", style: "color:var(--brass-dim);width:16px", text: `${index + 1}.` }),
          h("div", { class: "grow small", text: line }))))
        : h("div", { class: "small muted", text: "Convene the Cabinet or run Deep Cabinet Analysis for recommendations." }),
      h("div", { class: "tiny", text: analysis.state && analysis.state !== "idle"
        ? `Deep analysis: ${analysis.state}${analysis.durationMs != null ? ` · ${Math.round(analysis.durationMs)} ms` : ""}`
        : "Event-driven analysis is on." }),
      h("button", { class: "quiet", onclick: () => go("cabinet") }, "Open Cabinet")),
    railCard("Diagnostics", diag.campaign ? `API ${timings.api?.averageMs != null ? `${timings.api.averageMs.toFixed(0)} ms avg` : "ready"}` : "Not connected",
      h("div", { class: "figures" },
        figure("Capture", `${capture.captureRatePerMinute ?? 0}/m`, "rate"),
        figure("Duplicates", capture.duplicates ?? 0, "skipped"),
        figure("Read", capture.lastReadSeconds != null ? `${Math.round(capture.lastReadSeconds * 1000)} ms` : "—", "OCR")),
      h("div", { class: "tiny", text: `API ${timings.api?.averageMs != null ? `${timings.api.averageMs.toFixed(1)} ms avg / ${timings.api.maxMs.toFixed(1)} ms max` : "no sample"} · DB ${timings.database?.averageMs != null ? `${timings.database.averageMs.toFixed(1)} ms avg` : "no sample"}` }),
      h("div", { class: "row-buttons" },
        h("button", { class: "quiet", onclick: () => refreshDiagnostics(true) }, "Refresh"),
        h("button", { class: "quiet", onclick: () => go("diagnostics") }, "Open diagnostics"))));
}

// MARK: - Capture Intelligence

function ensureCaptureQueue() {
  if (!ui.capture.queue) {
    ui.capture.queue = capture.createOcrQueue({
      analyze: (job) => analyzeCaptureJob(job),
      onChange: (state) => { ui.capture.queueState = state; render(); },
      maxQueue: capture.MAX_QUEUED_OCR_JOBS,
      maxActive: 1,
    });
  } else {
    ui.capture.queueState = ui.capture.queue.state();
  }
  return ui.capture.queue;
}

function startCaptureSession() {
  const campaign = activeCampaign();
  const heraldDate = ui.capture.heraldDate.trim() || null;
  ui.capture.session = capture.createCaptureSession({
    campaignId: campaign?.id ?? null,
    panel: ui.capture.panelOverride,
    title: ui.capture.panelOverride === "World Herald" && heraldDate ? `World Herald ${heraldDate}` : "",
    heraldDate,
  });
  ui.capture.editingFactId = null;
  ui.capture.lastFrame = null;
  persistCaptureSession();
  return ui.capture.session;
}

function persistCaptureSession() {
  const campaign = activeCampaign();
  if (!campaign || !ui.capture.session) return;
  campaign.captureSessions = Array.isArray(campaign.captureSessions) ? campaign.captureSessions : [];
  const copy = JSON.parse(JSON.stringify(ui.capture.session));
  const index = campaign.captureSessions.findIndex((item) => item.id === copy.id);
  if (index >= 0) campaign.captureSessions[index] = copy; else campaign.captureSessions.push(copy);
  saveStore();
}

async function analyzeCaptureJob(job) {
  const campaign = activeCampaign();
  if (!campaign) throw new Error("Open a round before capturing intelligence.");
  let lines = job.lines;
  let ocrMs = null;
  if ((!lines || lines.length === 0) && job.screenshot) {
    if (!native.hasNativeHost) throw new Error("Window capture and Windows OCR need the Windows desktop app.");
    const ocr = await native.ocrImage(job.screenshot);
    lines = ocr?.lines ?? [];
    ocrMs = ocr?.ms ?? null;
  }
  if (!ui.capture.session || ui.capture.session.state !== "active") startCaptureSession();
  const outcome = capture.analyzeCaptureText(ui.capture.session, {
    lines: lines ?? [],
    screenshot: job.screenshot || null,
    capturedAt: job.capturedAt || Date.now(),
    doctrine: campaign.nation?.doctrine || "Allies",
    catalogue,
    panelOverride: job.panelOverride || (ui.capture.panelOverride !== "Auto" ? ui.capture.panelOverride : null),
    source: job.source || "Capture",
    unreadableFields: job.unreadableFields || [],
  });
  ui.capture.lastFrame = { ...outcome, ocrMs, source: job.source || "Capture" };
  persistCaptureSession();
  render();
  return outcome;
}

async function refreshCaptureWindows() {
  if (!native.hasNativeHost) { ui.capture.windowError = "Window capture is available in the Windows desktop app only."; render(); return; }
  ui.capture.refreshing = true;
  ui.capture.windowError = "";
  render();
  try {
    const result = await native.captureWindows();
    ui.capture.windows = result?.windows ?? [];
    const preferred = ui.capture.windows.find((item) => /call of war/i.test(item.title)) ?? ui.capture.windows[0] ?? null;
    if (!ui.capture.selectedHandle || !ui.capture.windows.some((item) => item.handle === ui.capture.selectedHandle)) {
      ui.capture.selectedHandle = preferred ? preferred.handle : null;
    }
  } catch (error) {
    ui.capture.windowError = String(error?.message || error);
  } finally {
    ui.capture.refreshing = false;
    render();
  }
}

async function captureSelectedWindow() {
  if (!native.hasNativeHost) { toast("Window capture is available in the Windows desktop app only."); return; }
  if (!ui.capture.selectedHandle) { toast("Choose a game window first."); return; }
  if (!ui.capture.session || ui.capture.session.state !== "active") startCaptureSession();
  ui.capture.busy = true;
  ui.capture.message = "Capturing the selected window…";
  render();
  try {
    const result = await native.captureWindow(ui.capture.selectedHandle);
    if (!result?.ok) throw new Error(result?.error || "The window could not be captured.");
    const queue = ensureCaptureQueue();
    const job = {
      screenshot: result.dataUrl,
      source: result.title || "Window capture",
      capturedAt: Date.parse(result.capturedAt) || Date.now(),
      panelOverride: ui.capture.panelOverride !== "Auto" ? ui.capture.panelOverride : null,
    };
    ui.capture.message = `Frame queued for async analysis (${result.width}×${result.height}).`;
    queue.enqueue(job).catch((error) => { ui.capture.message = String(error?.message || error); render(); });
  } catch (error) {
    ui.capture.message = String(error?.message || error);
    toast(ui.capture.message);
  } finally {
    ui.capture.busy = false;
    render();
  }
}

function addCaptureTextFrame() {
  const campaign = activeCampaign();
  if (!campaign) return;
  const lines = ui.capture.text.split(/\r?\n/).map((line) => line.trim()).filter(Boolean);
  if (lines.length === 0) { toast("Paste the recognised text for one frame first."); return; }
  if (!ui.capture.session || ui.capture.session.state !== "active") startCaptureSession();
  const queue = ensureCaptureQueue();
  const job = {
    lines,
    source: "Pasted text",
    capturedAt: Date.now(),
    panelOverride: ui.capture.panelOverride !== "Auto" ? ui.capture.panelOverride : null,
  };
  ui.capture.message = "Frame queued for analysis.";
  queue.enqueue(job).then(() => { ui.capture.text = ""; render(); }).catch((error) => { ui.capture.message = String(error?.message || error); render(); });
  render();
}

function saveFactCorrection(factId) {
  const session = ui.capture.session;
  if (!session) return;
  capture.correctFact(session, factId, {
    value: ui.capture.editValue,
    subject: ui.capture.editSubject,
    note: ui.capture.editNote,
  });
  ui.capture.editingFactId = null;
  persistCaptureSession();
  render();
}

function applyCaptureSession() {
  const campaign = activeCampaign();
  if (!campaign || !ui.capture.session) return;
  const applied = capture.applySessionToCampaign(ui.capture.session, campaign);
  persistAndRender();
  toast(`Applied ${applied} record${applied === 1 ? "" : "s"} from the capture session.`);
}

function captureView() {
  const campaign = activeCampaign();
  const fragment = document.createDocumentFragment();
  const state = ui.capture;
  const session = state.session;
  const host = native.hasNativeHost;
  ensureCaptureQueue();
  const queue = state.queueState || { active: 0, pending: 0, dropped: 0, completed: 0, failed: 0 };

  // 1. Window capture (Windows desktop only).
  const windowChildren = [
    h("div", { class: "small secondary", text: host
      ? "Pick the Call of War window, then capture it. Capture only takes a screenshot of the selected window; nothing is clicked, typed or sent to the game."
      : "Window capture is Windows-only. In this browser session you can still paste recognised text into a manual capture session below. The Windows desktop app captures the selected game window." }),
  ];
  if (host) {
    const options = state.windows.map((item) => [String(item.handle), `${item.title} — ${item.process} (${item.width}×${item.height})`]);
    windowChildren.push(h("div", { class: "form-row" },
      state.windows.length
        ? selectFrom(options, state.selectedHandle === null ? "" : String(state.selectedHandle), (value) => { state.selectedHandle = Number(value); render(); }, { "aria-label": "Game window" })
        : h("div", { class: "small muted", text: "No windows listed yet. Choose Refresh windows." }),
      h("button", { class: "quiet", disabled: state.refreshing, onclick: () => refreshCaptureWindows() }, state.refreshing ? "Refreshing…" : "Refresh windows")));
    windowChildren.push(h("div", { class: "row-buttons" },
      h("button", { class: "brass", disabled: state.busy || !state.selectedHandle, onclick: () => captureSelectedWindow() }, state.busy ? "Capturing…" : "Capture Selected Window"),
      h("button", { class: "quiet", disabled: !state.selectedHandle, onclick: () => { if (!state.session) startCaptureSession(); render(); } }, state.session ? "Session active" : "Start session for window")));
  }
  if (state.windowError) windowChildren.push(h("div", { class: "small", style: "color:var(--signal-amber)", text: state.windowError }));
  if (state.message) windowChildren.push(h("div", { class: "tiny", text: state.message }));
  windowChildren.push(h("div", { class: "tiny", text: `Background OCR queue: ${queue.active} running · ${queue.pending} waiting · ${queue.completed} done · ${queue.dropped} dropped (limit ${capture.MAX_QUEUED_OCR_JOBS} waiting, one job at a time).` }));
  if (state.lastFrame) {
    const last = state.lastFrame;
    if (last.skipped) {
      windowChildren.push(h("div", { class: "tiny", text: "The last frame was identical to an earlier frame in this session and was skipped." }));
    } else if (last.kind === "Unrecognised" || !last.result) {
      windowChildren.push(h("div", { class: "small", style: "color:var(--signal-amber)", text: "Panel not recognised. Choose the panel yourself in the session options and capture again." }));
    } else {
      windowChildren.push(divider());
      windowChildren.push(h("div", { class: "small", text: `${last.kind}: ${last.added} new fact(s), ${last.duplicates} duplicate(s) removed${last.ocrMs ? ` · OCR ${last.ocrMs} ms` : ""}.` }));
      if (last.frame?.ambiguous) windowChildren.push(h("div", { class: "tiny", style: "color:var(--signal-amber)", text: `Classifier read this as ${last.frame.classifier}, which is ambiguous. Check the panel choice before applying.` }));
      if (last.result.unreadableFields?.length) windowChildren.push(h("div", { class: "tiny", style: "color:var(--signal-amber)", text: last.result.unreadableFields.join(" · ") }));
    }
  }
  fragment.append(panel("Capture Intelligence", host ? "Game Sidebar · Windows window capture" : "Game Sidebar · manual sessions", { status: host ? "sound" : "unknown" }, ...windowChildren));

  // 2. Manual capture session for scrolling panels.
  const sessionChildren = [];
  sessionChildren.push(h("div", { class: "small secondary", text: "Use a manual session when a panel scrolls: capture a frame, scroll, capture again. Overlapping rows are deduplicated, screenshots and timestamps are kept, and corrections keep the original reading." }));
  const panelOptions = [["Auto", "Auto-detect panel"], ...engine.PANEL_KINDS.filter((kind) => kind !== "Unrecognised").map((kind) => [kind, kind])];
  sessionChildren.push(h("div", { class: "form-grid three" },
    h("label", { class: "field" }, "Panel", selectFrom(panelOptions, state.panelOverride, (value) => {
      state.panelOverride = value;
      if (state.session) state.session.panel = value;
      render();
    })),
    h("label", { class: "field" }, "World Herald day (manual)", (() => {
      const input = h("input", { type: "text", placeholder: "Day 14 or 1941-06-22", value: state.heraldDate, "aria-label": "World Herald day" });
      input.addEventListener("input", (event) => { state.heraldDate = event.target.value; if (state.session) state.session.heraldDate = event.target.value.trim() || null; });
      return input;
    })()),
    h("label", { class: "field" }, "Session", h("div", { class: "row" },
      h("span", { class: `badge ${session?.state === "active" ? "sound" : session ? "unknown" : "unknown"}`, text: session ? session.state.toUpperCase() : "NONE" }),
      !session ? h("button", { class: "brass", onclick: () => { startCaptureSession(); render(); } }, "Start Session")
        : session.state === "active" ? h("button", { class: "quiet", onclick: () => { capture.endCaptureSession(session, Date.now()); persistCaptureSession(); render(); toast("Capture session ended."); } }, "End Session")
          : h("button", { class: "quiet", onclick: () => { state.session = null; state.lastFrame = null; render(); } }, "Close Session")))));
  let analyzeButton = null;
  const textarea = h("textarea", {
    placeholder: "Paste the recognised text of one frame (Windows OCR result, Live Text copy, or test fixture).",
    oninput: (event) => {
      state.text = event.target.value;
      if (analyzeButton) analyzeButton.disabled = !state.text.trim();
    },
  });
  textarea.value = state.text;
  sessionChildren.push(textarea);
  analyzeButton = h("button", { class: "brass", disabled: !state.text.trim(), onclick: () => addCaptureTextFrame() }, "Analyze Text as Frame");
  sessionChildren.push(h("div", { class: "row-buttons" },
    analyzeButton,
    session && session.facts.some((fact) => !fact.removed) ? h("button", { class: "green", onclick: () => applyCaptureSession() }, "Apply Session to Round") : null));
  if (session) {
    const summary = capture.summaryOf(session);
    sessionChildren.push(divider());
    sessionChildren.push(h("div", { class: "figures" },
      figure("Frames", summary.frames, "captured"),
      figure("Facts", summary.facts, "unique"),
      figure("Duplicates", summary.duplicatesRemoved, "removed"),
      figure("Corrections", summary.corrections, "recorded"),
      figure("Screenshots", summary.screenshots, "kept"),
      figure("Unreadable", summary.unreadable, "fields", summary.unreadable ? "caution" : null)));
    if (session.frames.length) {
      sessionChildren.push(h("div", { class: "overline", text: "Frames (screenshots and timestamps)" }));
      sessionChildren.push(h("div", { class: "capture-thumbs" }, ...session.frames.slice().reverse().map((frame) => h("figure", { class: "capture-thumb" },
        frame.screenshot ? h("img", { src: frame.screenshot, alt: `Frame ${frame.panel}`, loading: "lazy" }) : h("div", { class: "capture-thumb-placeholder tiny", text: "No screenshot" }),
        h("figcaption", { class: "tiny", text: `${frame.panel} · ${formatDate(frame.capturedAt)} · +${frame.added} new / ${frame.duplicates} dup` })))));
    }
    if (session.facts.some((fact) => !fact.removed)) {
      sessionChildren.push(h("div", { class: "overline", text: "Extracted facts (editable corrections)" }));
      for (const fact of session.facts.filter((item) => !item.removed).slice().reverse()) {
        if (state.editingFactId === fact.id) {
          const valueInput = h("input", { type: "text", value: state.editValue, oninput: (event) => { state.editValue = event.target.value; }, "aria-label": "Corrected value" });
          const subjectInput = h("input", { type: "text", value: state.editSubject, oninput: (event) => { state.editSubject = event.target.value; }, "aria-label": "Corrected subject" });
          const noteInput = h("input", { type: "text", value: state.editNote, placeholder: "Correction note", oninput: (event) => { state.editNote = event.target.value; }, "aria-label": "Correction note" });
          sessionChildren.push(h("div", { class: "row" },
            h("div", { class: "grow" },
              h("div", { class: "title", text: `${fact.kind} · ${fact.subject}` }),
              h("div", { class: "form-grid three" }, subjectInput, valueInput, noteInput)),
            h("div", { class: "row-buttons" },
              h("button", { class: "green", onclick: () => saveFactCorrection(fact.id) }, "Save"),
              h("button", { class: "quiet", onclick: () => { state.editingFactId = null; render(); } }, "Cancel"))));
        } else {
          sessionChildren.push(h("div", { class: "row" },
            h("div", { class: "grow" },
              h("div", { class: "title" }, `${fact.subject}${fact.attribute ? ` · ${fact.attribute}` : ""} `, h("span", { class: "badge unknown", text: fact.kind.toUpperCase() }), fact.corrected ? h("span", { class: "badge caution", text: "CORRECTED" }) : null),
              h("div", { class: "tiny", text: `${fact.value}${fact.date ? ` · ${fact.date}` : fact.day ? ` · ${fact.day}` : ""}${fact.corrected && fact.originalValue !== null ? ` · was ${fact.originalValue}` : ""}${fact.correctionNote ? ` · ${fact.correctionNote}` : ""}` }),
              h("div", { class: "tiny", text: `Captured ${formatDate(fact.observedAt)} · ${fact.provenance}` })),
            h("div", { class: "row-buttons" },
              h("button", { class: "quiet", onclick: () => { state.editingFactId = fact.id; state.editValue = String(fact.value ?? ""); state.editSubject = fact.subject ?? ""; state.editNote = fact.correctionNote || ""; render(); } }, "Correct"),
              h("button", { class: "quiet", onclick: () => { capture.removeFact(session, fact.id); persistCaptureSession(); render(); } }, "Remove"))));
        }
      }
    }
  }
  fragment.append(panel("Manual Capture Session", "Scrolling panels · deduplicate · correct", { status: session?.state === "active" ? "caution" : "unknown" }, ...sessionChildren));

  // 3. World Herald history kept separate from current army strength.
  const herald = Array.isArray(campaign.herald) ? campaign.herald : [];
  const casualtyTotal = herald.reduce((sum, entry) => sum + (Number(entry.casualties) || 0), 0);
  const heraldChildren = [
    h("div", { class: "small secondary", text: "World Herald entries are historical losses only. They never change current army strength, which comes only from observed army panels." }),
    h("div", { class: "figures" },
      figure("Entries", herald.length, "history"),
      figure("Casualties", engine.StrategyRules.compactFigure(casualtyTotal), "sum recorded"),
      figure("Days", new Set(herald.map((entry) => entry.date || entry.day).filter(Boolean)).size, "dated")),
  ];
  if (herald.length === 0) {
    heraldChildren.push(h("div", { class: "small muted", text: "No World Herald history on file. Choose World Herald above, set the day manually, then capture or paste each scrolled frame. Historical losses stay here, separate from armies." }));
  } else {
    heraldChildren.push(divider());
    for (const entry of herald.slice(-40).reverse()) {
      const losses = Object.entries(entry.unitLosses ?? {}).map(([unit, count]) => `${unit} ×${count}`).join(", ");
      heraldChildren.push(h("div", { class: "row" },
        h("div", { class: "grow" },
          h("div", { class: "title" }, `${entry.kind.toUpperCase()} `, h("span", { class: "tiny", text: `${entry.date || entry.day || "date not read"}${entry.countries?.length ? ` · ${entry.countries.join(", ")}` : ""}` })),
          h("div", { class: "tiny", text: entry.text }),
          losses ? h("div", { class: "tiny", text: `Unit losses: ${losses}` }) : null,
          entry.province ? h("div", { class: "tiny", text: `Province: ${entry.province}` }) : null,
          entry.casualties !== null && entry.casualties !== undefined ? h("div", { class: "tiny", text: `Casualties: ${entry.casualties}` }) : null,
          entry.corrected ? h("div", { class: "tiny", style: "color:var(--signal-amber)", text: `Corrected${entry.correctionNote ? `: ${entry.correctionNote}` : ""}` }) : null),
        h("span", { class: "badge unknown", text: entry.kind.toUpperCase() })));
    }
    heraldChildren.push(h("button", { class: "danger", onclick: () => { campaign.herald = []; persistAndRender(); } }, "Clear World Herald History"));
  }
  fragment.append(panel("World Herald", "Historical losses · separate from current armies", { status: herald.length ? "sound" : "unknown" }, ...heraldChildren));

  // 4. Saved capture sessions on this round.
  const saved = Array.isArray(campaign.captureSessions) ? campaign.captureSessions : [];
  fragment.append(panel("Capture Sessions on File", `${saved.length} session${saved.length === 1 ? "" : "s"}`, {},
    saved.length === 0
      ? h("div", { class: "small muted", text: "No capture session has been saved to this round yet." })
      : saved.slice().reverse().map((item) => {
        const summary = capture.summaryOf(item);
        return h("div", { class: "row" },
          h("div", { class: "grow" },
            h("div", { class: "title", text: item.title || "Capture session" }),
            h("div", { class: "tiny", text: `${formatDate(item.startedAt)}${item.endedAt ? ` → ${formatDate(item.endedAt)}` : " · active"} · ${summary.frames} frame(s) · ${summary.facts} fact(s) · ${summary.screenshots} screenshot(s) · ${summary.duplicatesRemoved} duplicate(s) · ${summary.corrections} correction(s)` })),
          h("span", { class: `badge ${item.state === "active" ? "caution" : "sound"}`, text: (item.state || "saved").toUpperCase() }));
      })));
  return fragment;
}

// MARK: - Start

async function init() {
  try {
    const versionResponse = await fetch("version.json", { cache: "no-store" });
    if (versionResponse.ok) {
      const payload = await versionResponse.json();
      if (payload?.version) APP_VERSION = String(payload.version);
    }
  } catch {}
  try {
    const response = await fetch("unit-catalogue.txt");
    if (response.ok) catalogue = engine.ingestCatalogue(await response.text());
  } catch {}
  store = loadStore();
  if (!store.campaigns.some((campaign) => campaign.id === store.activeCampaignId)) {
    store.activeCampaignId = store.campaigns[0]?.id ?? null;
  }
  render();
  if (!native.hasNativeHost && "serviceWorker" in navigator && (location.protocol === "https:" || location.hostname === "localhost")) {
    navigator.serviceWorker.register("sw.js").catch(() => {});
  }
  if (native.hasNativeHost) {
    native.info().then((info) => {
      ui.nativeInfo = info;
      if (ui.tab === "settings") render();
    }).catch(() => {});
    connectBackend(false, true);
  }
  if (catalogue.loadError) toast(`Catalogue: ${catalogue.loadError}`);
}

// Called by the Windows desktop shell's menu, so File → Export/Backup/Restore
// act on the page's own store rather than a copy.
if (typeof window !== "undefined") {
  window.warCabinetHost = (action) => {
    if (action === "export") exportData();
    else if (action === "import") importData();
    else if (action === "backup") {
      native.backup(JSON.stringify(store))
        .then((entry) => { toast(entry?.name ? `Backup written: ${entry.name}` : "Backup written."); })
        .catch((error) => toast(String(error.message || error)));
    } else if (action === "restore") {
      native.restore()
        .then((file) => { if (file) applyImportedText(file.text, `Restored ${file.name}.`); })
        .catch((error) => toast(String(error.message || error)));
    } else if (action === "backendReady") {
      if (!isBackendConnected()) connectBackend(false, true);
    } else if (action === "reload") render();
  };
}

init();
