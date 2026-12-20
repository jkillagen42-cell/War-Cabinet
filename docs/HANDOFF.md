# Handoff — War Cabinet qualification

Written for the next authorized agent, 2026-12-20 (UTC). Read this with
[CHECKPOINT.md](CHECKPOINT.md), [RELEASE-1.3.0.md](RELEASE-1.3.0.md) and
[LIMITATIONS.md](LIMITATIONS.md); those carry the detail, this page says where
things stand and what to do next.

## Where the work stands

| Item | State |
| --- | --- |
| Source | `jkillagen42-cell/War-Cabinet` (private), `main`, commits `9984434`, `7f43dc5` and later. The public mirror `jkillagen42-cell/war-cabinet-app` is untouched. |
| Shared web app version | **1.3.0** (`web/version.json` is the single source) |
| Python backend | `jkillagen42-cell/local-war-cabinet-core` @ `9f9e60d`, version 0.2.1, API 0.1.0, private release `backend-v0.2.1` |
| Published desktop release | still **1.2.1** (`v1.2.1-desktop-win11`); 1.3.0 is prepared but not published |
| GitHub Actions | refused before its steps on every job (account billing/spending-limit block). Pushes work. |
| NOMAD | War Cabinet registered as the first production delivery candidate in `jkillagen42-cell/NOMAD-Relay` (`registry/candidates/war-cabinet.json`, `docs/WAR-CABINET-CANDIDATE.md`, commit `079b679` and later). Delivery pending. |
| Physical Windows 11 | **not done** — nothing has been installed or run on the PC |

## Verified evidence (local, not official Actions)

| Check | Command | Result |
| --- | --- | --- |
| Web tests | `node web/tests/run.mjs` | 1,845 checks pass |
| Web parse | `for f in web/*.js; do node --check $f; done` | pass |
| Catalogue | `cmp shared/unit-catalogue.txt web/unit-catalogue.txt` | identical |
| C# regression + parity | `dotnet run --project tools/CoreVerify -c Release` | 156 checks pass; 40,459 values / 769 cases, 0 mismatches |
| C# xUnit | `dotnet test windows/WarCabinet.Core.Tests -c Release` | 76 pass, 2 fail (pre-existing stale `CatalogueTests`, see below) |
| Swift corpus | `bash tools/verify/emit-parity.sh /tmp/corpus.json` | semantically identical to `shared/parity-corpus.json` |
| Windows targets | `tools/local_verify.sh --windows` | WPF companion 0 warnings 0 errors; desktop host publishes for `win-x64` |
| Python (non-Tk, host has `pillow`, `pytesseract`) | each `tests/test_*.py` via its `main()` | 333 checks pass; `test_capture` 4/5 (Windows-only window test); `test_phase3` 13/23, `test_phase4` 19/30 (need Tesseract OCR); Tk suites and the ten suites that import `lwc.ui` abort without a GUI session |

Everything above was run on the macOS build host. None of it is a GitHub
Actions result, and none of it is a Windows result.

## The two pre-existing xUnit failures

Both predate this work and fail identically on any host. They are kept
failing rather than edited, because changing them would hide a real mismatch
between the tests and the shared catalogue:

1. `CatalogueTests.FullUnitRosterIsPresent` expects `Paratroopers`, which the
   agreed `shared/unit-catalogue.txt` (174 records, 38 unit types) has never
   contained; the file also carries `Sniper`, `Flame Tank`, `Marines` and
   `Amphibious Tank`, which the expected list omits.
2. `CatalogueTests.DoctrineModifiersApplyToAllFour` asserts that every non-Allies
   doctrine changes Infantry level 3 hitpoints. Comintern's Infantry modifier
   lowers production time only, so its hitpoints equal the Allies record (25).

The Swift suite has the same two expectations (`EngineTests.swift`), so the
correction belongs in both test files together, with a decision about whether the
catalogue or the expectation is authoritative.

## What blocks the release

1. **Installer.** Inno Setup runs only on Windows. Options, in order of
   preference: run `windows\build-release.ps1` on the Windows 11 PC; or let
   `desktop.yml` do it once the account billing block is resolved.
2. **Publishing.** `v1.3.0-desktop-win11` must be created on the private
   repository with both packages and `SHA256SUMS.txt`. The 1.2.1 release stays.
3. **NOMAD delivery.** The instruction must be signed on Wimblton with
   `.secrets/signing-key.pem`; the command is recorded verbatim in
   `registry/candidates/war-cabinet.json` (`prepared_delivery.resume_command`).
   The Windows receiver heartbeats into `endpoints/windows-pc/health.json`, and
   its config must allow `war-cabinet` (see
   `config/receiver.war-cabinet.windows.example.json`).
4. **Physical qualification.** Every item in
   [RELEASE-1.3.0.md](RELEASE-1.3.0.md) §"What still requires the Windows PC".

## Next actions, in order

1. On the Windows PC, run `windows\build-release.ps1`; record the SHA-256 values
   and `provenance.json` in `docs/RELEASE-1.3.0.md`.
2. Create the private release `v1.3.0-desktop-win11` with the installer, the
   portable ZIP and `SHA256SUMS.txt`; leave `v1.2.1-desktop-win11` in place.
3. On Wimblton, add `RELEASE_READ_TOKEN` (read access to `War-Cabinet`) to the
   relay repository secrets and run the recorded `send_delivery.py` command.
4. On the Windows PC, let the receiver stage the package, verify the signature,
   SHA-256 and `INSTALL-REVIEW.txt`, then run the installer manually.
5. Run the physical qualification list with test campaign data only, and record
   results here and in `docs/RELEASE-1.3.0.md` — not as passed until observed.
6. Keep the roadmap and `docs/CHECKPOINT.md` current; do not touch the public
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
