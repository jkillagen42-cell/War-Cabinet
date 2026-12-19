// War Cabinet backend client
//
// Calls the loopback-only Python API that the Windows desktop shell starts.
// The address and per-launch token come from the shell and stay in memory;
// this client never writes them to browser storage. No dependencies.

export class BackendError extends Error {
  constructor(message, status = 0) {
    super(message);
    this.name = "BackendError";
    this.status = status;
  }
}

export const DEFAULT_TIMEOUT_MS = 20000;

export class BackendClient {
  constructor({ baseUrl, token, fetchImpl, timeoutMs } = {}) {
    this.baseUrl = String(baseUrl || "").replace(/\/+$/, "");
    this.token = String(token || "");
    this.fetchImpl = fetchImpl || (typeof fetch === "function" ? fetch.bind(globalThis) : null);
    this.timeoutMs = Number(timeoutMs) > 0 ? Number(timeoutMs) : DEFAULT_TIMEOUT_MS;
  }

  get connected() {
    return Boolean(this.baseUrl && this.token && this.fetchImpl);
  }

  async request(method, path, body, options = {}) {
    if (!this.connected) throw new BackendError("The Python backend is not connected.");
    const controller = typeof AbortController === "function" ? new AbortController() : null;
    const timeoutMs = Number(options.timeoutMs) > 0 ? Number(options.timeoutMs) : this.timeoutMs;
    const timer = controller ? setTimeout(() => controller.abort(), timeoutMs) : null;
    const headers = { "X-LWC-Token": this.token };
    if (body !== undefined) headers["Content-Type"] = "application/json";
    try {
      const response = await this.fetchImpl(this.baseUrl + path, {
        method,
        headers,
        body: body !== undefined ? JSON.stringify(body) : undefined,
        signal: controller ? controller.signal : undefined,
        cache: "no-store",
      });
      const text = await response.text();
      let payload = null;
      if (text) {
        try { payload = JSON.parse(text); } catch { payload = null; }
      }
      if (!response.ok) {
        const message = payload && payload.error ? String(payload.error) : `The Python backend answered ${response.status}.`;
        throw new BackendError(message, response.status);
      }
      return payload;
    } catch (error) {
      if (error instanceof BackendError) throw error;
      if (error && (error.name === "AbortError" || error.code === 20)) {
        throw new BackendError("The Python backend did not answer in time.");
      }
      throw new BackendError(`Cannot reach the Python backend: ${error && error.message ? error.message : error}`);
    } finally {
      if (timer) clearTimeout(timer);
    }
  }

  // ------------------------------------------------------------------ health
  health() { return this.request("GET", "/health"); }

  // --------------------------------------------------------------- campaigns
  campaigns() { return this.request("GET", "/v1/campaigns"); }
  createCampaign(data) { return this.request("POST", "/v1/campaigns", data ?? {}); }
  snapshot(uid) { return this.request("GET", `/v1/campaigns/${encodeURIComponent(uid)}/snapshot`); }
  importCampaign(uid, document) {
    return this.request("POST", `/v1/campaigns/${encodeURIComponent(uid)}/import`, document, { timeoutMs: 20000 });
  }

  // ------------------------------------------------------------------- intel
  intelText(uid, data) {
    return this.request("POST", `/v1/campaigns/${encodeURIComponent(uid)}/intel/text`, data, { timeoutMs: 30000 });
  }
  intel(uid, options = {}) {
    const query = options.includeStale ? "?stale=1" : "";
    return this.request("GET", `/v1/campaigns/${encodeURIComponent(uid)}/intel${query}`);
  }
  reviewIntel(uid, recordId, data) {
    return this.request("POST", `/v1/campaigns/${encodeURIComponent(uid)}/intel/${encodeURIComponent(recordId)}/confirm`, data ?? {});
  }
  resolveConflict(uid, conflictId, acceptNew) {
    return this.request("POST", `/v1/campaigns/${encodeURIComponent(uid)}/conflicts/${encodeURIComponent(conflictId)}/resolve`, { accept_new: Boolean(acceptNew) });
  }

  // -------------------------------------------------------- briefing and chat
  briefing(uid, level = "medium") {
    return this.request("GET", `/v1/campaigns/${encodeURIComponent(uid)}/briefing?level=${encodeURIComponent(level)}`, undefined, { timeoutMs: 30000 });
  }
  chat(uid, question, options = {}) {
    const body = { question };
    if (options.useModel === false) body.useModel = false;
    return this.request("POST", `/v1/campaigns/${encodeURIComponent(uid)}/advisor/chat`, body, { timeoutMs: 95000 });
  }

  // ------------------------------------------------------------------ orders
  orders(uid) { return this.request("GET", `/v1/campaigns/${encodeURIComponent(uid)}/orders`); }
  createOrder(uid, order) {
    return this.request("POST", `/v1/campaigns/${encodeURIComponent(uid)}/orders`, order);
  }
  decideOrder(uid, orderId, data) {
    return this.request("POST", `/v1/campaigns/${encodeURIComponent(uid)}/orders/${encodeURIComponent(orderId)}/decision`, data ?? {});
  }

  // ----------------------------------------------------------------- records
  records(uid, kind, name) {
    if (kind === "player") return this.request("GET", `/v1/campaigns/${encodeURIComponent(uid)}/records/player`);
    return this.request("GET", `/v1/campaigns/${encodeURIComponent(uid)}/records/${encodeURIComponent(kind)}/${encodeURIComponent(name)}`);
  }

  // ---------------------------------------------------- workspace and live
  windows() { return this.request("GET", "/v1/windows"); }
  workspaceStatus() { return this.request("GET", "/v1/workspace/status"); }
  detectWindow() { return this.request("POST", "/v1/workspace/detect", {}); }
  selectWindow(handle) { return this.request("POST", "/v1/workspace/select", { handle }); }
  selectWindowAuto() { return this.request("POST", "/v1/workspace/select", { auto: true }); }
  launchBrowser(browser) { return this.request("POST", "/v1/workspace/launch", { browser }); }
  workspaceLayout(payload = {}) { return this.request("POST", "/v1/workspace/layout", payload); }
  liveStart(payload = {}) { return this.request("POST", "/v1/liverecon/start", payload); }
  livePause() { return this.request("POST", "/v1/liverecon/pause", {}); }
  liveResume() { return this.request("POST", "/v1/liverecon/resume", {}); }
  liveStop() { return this.request("POST", "/v1/liverecon/stop", {}, { timeoutMs: 15000 }); }
  liveStatus() { return this.request("GET", "/v1/liverecon/status"); }

  // ------------------------------------------- continuous cycle and clock
  cycleReport(uid) { return this.request("GET", `/v1/campaigns/${encodeURIComponent(uid)}/cycle`, undefined, { timeoutMs: 20000 }); }
  clock(uid) { return this.request("GET", `/v1/campaigns/${encodeURIComponent(uid)}/clock`, undefined, { timeoutMs: 20000 }); }
  setClock(uid, data) {
    return this.request("POST", `/v1/campaigns/${encodeURIComponent(uid)}/clock`, data ?? {});
  }
  diagnostics(uid) {
    return this.request("GET", `/v1/campaigns/${encodeURIComponent(uid)}/diagnostics`, undefined, { timeoutMs: 30000 });
  }

  // ------------------------------------------- Collect All Intelligence
  collection(uid) {
    return this.request("GET", `/v1/campaigns/${encodeURIComponent(uid)}/collection`, undefined, { timeoutMs: 30000 });
  }
  missingIntelligence(uid) {
    return this.request("GET", `/v1/campaigns/${encodeURIComponent(uid)}/collection/missing`, undefined, { timeoutMs: 30000 });
  }
  startCollection(uid, options = {}) {
    return this.request("POST", `/v1/campaigns/${encodeURIComponent(uid)}/collection/start`,
      { mode: options.mode === "quick" ? "quick" : "full" }, { timeoutMs: 30000 });
  }
  pauseCollection(uid) {
    return this.request("POST", `/v1/campaigns/${encodeURIComponent(uid)}/collection/pause`, {}, { timeoutMs: 30000 });
  }
  resumeCollection(uid) {
    return this.request("POST", `/v1/campaigns/${encodeURIComponent(uid)}/collection/resume`, {}, { timeoutMs: 30000 });
  }
  cancelCollection(uid) {
    return this.request("POST", `/v1/campaigns/${encodeURIComponent(uid)}/collection/cancel`, {}, { timeoutMs: 30000 });
  }
  analyzeCabinet(uid, options = {}) {
    return this.request("POST", `/v1/campaigns/${encodeURIComponent(uid)}/cabinet/analyze`,
      options.kinds ? { kinds: options.kinds } : {}, { timeoutMs: 30000 });
  }
  cabinetAnalysis(uid) {
    return this.request("GET", `/v1/campaigns/${encodeURIComponent(uid)}/cabinet/analysis`, undefined, { timeoutMs: 30000 });
  }

  // ------------------------------------------------------------------ events
  events(since = 0, campaign = null, wait = 0) {
    const params = new URLSearchParams();
    params.set("since", String(Math.max(0, Number(since) || 0)));
    if (campaign) params.set("campaign", campaign);
    if (wait) params.set("wait", String(wait));
    return this.request("GET", `/v1/events?${params.toString()}`, undefined,
      { timeoutMs: wait ? Number(wait) * 1000 + 5000 : undefined });
  }
}

/** Asks the desktop shell for the running backend, starting it when asked. */
export async function connectFromHost(nativeHost, options = {}) {
  if (!nativeHost || !nativeHost.hasNativeHost) return null;
  let info = null;
  try {
    if (typeof nativeHost.backendInfo === "function") info = await nativeHost.backendInfo();
  } catch {
    info = null;
  }
  if ((!info || !info.baseUrl || !info.token) && options.start === true) {
    if (typeof nativeHost.backendStart !== "function") return null;
    info = await nativeHost.backendStart();
  }
  if (!info || !info.baseUrl || !info.token) return null;
  const client = new BackendClient({
    baseUrl: info.baseUrl,
    token: info.token,
    fetchImpl: options.fetchImpl,
    timeoutMs: options.timeoutMs,
  });
  const health = await client.health();
  return { client, health };
}
