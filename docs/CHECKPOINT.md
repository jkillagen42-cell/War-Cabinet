# Development checkpoint

## 1.3.0 release (2026-12-20 — `edc487e`, corpus `f58ae0d`, notes `b4a0a19`)

- **Version:** the shared web app moved to **1.3.0** (`web/version.json`,
  `package.json`, `app.js`, `sw.js`). The public `1.0.1` mirror is untouched;
  `v1.2.1-desktop-win11` stays as the rollback.
- **What 1.3.0 carries:** the First Run panel, diagnostics export with credential
  and path redaction, the manual Draft an Order form, native round interchange,
  backend `>= 0.2.1` / API `0.1.0` compatibility enforcement, and the committed
  parity corpus (769 cases, 40,459 values). See
  [RELEASE-1.3.0.md](RELEASE-1.3.0.md).
- **GitHub Actions runs again** since 2026-12-20 UTC (the account billing block
  was resolved). `tools/local_verify.sh` and `tools/nuget_feed.py` remain for
  hosts without a NuGet feed or without Actions, but they are no longer the only
  route.
- **Official Actions results on `edc487e`:**
  - `web` and `Verify the web app`: **1,845 checks pass**; Pages deploy skipped
    because the private repository is not the published site;
  - `Core engine (Linux)` and `Windows 11 build, test, package`: **78 xUnit tests
    pass**, `CoreVerify` **156 checks**, parity **40,459 values across 769 cases,
    0 mismatches** (the parity tests now pass on the committed corpus);
  - `Emit Swift corpus and verify C#`: the Swift emitter regenerates the corpus
    and the C# engine reproduces it; the bot commit `f58ae0d` is the emitter's
    own layout of the same 769 cases / 40,459 values;
  - `Windows 11 host, installer and portable`: compiled and published
    **`v1.3.0-desktop-win11`** with `WarCabinetDesktopSetup-1.3.0.exe`
    (≈37.7 MB), `WarCabinet-1.3.0-desktop-portable-win-x64.zip` (≈51.0 MB),
    `SHA256SUMS.txt`, `provenance.json` (source commit, run, toolchain and
    per-package digests) and `dependency-manifest.json`. The release is
    republished on every push to `main`, so `provenance.json` on the release is
    the record of the commit and digests that are attached;
  - `Windows 11 build, test, package` (companion): published the WPF
    `WarCabinet.exe` as `v1.0.0-windows`.
- **Catalogue tests corrected in `edc487e` (C# and Swift together):** the roster
  test now names the 38 units the shared catalogue actually carries and compares
  the sets both ways, and the doctrine test compares every figure a doctrine can
  move instead of assuming every doctrine changes Infantry hitpoints. Nothing in
  the engine, the catalogue or the parity tests changed.
- **NOMAD:** War Cabinet is registered as the candidate for NOMAD's first
  production delivery in `jkillagen42-cell/NOMAD-Relay`
  (`registry/candidates/war-cabinet.json`, `docs/WAR-CABINET-CANDIDATE.md`,
  additive allowlist entries; nine new tests). The prepared 1.3.0 delivery is
  recorded with its resume command and stays pending until the sender on Wimblton
  signs the instruction.
- **Not yet done:** the NOMAD delivery itself, and every Windows 11 check listed
  in [RELEASE-1.3.0.md](RELEASE-1.3.0.md). Nothing has been installed or run on
  the Windows 11 PC.

## What is in this build


| Part | Files | State |
| --- | --- | --- |
| Catalogue (shared) | `shared/unit-catalogue.txt`, `web/unit-catalogue.txt`, Swift `Domain/UnitCatalogue.swift`, `UnitRecordCoder.swift`, `CatalogueLoader.swift`; C# equivalents | 174 records, 38 unit types, four doctrines. Allies rows `.observed`, other doctrines `.estimated`. The web copy is byte-identical (`cmp` in CI) |
| Combat engine (Swift, C#, web) | Swift `Engine/{CombatEngine,DamageCalculator,CombatSimulator}.swift`; C# `windows/WarCabinet.Core/*`; web `web/engine.js` | Rules version `cow-1.0`, seeded and reproducible (xorshift64, same algorithm in all three) |
| Cabinet (Swift, C#, web) | Swift `Cabinet/*.swift`; C# `*.cs`; web `web/engine.js` | Eleven departments as deterministic rule engines, Chief of Staff conflicts and priorities, order drafting with dedupe, expiry and emergency stop, ranking from decisions and outcomes, digest and dossier |
| Orders (Swift, C#, web) | Swift `Domain/Order.swift`, `UI/OrderCentreView.swift`; C# `Order.cs`; web Orders tab | Eight statuses, approval, rejection, deferral, completed/failed, outcome (achieved / not achieved / unknown), guided execution, expiry |
| Intelligence (iPhone) | `Intelligence/{TextRecogniser,PanelClassifier,PanelExtractor,CollectionSession}.swift` | Vision OCR, classification, extraction (resource bar, province, army, production, espionage, research, diplomacy, market), provenance |
| Intelligence (Windows companion) | `windows/WarCabinet.Core/{PanelClassifier,PanelExtractor}.cs`, `windows/WarCabinet.App/Services.cs` | `Windows.Media.Ocr`, screen capture, LAN share |
| Intelligence (web) | `web/engine.js`, `web/app.js` | Classification and extraction from pasted text (iOS Live Text or native Windows OCR), manual entry, provenance, unreadable fields |
| Web app / PWA | `web/` (`index.html`, `app.css`, `app.js`, `engine.js`, `backend.js`, `native.js`, `sw.js`, `manifest.webmanifest`, `unit-catalogue.txt`, `version.json`, `icons/icon.svg`) | Dark command-centre UI, offline service worker cache, `localStorage` store, export/import JSON; installable on iPhone via Add to Home Screen; optional loopback connection to the Python backend (LiveRecon, review, briefing, chat); deployed to GitHub Pages at 1.0.1; 1.1.0 is in the working tree and not yet deployed |
| Windows 11 desktop app | `windows/WarCabinet.Desktop/` (WinForms + WebView2), `windows/WarCabinet.Desktop.Installer/WarCabinetDesktop.iss` | Hosts the same `web/` files from a local virtual host — no server, no browser engine bundled; native dialogs, rotating backups (last 10), restore, Windows OCR; Inno Setup installer with Start Menu and desktop shortcut; portable zip |
| Parity | `shared/parity-corpus.json` (committed; regenerated by `parity.yml` to `f58ae0d`), `tools/verify/ParityEmit.swift`, `tools/CoreVerify` | 769 cases, 40,459 values — Swift vs C#, 0 mismatches |
| Tests | `War Cabinet MobileTests/EngineTests.swift`, `windows/WarCabinet.Core.Tests/`, `web/tests/run.mjs` | Swift XCTest (simulator run in `build.yml`), xUnit suite (78 tests), Node web tests (1,845 checks; also the gate for Pages and the desktop package) |
| CI | `.github/workflows/build.yml` (iPhone IPA), `windows.yml` (Windows companion), `web.yml` (web tests), `pages.yml` (verify + GitHub Pages deploy), `desktop.yml` (verify + Windows desktop package and release), `parity.yml` (regenerate and verify the corpus) | all six run on push to `main`; the Pages deploy job runs only on the public deployment repository |

## Gameplay observation, collection and desktop update (2026-12-19 — working tree)

- **Collect All Intelligence:** Command has five primary controls (Collect All Intelligence, Quick Update, Start/Pause Live Monitoring, Deep Cabinet Analysis, Missing Intelligence), a 15-group persisted checklist with progress/current operation/missing information/rough estimate, pause/resume/cancel, recovery, completion notification and automatic deep Cabinet analysis. The backend never clicks, types or reads game memory.
- **Reliability:** SQLite WAL + busy timeout + online backup API; incremental geography sync and `sync=False` in hot snapshots/cycles/dossiers; cached automatic briefing; bounded deep analysis worker; capture title guard; measured capture/OCR/queue/store/API/DB/ministry timings; distinct duplicate, queue-replaced, capture-error and unreadable counters; top-strip day/speed OCR; unknown day no longer shown as Day 1.
- **Desktop command centre:** at desktop width the web app has a persistent navigation sidebar, main workspace and command rail, a dedicated Strategic Map view, a dedicated Diagnostics view, and the compact mobile tab layout is preserved. Update Center can install verified pre-release development builds.
- **Automatic backend management:** the Windows shell finds GitHub credentials without exposing them, downloads the newest compatible private backend release, verifies its SHA-256 checksum, installs under `%LOCALAPPDATA%\LocalWarCabinet\backend`, health-checks API compatibility and falls back to an earlier installed version. The private core repository publishes its runtime archive as `backend-v0.2.0`.
- **Version:** web `1.2.0`; Python backend `0.2.0`. Private repositories only; public `war-cabinet-app` and its 1.0.1 release remain untouched.
- **Automated checks:** Python `test_collection` 34/34, `test_api` 124/124, `test_cycle` 24/24, `test_adapter` 23/23, `test_workspace_api` 25/25, live non-Tk 129/129; web **1802 checks**; private core workflow `Verify Python backend and publish runtime` passed and published `backend-v0.2.0`; private desktop workflow `Windows 11 host, installer and portable` passed for `v1.2.0-desktop-win11`. The two pre-existing Windows core parity jobs still fail only on missing `shared/parity-corpus.json` (70/75 tests pass).
- **Still requires real Windows 11 testing:** automatic backend download/install/rollback, completion notification, new desktop layout, title guard and top-strip day OCR during real gameplay. iOS build result is recorded when the running job completes.

## Windows observation development build (2026-12-19, pushed and released as pre-release)

- **Private development release:** `7b865c7` on `jkillagen42-cell/War-Cabinet`, tag [`v1.1.0-desktop-win11`](https://github.com/jkillagen42-cell/War-Cabinet/releases/tag/v1.1.0-desktop-win11) (pre-release). Assets: `WarCabinetDesktopSetup-1.1.0.exe` **37,653,297 bytes**, SHA-256 `1c7bcca259c76546c969ef37f2d3e9632bab56b7b4f8252159375b5882b4de3b`; `WarCabinet-1.1.0-desktop-portable-win-x64.zip` **50,978,119 bytes**, SHA-256 `2cf7568d60c434e92240b4b0258c73f900cd19787d1e525de929588a43804f71`; `SHA256SUMS.txt`. The public `war-cabinet-app` mirror and its 1.0.1 release are untouched and remain the rollback option.
- **CI on the private repository:** desktop workflow passed (web verification and the Windows host/installer/portable job); web tests passed; Pages deploy skipped on the private repository; the WPF companion workflow still fails on the pre-existing missing `shared/parity-corpus.json` (70/75 tests pass); the iOS build job was still running when checked.

- **Diagnostics panel:** Intel tab panel reading `GET /v1/campaigns/{uid}/diagnostics` — detected window, capture method/state, LiveRecon counters, last successful capture, recent recognition results, saved intelligence counts, database schema/size/backups, ministry and Inspector General activity, dependency status and errors.
- **Automatic game clock:** recognised text (pasted and LiveRecon OCR) records the in-game day and speed; the Command screen has a small form to record the game day/speed when OCR cannot read them; freshness uses the last observation time.
- **Ministry pass panel:** Cabinet tab shows the continuous ministry findings with the Inspector General's verified/downgraded counts; Command tab shows the Chief of Staff report.
- **Backend dependencies and one-click startup:** the desktop shell's Backend menu adds **Start backend with War Cabinet** and **Install backend dependencies…**; the shell resolves Python, installs missing `pillow`/`pytesseract` with pip and missing Python/Tesseract with winget, passes Tesseract through `LWC_TESSERACT_CMD`, and notifies the page when the backend starts. Settings adds Backend Dependencies and Update Center panels.
- **Update Center:** checks GitHub releases, verifies the installer SHA-256 (asset digest or `SHA256SUMS.txt`), downloads to `updates\`, stops the sidecar, runs the per-user installer silently (Inno Setup closes the app and reopens it) and keeps both data folders. Pre-releases are linked to the release page instead of auto-installed. Default repository is the public app repo; `releasesRepo`/`updatesToken` in `backend.json` allow the private repository.
- **Private development release:** the desktop workflow on the private repository marks its release as a pre-release; the 1.0.1 releases stay as rollback. The installer now closes a running app and reopens the app after a silent install.
- **Verified on this machine:** `node web/tests/run.mjs` **PASS 1,787 checks**; desktop shell rebuilt with 0 errors (one pre-existing WindowsBase warning); Python `test_api.py` **112/112**, `test_cycle.py` **24/24**, `test_adapter.py` **23/23**, `test_workspace_api.py` **25/25**.
- **Not yet verified on Windows 11:** real automatic window detection and capture, continuous LiveRecon/OCR, dependency installation, Update Center download/install and the installer's silent restart. Nothing here is gameplay verification until those run on the target PC.

## Backend integration (working tree, 2026-12-19 — not pushed or released)

- **Version files:** `web/version.json`, `web/package.json`, `web/sw.js` and `web/app.js` moved to **1.1.0** so the service worker swaps its cached shell. The pushed Pages deployment and desktop release remain **1.0.1**.
- **Desktop shell:** `windows/WarCabinet.Desktop/Program.cs` adds a **Backend** menu (status, Connect backend, Disconnect backend). It starts `python -m lwc.api --port 0` (or `py -3`), sets `LWC_DATA_DIR` to `%LOCALAPPDATA%\LocalWarCabinet`, reads the one-line port/token announcement, checks `/health`, keeps the token in memory, and kills the child on exit. Bridge messages `backend`, `backendStart`, `backendStop` were added to the WebView2 protocol.
- **Web app:** `web/backend.js` is a dependency-free loopback client. `web/app.js` adds the Backend/Offline preview indicator, automatic connection when the shell has a backend, Python snapshots and orders, automatic game-window detection with continuous LiveRecon auto-start, LiveRecon controls, the Python review queue (confirm, retire, conflicts), pasted text via the backend, order decisions via the backend, the Python briefing, advisor chat, and **Send Current Round to Python**. Null morale (from an unobserved province) is shown as not observed instead of being treated as zero.
- **Python backend (`local-war-cabinet-core`):** loopback API (`lwc/api.py`), interchange adapter (`lwc/adapter.py`), headless game workspace and window auto-detection (`lwc/workspace.py`), coalescing event hub (`lwc/events.py`), schema v10 order lifecycle with backup-before-migration (`lwc/db.py`). See that repository's `docs/INTEGRATION_STATUS.md`.
- **Verified on the macOS build Mac:** `node web/tests/run.mjs` **PASS 1,775 checks** (Node 22.24.0); `node --check` on every web script including `backend.js`; desktop shell `dotnet build ... -p:EnableWindowsTargeting=true` **0 errors** (pre-existing WindowsBase warnings); Python `test_api.py` 97/97, `test_adapter.py` 23/23, `test_workspace_api.py` 25/25 and the existing non-Tk suites (`test_engine` 12/12, `test_parsing` 5/5, `test_intel` 72/72, `test_hidden_subprocess` 9/9, `test_capture` 4/5). Tk Python suites abort on the headless Mac when a Tk root is created and still need the Windows run.
- **Not verified yet:** the sidecar, real window capture, OCR and LiveRecon on the target Windows 11 PC; migrating a real v9 `cabinet.db`; advisor chat with a real Ollama model; the public mirror, Pages deploy and desktop packages at 1.1.0.

## What has been verified, and how

- **Web engine and app files (`node web/tests/run.mjs`):** **PASS 1737 checks** in
  GitHub Actions (Node 20, ubuntu-latest) on the pushed commit. It covers the
  shipped files and version consistency (`version.json` = `sw.js` =
  `package.json`), the catalogue (174 records, 38 unit types, 696 resolved
  unit/level/doctrine combinations; Allies `.observed`, others `.estimated`),
  doctrine scaling, damage efficiency and the ten-strong rule, seeded combat
  determinism and known outcomes (40 heavy tanks vs 2 militia), fortification
  reduction, the simulator's probability invariants and reproducibility,
  candidate comparison ranking and tie order, the classifier and every panel
  extractor (including the unreadable cases), the advisors, the cabinet,
  drafting and dedupe, emergency stop, ranking and outcome weighting, digest,
  dossier, and the WebView2 native-bridge message protocol.
- **Web tests are the release gate:** `pages.yml` and `desktop.yml` both run the
  same tests before deploying or packaging; a failing test publishes nothing.
  `web.yml` additionally parse-checks each shipped web script with
  `node --check`, so a syntax slip fails the push before it reaches the site.
- **PWA:** `pages.yml` verified and deployed `web/` (version 1.0.1) to GitHub
  Pages on push to `main`. Live URL:
  <https://jkillagen42-cell.github.io/war-cabinet-app/>. The version bump moves
  the service worker cache to `war-cabinet-1.0.1`, so a phone that cached the
  earlier shell picks up the fixed one on the next launch. The live site was
  tested in the in-app browser: opened a round, added province Bavaria (80%
  morale), convened the cabinet (2 findings, 1 order), approved the order,
  checked the digest's department accuracy row (Diplomacy 1/1, 100%), the
  Cabinet tab and the combat simulator (10 vs 10 Aircraft Carrier L1, 400
  iterations, seed 24557: 46% win, 47% loss, 6% draws), and confirmed the
  campaign and order are in `localStorage`. The iPhone's Add to Home Screen
  itself was not performed here.
- **Windows desktop app:** `desktop.yml` verified, published the self-contained
  single-file `WarCabinetDesktop.exe`, assembled the portable zip, compiled the
  Inno Setup installer and published the release with SHA-256 checksums:
  `WarCabinetDesktopSetup-1.0.1.exe` **37,625,103 bytes**, SHA-256
  `d93b20accbd109750fd01e0dab6699e7884010781b2a9afdf32c3b8cd12e451b`;
  `WarCabinet-1.0.1-desktop-portable-win-x64.zip` **50,939,867 bytes**,
  SHA-256 `5a4980218440d6faa923953cf9fe39ee38c9cb518dac202d82e6d8eecaed7d7d`.
  Release: <https://github.com/jkillagen42-cell/war-cabinet-app/releases/tag/v1.0.1-desktop-win11>.
  **The window and Windows OCR have not been executed on a Windows 11 machine
  here.**
- **Swift iPhone app:** unchanged this session except for the order-outcome and
  digest/dossier work from earlier; the simulator build succeeded then, and the
  test target compiles.
- **C# core and WPF companion:** `tools/CoreVerify` **PASS 156 checks**, parity
  40,459 values across 769 cases, 0 mismatches (run in the sandbox before this
  session's web work); the WPF project built with 0 warnings, 0 errors.

## Bugs parity / CI caught (worth remembering)

1. **Composition pairing** — the C# engine weighted each side's outgoing damage
   by its *own* army's composition instead of the opponent's. Identical at full
   strength; diverged only after different losses.
2. **Summation order** — dictionary iteration order differs between Swift and
   .NET, and floating-point addition is not associative. Both engines sum in the
   fixed `ArmorClass.allCases` order.
3. **Web test assumption** — small xorshift seeds start with a first roll almost
   exactly at −0.2 (same generator as Swift), so the roll-variation test now
   compares the roll sequences between two seeds rather than rounded values.
4. **Digest row syntax** — a stray `)` in the digest's department-accuracy row
   (`web/app.js`) stopped the whole script from parsing in the deployed build:
   the page showed only the header. The Node tests import the engine, not the
   app script (it needs a DOM), so they passed. The browser test on the live
   site found it; `node --check` on every web script now runs in CI, and the
   app version moved to 1.0.1 so the service worker cache refreshes.

## Not yet verified

- Nothing has been **run on Windows 11**. The WPF companion and the Windows 11
  desktop app compiled and were packaged in CI, but their windows and OCR were
  not executed on a real machine. The installers are unsigned (SmartScreen
  notice on first run).
- No real Call of War screenshot has been imported on any platform; extraction
  tests use synthetic text. A home-made screenshot has not been run through
  iOS Live Text → paste or Windows OCR.
- The iPhone native app's XCTest suite and the xUnit suite have not been
  executed in their real runners (simulator unavailable in the build sandbox).
- The existing WPF companion workflow (`.github/workflows/windows.yml`) expects
  the golden parity corpus, which is generated locally by the Swift emitter and
  not committed, so its `CoreVerify` step reports the missing corpus on GitHub.
- Live capture (ReplayKit broadcast) has not been run against a real broadcast
  on an iPhone.

## What comes next

See the roadmap at the bottom of the chat and `docs/LIMITATIONS.md`.
