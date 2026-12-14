# Spokane 19th Hole web client (Phase 1)

A static mobile web app / PWA for The 19th Hole. No build step, no npm runtime dependencies, no external requests: open
`/join/K7M2PQ` (or scan the QR code on the outing screen) on any phone, sign in, and you are in the outing. It is served by
`server/` from the same origin, so it talks only to relative `/api/v1` paths. See `server/README.md` to run it.

| File | What it is |
| --- | --- |
| `index.html`, `styles.css`, `app.js` | The page, the Yardage Book styles, and the app (vanilla ES modules, text-only DOM building) |
| `lib.js` | Pure helpers: dollars string to integer cents (string parsing, never floats), cents formatting, outing-code and `/join/:code` parsing (mirrors `server/src/outingCode.ts`), games form to request body |
| `qr.js` | Local QR encoder: byte mode, level M, versions 1 to 10, all 8 masks, standard penalty rule, format and version info |
| `sw.js`, `manifest.webmanifest`, `icons/` | App shell caching (never `/api/`), install metadata, icons (made by `scripts/generate-web-icons.py`) |
| `fonts/` | Inter variable font, self-hosted, with its SIL OFL license text |

Decisions and limits:

- **Token storage:** the bearer token is kept in `localStorage` (key `spokane19th.token`). Script injection is the risk with
  that, so the page has no inline script, a strict CSP, and builds all server text with `textContent`. HttpOnly cookies
  would need API changes and CSRF handling, which Phase 1 does not do.
- **Fonts:** Inter 4.1 (OFL) is self-hosted as one variable WOFF2 (about 350 KB, cached for a year); the stack falls back to
  system fonts.
- **Offline:** the shell opens offline and the page says "You're offline". Nothing is queued: a score or game change made
  offline fails with a plain message and is not saved.
- **Updates:** polling every 15 seconds while the page is visible; no websockets.
- **Money:** typed dollars are parsed from the string into integer cents (cap $1,000); every amount shown comes from integer
  cents. Games and the tab are labelled "Gross (stroke index pending)".
- **Game terms:** the outing creator edits the games and only before the first score; the page shows the terms read-only
  once they are locked (and to non-creators) and explains a refused save with the server's 409 (`games_locked` /
  `games_changed`) instead of silently losing it.
- **Score clearing:** clearing a score asks for confirmation and sends `DELETE /api/v1/outings/:code/scores`; the score is
  tombstoned (still auditable in the score history), not deleted, and re-entering the hole restores it.
- Tests live in `server/tests/web.*.test.ts`; type checking of `lib.js` and `qr.js` is `tsc -p web` (part of
  `npm run typecheck` in `server/`). QR reference matrices come from `scripts/generate-qr-fixtures.py` (python `qrcode`).
