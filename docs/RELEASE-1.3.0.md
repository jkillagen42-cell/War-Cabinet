# War Cabinet Desktop 1.3.0 — release preparation

This release carries everything committed through `9984434` on `main` of the
private repository `jkillagen42-cell/War-Cabinet`. It is a **new version**, not a
replacement: the published `1.2.1` release and the public `1.0.1` mirror stay
exactly as they are.

## What is in it

| Area | What changed |
| --- | --- |
| First Run | A single panel walks the player through starting the backend, detecting the Call of War window, creating or importing a campaign and starting passive monitoring, with a live line for captured / analysed / rejected frames. |
| Diagnostics | **Export diagnostics** writes one JSON document with backend and API versions, ruleset, selected window, capture and LiveRecon state, OCR availability, database path and size, recent errors and timing data. Tokens, credentials and local paths are redacted unless the opt-in box is ticked. |
| Orders | A manual **Draft an Order** form, so orders can be created, reviewed, approved, rejected and outcome-tracked from the app as well as from the cabinet. |
| Interchange | The native `schemaVersion` / `exportedAt` / `campaign` / `orders` document is exported and imported; newer schemas are refused with a plain message, missing older-file collections stay empty, existing rounds are kept, and a duplicate round id is reassigned with its orders. Older web full-store exports and desktop backups still import. |
| Backend | Desktop 1.3.0 requires backend `>= 0.2.1` and API `0.1.0` exactly; a mismatched sidecar is reported with the actionable message instead of being used. |
| Parity | `shared/parity-corpus.json` is now committed: 769 cases, 40,459 values, regenerated from the Swift engine and reproduced by the C# engine with 0 mismatches. |
| Dependencies | The Windows host finds Python, installs missing `pillow` / `pytesseract` with pip and Tesseract OCR with winget, and reports honestly when OCR is unavailable. |
| Upgrade / rollback | The installer keeps `%LOCALAPPDATA%\WarCabinet\Desktop` and its ten backups; a Python migration writes a backup first and older backend versions stay installed for rollback. |

## Packages

| File | Size | SHA-256 |
| --- | --- | --- |
| `WarCabinet-1.3.0-desktop-portable-win-x64.zip` (locally built, see below) | 49,396,742 bytes | `bb1bb864ec455618b20e54d7ff54d59ca15e39d208a8d36a3964d1fdd86f9465` |
| `WarCabinetDesktopSetup-1.3.0.exe` (installer) | not built yet | — |

The portable ZIP above was built on the macOS build host by cross-publishing the
self-contained win-x64 single-file host
(`dotnet publish -r win-x64 --self-contained -p:PublishSingleFile=true`) and
zipping it with the bundled `WebContent/`. Its `WebContent/version.json` reads
`1.3.0`, and it contains `interchange.js`, `diagnostics.js`, the first-run markup
and the manual order form. It is evidence that the source packages correctly; it
is **not** the distributable, because:

- the **installer needs Inno Setup**, which only runs on Windows; and
- **GitHub Actions is refused before its steps** by the account
  billing/spending-limit block (`The job was not started because recent account
  payments have failed…`), so the CI Windows runner cannot produce it either.

## How to produce the distributable packages

Run one command on the Windows 11 PC from the repository root:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File windows\build-release.ps1
```

It runs the web-test release gate, publishes the host, assembles the portable
ZIP, installs Inno Setup with winget if it is missing, compiles
`WarCabinetDesktopSetup-1.3.0.exe`, and writes `SHA256SUMS.txt`,
`provenance.json` (source commit, builder, SDK, per-package digests) and
`dependency-manifest.json` into `dist\release-1.3.0\`. It uploads nothing.

Publish the two packages to a **new** private release
`v1.3.0-desktop-win11` with its `SHA256SUMS.txt`, leaving `v1.2.1-desktop-win11`
in place as the rollback. The `desktop.yml` workflow does exactly that by itself
once the account billing block is resolved.

## Dependency manifest

| Component | Version | Where |
| --- | --- | --- |
| .NET SDK (build) | 9.0.321 | build host |
| `Microsoft.Web.WebView2` | 1.0.2903.40 | `windows/WarCabinet.Desktop` |
| `System.Drawing.Common` | 9.0.23 | `windows/WarCabinet.App` (WPF companion) |
| `Microsoft.NET.Test.Sdk` | 17.11.1 | test project |
| `xunit` / `xunit.runner.visualstudio` | 2.9.2 / 2.8.2 | test project |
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

| Check | Result | Where |
| --- | --- | --- |
| Shared catalogue byte-identical | pass | local |
| Web tests | **1,845 checks pass** | local (Node 22) |
| Web script parse checks | pass | local |
| C# core regression runner | **156 checks pass**, parity 40,459 values / 769 cases, 0 mismatches | local (.NET 9.0.321) |
| C# xUnit suite | **76 pass, 2 fail** — both are the pre-existing stale `CatalogueTests` expectations described in `docs/CHECKPOINT.md` | local |
| Swift parity corpus regenerated | identical to the committed corpus (769 cases, 40,459 values) | local (macOS, Xcode 27.2) |
| WPF companion builds for win-x64 | pass, 0 warnings 0 errors | local, `EnableWindowsTargeting` |
| Desktop host builds and publishes for win-x64 | pass (1 pre-existing WindowsBase warning) | local |
| Installer compiled | **not yet** — needs Windows | — |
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
