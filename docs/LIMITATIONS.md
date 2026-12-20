# Verified functionality and remaining limitations

## Works, as far as it could be checked in this session

- **iPhone app** builds for the simulator; the test target compiles for testing.
- **iPhone engine** (the platform-independent sources, built for macOS and run):
  **197 checks, 0 failures**, including the critical-morale finding that was left
  unverified before.
- **C# core** (the same rules, built and run with `tools/CoreVerify`): the
  latest recorded run in `docs/CHECKPOINT.md` reports **156 checks, 0 failures**
  (an older note here said 92; re-run `tools/CoreVerify` to confirm the current
  count), including the parity comparison.
- **Cross-platform parity**: the Swift engine emitted 769 cases; the C# engine
  reproduced all **40,459 values with 0 mismatches** (catalogue, damage potential,
  battles, seeded random, Monte Carlo, cabinet findings and orders).
- **Windows WPF shell** compiles on macOS with `EnableWindowsTargeting`, which runs
  the XAML compiler and the C# compiler against the Windows targeting pack.
- The catalogue loads and resolves every unit, level and doctrine (696
  combinations across 174 records and 38 unit types), and every resolved record
  has hitpoints and attack values.
- Combat resolution follows the wiki's published sequence: damage potential →
  damage efficiency → the ±20% roll → protection → distribution → hitpoints,
  with a ten-strongest rule, home defence and fortification reduction. It is
  seeded, so a result can be re-run.
- Monte Carlo simulation returns probabilities that sum to one, ranks compositions
  by win probability, and never describes a result as certain.
- Panel classification accepts recognised resource-bar, army, province,
  diplomacy, research, espionage and market text, rejects unrelated text as
  unknown, and every panel kind has a capture hint.
- Extraction parses its figures and records nothing when a panel lacks them.
- Frame fingerprints are stable and skip repeated frames.
- Orders are created pending, are not duplicated, can be re-proposed after
  rejection, carry an objective, a risk and guided steps, and respect the
  emergency stop.
- The cabinet produces findings for a test campaign, detects a critical-morale
  province, and reports a missing objective.
- Campaign, order, province and settings round-trip through JSON, and the
  interchange document is the same schema on both platforms.

## What is limited, by design or by fact

- **GitHub Actions is refused on this repository.** Every job on `9984434` was
  stopped before its steps with "The job was not started because recent account
  payments have failed or your spending limit needs to be increased". Pushes and
  releases work; CI does not. `tools/local_verify.sh` reproduces the workflow
  steps locally and `windows/build-release.ps1` builds the Windows packages on
  the PC, but neither is an official Actions result and this document says so
  wherever a count is quoted.
- **No Windows machine was available here.** The Windows app, its Windows OCR,
  screen capture and local-network share are compiled but have not been run.
  The installer script has not been compiled either; it is built by CI or by
  `windows/build-release.ps1` on the Windows PC.
- **No official integration exists.** There is no Call of War developer API.
- **It cannot act in the game.** The publisher's terms forbid automated access,
  and no desktop or mobile OS lets one app drive another, so an approved order
  is a checklist you carry out.
- **Non-Allies unit figures are estimates.** Axis, Comintern and Pan-Asian
  figures are derived from the wiki's doctrine percentages, not published
  numbers. Both engines mark them `Estimated` wherever they are used, and never
  as "observed".
- **The doctrine table is transcribed, not machine-checked.** The wiki publishes
  it as an image; the values come from the earlier build and were not re-verified.
- **Extraction is only as good as the recognised text.** The extractors cover
  the resource bar, province, army, production queue, research tree, diplomacy
  list, market and espionage panels; a figure is recorded only when it was
  legible, an unreadable figure is reported, and an unnamed panel is recorded
  as unextracted.
- **The web app (PWA) has no screenshot OCR of its own — by design of the
  browser.** Free alternatives: iOS Live Text (select the text in Photos, copy,
  paste into Intel → Read Pasted Text), manual entry forms, and JSON import.
  The Windows 11 desktop app adds Windows OCR for screenshot files. Live screen
  capture (ReplayKit) and the share-sheet import remain native iPhone features.
  Scheduled reminders would need a push or local backend and are not sent; the
  digest shows when the last collection and briefing were made instead.
- **The Windows 11 desktop app has not been run on a Windows 11 machine here.**
  The WinForms + WebView2 host compiled, published, was packaged into the
  installer and portable zip in CI, and the shared web tests passed; the window
  itself and Windows OCR are untested on real hardware. The installer is
  unsigned, so SmartScreen shows a notice on first run. Windows 11 includes the
  WebView2 Runtime; if it has been removed the free bootstrapper is the fix.
- **The existing WPF companion's CI workflow (`.github/workflows/windows.yml`)
  expects the golden parity corpus**, which is generated locally by the Swift
  emitter and is not committed; its CoreVerify step therefore reports a missing
  corpus when the workflow runs on GitHub. That is a pre-existing gap, separate
  from the web app's own verified tests.
- **Live capture is built but has not been run on an iPhone.** The ReplayKit
  Broadcast Upload Extension compiles, downsamples each frame, runs Vision OCR
  inside the extension and writes compact records to the shared App Group, with
  a Darwin notification to the host; the Collection screen shows the recording
  banner, a stop button and the timeout. It has not been exercised against a
  real broadcast.
- **The test suites have not been executed in their real runners.** Neither a
  simulator (XCTest) nor a Windows runner (xUnit) was available; both test
  targets compile, and the logic was executed with the command-line harnesses.
- **Nothing ran on a real device**, iPhone or Windows.
- **The IPA signing is on the device** through SideStore/AltStore with a free
  Apple ID, which means re-signing every 7 days.
- **The Python backend integration is new and untested on Windows 11 here.**
  The loopback API, schema-v10 order lifecycle, automatic window detection,
  LiveRecon control and event-driven analysis passed their Python and web
  checks, and the desktop shell compiled on macOS; the sidecar, real Call of War
  window capture, OCR and model chat have not been run on the target Windows 11
  machine. The desktop package and PWA were not rebuilt or deployed for this
  step. See `docs/BACKEND.md`.
- **Order ranking learns only from recorded decisions and outcomes.**
  `DecisionRanking` reweights proposed orders from approved, rejected, failed
  and completed orders and from recorded outcomes; unknown outcomes count
  neither way. The Python learning store, learned policy and Training Academy
  are not yet connected to the app.
- **The WinForms shell does not dock or collapse the game window itself yet.**
  The Python backend can detect, select and launch the game window and compute
  (and apply) its side-by-side rectangle, and the web app can control
  LiveRecon; the Tk workspace still owns docking, the Ctrl+Alt+S restore hotkey
  and fullscreen/collapse.

## What is not constrained

- No account, no password, no game credential is ever asked for.
- Campaign data stays on the device. Nothing is transmitted unless you turn on
  the optional local-network share (Windows), which serves only the interchange
  JSON on a loopback port and only while you leave it on.
- No network call is made at all by the iPhone build: the cabinet needs none.
- No paid API, cloud inference or subscription is used on either platform.
- No third-party dependency was added. The iPhone app uses only Apple
  frameworks. The Windows app uses only the .NET runtime and `System.Drawing.Common`.
