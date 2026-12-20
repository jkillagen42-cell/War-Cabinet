# Handoff — War Cabinet qualification

Written for the next authorized agent, 2026-12-20 (UTC). Read this with
[CHECKPOINT.md](CHECKPOINT.md), [RELEASE-1.3.0.md](RELEASE-1.3.0.md) and
[LIMITATIONS.md](LIMITATIONS.md); those carry the detail, this page says where
things stand and what to do next.

## Where the work stands

| Item | State |
| --- | --- |
| Source | `jkillagen42-cell/War-Cabinet` (private), `main`, `edc487e` and `f58ae0d` (CI-regenerated corpus). The public mirror `jkillagen42-cell/war-cabinet-app` is untouched. |
| Shared web app version | **1.3.0** (`web/version.json` is the single source) |
| Python backend | `jkillagen42-cell/local-war-cabinet-core` @ `9f9e60d`, version 0.2.1, API 0.1.0, private release `backend-v0.2.1` |
| Published desktop release | **1.3.0**, `v1.3.0-desktop-win11` (private, prerelease), built by `desktop.yml`. It carries the installer, the portable ZIP, `SHA256SUMS.txt`, `provenance.json` and `dependency-manifest.json`; each push to `main` refreshes them, so `provenance.json` is the record of which commit and digests are attached. `v1.2.1-desktop-win11` stays as the rollback. |
| Companion release | `v1.0.0-windows` (the older WPF `WarCabinet.exe` companion), published by `windows.yml` on `edc487e`. |
| GitHub Actions | **running again** (the account billing block was resolved 2026-12-20 UTC). Every job on `edc487e` passed except the macOS IPA job — see the Actions table below. |
| NOMAD | War Cabinet registered as the first production delivery candidate in `jkillagen42-cell/NOMAD-Relay` (`registry/candidates/war-cabinet.json`, `docs/WAR-CABINET-CANDIDATE.md`, commit `079b679` and later). Delivery pending. |
| Physical Windows 11 | **not done** — nothing has been installed or run on the PC |

## Verified evidence

### Official GitHub Actions results (commit `edc487e`, 2026-12-20 UTC)

| Workflow / job | Result |
| --- | --- |
| `Web app tests` → `web` | **1,845 checks pass** |
| `Deploy War Cabinet PWA to GitHub Pages` → `Verify the web app` | **1,845 checks pass**; the deploy job is skipped on the private repository by design |
| `Build Windows 11 desktop app` → `Web engine verification` | pass |
| `Build Windows 11 desktop app` → `Windows 11 host, installer and portable` | **pass** — installer and portable ZIP built and published to `v1.3.0-desktop-win11` |
| `Build Windows 11 companion` → `Core engine (Linux)` | **78 xUnit tests pass**; CoreVerify **156 checks**, parity **40,459 values / 769 cases, 0 mismatches** |
| `Build Windows 11 companion` → `Windows 11 build, test, package` | **pass** — 78 tests pass, WPF companion published to `v1.0.0-windows` |
| `Regenerate and verify parity corpus` → `Emit Swift corpus and verify C#` | **pass** — corpus regenerated on macOS and reproduced by C# with 0 mismatches; the bot commit `f58ae0d` is the emitter's own formatting of the same 769 cases / 40,459 values |
| `Build unsigned IPA` → `build` | **running** when this page was written; see the check on `edc487e` for the outcome |

### Local checks on the build host (not official Actions)

| Check | Command | Result |
| --- | --- | --- |
| Web tests | `node web/tests/run.mjs` | 1,845 checks pass |
| Web parse | `for f in web/*.js; do node --check $f; done` | pass |
| Catalogue | `cmp shared/unit-catalogue.txt web/unit-catalogue.txt` | identical |
| C# regression + parity | `dotnet run --project tools/CoreVerify -c Release` | 156 checks pass; 40,459 values / 769 cases, 0 mismatches |
| C# xUnit | `dotnet test windows/WarCabinet.Core.Tests -c Release` | 78 pass, 0 fail (after the `edc487e` correction; the CI run on Windows and Linux agrees) |
| Swift corpus | `bash tools/verify/emit-parity.sh /tmp/corpus.json` | identical to `shared/parity-corpus.json` |
| Windows targets | `tools/local_verify.sh --windows` | WPF companion 0 warnings 0 errors; desktop host publishes for `win-x64` |
| Python (non-Tk, host has `pillow`, `pytesseract`) | each `tests/test_*.py` via its `main()` | 333 checks pass; `test_capture` 4/5 (Windows-only window test); `test_phase3` 13/23, `test_phase4` 19/30 (need Tesseract OCR); Tk suites and the ten suites that import `lwc.ui` abort without a GUI session |

Everything under "Local checks" was run on the macOS build host. The Actions
table above is the official result.

## The catalogue test expectations, corrected in `edc487e`

Both of these had failed on every host since before this work, in the C# and the
Swift suite alike. They were stale expectations about the agreed
`shared/unit-catalogue.txt` (174 records, 38 unit types), not engine faults, and
they were corrected together without touching the catalogue, the engine or any
parity test:

1. `FullUnitRosterIsPresent` / `catalogueCoversTheFullUnitList` expected
   `Paratroopers`, which has no record, and omitted `Marines`, `Sniper`,
   `Amphibious Tank` and `Flame Tank`. Both now name the 38 published units and
   compare the sets in both directions, so a name the catalogue does not know
   fails as loudly as a missing one.
2. `DoctrineModifiersApplyToAllFour` asserted that every non-Allies doctrine
   moves Infantry L3 hitpoints. Comintern's Infantry modifier lowers production
   time only, and Pan-Asian's -10 overall hitpoint modifier cancels its +10 for
   Infantry, so both leave hitpoints unchanged. The test now compares every
   figure a doctrine can move — hitpoints, average damage, production cost, time,
   armour profile and terrain — and still requires each doctrine to change the
   record and Allies to leave it untouched.

The doctrine modifier table still carries a `Paratroopers` entry, which is the
wiki's table as published; the catalogue has no record for it, so no Cabinet
advice names it. It is left as transcribed.

## What still blocks acceptance

1. **Physical qualification.** Every item in
   [RELEASE-1.3.0.md](RELEASE-1.3.0.md) §"What still requires the Windows PC".
   Nothing has been installed or run on the Windows 11 PC yet.
2. **NOMAD delivery.** The instruction must be signed on Wimblton with
   `.secrets/signing-key.pem`; the command is recorded verbatim in
   `registry/candidates/war-cabinet.json` (`prepared_delivery.resume_command`).
   The Windows receiver heartbeats into `endpoints/windows-pc/health.json`, and
   its config must allow `war-cabinet` (see
   `config/receiver.war-cabinet.windows.example.json`).

## Next actions, in order

1. Download the 1.3.0 installer (or the portable ZIP) from
   `https://github.com/jkillagen42-cell/War-Cabinet/releases/tag/v1.3.0-desktop-win11`,
   verify its SHA-256 against `SHA256SUMS.txt`, and install it on the Windows PC.
2. Run the physical qualification list with test campaign data only, and record
   results here and in `docs/RELEASE-1.3.0.md` — not as passed until observed.
3. On Wimblton, add `RELEASE_READ_TOKEN` (read access to `War-Cabinet`) to the
   relay repository secrets and run the recorded `send_delivery.py` command.
4. On the Windows PC, let the receiver stage the package, verify the signature,
   SHA-256 and `INSTALL-REVIEW.txt`, then run the installer manually.
5. Keep the roadmap and `docs/CHECKPOINT.md` current; do not touch the public
   mirror, repository visibility, campaign data or the backend's loopback-only
   binding.

## Boundaries that must not change

- Public mirror `jkillagen42-cell/war-cabinet-app`: read-only, no pushes, no
  releases.
- No visibility changes anywhere; no paid service, API or GitHub spending-limit
  increase.
- The Python backend binds loopback only; no port or firewall change.
- Nothing in the app clicks, types, injects JavaScript, reads game memory or
  automates gameplay. Orders stay advisory.
- Existing campaign data is never overwritten: migrations back up first, imports
  add rounds, restore behaves like an import, uninstalling keeps the data folder.
