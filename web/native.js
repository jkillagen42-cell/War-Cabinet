// War Cabinet native bridge
//
// The same web app runs in Safari (PWA) and inside the Windows 11 desktop
// shell. When the shell is present it injects `window.chrome.webview`, and
// this module exposes a small promise-based API over it. In the browser it
// reports itself unavailable and the app uses plain downloads and file picks.

const webview = typeof window !== "undefined" ? window.chrome?.webview : undefined;

/** True when the app is running inside the Windows desktop shell. */
export const hasNativeHost = Boolean(webview && typeof webview.postMessage === "function");

let nextId = 0;
const pending = new Map();

if (hasNativeHost) {
  webview.addEventListener("message", (event) => {
    let message = event.data;
    if (typeof message === "string") {
      try { message = JSON.parse(message); } catch { return; }
    }
    if (!message || message.id === undefined) return;
    const entry = pending.get(message.id);
    if (!entry) return;
    pending.delete(message.id);
    if (message.error) entry.reject(new Error(message.error));
    else entry.resolve(message.result);
  });
}

/** Sends one request to the desktop host and waits for its answer. */
function call(type, payload = {}) {
  if (!hasNativeHost) return Promise.reject(new Error("No native host is running."));
  nextId += 1;
  const id = nextId;
  return new Promise((resolve, reject) => {
    pending.set(id, { resolve, reject });
    webview.postMessage(JSON.stringify({ id, type, ...payload }));
  });
}

export const native = {
  hasNativeHost,
  /** Saves text to a file through the native Save dialog. Resolves true when saved. */
  exportText: (suggestedName, text) => call("export", { suggestedName, text }),
  /** Opens a file through the native Open dialog. Resolves { name, text } or null. */
  importText: () => call("import"),
  /** Asks the host to write a timestamped backup of the current data. */
  backup: (text) => call("backup", { text }),
  /** Opens the host's backup picker. Resolves { name, text } or null. */
  restore: () => call("restore"),
  /** Lists the backups kept on disk: [{ name, size, modifiedAt }]. */
  listBackups: () => call("listBackups"),
  /** Reads a screenshot file with Windows OCR. Resolves { name, lines } or null. */
  readScreenshot: () => call("ocr"),
  /** Lists visible top-level windows on this PC for the Capture Intelligence picker. */
  captureWindows: () => call("captureWindows"),
  /**
   * Captures one selected game window (explicit user action only) and resolves
   * { ok, handle, title, process, capturedAt, width, height, dataUrl } or { ok:false, error }.
   */
  captureWindow: (handle) => call("captureWindow", { handle }),
  /** Runs Windows OCR on a captured PNG data URL. Resolves { lines, ms } or rejects. */
  ocrImage: (dataUrl) => call("ocrImage", { dataUrl }),
  /** Tells the host that the campaign data changed, so it can back it up. */
  dataChanged: (text) => (hasNativeHost ? call("dataChanged", { text }).catch(() => {}) : Promise.resolve()),
  /** The desktop shell's version and data folder, for the About panel. */
  info: () => call("info"),
  /** Opens the data folder in File Explorer. */
  openDataFolder: () => call("openDataFolder"),
  /** Opens the releases page in the default browser. */
  openReleases: (url) => call("openReleases", { url }),
  /** The Python backend's loopback address and token, or null when it is not connected. */
  backendInfo: () => call("backend"),
  /** Asks the desktop shell to start the Python backend. Resolves { baseUrl, token }. */
  backendStart: () => call("backendStart"),
  /** Asks the desktop shell to stop the Python backend. */
  backendStop: () => call("backendStop"),
  /** The desktop shell's view of Python, pillow/pytesseract and Tesseract OCR. */
  environment: () => call("environment"),
  /** Asks the desktop shell to install any missing backend dependencies. */
  setupDependencies: () => call("setupDependencies"),
  /** Shows a Windows notification; the browser PWA uses its in-app toast instead. */
  notify: (title, message) => call("notify", { title, message }),
  /**
   * Schedules the desktop shell's local reminder for stale intelligence at
   * `dueAt` (epoch milliseconds), or clears it when given null. The shell
   * fires it while it runs; nothing is sent to a server.
   */
  staleReminder: (schedule) => call("staleReminder", schedule
    ? { dueAt: schedule.dueAt, title: schedule.title, message: schedule.message }
    : { dueAt: null }),
  /** Checks GitHub releases for a verified desktop update. */
  checkUpdates: () => call("updatesCheck"),
  /** Downloads, verifies and runs a release installer. Resolves the shell's report. */
  installUpdate: (tag) => call("updatesInstall", { tag }),
};
