# War Cabinet PWA — iPhone 11 and any modern browser

The shared web app in `web/` is published for free with GitHub Pages. It needs
no FreeMilk, no Apple Developer account, no SideStore, no paid API and no
server: it is a static, installable, offline Progressive Web App.

**Permanent public URL:** <https://jkillagen42-cell.github.io/war-cabinet-app/>

The public repository <https://github.com/jkillagen42-cell/war-cabinet-app> is a
deployment mirror of this private development repository: it holds the same
files (app code, the public unit catalogue, synthetic tests and docs) and no
credentials, no private campaign data and no intelligence records from any
real game. GitHub Pages serves `web/` from it.

## Install on the iPhone 11

1. Open the URL above in **Safari** on the iPhone 11.
2. Tap **Share → Add to Home Screen → Add**.
3. Launch **War Cabinet** from the Home Screen; it opens full-screen.

After the first load the service worker caches the whole app shell and the unit
catalogue, so the Home Screen app opens and works with **no network at all**
(airplane mode included). The first load needs a connection.

## What it does

The same eleven general advisors, order drafting and ranking, outcomes, combat
calculator with ranked comparison, campaign digest, province dossier, market
advice and pasted-text extraction as the native apps — all as rule engines
running on the device:

- **Command** — active round, national status, convene the cabinet, objectives.
- **Cabinet** — every department's findings, conflicts and evidence quality.
- **Orders** — Order Centre: approve, modify, reject, defer, carry out the
  guided steps, record completed/failed and the outcome (achieved, not achieved
  or unknown).
- **Intel** — provinces (tap one for its Province Dossier), armies, reports,
  resources, research tree, diplomacy, market; manual entry; **Read Pasted Text**.
- **Combat** — seeded Monte Carlo simulation and candidate comparison from the
  same catalogue and rules.
- **Digest** — the round at a glance: approved / rejected / failed, ranked
  department accuracy, open orders, provinces needing attention, latest briefing
  and when the last collection and briefing were made.

## Data and privacy

- Everything is computed on the device. There is no account, no sign-in, no
  analytics, no cloud service, no third-party script and no network call after
  the app shell and catalogue are cached.
- Campaigns, orders, settings and the latest briefing are kept in this
  browser's `localStorage`. Nothing is uploaded. Clearing Safari's site data
  clears them, so **Settings → Export Campaign Data** first.
- Export carries the active round as the native, versioned interchange JSON
  document (`schemaVersion`, `exportedAt`, `campaign`, `orders`), shared with the
  iPhone and Windows companion apps. Import adds the round without replacing
  existing rounds; missing older-file collections remain empty, and files from a
  newer schema are refused with an explanation. Older web full-store exports and
  desktop backups remain importable.

## Features that need local or native machinery — and the free alternatives

| Feature | In the native apps | Free alternative in the PWA |
| --- | --- | --- |
| OCR from screenshots | Apple Vision / Windows OCR reads the screenshot | **Live Text**: open the screenshot in Photos, select the text, copy it, paste into Intel → **Read Pasted Text**. The same classifier and extractor run on the pasted lines. Manual entry and JSON import are also there. No paid OCR API. |
| Live screen capture (ReplayKit broadcast) | iPhone app only | Take screenshots and use Live Text → paste. Optionally an iOS Shortcut (free, in Shortcuts) can open the app. |
| Share-sheet import | iPhone Share Extension | Screenshot → Live Text → paste, or manual entry. |
| Windows LAN share | Windows companion (WPF) app | Export/import the JSON file through Files or AirDrop. |
| Scheduled stale-intelligence reminders | — | Would need a push or local backend, so none are sent; the digest and briefing show when the last collection and briefing were made instead. |

The PWA itself requires **no backend at all**: cabinet, combat, orders, digest,
dossier, manual intelligence and pasted-text extraction all run in the browser.

## Deployment

- The Pages workflow (`.github/workflows/pages.yml`) runs on every push to
  `main`, on a **published release**, and by hand: it runs the Node tests in
  `web/tests/run.mjs`, then uploads `web/` and deploys it with GitHub Pages.
  A failing test publishes nothing.
- The version lives in one place: `web/version.json`. `web/sw.js` carries the
  same version in its cache name; the tests check they match. Bump both when
  releasing so the service worker refreshes the cached shell.
- To update the public mirror from this repository, run
  `tools/publish_web.sh <path to the war-cabinet-app clone>` after pushing the
  private repository — or simply push this repository to both remotes with
  `git push origin main` and `git push public main`. The public repository is
  the same tree, so the push itself is the sync.

## Verified in this build

- `node web/tests/run.mjs` — **PASS 1737 checks**: shipped files and version
  consistency, the catalogue (174 records, 38 unit types, 696 resolved
  unit/level/doctrine combinations; Allies `.observed`, others `.estimated`),
  doctrine scaling, damage potential, combat determinism and known outcomes,
  the simulator and comparison, classification and extraction, the advisors,
  the cabinet, ranking and outcomes, digest, dossier and the native bridge
  protocol.
- The Pages workflow ran the tests and deployed `web/` (version 1.0.1); the
  live URL was opened in the in-app browser on the phone and exercised:
  opened a round, added a province (morale 80), convened the cabinet (two
  findings, one order drafted), approved the order from the Order Centre,
  confirmed the Digest's department-accuracy row (Diplomacy 1/1, 100%), ran
  the combat simulator (10 Aircraft Carrier L1 against 10, 400 iterations,
  seed 24557: 46% win, 47% loss, 6% draws), checked the Cabinet tab renders
  and that the campaign and approved order are saved in `localStorage`. See
  `docs/CHECKPOINT.md`.
- The browser test on the first 1.0.0 deploy caught a syntax error in the
  digest row that stopped the script parsing (header only, no onboarding). It
  is fixed, `node --check` on every web script now runs in CI, and the version
  moved to 1.0.1 so the service worker swaps its cached shell.

## Limits, stated plainly

- The PWA has no screenshot OCR of its own (see the table above); Live Text
  paste, manual entry and import are the free paths.
- The service worker serves the shell cache-first; a new release is picked up
  on the next launch after the cache version changes.
- Clearing browser site data removes local campaigns unless exported first.
- iOS installs the PWA through Safari's Share → Add to Home Screen, not from
  the App Store.
