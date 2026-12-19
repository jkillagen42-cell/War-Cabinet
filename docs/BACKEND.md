# Python backend (optional, loopback only)

The Windows 11 desktop app and the shared web app can connect to the original
Python War Cabinet backend (`local-war-cabinet-core`). It is optional: without
it the web app stays in **Offline preview** over its own store and JavaScript
engine, exactly as before.

**What it adds:** one authoritative campaign memory in `cabinet.db`, the
Python ruleset `cow-2.0-2026.12`, pasted-text classification and provisional
intelligence with conflicts, the order approval lifecycle, the strategic
briefing, the advisor chat (local text model if Ollama is reachable, otherwise
stored records only), automatic detection of the Call of War window and
continuous passive LiveRecon (client-area capture and OCR, no input to the game,
AI vision off).

## Connecting on Windows 11

1. Install Python 3 on the PC (standard library only for the API; Pillow and
   pytesseract for LiveRecon OCR).
2. Keep the `local-war-cabinet-core` folder (the one containing `lwc\api.py`)
   somewhere on the PC.
3. In War Cabinet Desktop choose **Backend → Connect backend**. The first time,
   choose the `local-war-cabinet-core` folder; the choice is saved in
   `%LOCALAPPDATA%\WarCabinet\Desktop\backend.json`. An optional `python`
   path can be set in the same file if `python` and `py -3` are not on PATH.
4. The status line shows **Backend: connected (version, ruleset)**. The desktop
   app and the web app then show the Python rounds; opening the Call of War
   window is detected automatically and LiveRecon starts for the open round
   (the window is read through its client area only).

**Backend → Disconnect backend** stops the sidecar; the app returns to Offline
preview with its local copy. The sidecar also exits with the desktop app.

## What is stored where

- Campaign memory, intel, orders and history: `%LOCALAPPDATA%\LocalWarCabinet\cabinet.db`
  (schema v10; a timestamped backup is written under `backups\` before a
  migration and on start).
- Browser copy: `localStorage` (`warCabinet.web.v1`) is a synced replica while
  connected, and the offline store when disconnected.
- The shell's own backups and settings: `%LOCALAPPDATA%\WarCabinet\Desktop`.
- The loopback token is generated per launch, printed once on stdout to the
  shell and kept in memory only. It is never written to disk.

## Security and limits

- The API binds `127.0.0.1` only (ephemeral port) and needs `X-LWC-Token` on
  every request; missing or wrong tokens answer 403. Preflight allows only the
  WebView2 origin `https://warcabinet.local`.
- Only the Python process opens `cabinet.db`. The shell and web app go through
  the API.
- Passive observation only: capture and OCR of the visible game window; no
  clicks, keystrokes, game memory or hidden information. Orders stay advisory
  until the player carries them out.
- Not yet run on a real Windows 11 machine in this development session; see
  `docs/CHECKPOINT.md` and `docs/LIMITATIONS.md`.

## Manual start (for checking)

From the `local-war-cabinet-core` folder:

```
python -m lwc.api --port 0
```

It prints one JSON line with `port`, `token`, `pid`, `version` and
`apiVersion`. Call `GET http://127.0.0.1:<port>/health` with the header
`X-LWC-Token: <token>`. Useful flags: `--data-dir PATH`, `--campaign ID`
(observe that round automatically when the window appears),
`--no-watch-windows`, `--no-auto-live`, `--no-model`.
