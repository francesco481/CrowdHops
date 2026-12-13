# ARCHITECTURE.md — `tools/protocol-lab/`

Reference Node.js implementation, synthetic scale simulator, and cross-platform vector suite for `mesh v1`.

## Structure
- **`src/`**: Reference protocol modules mirrored 1-to-1 by `packages/mesh_core/`:
  - `node.js`, `store.js`, `codec.js`, `crypto.js`, `summary.js`, `cluster.js`, and `src/sim/` (`sim.js`, `mobility.js`, `six.js`).
- **`scenarios/` & `results/`**: Reproducible simulations (`bridge.js`, `lan-probe.js`, `scale.js`, `vectors.js`) and saved benchmark outputs (`scale-n100-pos*.json`, `bridge.json`).
- **`vectors/` & `interop/`**: Canonical wire/crypto test vectors (`vectors/v1.txt`) and standalone verification snippets for JVM (`interop/java/Interop.java`) and Apple (`interop/swift/Interop.swift`).
- **`test/`**: Unit & cluster protocol tests (`codec.test.js`, `crypto.test.js`, `node.test.js`, `store.test.js`).
