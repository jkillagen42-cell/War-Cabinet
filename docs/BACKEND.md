# Python backend (optional, loopback only)

The Windows 11 desktop app and the shared web app can connect to the original
Python War Cabinet backend (`local-war-cabinet-core`). It is optional: without
it the web app stays in **Offline preview** over its own store and JavaScript
engine, exactly as before.

**What it adds:** one authoritative campaign memory in `cabinet.db`, the
Python ruleset `cow-2.0-2026.12`, pasted-text classification and provisional
intelligence with conflicts, the order approval lifecycle, the strategic
briefing, the advisor chat (local text model if Ollama is reachable, otherwise
stored records only), automatic detection of the Call of War window, continuous
passive LiveRecon (client-area capture and OCR, no input to the game, AI vision
off), and the guided **Collect All Intelligence** workflow.

## Connecting on Windows 11

1. Install Python 3 on the PC (standard library only for the API; Pillow and
   pytesseract for LiveRecon OCR).
2. In War Cabinet Desktop choose **Backend → Connect backend**, or use
   **Backend → Install / update backend automatically**. When no local backend
   folder is configured, the shell reads the newest release with backend >=0.2.1
   and API 0.1.0 from the private
   `jkillagen42-cell/local-war-cabinet-core` repository, verifies its SHA-256
   checksum, installs it under
   `%LOCALAPPDATA%\LocalWarCabinet\backend\<version>` and keeps earlier
   versions for recovery. GitHub credentials are reused from `GITHUB_TOKEN` or
   `GH_TOKEN`, `gh auth token`, or Git Credential Manager. Credentials are never
   persisted in `backend.json`; the private source is never downloaded anonymously
   or published.
3. A local `local-war-cabinet-core` folder can still be set in `backend.json`
   (`core`), through `LWC_CORE`, or with the manual folder picker as a recovery
   option. An optional `python` path can be set in the same file if `python`
   and `py -3` are not on PATH.
4. The status line shows **Backend: connected (version, ruleset)**. The desktop
   app and the web app then show the Python rounds; opening the Call of War
   window is detected automatically and LiveRecon starts for the open round
   (the window is read through its client area only). If a newly downloaded
   backend is below 0.2.1 or reports an API other than 0.1.0, the shell stops it
   and falls back to the previous installed version.

**Backend → Disconnect backend** stops the sidecar; the app returns to Offline
preview with its local copy. The sidecar also exits with the desktop app.

**One-click startup and dependencies:** **Backend → Start backend with War
Cabinet** starts the sidecar (and reconnects the page) on every launch. On the
first connect, the desktop shell checks Python 3, pillow, pytesseract and
Tesseract OCR; missing ones are installed with winget (`Python.Python.3.12`,
`UB-Mannheim.TesseractOCR`) and `pip install --user`. **Backend → Install
backend dependencies…** runs the same check on demand; **Backend → Install /
update backend automatically** prepares the verified private backend runtime.
Settings → Backend Dependencies shows the same state from the app.

## Collect All Intelligence

- **Collect All Intelligence** (Command) opens a persisted, guided checklist for
  fifteen groups: game clock, national status, resources/hourly production,
  Province Administration, territory ownership, army lists, army composition,
  construction/production queues, research, diplomacy/coalitions, player profile,
  espionage, battle reports, victory points and strategic geography.
- It never clicks, scrolls, types or reads game memory. LiveRecon reads the
  panels the player opens; the checklist advances only when campaign memory has
  fresh, supported evidence. Unknown values stay missing.
- **Quick Update** targets only the currently missing/stale groups;
  **Start/Pause Live Monitoring** controls passive capture; **Deep Cabinet
  Analysis** queues the full briefing on a bounded one-worker background queue;
  **Missing Intelligence** lists the outstanding panels and guidance.
- The panel shows progress percentage, current operation, missing information and
  a rough time estimate; sessions can be paused, resumed, cancelled and are
  recovered paused after a backend restart. Completion is published as an event,
  triggers a Windows notification, and automatically convenes the deep Cabinet
  analysis while campaign data and rollback stay intact.

## Diagnostics, Update Center and rollback

- **Diagnostics (Intel and its own desktop sidebar entry):** separates capture
  attempts, changed frames, duplicate skips, queue-replaced frames, capture
  errors, unreadable screens and inactive-window skips; measures capture rate,
  OCR time, queue wait, storage, ministry analysis, API response and SQLite
  operation times; shows the detected game window, recognition results, saved
  intelligence counts, database schema/size/backups, dependencies and errors. It
  reads `GET /v1/campaigns/{uid}/diagnostics`; the data comes from the running
  backend only. **Export diagnostics** writes one JSON file (backend/API
  versions, selected window, capture and LiveRecon state, OCR availability,
  database details, recent errors and timings) with credentials omitted and
  local paths redacted unless the opt-in checkbox is ticked.
- **First run:** the Command screen begins with a four-step check — backend
  (start/connect/stop), Call of War window (detect/list), campaign (create or
  import) and passive monitoring — that shows each step's real state and a
  status line for captured, analysed and rejected frames. Dismissing it keeps
  the app in normal use.
- **SQLite and live reliability:** connections use WAL, `synchronous=NORMAL` and
  a 15-second busy timeout; backups use SQLite's online backup API after a WAL
  checkpoint. Snapshots use cached geography instead of re-syncing every intel
  row, and live OCR skips frames when the active window title is not Call of War.
- **Update Center (Settings):** checks GitHub releases, shows the latest
  version and notes, and installs an update (including verified pre-release
  development builds) only when the installer's SHA-256 checksum matches (GitHub
  asset digest or the published `SHA256SUMS.txt`). The verified installer is
  saved under `%LOCALAPPDATA%\WarCabinet\Desktop\updates`, the sidecar is
  stopped, the per-user installer runs silently, the app closes, and the
  installer reopens the app; campaign data in both data folders is kept. By
  Desktop 1.2.1 defaults to the private `jkillagen42-cell/War-Cabinet`
  repository; `releasesRepo` may override it. Update Center reuses secure GitHub
  credentials and does not keep plaintext tokens in `backend.json`. Desktop 1.2.0
  users must install 1.2.1 once from the private release page because the old
  updater only knows the public mirror.
- **Private development builds:** the desktop workflow on the private
  `War-Cabinet` repository publishes its release as a pre-release
  (`v<version>-desktop-win11`) with the installer, portable zip and
  `SHA256SUMS.txt`. The 1.2.1 private development build can be installed through the
  same verified Update Center; the public `war-cabinet-app` 1.0.1 release and
  earlier private builds remain available for rollback.

## What is stored where

- Campaign memory, intel, orders and history: `%LOCALAPPDATA%\LocalWarCabinet\cabinet.db`
  (schema v11; a timestamped backup is written under `backups\` before a
  migration and on start).
- Browser copy: `localStorage` (`warCabinet.web.v1`) is a synced replica while
  connected, and the offline store when disconnected.
- The shell's own backups and settings: `%LOCALAPPDATA%\WarCabinet\Desktop`.
- The loopback token is generated per launch, printed once on stdout to the
  shell and kept in memory only. It is never written to disk.

## Security and limits

- The API binds `127.0.0.1` only (ephemeral port) and needs `X-LWC-Token` on
  every request; missing or wrong tokens answer 403. Preflight allows only the
  WebView2 origin `https://warcabinet.local`.
- Only the Python process opens `cabinet.db`. The shell and web app go through
  the API.
- Passive observation only: capture and OCR of the visible game window; no
  clicks, keystrokes, game memory or hidden information. Orders stay advisory
  until the player carries them out.
- Not yet run on a real Windows 11 machine in this development session; see
  `docs/CHECKPOINT.md` and `docs/LIMITATIONS.md`.

## Manual start (for checking)

From the `local-war-cabinet-core` folder:

```
python -m lwc.api --port 0
```

It prints one JSON line with `port`, `token`, `pid`, `version` and
`apiVersion`. Call `GET http://127.0.0.1:<port>/health` with the header
`X-LWC-Token: <token>`. Useful flags: `--data-dir PATH`, `--campaign ID`
(observe that round automatically when the window appears),
`--no-watch-windows`, `--no-auto-live`, `--no-model`.
