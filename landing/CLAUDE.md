# CLAUDE.md — `landing/`

Rules for the static presentation website in `landing/`.

## Conventions
- **Zero Build Step & Self-Contained:** Keep `index.html` and `qrcode.js` directly servable as static files (e.g., `python3 -m http.server`) without bundlers or npm dependencies.
- **No Broken Links or Mocked Claims:** Keep technical descriptions (mesh protocol, E2EE, SOS, organizer savings calculator) aligned with the real implementation in `app/` and `docs/`.
- **Offline QR Library:** QR generation uses the local `qrcode.js` script rather than external image/QR APIs.
