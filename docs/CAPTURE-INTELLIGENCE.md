# Capture Intelligence (1.4.0)

Capture Intelligence is a new item in the desktop **Game Sidebar** and a full
workspace view. It reads the game window the player explicitly selects, runs
analysis asynchronously, recognises the panel, extracts structured facts and
links evidence to Action Review.

## What is added

- **Selected game-window capture (Windows desktop only).** The sidebar lists
  visible top-level windows. The player picks one (Call of War is listed first)
  and presses **Capture Selected Window**. `windows/WarCabinet.Desktop/WindowCapture.cs`
  copies only that window's rectangle as a PNG and returns a data URL. It never
  clicks, types, injects scripts or sends input to the game.
- **Asynchronous analysis with a bounded queue.** `web/capture.js` runs one
  OCR/analysis job at a time and keeps at most three waiting. Extra frames are
  refused with a clear message, so scrolling does not pile up background work.
  The Windows host runs Windows OCR on the captured PNG (`ocrImage`).
- **Panel recognition and extraction.** The shared classifier recognises:
  Armies (`Army Composition`, `Army Info`), `Province`, `Province
  Administration`, build queues (`Production Queue`, `Construction Queue`),
  `Espionage Report`, `Diplomacy`, `Coalition`, `Market`, `Research`,
  `Resource Bar`, `World Herald` and `Map`. The dedicated Strategic Map view is
  unchanged.
- **Manual capture sessions for scrolling panels.** Start a session, capture or
  paste each scrolled frame, then end it. Overlapping rows are deduplicated by a
  stable key; the first screenshot and timestamp are kept; every frame keeps its
  own timestamp and screenshot; corrections keep the original value and a note;
  a summary shows frames, screenshots, unique facts, duplicates, corrections and
  unreadable fields. Applying a session writes facts to the round and saves the
  session (with screenshots) on the campaign.
- **World Herald.** The operator selects the day/date manually and captures or
  pastes scrolled frames. Visible dates, countries, unit losses, battles,
  province captures, war declarations and casualty totals are extracted into
  `campaign.herald`. Historical losses never become current army records; army
  strength comes only from observed army panels.
- **Action Review evidence.** Each recommendation in Action Review shows its
  supporting records, captured facts, screenshots, applicable rules with status,
  uncertainty and a list of missing information.
- **Combat rules audit.** The Combat tab shows the audit from
  `web/rules-audit.js` (see `docs/COMBAT-AUDIT.md`), with official sources,
  verification date and unknown values marked.

## Boundaries kept

- Autopilot stays disabled. Nothing captures continuously, automates game
  clicks, purchases, messages or orders. Every capture is one explicit request.
- Campaign data stays local. Existing rounds are preserved: new fields are added
  (`herald`, `captureSessions`) and old rounds load without migration loss.
- In the browser PWA, window capture is unavailable by design; manual text
  sessions still work there.

## Not yet tested

- Real Windows window selection, capture and Windows OCR have **not** been run
  on a Windows PC in this environment. They must run on `CHUCK_FINNLEY`.
- No real Call of War screenshot was supplied as a fixture. Tests use synthetic
  text and a 1×1 PNG data URL to check screenshot and timestamp preservation.
