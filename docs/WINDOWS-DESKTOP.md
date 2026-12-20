# War Cabinet Desktop — the Windows 11 app

The Windows 11 desktop app is the **same web app** as the GitHub Pages PWA
(`web/`), hosted by a small native shell: a WinForms window with Microsoft's
WebView2 control. One codebase — interface, engine, data structures, rules —
so every improvement to the web app reaches both the iPhone PWA and the Windows
desktop app together.

## Packaging evaluation (done before choosing)

| Approach | Browser engine | Package size | Verdict |
| --- | --- | --- | --- |
| Electron | Bundles Chromium + Node (~150 MB unpacked) | ~80–120 MB | Rejected: bundles a second browser engine. |
| Tauri (Rust) | Uses the WebView2 Runtime included in Windows 11 | ~3–8 MB installer | Smallest, but adds a Rust toolchain and a second build system to this repo. |
| **C# WinForms + WebView2 (chosen)** | Uses the WebView2 Runtime included in Windows 11 — **no engine bundled** | Self-contained single-file exe ~60–80 MB, installer ~30–40 MB | Reuses this repo's .NET 9, Inno Setup and GitHub Actions pipeline; WinForms is lighter than WPF for a pure host; no runtime to install on the PC. |

The WebView2 Runtime ships with Windows 11, so the app does not bundle a
browser. The published exe is self-contained (single file, no .NET install
needed), so the user installs or unzips one thing and double-clicks.

## What the native shell adds over the PWA

- Opens directly — **no PowerShell, no command prompt, no server needed**. The web
  files are served to the window from a local virtual host
  (`https://warcabinet.local`), mapped to the bundled `WebContent/` folder.
  The optional Python backend sidecar runs on loopback only when connected from
  the **Backend** menu; **Backend → Install / update backend automatically**
  downloads the verified runtime from the private backend repository release
  (using the stored GitHub credential or `gh auth token`), checks its SHA-256
  checksum and keeps earlier versions for recovery (see `docs/BACKEND.md`).
- **Native Save/Open dialogs** for export, import and restore (File menu and
  the app's own buttons).
- **Automatic backups**: a timestamped backup is written whenever campaign data
  changes (and on demand: File → Backup Now), the newest 10 are kept in
  `%LOCALAPPDATA%\WarCabinet\Desktop\Backups`. **Restore Backup…** rolls the
  campaign data back to any of them.
- **Windows OCR**: Intel → Read Screenshot with Windows OCR (or choose a
  screenshot file through the native dialog) reads text with the built-in
  `Windows.Media.Ocr` on this PC — free, on-device — and feeds the lines to
  the shared pasted-text extractor. No iPhone or Live Text needed.
- Native window with menu, Start Menu entry and desktop shortcut, and an
  "Open Data Folder" item.
- Full offline operation: everything is local; nothing leaves the PC. **Backend →
  Connect backend** is optional and connects the Python backend over loopback for
  its authoritative campaign memory, automatic game-window detection and
  continuous passive LiveRecon; without it the app stays in Offline preview.
- **Desktop command centre:** at desktop width (1000 px and wider) the shared web
  app shows a persistent navigation sidebar, the main workspace and a command
  rail with live monitoring, collection progress, Chief of Staff recommendations
  and diagnostics. The narrow iPhone layout remains a bottom-tab app.
- **Collect All Intelligence:** the Command screen provides five primary
  controls — Collect All Intelligence, Quick Update, Start/Pause Live Monitoring,
  Deep Cabinet Analysis and Missing Intelligence — plus a persisted progress
  checklist and completion notification.

## Data, version, updates and rollback

- **Data folder:** `%LOCALAPPDATA%\WarCabinet\Desktop`
  - `WebView2\` — the WebView2 profile, where the app's `localStorage` lives
    (campaigns, orders, briefings).
  - `Backups\` — timestamped backups (`auto-…` and `manual-…`), newest 10 kept.
- **Version:** `web/version.json` is the single source; it is shown in the
  window title, in About, and in the app's Settings. The installer, the
  portable zip and the release tag carry the same version.
- **Updates:** use Settings → Update Center to check GitHub releases and install
  a verified update, including verified pre-release development builds; the
  installer keeps your data and backups. Portable users replace
  `WarCabinetDesktop.exe` and `WebContent/` with the new zip's. The app shows
  its version and links to the Releases page; it never updates itself silently
  and needs no network unless you check for an update.
- **Rollback:**
  - *Data* — Settings → Restore Backup… (or File → Restore Backup…) and pick a
    timestamped backup. Nothing is deleted first; the restore behaves like an
    import and keeps the existing round, adding the backup's copy.
  - *App* — reinstall the previous release's installer or unzip the previous
    portable edition. Every release stays published under
    `v<version>-desktop-win11`. Uninstalling never deletes the data folder or
    backups, so rolling the app back never touches campaign data.

## Install (Windows 11 x64)

1. Open <https://github.com/jkillagen42-cell/war-cabinet-app/releases> and choose
   the latest `War Cabinet Desktop <version> (Windows 11)` release.
2. Either download `WarCabinetDesktopSetup-<version>.exe` and run it — the
   installer creates a Start Menu entry and, if ticked, a desktop shortcut —
   or unzip `WarCabinet-<version>-desktop-portable-win-x64.zip` and run
   `WarCabinetDesktop.exe` (keep the `WebContent` folder beside it).
3. The installer is unsigned, so Windows shows a SmartScreen notice on first
   run: choose **More info → Run anyway**.
4. `SHA256SUMS.txt` in the release holds the SHA-256 of the installer and the
   portable zip. Check a download with:

   ```powershell
   Get-FileHash .\WarCabinetDesktopSetup-<version>.exe -Algorithm SHA256
   ```

The app requires Windows 11 x64 and its built-in WebView2 Runtime (present by
default; if it has been removed, install it free from Microsoft:
<https://developer.microsoft.com/microsoft-edge/webview2/>).

## Import/export with the iPhone and Windows companion apps

Settings → Export Campaign Data writes the active round as one `.warcabinet.json`
file in the shared native interchange shape (`schemaVersion`, `exportedAt`,
`campaign`, `orders`). **Import Campaign Data** adds that round without replacing
existing rounds; if its ID already exists, the imported copy gets a new ID and
its orders are attached to it. The same document can be carried between the
Windows desktop app, iPhone app and Windows companion by hand (Files, AirDrop,
email). Newer schema versions are refused with a plain explanation. Older web
full-store exports and desktop backups remain importable.

## Rebuild locally

```bash
dotnet publish windows/WarCabinet.Desktop/WarCabinet.Desktop.csproj \
  -c Release -r win-x64 --self-contained true \
  -p:PublishSingleFile=true -p:IncludeNativeLibrariesForSelfExtract=true \
  -p:DebugType=none -o publish-desktop
```

The `web/` folder is copied into `WebContent/` by the project. CI
(`.github/workflows/desktop.yml`) runs the web tests first, then publishes,
zips the portable edition, compiles the Inno Setup installer, and writes
`SHA256SUMS.txt`.

### Without GitHub Actions: one command on the Windows PC

GitHub Actions is refused before its steps on this repository by the account
billing/spending-limit block, and Inno Setup only runs on Windows. From the
repository root on the Windows 11 PC:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File windows\build-release.ps1
```

That script runs the web-test release gate, publishes the self-contained host,
assembles the portable ZIP, installs Inno Setup with winget if it is missing,
compiles `WarCabinetDesktopSetup-<version>.exe` and writes `SHA256SUMS.txt`,
`provenance.json` and `dependency-manifest.json` into `dist\release-<version>\`.
It uploads nothing. `-SkipTests` exists for a smoke build only.

The same steps run on any macOS or Linux host for the .NET and web parts with
`tools/local_verify.sh --windows`, which cross-builds both Windows targets for
`win-x64` and regenerates the Swift parity corpus with `--swift-parity`.

## 1.3.0

Version 1.3.0 adds the First Run panel, the diagnostics export, the manual
order form, native round interchange and the committed parity corpus. Local
checks: web 1,845 checks, `CoreVerify` 156 checks with parity 40,459 values
across 769 cases and 0 mismatches, and the desktop host cross-published for
`win-x64`. The installer for 1.3.0 has **not** been compiled yet, and the app has
not been installed on Windows 11. See [RELEASE-1.3.0.md](RELEASE-1.3.0.md).


## Built packages (release v1.0.1-desktop-win11)

Release: <https://github.com/jkillagen42-cell/war-cabinet-app/releases/tag/v1.0.1-desktop-win11>
(built by GitHub Actions on windows-latest, verified by the web tests first).

| File | Size | SHA-256 |
| --- | --- | --- |
| `WarCabinetDesktopSetup-1.0.1.exe` (installer) | 37,625,103 bytes (35.9 MiB) | `d93b20accbd109750fd01e0dab6699e7884010781b2a9afdf32c3b8cd12e451b` |
| `WarCabinet-1.0.1-desktop-portable-win-x64.zip` (portable) | 50,939,867 bytes (48.6 MiB) | `5a4980218440d6faa923953cf9fe39ee38c9cb518dac202d82e6d8eecaed7d7d` |

This build carries the web app with the digest row fix. The earlier
`v1.0.0-desktop-win11` release was built before that fix and is superseded.

Both are attached to the release together with `SHA256SUMS.txt`. The exe is
self-contained (the .NET runtime is inside); the only runtime it uses from
Windows is the WebView2 Runtime that ships with Windows 11 — no browser engine
is bundled.

Limits of what was verified: the host compiled, published, was zipped and the
installer compiled in CI, and the shared web tests passed; the window and
Windows OCR were not executed on a Windows 11 machine here.
