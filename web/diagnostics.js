// Diagnostics export shared by the web app and the Windows desktop shell.
//
// Produces one plain JSON document describing the running system: backend and
// API versions, the selected game window, capture and LiveRecon state, OCR
// availability, database details, recent errors and timing data. Credentials
// and tokens are never included; local paths are replaced with "<path>" unless
// the caller explicitly asks to include them.

export const DIAGNOSTICS_SCHEMA_VERSION = 1;

const SECRET_KEYS = /token|password|secret|authorization|credential|api[_-]?key/i;
const SECRET_TEXT = /\b(X-LWC-Token|token|password|secret|authorization|api[_-]?key|credential)\b\s*[:=]\s*["']?[^\s"',;]+["']?/gi;
const BEARER_TEXT = /\bBearer\s+[A-Za-z0-9._~+/-]+=*/gi;
// Windows drive paths and common Unix home/system prefixes are treated as
// private unless the user opts in. Over-redacting an error message is safer
// than echoing a local folder into a shared diagnostics file.
const WINDOWS_PATH = /\b[A-Za-z]:\\[^\r\n"'<>|]*/g;
const UNIX_PATH = /(^|[\s("'=])\/(?:Users|home|var|private|tmp|opt|etc|mnt|Volumes|Applications)\/[^\s"'<>),;]*/g;

function redactText(value, includePaths) {
  let text = String(value ?? "");
  text = text.replace(SECRET_TEXT, (_, key) => `${key}=<redacted>`);
  text = text.replace(BEARER_TEXT, "Bearer <redacted>");
  if (!includePaths) {
    text = text.replace(WINDOWS_PATH, "<path>");
    text = text.replace(UNIX_PATH, (_, prefix) => `${prefix}<path>`);
  }
  return text;
}

function sanitize(value, includePaths) {
  if (typeof value === "string") return redactText(value, includePaths);
  if (Array.isArray(value)) return value.map((item) => sanitize(item, includePaths));
  if (value && typeof value === "object") {
    const result = {};
    for (const [key, item] of Object.entries(value)) {
      if (SECRET_KEYS.test(key)) continue;
      result[key] = sanitize(item, includePaths);
    }
    return result;
  }
  return value;
}

function timestamp(value) {
  const iso = value instanceof Date ? value.toISOString()
    : typeof value === "string" && value ? value
      : typeof value === "number" && Number.isFinite(value) ? new Date(value).toISOString()
        : new Date().toISOString();
  return iso.replace(/\.\d{3}Z$/, "Z");
}

function numberOrNull(value) {
  return typeof value === "number" && Number.isFinite(value) ? value : null;
}

function stringOrNull(value) {
  return typeof value === "string" && value.length > 0 ? value : null;
}

/**
 * Builds the sanitized diagnostics document.
 * @param {object} input Live state gathered by the app.
 * @param {object} options includePaths must be true to keep local folder paths.
 */
export function buildDiagnosticsExport(input = {}, options = {}) {
  const includePaths = options.includePaths === true;
  const app = input.app || {};
  const health = input.health || {};
  const backend = input.backend || {};
  const diagnostics = input.diagnostics || {};
  const workspace = input.workspace || {};
  const live = input.live || diagnostics.live || {};
  const capture = diagnostics.capture || {};
  const dependencies = diagnostics.dependencies || {};
  const database = diagnostics.database || {};
  const timings = diagnostics.timings || {};
  const windowInfo = capture.window || workspace.window || null;
  const counts = diagnostics.counts || {};
  const nativeInfo = input.nativeInfo || {};

  const exportObject = {
    schemaVersion: DIAGNOSTICS_SCHEMA_VERSION,
    exportedAt: timestamp(input.capturedAt),
    app: {
      version: stringOrNull(app.version),
      platform: stringOrNull(app.platform) || (nativeInfo.version ? "windows-desktop" : "web"),
      rulesVersion: stringOrNull(app.rulesVersion),
      desktopVersion: stringOrNull(nativeInfo.version),
    },
    backend: {
      connected: Boolean(backend.connected ?? (health.version || backend.status === "connected")),
      status: stringOrNull(backend.status),
      version: stringOrNull(health.version),
      apiVersion: stringOrNull(health.apiVersion),
      ruleset: stringOrNull(health.ruleset?.id),
      schema: numberOrNull(health.schema),
      dataFolder: includePaths ? stringOrNull(health.dataFolder) : (health.dataFolder ? "redacted" : null),
      error: stringOrNull(backend.error),
    },
    window: {
      selected: Boolean(windowInfo),
      title: stringOrNull(windowInfo?.title),
      process: stringOrNull(windowInfo?.process),
      state: stringOrNull(workspace.state) || stringOrNull(capture.state),
    },
    capture: {
      method: stringOrNull(capture.method) || "client area",
      state: stringOrNull(capture.state),
      captures: numberOrNull(capture.captures ?? capture.framesSeen),
      changedFrames: numberOrNull(capture.changedFrames ?? capture.framesSeen),
      analyzed: numberOrNull(capture.analyzed),
      duplicates: numberOrNull(capture.duplicates),
      queueReplaced: numberOrNull(capture.queueReplaced ?? capture.dropped),
      captureErrors: numberOrNull(capture.captureErrors ?? capture.errors),
      readerErrors: numberOrNull(capture.readerErrors),
      unreadable: numberOrNull(capture.unreadable),
      inactiveWindowSkips: numberOrNull(capture.inactiveWindowSkips),
      activeWindow: typeof capture.activeWindow === "boolean" ? capture.activeWindow : null,
      queueDepth: numberOrNull(capture.queueDepth ?? live.queue_depth),
      captureRatePerMinute: numberOrNull(capture.captureRatePerMinute),
      lastSuccess: stringOrNull(capture.lastSuccess),
      lastSuccessAt: stringOrNull(capture.lastSuccessAt),
      lastObservation: stringOrNull(capture.lastObservation),
      lastReadSeconds: numberOrNull(capture.lastReadSeconds),
    },
    liveRecon: {
      running: Boolean(live.running),
      state: stringOrNull(live.state) || "off",
      session: stringOrNull(live.session),
      campaign: stringOrNull(live.campaign),
      window: stringOrNull(live.window),
      captures: numberOrNull(live.captures ?? live.frames_seen),
      analyzed: numberOrNull(live.analyzed),
      unreadable: numberOrNull(live.unreadable),
      duplicates: numberOrNull(live.duplicates),
      queueDepth: numberOrNull(live.queue_depth),
      lastObservation: stringOrNull(live.last_observation),
      lastError: stringOrNull(live.lastError || live.last_error),
    },
    ocr: {
      pillow: typeof dependencies.pillow === "boolean" ? dependencies.pillow : null,
      pytesseract: typeof dependencies.pytesseract === "boolean" ? dependencies.pytesseract : null,
      tesseractFound: typeof dependencies.tesseractFound === "boolean" ? dependencies.tesseractFound : null,
      tesseractConfigured: stringOrNull(dependencies.tesseractConfigured),
      tesseractPath: includePaths ? stringOrNull(dependencies.tesseractPath) : (dependencies.tesseractFound ? "available" : null),
      windowsOcr: typeof input.windowsOcr === "boolean" ? input.windowsOcr : null,
      modelAvailable: typeof dependencies.modelAvailable === "boolean" ? dependencies.modelAvailable : null,
    },
    database: {
      schema: numberOrNull(database.schema),
      sizeBytes: numberOrNull(database.sizeBytes),
      backups: numberOrNull(database.backups),
      path: includePaths ? stringOrNull(database.folder) : (database.folder ? "redacted" : null),
      lastReportAt: stringOrNull(database.lastReportAt),
      counts: {
        intel: numberOrNull(counts.intel),
        provisional: numberOrNull(counts.provisional),
        conflicts: numberOrNull(counts.conflicts),
        provinces: numberOrNull(counts.provinces),
        armies: numberOrNull(counts.armies),
        orders: numberOrNull(counts.orders),
        screensLogged: numberOrNull(counts.screensLogged),
      },
    },
    collection: diagnostics.collection || null,
    analysis: diagnostics.analysis || null,
    timings: {
      capture: timings.capture || capture.timings || null,
      ocr: timings.ocr || null,
      ministry: timings.ministry || null,
      api: timings.api || null,
      database: timings.database || database.operations || null,
    },
    errors: Array.isArray(diagnostics.errors) ? diagnostics.errors.slice(0, 8) : [],
    events: Array.isArray(diagnostics.events) ? diagnostics.events.slice(-8) : [],
    includeLocalPaths: includePaths,
  };
  return sanitize(exportObject, includePaths);
}

/** The suggested filename for one diagnostics export. */
export function diagnosticsFilename(date = new Date()) {
  const stamp = (date instanceof Date ? date : new Date(date)).toISOString().slice(0, 10);
  return `war-cabinet-diagnostics-${stamp}.json`;
}
