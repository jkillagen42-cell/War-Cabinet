# War Cabinet

A strategic command centre for **Call of War**. Four client shells share one engine, one unit catalogue and one set of advisor rules, and the Windows desktop app and web app can connect over loopback to the original Python backend for authoritative campaign memory:

| Platform | Folder | Stack |
| --- | --- | --- |
| iPhone / iPad | `War Cabinet Mobile/` | SwiftUI, iOS 17+, on-device Vision OCR |
| Windows 11 x64 (companion) | `windows/` | WPF on .NET 9, local Windows OCR |
| Web / PWA + Windows 11 desktop | `web/` | Plain ES-module web app; installable offline PWA on GitHub Pages; the same files hosted by a WinForms + WebView2 shell (`windows/WarCabinet.Desktop/`) |

A deterministic cabinet of eleven generals reads game screenshots, keeps a persistent campaign database, simulates battles, and drafts orders. **Nothing acts on its own.** Every game-changing action waits for the Supreme Commander's approval, and is then carried out by the player through guided steps.

**Optional Python backend:** the Windows 11 desktop app can start the original Python War Cabinet backend (`local-war-cabinet-core`) as a loopback-only sidecar. It then owns the campaign memory, the briefing, the order lifecycle, automatic game-window detection and continuous passive LiveRecon; the web app stays fully usable offline without it. See [docs/BACKEND.md](docs/BACKEND.md).

## Install without FreeMilk or a Mac

**Web app (PWA) on iPhone 11 — permanent public URL:**

<https://jkillagen42-cell.github.io/war-cabinet-app/>

Open it in Safari → **Share → Add to Home Screen → Add**. It runs offline
after the first load; campaign data stays on the phone. No Apple Developer
account, SideStore, subscription or paid API. See [docs/PWA.md](docs/PWA.md).

**Windows 11 desktop app:** download `WarCabinetDesktopSetup-<version>.exe`
(installer with Start Menu and desktop shortcut) or the portable zip from the
[Releases page](https://github.com/jkillagen42-cell/war-cabinet-app/releases) —
the same web app hosted by a native WebView2 window, with native dialogs,
backups and Windows OCR. See [docs/WINDOWS-DESKTOP.md](docs/WINDOWS-DESKTOP.md).

The current release being prepared is **1.4.0** (Capture Intelligence in the
Game Sidebar, manual scrolling capture sessions, World Herald history, Action
Review evidence and the official combat rules audit): see
[docs/CAPTURE-INTELLIGENCE.md](docs/CAPTURE-INTELLIGENCE.md) and
[docs/COMBAT-AUDIT.md](docs/COMBAT-AUDIT.md). The 1.3.0 release notes remain in
[docs/RELEASE-1.3.0.md](docs/RELEASE-1.3.0.md).



## Why guided execution, not automation

There is no authorised programmatic interface to Call of War. `api.callofwar.com` is the game's own client endpoint, and Stillfront Supremacy GmbH's Terms of Service (§6.1) forbid automated access, unauthorised scripts and any software that interferes with the game. This project therefore never drives the game. It reads what you show it, advises, and hands you a checklist.

## Shared, not duplicated

`shared/unit-catalogue.txt` is the single unit dataset, consumed byte-for-byte by both platforms. `shared/parity-corpus.json` holds golden results generated from the Swift engine; the C# engine must reproduce every value exactly. See [docs/PARITY.md](docs/PARITY.md).

## Layout

```
shared/                     Unit catalogue + golden parity corpus
web/                        Shared web app: engine, UI, service worker, tests (PWA + Windows desktop)
War Cabinet Mobile/         SwiftUI iPhone app
War Cabinet MobileTests/    XCTest suite
windows/                    Windows 11 companion (WPF) and desktop host (WinForms + WebView2)
  WarCabinet.Core/          Platform-independent engine (tested on any OS)
  WarCabinet.App/           WPF shell — Windows-only
  WarCabinet.Desktop/       WebView2 shell hosting web/ — Windows-only
  WarCabinet.Core.Tests/    xUnit regression + parity suite
tools/                      Catalogue generator, verification harness, publish_web.sh
docs/                       Research, checkpoint, limitations, install, parity, PWA, desktop
.github/workflows/          iOS IPA build, Windows build + release, web tests, Pages deploy, desktop build
```

## Building

**Web app / PWA:** the static app in `web/` is deployed to GitHub Pages by
`.github/workflows/pages.yml` on every push to `main` and on a published
release. Tests: `node web/tests/run.mjs`. See [docs/PWA.md](docs/PWA.md).

**Windows 11 desktop app:** `dotnet publish windows/WarCabinet.Desktop` (see
[docs/WINDOWS-DESKTOP.md](docs/WINDOWS-DESKTOP.md)); the installer and portable
edition are built by `.github/workflows/desktop.yml`, or on the Windows PC itself
with `windows\build-release.ps1` when Actions is unavailable.

**Verifying without GitHub Actions:** `tools/local_verify.sh` runs the same
checks (web tests, parse checks, catalogue comparison, `tools/CoreVerify`, the
xUnit suite), with `--swift-parity` to regenerate the corpus on macOS and
`--windows` to cross-build both Windows targets for `win-x64`.
`tools/nuget_feed.py` restores NuGet packages from a local feed when the SDK
cannot reach `api.nuget.org`.

**iPhone (native):** `docs/INSTALL.md` — cloud build produces an unsigned IPA; SideStore/AltStore signs it on-device.

**Windows (companion):** `dotnet build windows/WarCabinet.sln -c Release` on Windows, or use the released installer from the Releases page. See `docs/WINDOWS.md`.

## Status

Verified and unverified work is recorded honestly in [docs/CHECKPOINT.md](docs/CHECKPOINT.md) and [docs/LIMITATIONS.md](docs/LIMITATIONS.md). Nothing in this repository claims a capability it has not demonstrated.
