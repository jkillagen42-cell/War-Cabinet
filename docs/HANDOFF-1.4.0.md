# Handoff — Capture Intelligence 1.4.0

Written 2026-12-21 (UTC) for the next operator, to run on `CHUCK_FINNLEY`
(Windows 11).

## Branch and commit

- Canonical repository: `jkillagen42-cell/War-Cabinet` (public since the
  2026-12-21 repository state; the public `war-cabinet-app` mirror is a
  separate, older 1.0.1 PWA release and was not touched).
- Baseline branch inspected: `main` at `a0cfcf2` ("Copy the cabinet briefing as
  plain text"), the latest available source. The `v1.3.0-desktop-win11`
  release tag points at `f58ae0d`; the 1.3.0 fixes are in `main` (latest commit
  includes them).
- **No branch, tag, release or file named `r2` exists** in the repository
  (`git ls-remote` heads/tags and all releases checked). The latest Windows
  build available is `v1.3.0-desktop-win11` (`WarCabinetDesktopSetup-1.3.0.exe`,
  portable ZIP, `SHA256SUMS.txt`, `provenance.json`). This branch therefore
  uses `main` / 1.3.0 (`a0cfcf2`) as its baseline and contains all 1.3.0 fixes.
  If "r2" is a local build on `CHUCK_FINNLEY`, compare it against this commit
  before using it.
- Working branch: `freebuff/5537a9b1dd0d67ba807430f5`
- Implementation commit: `0c04388` (the small handoff-update commit follows it on the same branch; final branch tip is reported in the delivery report)

## What changed

- Web version moved to **1.4.0** (`web/version.json`, `package.json`, `sw.js`,
  `app.js`); service worker caches `capture.js` and `rules-audit.js`.
- New `web/rules-audit.js` — official Call of War combat audit with source
  URLs, verification date and status per rule; re-exported from `engine.js`.
- `web/engine.js` — World Herald, Coalition and Province Administration
  recognition/extraction; historical herald records; Action Review evidence
  builder (`buildActionReview`); `mergeHeraldHistory`.
- New `web/capture.js` — manual capture sessions for scrolling panels:
  deduplication, screenshots/timestamps, corrections, summary, apply-to-round,
  bounded asynchronous OCR queue (one active, three waiting).
- `web/app.js`, `web/app.css` — **Capture Intelligence** in the desktop Game
  Sidebar and a full Capture view; World Herald history; Action Review shows
  supporting records, screenshots, applicable rules, uncertainty and missing
  information; Combat tab shows the rules audit; Orders tab is labelled
  Action Review.
- `web/native.js` — `captureWindows`, `captureWindow`, `ocrImage` bridge calls.
- `windows/WarCabinet.Desktop/WindowCapture.cs` (new) and `Program.cs` —
  window enumeration, screenshot of the selected window only, Windows OCR on
  the captured PNG. No input is sent to the game.
- `windows/package-capture.ps1` (new) — packaging + Windows qualification
  checklist wrapper around `windows/build-release.ps1`.
- `docs/COMBAT-AUDIT.md`, `docs/CAPTURE-INTELLIGENCE.md`, this handoff.
- `web/tests/run.mjs` — new checks for capture sessions, dedupe, corrections,
  World Herald, Coalition, Province Administration, Action Review evidence,
  bounded queue, audit metadata and bridge/Windows wiring.

Autopilot remains disabled. No game clicks, purchases, messages or orders are
automated. Existing campaign data is preserved (new fields are additive:
`herald`, `captureSessions`).

## Verified in the cloud environment (Linux, Node 24.22.1)

| Check | Command | Result |
| --- | --- | --- |
| Web tests | `node web/tests/run.mjs` | **PASS 1975 checks** |
| Web parse | `for f in web/*.js; do node --check "$f"; done` | pass |
| Catalogue equality | `cmp shared/unit-catalogue.txt web/unit-catalogue.txt` | identical |
| `tools/local_verify.sh` syntax | `bash -n tools/local_verify.sh` | pass |
| Browser smoke | local static server + Playwright | see final report |

## NOT run here (Windows-only — must run on `CHUCK_FINNLEY`)

`dotnet` is not installed in the cloud environment, so the C# desktop host and
its new capture code were **not compiled or executed** here. No Windows window
was captured and Windows OCR was not run. No real Call of War screenshot was
supplied, so tests use synthetic text plus a 1×1 PNG data URL.

### Exact setup on `CHUCK_FINNLEY`

1. Clone/fetch and check out the branch:
   ```powershell
   git fetch origin
   git checkout freebuff/5537a9b1dd0d67ba807430f5
   git rev-parse HEAD   # must equal the commit above
   ```
2. Install .NET 9 SDK and Node 20+.
3. Run the web gate:
   ```powershell
   node web/tests/run.mjs
   ```
4. Build the desktop host (expect 0 errors; fix any C# issue in
   `WindowCapture.cs`/`Program.cs` and report it):
   ```powershell
   dotnet build windows/WarCabinet.Desktop/WarCabinet.Desktop.csproj -c Release
   ```
5. Package:
   ```powershell
   powershell -NoProfile -ExecutionPolicy Bypass -File windows\package-capture.ps1
   ```
   Output goes to `dist\release-1.4.0\` with installer, portable ZIP,
   `SHA256SUMS.txt`, `provenance.json`. Nothing is uploaded.

### Live qualification checklist (not yet passed)

1. Install the 1.4.0 installer (or run the portable exe). Windows SmartScreen
   shows a notice because the installer is unsigned.
2. Open Capture Intelligence in the Game Sidebar (desktop width ≥ 1000 px) or
   the dedicated view. Press **Refresh windows**.
3. Select the Call of War window and press **Capture Selected Window**. Confirm:
   only that window is captured; no click/input reaches the game; the frame is
   queued once; the OCR queue shows one running and ≤3 waiting.
4. Confirm panel recognition and extracted facts for each supported panel:
   Armies (Army Composition/Army Info), Province, Province Administration,
   Production Queue, Construction Queue, Espionage Report, Coalition, Market,
   Diplomacy, Research, Resource Bar, Strategic Map/Map, World Herald.
5. For a scrolling panel, run a manual session: capture, scroll, capture again.
   Confirm overlapping rows deduplicate, screenshots and timestamps are kept,
   a correction shows `CORRECTED` with the original value, and the summary
   counts are right. Apply the session and confirm the round data updates.
6. For World Herald: select the panel, enter the day/date manually, capture
   scrolled frames. Confirm dates, countries, unit losses, battles, province
   captures, declarations and casualty totals extract, and that
   `campaign.herald` history does not change current armies.
7. Open Action Review on a recommendation. Confirm supporting records,
   screenshots, applicable rules, uncertainty and missing information show.
8. Open the Combat tab and confirm the audit shows verified/unknown/mismatch
   statuses and official source links.

Record actual results here; do not mark any item passed until observed.

## Recovery instructions

- **Data:** all new fields are additive. To roll back the app, install
  `WarCabinetDesktopSetup-1.3.0.exe` from `v1.3.0-desktop-win11`; the data
  folder `%LOCALAPPDATA%\WarCabinet\Desktop` is kept. Backups rotate in
  `Backups\`; Settings → Restore Backup restores like an import.
- **Git:** this work is isolated on
  `freebuff/5537a9b1dd0d67ba807430f5`; `main` was not changed. To discard the
  branch locally, check out `main` and delete the branch. If the pushed branch
  needs a revert, revert its commit on a new branch — do not force-push.
- **Failed package:** rerun `windows\package-capture.ps1 -SkipBuild` for web
  checks only, or `windows\build-release.ps1` directly. No release or upload
  happens automatically.
- **Capture fails on Windows:** verify the selected window is visible and not
  minimised; check `WindowCapture.ListWindows` returns it; check Windows OCR
  language pack under Settings → Time & language → Language. The browser PWA
  cannot capture windows by design; use manual text sessions there.
- **Do not:** merge into `main`, change repository visibility, enable paid CI,
  spend money, touch the public `war-cabinet-app` mirror, or enable Autopilot
  or any game automation.
