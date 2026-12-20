# War Cabinet Desktop 1.3.0 — release record

This release carries everything committed through `edc487e` on `main` of the
private repository `jkillagen42-cell/War-Cabinet`, including the CI-regenerated
parity corpus at `f58ae0d`. It is a **new version**, not a replacement: the
published `1.2.1` release and the public `1.0.1` mirror stay exactly as they
are.

## What is in it

| Area | What changed |
| --- | --- |
| First Run | A single panel walks the player through starting the backend, detecting the Call of War window, creating or importing a campaign and starting passive monitoring, with a live line for captured / analysed / rejected frames. |
| Diagnostics | **Export diagnostics** writes one JSON document with backend and API versions, ruleset, selected window, capture and LiveRecon state, OCR availability, database path and size, recent errors and timing data. Tokens, credentials and local paths are redacted unless the opt-in box is ticked. |
| Orders | A manual **Draft an Order** form, so orders can be created, reviewed, approved, rejected and outcome-tracked from the app as well as from the cabinet. |
| Stale reminder | The desktop app sets one local Windows notification for the active round when its latest collection passes the 12-hour freshness window. It names the round and when it was last collected, is scheduled by a timer in the shell (no server, no cloud push) and is only set when the round has a collection on file. **Settings → Stale Intelligence Reminder** turns it off, and nothing is scheduled while it is off. |
| Change review | A read-only **Change review** comparing the round's latest collection with the one before it: provinces whose morale, owner or buildings changed, armies that appeared, moved or vanished, and reports added or superseded, each with its provenance and when it was observed, in chronological order. Every new collection leaves the earlier observations on the round, so the comparison uses only what the round already holds; with one collection on file it says so plainly. Reachable from the Reports card on the Command tab. |
| Copy briefing | **Copy briefing as text** on the Cabinet tab copies the latest briefing as plain text: the headline, each finding with its department and confidence, and the proposed orders with their objective and required resources. It reads only the briefing the round already holds, creates no order, and is plain text so it pastes into notes or a message. |
| Interchange | The native `schemaVersion` / `exportedAt` / `campaign` / `orders` document is exported and imported; newer schemas are refused with a plain message, missing older-file collections stay empty, existing rounds are kept, and a duplicate round id is reassigned with its orders. Older web full-store exports and desktop backups still import. |
| Backend | Desktop 1.3.0 requires backend `>= 0.2.1` and API `0.1.0` exactly; a mismatched sidecar is reported with the actionable message instead of being used. |
| Parity | `shared/parity-corpus.json` is committed: 769 cases, 40,459 values, regenerated from the Swift engine and reproduced by the C# engine with 0 mismatches. |
| Dependencies | The Windows host finds Python, installs missing `pillow` / `pytesseract` with pip and Tesseract OCR with winget, and reports honestly when OCR is unavailable. |
| Upgrade / rollback | The installer keeps `%LOCALAPPDATA%\WarCabinet\Desktop` and its ten backups; a Python migration writes a backup first and older backend versions stay installed for rollback. |

## Packages — published 2026-12-20 UTC

Release: <https://github.com/jkillagen42-cell/War-Cabinet/releases/tag/v1.3.0-desktop-win11>
(private, prerelease; the release page needs a signed-in account with access)

| File | Size | SHA-256 |
| --- | --- | --- |
| [`WarCabinetDesktopSetup-1.3.0.exe`](https://github.com/jkillagen42-cell/War-Cabinet/releases/download/v1.3.0-desktop-win11/WarCabinetDesktopSetup-1.3.0.exe) | 37,690,566 bytes | `c46fcd5460a90bf56f5b54b18253e4262095bbc33177192eedc4b79607a0ff44` |
| [`WarCabinet-1.3.0-desktop-portable-win-x64.zip`](https://github.com/jkillagen42-cell/War-Cabinet/releases/download/v1.3.0-desktop-win11/WarCabinet-1.3.0-desktop-portable-win-x64.zip) | 50,991,666 bytes | `31618c4d0ac0063b72d27667f6cb667bd2a06addc70175b07feba86dbd16bba4` |
| [`SHA256SUMS.txt`](https://github.com/jkillagen42-cell/War-Cabinet/releases/download/v1.3.0-desktop-win11/SHA256SUMS.txt) | — | the two digests above |
| [`provenance.json`](https://github.com/jkillagen42-cell/War-Cabinet/releases/download/v1.3.0-desktop-win11/provenance.json) | — | source commit, run, toolchain and per-package digests |
| [`dependency-manifest.json`](https://github.com/jkillagen42-cell/War-Cabinet/releases/download/v1.3.0-desktop-win11/dependency-manifest.json) | — | build tools, pinned packages and run-time pieces |

The numbers above are the build published by run
[50595899814](https://github.com/jkillagen42-cell/War-Cabinet/actions/runs/50595899814)
(source `42b7e4f`, 2026-12-20 UTC). Because `desktop.yml` republishes the
release on every push to `main`, a later commit replaces these assets; the
`provenance.json` and `SHA256SUMS.txt` attached to the release always name the
commit and the digests of the packages that are actually there, and the
installer embeds the same web files either way.

The rebuilds are not byte-for-byte reproducible — the installer embeds a build
timestamp and the publish writes fresh binaries — so the digests differ by a
few bytes between runs while the contents do not (four builds between `edc487e`
and `42b7e4f` produced the same 174-record catalogue, the same `WebContent/`
and package sizes within 30 KB of each other). The provenance of that run
records `dotnet_sdk` 11.0.101 — the SDK the runner selects, with 8.x to 11.x
installed — `inno_setup` 6.7.1 (read from the compiler's uninstall entry after
`42b7e4f`), Node 22.24.0 and the five pinned NuGet packages with their
projects.

Both packages were built by `desktop.yml` job **Windows 11 host, installer and
portable** on GitHub's `windows-latest` runner from `edc487e` (run
[50582325124](https://github.com/jkillagen42-cell/War-Cabinet/actions/runs/50582325124)),
with `dotnet publish -r win-x64 --self-contained -p:PublishSingleFile=true`,
Inno Setup 6.7.1 and `Compress-Archive`. The installer bundles
`WarCabinetDesktop.exe`, the `WebContent/` folder (`app.js`, `engine.js`,
`interchange.js`, `diagnostics.js`, `backend.js`, `native.js`, `sw.js`,
`index.html`, `version.json`, the unit catalogue and icon) and `README.md`.

Earlier local cross-publish of the same source: 49,396,742 bytes, SHA-256
`bb1bb864ec455618b20e54d7ff54d59ca15e39d208a8d36a3964d1fdd86f9465`. It is
superseded by the Actions build above.

The companion `WarCabinet.exe` (the older WPF app) was published from the same
commit as `v1.0.0-windows`:
<https://github.com/jkillagen42-cell/War-Cabinet/releases/tag/v1.0.0-windows>

## How to install on Windows 11

1. Sign in to GitHub on the PC and download `WarCabinetDesktopSetup-1.3.0.exe`
   (or the portable ZIP) from the release above.
2. In PowerShell, check the file against the checksum:
   ```powershell
   Get-FileHash .\WarCabinetDesktopSetup-1.3.0.exe -Algorithm SHA256
   ```
3. Run the installer — per-user, no administrator rights. SmartScreen shows a
   notice because the installer is unsigned: **More info → Run anyway**.
4. Launch **War Cabinet Desktop** from the Start Menu or the desktop shortcut.
5. Open **First Run**: start the backend (the host installs Python, `pillow`,
   `pytesseract` and Tesseract OCR through winget/pip if they are missing and
   refuses a backend below 0.2.1), detect the Call of War window, create or
   import a campaign, and start passive monitoring.
6. Data lives in `%LOCALAPPDATA%\WarCabinet\Desktop` (backups in `Backups`); the
   Python backend keeps `%LOCALAPPDATA%\LocalWarCabinet\cabinet.db` and its
   runtimes under `%LOCALAPPDATA%\LocalWarCabinet\backend\<version>`.

## Dependency manifest

| Component | Version | Where |
| --- | --- | --- |
| .NET SDK (build) | 9.0.321 | build host and GitHub runners |
| `Microsoft.Web.WebView2` | 1.0.2903.40 | `windows/WarCabinet.Desktop` |
| `System.Drawing.Common` | 9.0.23 | `windows/WarCabinet.App` (WPF companion) |
| `Microsoft.NET.Test.Sdk` | 17.11.1 | test project |
| `xunit` / `xunit.runner.visualstudio` | 2.9.2 / 2.8.2 | test project |
| Inno Setup | 6.7.1 | `choco install innosetup` in `desktop.yml` / `windows.yml` |
| WebView2 Runtime (run time) | ships with Windows 11 | target PC |
| Python backend | 0.2.1 (`local-war-cabinet-core`) | private release `backend-v0.2.1` |
| Python packages (run time) | `pillow`, `pytesseract`, Tesseract-OCR | installed by the host via pip / winget |

Every dependency is free and open; no paid API, service or subscription is used
at build or run time.

## Upgrade and rollback

- **Upgrade:** run the 1.3.0 installer over the installed app. Data and backups in
  `%LOCALAPPDATA%\WarCabinet\Desktop` are kept; the installer closes a running app
  and reopens it.
- **Backend:** the host downloads the newest compatible private runtime, verifies
  its SHA-256, keeps earlier versions under
  `%LOCALAPPDATA%\LocalWarCabinet\backend\<version>` and falls back to one of them
  when the new runtime fails its health or API check. The Python database is
  backed up before any migration.
- **Rollback (app):** reinstall `WarCabinetDesktopSetup-1.2.1.exe` or unzip the
  1.2.1 portable edition. Uninstalling never touches the data folder.
- **Rollback (data):** Settings → Restore Backup…, or File → Restore Backup…,
  which behaves like an import and keeps the current round.

## What was verified, and how

### Official GitHub Actions results — run on `edc487e`, 2026-12-20 UTC

| Check | Result |
| --- | --- |
| `Web app tests` → `web` | **1,845 checks pass** |
| `Deploy War Cabinet PWA to GitHub Pages` → `Verify the web app` | **1,845 checks pass** |
| `Build Windows 11 desktop app` → `Web engine verification` | pass (web tests plus `node --check` on every script) |
| `Build Windows 11 desktop app` → `Windows 11 host, installer and portable` | **pass** — published `v1.3.0-desktop-win11` |
| `Build Windows 11 companion` → `Core engine (Linux)` | **78 xUnit tests pass**; CoreVerify **156 checks**, parity **40,459 values / 769 cases, 0 mismatches** |
| `Build Windows 11 companion` → `Windows 11 build, test, package` | **pass** — 78 tests pass on Windows too; published `v1.0.0-windows` |
| `Regenerate and verify parity corpus` → `Emit Swift corpus and verify C#` | **pass** — regenerated on macOS, reproduced by C# with 0 mismatches; the regenerated file is `f58ae0d` |
| `Build unsigned IPA` → `build` | see the check on `edc487e`; the IPA is an artifact, not a release |

### Local checks on the build host

| Check | Result | Where |
| --- | --- | --- |
| Shared catalogue byte-identical | pass | local |
| Web tests | **1,845 checks pass** | local (Node 22) |
| C# core regression runner | **156 checks pass**, parity 40,459 values / 769 cases, 0 mismatches | local (.NET 9.0.321) |
| C# xUnit suite | **78 pass, 0 fail** | local, Linux and Windows runners |
| Swift parity corpus regenerated | identical to the committed corpus | local (macOS) and the parity workflow |
| WPF companion builds for win-x64 | pass, 0 warnings 0 errors | local, `EnableWindowsTargeting` |
| Desktop host builds and publishes for win-x64 | pass (1 pre-existing WindowsBase warning) | local |
| Installer compiled | **pass, on Windows** | `desktop.yml`, Inno Setup 6.7.1 |
| Installed app on Windows 11 | **not yet** | — |

## What still requires the Windows PC

Everything below is unverified and must not be reported as working until it has
been run on `CHUCK_FINNLEY`:

1. Installing 1.3.0 (and upgrading from 1.2.1), Start Menu and desktop shortcuts.
2. Backend start/stop, loopback-only check (`netstat` on the chosen port shows
   `127.0.0.1` only), private backend download, SHA-256 check, dependency
   installation, failed-update rollback.
3. Call of War window detection, client-area-only capture, OCR, LiveRecon
   counters, Collect All Intelligence, Deep Cabinet Analysis.
4. Native campaign import/export, order drafting/approval/rejection/outcome.
5. Diagnostics export with credentials and paths redacted.
6. Campaign data and backups surviving a restart and an upgrade; memory and CPU
   use during a live session.
