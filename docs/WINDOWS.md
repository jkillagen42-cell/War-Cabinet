# War Cabinet for Windows 11

A native Windows 11 x64 companion with the same feature set as the iPhone app: the Supreme Command dashboard, all eleven cabinet departments and advisor engines, Chief of Staff coordination, screenshot collection and OCR, campaign intelligence and persistent memory, deterministic combat with Monte Carlo simulation, the Order Centre with approval, deduplication, expiry and emergency stop, and campaign management, reports, settings and diagnostics.

## Architecture

| Project | Target | Contents |
| --- | --- | --- |
| `windows/WarCabinet.Core` | `net9.0` (any OS) | All logic: catalogue, combat engine, simulator, advisors, cabinet, orders, persistence, classifier, extractor, parity cases |
| `windows/WarCabinet.App` | `net9.0-windows10.0.19041.0`, WPF | The shell: `MainWindow.xaml` with eight tabs, `Services.cs` (Windows OCR, screen capture, session, LAN share) |
| `windows/WarCabinet.Core.Tests` | `net9.0`, xUnit | The regression suite; runs on Windows, Linux and macOS |
| `tools/CoreVerify` | `net9.0` | Dependency-free runner, useful where NuGet restore is unavailable |

Only the shell is Windows-only. Everything the app recommends is computed in `WarCabinet.Core` and is covered by the same tests as the iPhone, including the parity corpus.

## Windows-specific replacements

| iPhone | Windows |
| --- | --- |
| Apple Vision `VNRecognizeTextRequest` | `Windows.Media.Ocr.OcrEngine` (on-device, installed language packs) |
| `RPScreenRecorder` / ReplayKit | `Graphics.CopyFromScreen` capture of the primary display, invoked by you |
| Photos picker / Files | `OpenFileDialog` (multiple screenshots) and clipboard OCR |
| `CGImage` dHash fingerprint | `Bitmap` 9×8 difference hash, same tolerance |
| App Group + Darwin notification | Not needed: capture and OCR run in-process |
| Local network sharing (optional) | Optional HTTP share on `http://localhost:8787` serving the same interchange JSON |

OcrEngine needs a language pack with OCR support — English is present by default on Windows 11. If the engine cannot be created, collection reports "Windows OCR is not available for this language pack" instead of inventing records.

## Local only

- No paid API, no cloud inference, no subscription, no model download.
- Campaign data lives in `%LOCALAPPDATA%\WarCabinet\Campaigns`, the same one-document-per-campaign layout as the iPhone's Application Support folder, in the same interchange JSON.
- Nothing is transmitted unless you turn on the optional local-network share.

## Installation

Three ways, all usable without a terminal:

1. **Installer** — `WarCabinetSetup-<version>.exe` (from the Releases page, built by `.github/workflows/windows.yml`). It installs per-user into `%LOCALAPPDATA%\Programs\War Cabinet` (no admin needed), creates a Start Menu entry, a desktop shortcut, and adds an uninstaller. Run it like any installer.
2. **Portable edition** — `WarCabinet-<version>-portable-win-x64.zip`. Unzip anywhere and run `WarCabinet.exe`; no installation at all.
3. **Build from source** — `dotnet publish windows/WarCabinet.App/WarCabinet.App.csproj -c Release -r win-x64 --self-contained true -p:PublishSingleFile=true`.

The installer is **unsigned** (no code-signing certificate): on first run Windows SmartScreen shows "Windows protected your PC" — choose **More info → Run anyway**. That is a trust prompt, not an error.

## Performance notes (Ryzen 9 5950X, RTX 3060 Ti, 32 GB)

- The engine is rule-based and synchronous: advice is produced in milliseconds, not by inference.
- Monte Carlo defaults to 2,000 iterations, and respects the machine's power state: when Windows reports a battery saver / power-saving plan, the budget is reduced to 750 and the simulation still returns a distribution, not a single answer.
- OCR runs per captured frame only once: the frame fingerprint skips duplicates and sessions are bounded by a timeout.
- The app is a single-file self-contained executable; it does not need the .NET runtime installed on the machine.

## What is verified and what is not

See `docs/PARITY.md` and `docs/CHECKPOINT.md`. In short:

- Verified here: the core compiles and passes `tools/CoreVerify` (92 checks, including all 40,459 Swift corpus values, 0 mismatches), and the WPF shell compiles against the Windows targeting pack.
- Not verified here: nothing has been executed on Windows yet — the UI, Windows OCR, screen capture and the installer were compiled, not run. The Windows CI workflow runs the xUnit suite and the installer build on a real Windows runner.
