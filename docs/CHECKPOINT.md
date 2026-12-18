# Development checkpoint

## What is in this build

| Part | Files | State |
| --- | --- | --- |
| Catalogue (shared) | `shared/unit-catalogue.txt`, `Domain/UnitCatalogue.swift`, `Domain/UnitRecordCoder.swift`, `Domain/CatalogueLoader.swift` | 174 records, 38 unit types, seven levels each, four doctrines. Allies rows `.observed`, other doctrines `.estimated` |
| Combat engine (both) | `Engine/CombatEngine.swift`, `DamageCalculator.swift`, `CombatSimulator.swift` and `windows/WarCabinet.Core/{CombatEngine,DamageCalculator,CombatSimulator,SeededRandom}.cs` | Rules version `cow-1.0`, seeded and reproducible, thermal- and power-aware iteration budget |
| Cabinet (both) | `Cabinet/Advisors.swift`, `Cabinet/Cabinet.swift`; C# `Advisors.cs`, `Cabinet.cs`, `Finding.cs` | Eleven departments as deterministic rule engines, Chief of Staff conflicts and priorities, order drafting with dedupe, expiry and emergency stop |
| Orders (both) | `Domain/Order.swift`, `UI/OrderCentreView.swift`; C# `Order.cs` | Eight statuses, approval, rejection, deferral, guided execution, expiry |
| Intelligence (iPhone) | `Intelligence/{TextRecogniser,PanelClassifier,PanelExtractor,CollectionSession}.swift` | Vision OCR, classification with acceptance threshold, extraction, provenance, dHash fingerprints, explicit session |
| Intelligence (Windows) | `windows/WarCabinet.Core/{PanelClassifier,PanelExtractor}.cs`, `windows/WarCabinet.App/Services.cs` | `Windows.Media.Ocr`, screen capture, dHash fingerprinting, session, local-network share |
| Windows shell | `windows/WarCabinet.App/{App.xaml,MainWindow.xaml,MainWindow.xaml.cs}` | Eight tabs: Command, Cabinet, Orders, Intelligence, Combat, Campaigns/Reports, Settings/diagnostics |
| Persistence (both) | `Domain/CampaignStore.swift`, C# `CampaignStore.cs` | One JSON document per campaign; versioned interchange format |
| Parity | `shared/parity-corpus.json`, `tools/verify/ParityEmit.swift`, `tools/CoreVerify`, `windows/WarCabinet.Core.Tests/ParityTests.cs` | 769 cases, 40,459 values |
| Tests | `War Cabinet MobileTests/EngineTests.swift`, `windows/WarCabinet.Core.Tests/` | Swift XCTest (compiled for the simulator), xUnit suite |
| CI | `.github/workflows/build.yml` (unsigned iPhone IPA), `.github/workflows/windows.yml` (Windows build, test, installer, portable, release) | |
| Installer | `windows/WarCabinet.Installer/WarCabinet.iss` | Per-user install, Start Menu and desktop shortcut, uninstaller |

## What has been verified in this session, and how

- **iPhone build:** `xcode_build` succeeded for the simulator after the combat-order changes.
- **iPhone engine:** `tools/verify/verify` (compiled for macOS from the app's sources) ran **197 checks, 0 failures** — including the morale fix that was left unverified earlier.
- **Swift XCTest:** still not executed in a simulator — the build Mac could not create one (403 on `simctl create`). The test target compiles. The harness is not the XCTest suite.
- **C# core:** `dotnet test` could not restore NuGet packages in this sandbox (a hostname lookup fault in the sandbox), so the same assertions were run with the dependency-free runner `tools/CoreVerify`: **92 checks, 0 failures**, including the parity comparison.
- **Parity:** Swift emitted the corpus (769 cases); C# reproduced **all 40,459 values with 0 mismatches** after two rounds of fixes (see below).
- **Windows shell:** `dotnet build` of the WPF project succeeded on macOS with `EnableWindowsTargeting`, which runs the XAML compiler and the C# compiler against the Windows targeting pack. It has **not been executed** — no Windows machine was available here.
- **Installer:** the Inno Setup script is written and wired into CI; `ISCC` has not run here.

## Bugs parity caught (worth remembering)

1. **Composition pairing** — the C# engine weighted each side's outgoing damage by its *own* army's composition instead of the opponent's. Identical at full strength; diverged only after different losses, so only the 16-round naval battle showed it.
2. **Summation order** — dictionary iteration order differs between Swift and .NET, and floating-point addition is not associative. Both engines now sum in the fixed `ArmorClass.allCases` order.

Neither was visible to the per-unit tests.

## Not yet verified

- Nothing has been **run on Windows 11**. The Windows UI, Windows OCR, screen capture and LAN share are compiled but untested on a machine.
- No real Call of War screenshot has been imported on either platform; extraction tests use synthetic text.
- The unsigned iPhone IPA workflow and the Windows workflow have **not run on GitHub yet**.
- Live capture (ReplayKit broadcast extension) is added: the extension target compiles and its host-side reading passes the harness, but it has not been run against a real broadcast on an iPhone.
- The test suites (XCTest and xUnit) have not been executed in their real runners.

## What comes next

See the roadmap at the bottom of the chat and `docs/LIMITATIONS.md`.
