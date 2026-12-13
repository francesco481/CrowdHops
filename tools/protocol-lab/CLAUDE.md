# CLAUDE.md — `tools/protocol-lab/`

Rules for the Node.js protocol reference implementation, simulator, and vector generator (`tools/protocol-lab/`).

## Conventions
- **Reference Source of Truth:** `src/*.js` and `vectors/v1.txt` serve as the cross-language compatibility baseline for `packages/mesh_core/` and native crypto (`interop/java`, `interop/swift`).
- **Node >= 22.2:** Uses native ES modules (`"type": "module"`) and Node's built-in test runner (`node --test`).
- **Sync with Dart:** Whenever `src/node.js`, `src/store.js`, `src/codec.js`, or `src/summary.js` changes, port the identical behavior to `packages/mesh_core/lib/src/` and re-run both test suites.

## Commands
```bash
cd tools/protocol-lab
npm test
npm run bridge
npm run scale
npm run vectors
```
