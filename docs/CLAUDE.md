# CLAUDE.md — `docs/`

Rules for maintaining CrowdHops technical and user documentation (`docs/`).

## Conventions
- **Language & Accuracy:** Existing documentation in `docs/` is written in Romanian. Keep class/file paths, packet byte layouts, and guarantees 100% consistent with actual code in `app/` and `packages/mesh_core/`.
- **Case-Insensitive Filesystem Note:** `docs/architecture.md` already serves as the canonical architecture guide for this folder — do **not** create a separate `docs/ARCHITECTURE.md` file (on macOS/Windows filesystems it overwrites `docs/architecture.md`).
- **Diagram Compatibility:** Use standard Mermaid blocks (`flowchart`, `sequenceDiagram`, `classDiagram`, `stateDiagram-v2`) with quoted labels whenever parentheses or brackets appear.

## Index
- `README.md` — Documentation navigation index.
- `architecture.md` — System architecture, layers, and sequence diagrams.
- `protocol/app-packets.md` — Application beacon/packet binary layouts and E2EE framing.
- `protocol/mesh-v1.md` — `mesh v1` DTN transport specification and BLE GATT binding.
- `security.md` — Threat model, key handling, and privacy guarantees.
- `development.md` — Setup, build scripts, and testing guide.
- `user-guide.md` — End-user manual.
