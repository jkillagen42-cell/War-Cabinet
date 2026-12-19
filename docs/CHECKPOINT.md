# Development checkpoint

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
| Web app / PWA | `web/` (`index.html`, `app.css`, `app.js`, `engine.js`, `native.js`, `sw.js`, `manifest.webmanifest`, `unit-catalogue.txt`, `version.json`, `icons/icon.svg`) | Dark command-centre UI, offline service worker cache, `localStorage` store, export/import JSON; installable on iPhone via Add to Home Screen; deployed to GitHub Pages |
| Windows 11 desktop app | `windows/WarCabinet.Desktop/` (WinForms + WebView2), `windows/WarCabinet.Desktop.Installer/WarCabinetDesktop.iss` | Hosts the same `web/` files from a local virtual host — no server, no browser engine bundled; native dialogs, rotating backups (last 10), restore, Windows OCR; Inno Setup installer with Start Menu and desktop shortcut; portable zip |
| Parity | `shared/parity-corpus.json` (generated locally, not committed), `tools/verify/ParityEmit.swift`, `tools/CoreVerify` | 769 cases, 40,459 values — Swift vs C# |
| Tests | `War Cabinet MobileTests/EngineTests.swift`, `windows/WarCabinet.Core.Tests/`, `web/tests/run.mjs` | Swift XCTest (compiled for the simulator), xUnit suite, Node web tests (1,737 checks) |
| CI | `.github/workflows/build.yml` (iPhone IPA), `windows.yml` (Windows companion), `web.yml` (web tests), `pages.yml` (verify + GitHub Pages deploy), `desktop.yml` (verify + Windows desktop package and release) | |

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
  `WarCabinetDesktopSetup-1.0.1.exe` **37,619,645 bytes**, SHA-256
  `44cfd5ee599c45dbafef56412ada5e41966a8d86e5756a00623c420fa15e3f3e`;
  `WarCabinet-1.0.1-desktop-portable-win-x64.zip` **50,939,814 bytes**,
  SHA-256 `0966941ce6a0e43b177ffce3ae7304dd35b8d21967346397b73591b36dd092ba`.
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
