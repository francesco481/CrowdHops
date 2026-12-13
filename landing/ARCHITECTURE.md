# ARCHITECTURE.md — `landing/`

Static single-page presentation site for CrowdHops (Romanian/festival pitch & interactive demos).

## Files
- **`index.html`**: Responsive HTML/CSS/JS showcase covering:
  - Problem statement & mesh relay visual explainer.
  - Core app features (QR offline pairing, offline map, Radar, E2EE chat, signed SOS).
  - Interactive QR generator and 2–3 month festival season organizer cost-savings calculator (`#buget`).
  - Video demo embed/link and APK download pointers.
- **`qrcode.js`**: Bundled client-side QR code generator used directly by `index.html`.
