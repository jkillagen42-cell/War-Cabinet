# War Cabinet

A cross-platform strategic command centre for **Call of War**. Two applications share one engine, one unit catalogue and one set of advisor rules:

| Platform | Folder | Stack |
| --- | --- | --- |
| iPhone / iPad | `War Cabinet Mobile/` | SwiftUI, iOS 17+, on-device Vision OCR |
| Windows 11 x64 | `windows/` | WPF on .NET 9, local Windows OCR |

A deterministic cabinet of eleven generals reads game screenshots, keeps a persistent campaign database, simulates battles, and drafts orders. **Nothing acts on its own.** Every game-changing action waits for the Supreme Commander's approval, and is then carried out by the player through guided steps.

## Why guided execution, not automation

There is no authorised programmatic interface to Call of War. `api.callofwar.com` is the game's own client endpoint, and Stillfront Supremacy GmbH's Terms of Service (§6.1) forbid automated access, unauthorised scripts and any software that interferes with the game. This project therefore never drives the game. It reads what you show it, advises, and hands you a checklist.

## Shared, not duplicated

`shared/unit-catalogue.txt` is the single unit dataset, consumed byte-for-byte by both platforms. `shared/parity-corpus.json` holds golden results generated from the Swift engine; the C# engine must reproduce every value exactly. See [docs/PARITY.md](docs/PARITY.md).

## Layout

```
shared/                     Unit catalogue + golden parity corpus
War Cabinet Mobile/         SwiftUI iPhone app
War Cabinet MobileTests/    XCTest suite
windows/                    Windows 11 companion (WPF)
  WarCabinet.Core/          Platform-independent engine (tested on any OS)
  WarCabinet.App/           WPF shell — Windows-only
  WarCabinet.Core.Tests/    xUnit regression + parity suite
tools/                      Catalogue generator, verification harness
docs/                       Research, checkpoint, limitations, install, parity
.github/workflows/          iOS IPA build, Windows build + release
```

## Building

**iPhone:** `docs/INSTALL.md` — cloud build produces an unsigned IPA; SideStore/AltStore signs it on-device.

**Windows:** `dotnet build windows/WarCabinet.sln -c Release` on Windows, or use the released installer from the Releases page. See `docs/WINDOWS.md`.

## Status

Verified and unverified work is recorded honestly in [docs/CHECKPOINT.md](docs/CHECKPOINT.md) and [docs/LIMITATIONS.md](docs/LIMITATIONS.md). Nothing in this repository claims a capability it has not demonstrated.
