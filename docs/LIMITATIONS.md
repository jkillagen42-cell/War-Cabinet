# Verified functionality and remaining limitations

## Works, as far as it could be checked in this session

- **iPhone app** builds for the simulator; the test target compiles for testing.
- **iPhone engine** (the platform-independent sources, built for macOS and run):
  **197 checks, 0 failures**, including the critical-morale finding that was left
  unverified before.
- **C# core** (the same rules, built and run with `tools/CoreVerify`): **92 checks,
  0 failures**, including the parity comparison.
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

- **No Windows machine was available here.** The Windows app, its Windows OCR,
  screen capture and local-network share are compiled but have not been run.
  The installer script has not been compiled either; it is built by CI.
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
- **Extraction covers the resource bar, province panel and army panel only.**
  Research, diplomacy, espionage reports, market and production queues are
  classified but not fully extracted, and the app says so where it would
  otherwise look blank.
- **Live capture is not built.** The ReplayKit Broadcast Upload Extension
  exists as a design and a seam, but no extension target was added. Screenshot
  import is the route in this build on both platforms.
- **The test suites have not been executed in their real runners.** Neither a
  simulator (XCTest) nor a Windows runner (xUnit) was available; both test
  targets compile, and the logic was executed with the command-line harnesses.
- **Nothing ran on a real device**, iPhone or Windows.
- **The IPA signing is on the device** through SideStore/AltStore with a free
  Apple ID, which means re-signing every 7 days.
- **No learning from your decisions yet.** The campaign store keeps approved and
  rejected orders, but the cabinet does not yet rank proposals using them.

## What is not constrained

- No account, no password, no game credential is ever asked for.
- Campaign data stays on the device. Nothing is transmitted unless you turn on
  the optional local-network share (Windows), which serves only the interchange
  JSON on a loopback port and only while you leave it on.
- No network call is made at all by the iPhone build: the cabinet needs none.
- No paid API, cloud inference or subscription is used on either platform.
- No third-party dependency was added. The iPhone app uses only Apple
  frameworks. The Windows app uses only the .NET runtime and `System.Drawing.Common`.
