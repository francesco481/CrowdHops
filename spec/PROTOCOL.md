# CrowdHops Protocol v1 — Canonical Cross-Platform Wire Specification

The app is written in Flutter for **Android** and **iOS**. The bytes defined here are the same on both platforms and do not depend on what carries them.

**Transport.** The app carries these beacons and packets through the Ditto SDK (Bluetooth LE, local Wi-Fi, AWDL), as described in §6. Ditto is a third-party SDK and needs internet once, at first start, to sign in; after that the phones sync with no internet. The app's own radio transport (§1: BLE, plus Multipeer on iOS and Nearby on Android) is still in the code as a fallback, built only on request, and uses only OS APIs.

---

## 1. Dual-Plane BLE Architecture

Standard BLE Legacy Advertising allows only **31 bytes** total. Furthermore, iOS puts service UUIDs into a proprietary overflow area when backgrounded. To guarantee real-world reliability across Android ↔ iOS:

1. **Plane 1 — Beacon Plane (18-byte `BeaconFrame`)**
   - Broadcast in BLE Advertising Service Data / Scan Response on Android & foreground iOS, and exposed via a fast read characteristic when iOS is backgrounded.
   - Carries rotating ephemeral ID, 4-byte festival-relative coordinates, battery/relay flags, passive crowd density count, Find-Me-Flash hue, and a 6-byte HMAC Squad Tag.
2. **Plane 2 — Message Plane (≤180-byte `MeshPacket`)**
   - Exchanged over BLE GATT (`Write Without Response` / `Notify`) or L2CAP CoC.
   - Carries QoS-prioritized E2EE Squad messages, Ed25519-signed Official Alerts, SOS payloads (with offline medical card), Zone Pulses, and Lost-Phone reports.

### BLE GATT Identifiers

| Role | UUID | Properties |
| --- | --- | --- |
| Primary Mesh Service | `7C4D0001-5A2E-4B8F-9E10-C40B1D000001` | Primary Service |
| Packet Ingress (RX) | `7C4D0002-5A2E-4B8F-9E10-C40B1D000001` | Write, Write Without Response |
| Packet Egress (TX) | `7C4D0003-5A2E-4B8F-9E10-C40B1D000001` | Notify |
| Beacon / Digest Read | `7C4D0004-5A2E-4B8F-9E10-C40B1D000001` | Read, Write |

---

## 2. 4-Byte Festival-Relative GPS Compression (`GeoDelta4`)

Given a festival anchor `(lat0, lon0)` (e.g., Costinești / Beach, Please! — Nibiru Festival City perimeter `43.964269, 28.642998`):

- `dx = clamp(round((lon - lon0) * 111_320.0 * cos(radians(lat0))), -32767, 32767)` (`Int16`, big-endian)
- `dy = clamp(round((lat - lat0) * 110_574.0), -32767, 32767)` (`Int16`, big-endian)
- Sentinel `0x8000` (`-32768`) in `dx` or `dy` means **unknown / Ghost Mode** (location withheld).
- Coverage: **±32.767 km** around anchor at **1-meter resolution** in **4 bytes**.

### Find-Me-Flash Clock Synchronization (Zero-NTP)
When `flashSyncActive` is enabled within close range (<25 m), both phones derive phase from **GNSS satellite time** (`location.timestamp` in milliseconds, atomic-clock accurate offline):
- `flashOn = ((gnssTimestampMs / 400) % 2) == 0`
- Color hue comes from the shared `flashColorHue` byte (`0..255` mapped to `0°..360°` HSV).

---

## 3. Plane 1: `BeaconFrame` (18 bytes, Big-Endian)

| Offset | Size | Field | Encoding |
| --- | --- | --- | --- |
| `0` | 1 B | `versionAndFlags` | Bits `[7..5]`: version (`1`); Bit `4`: `isSOS`; Bit `3`: `isLostPhone`; Bit `2`: `isRelayEligible`; Bit `1`: `flashSyncActive`; Bit `0`: `isCharging` |
| `1` | 1 B | `batteryAndZone` | Bits `[7..5]`: battery bucket (`0..7`, ~12.5% steps); Bits `[4..0]`: `zoneId` (`0..31`) |
| `2` | 4 B | `ephemeralNodeId` | `HMAC-SHA256(identitySeed, "ch-ephem" \|\| uint64_be(unixSec / 900))[0..<4]` |
| `6` | 4 B | `geoDelta` | **Always `0x8000, 0x8000` (hidden).** The beacon is readable by anyone in Bluetooth range, so positions travel only in encrypted `SquadLocation` packets (§4). Receivers ignore any coordinates found here. |
| `10` | 1 B | `neighborCount` | `min(uniquePeersLast5Min, 255)` (passive crowd density signal) |
| `11` | 1 B | `flashColorHue` | `0..255` quantized hue |
| `12` | 6 B | `squadTag` | `HMAC-SHA256(squadKey, ephemeralNodeId)[0..<6]` (`0x000000000000` if no squad) |

**Privacy guarantee:** `ephemeralNodeId` rotates every 15 minutes (`900 s`), preventing long-term physical BLE tracking, while Squad members verify `squadTag` locally in O(1) per friend squad without revealing membership to relays.

---

## 4. Plane 2: `MeshPacket` (Max 180 bytes, Big-Endian)

An unsigned packet is at most 180 bytes. A signed packet may reach 280 bytes (payload up to 191): an `SOS` can carry a description of up to 70 characters typed by the sender, as a fifth field after `name|blood|allergies|note`. An SOS without a description is unchanged.

Fits inside a single negotiated BLE GATT frame (`MTU >= 185`).

| Offset | Size | Field | Encoding |
| --- | --- | --- | --- |
| `0` | 1 B | `version` | `0x01` |
| `1` | 1 B | `typeAndPriority` | Upper nibble `[7..4]`: `PacketType`; Lower nibble `[3..0]`: `QoSPriority` |
| `2` | 1 B | `ttl` | Mutable by relays (`0..15`, decremented on forward) |
| `3` | 1 B | `hopCount` | Mutable by relays (`0..15`, incremented on forward) |
| `4` | 8 B | `msgId` | `UInt64` unique message identifier |
| `12` | 4 B | `senderKeyId` | First 4 bytes of `SHA-256(senderSigningPubKey)` |
| `16` | 4 B | `timestampSec` | `UInt32` UNIX epoch seconds |
| `20` | 4 B | `geoHint` | `dx: Int16`, `dy: Int16` (target or origin hint) |
| `24` | 1 B | `payloadLen` | `0..91` (signed packets) or `0..155` (unsigned/AEAD-only) |
| `25` | `N` B | `payload` | Packet body (encrypted with AES-256-GCM for Squad, or structured binary for SOS/Alerts) |
| `25+N` | `0` or `64` B | `signature` | Ed25519 signature (present for `SOS` and `OfficialAlert`) |

### `PacketType` & `QoSPriority`

| `PacketType` | Code | Default `QoSPriority` | Signed (Ed25519) | E2EE (AES-256-GCM) |
| --- | --- | --- | --- | --- |
| `SOS` | `0` | `0` (`Critical`) | Yes (64 B) | No (readable by nearby security/medics) |
| `OfficialAlert` | `1` | `1` (`High`) | Yes (64 B, organizer key) | No (public broadcast) |
| `SquadChat` | `2` | `2` (`Normal`) | Optional | Yes (Squad key) |
| `SquadLocation` | `3` | `2` (`Normal`) | Optional | Yes (Squad key) |
| `ZonePulse` | `4` | `3` (`Background`) | No | No (anonymous aggregated zone score) |
| `LostPhone` | `5` | `3` (`Background`) | Yes (64 B) | No |
| `DirectMessage` | `6` | `2` (`Normal`) | No (sender authenticated by ECDH) | Yes (recipient's X25519 key) |

### Signing Keys
- **Official alerts** verify against the organizer's Ed25519 public key, pinned in the app (`kOrganizerPublicKeyHex`). The private seed is not in the repository; only the organizer holds it (`app/tool/organizer_keygen.dart` makes a new pair). The loopback simulation signs demo alerts with a random key per run, and only a phone running that simulation trusts it.
- **SOS payload:** `senderEd25519PublicKey (32 B) || "name|blood|allergies|note"` (UTF-8, at most 59 B). Any phone verifies the signature with the embedded key, after checking `SHA-256(key)[0..<4] == senderKeyId`, so an SOS is relayed by strangers and not only by the sender's friends. A forger cannot embed their own key while keeping someone else's `senderKeyId`.

### Squad Keys
Every install creates a random 32-byte squad key on first launch. A group is shared only through its invite QR code (below). The old built-in demo key is public, so installs that still hold it are moved to a random key at startup.

### Signature Preimage Rule (Relay-Safe Signatures)
Relays MUST decrement `ttl` (offset `2`) and increment `hopCount` (offset `3`) without invalidating the end-to-end Ed25519 signature. Therefore, the signature is computed and verified over bytes `[0 ..< 25 + payloadLen]` **with offsets `2` (`ttl`) and `3` (`hopCount`) zeroed (`0x00`)**.

### Location Privacy (encrypted positions)
A position never appears in clear: not in the beacon (§3) and not in any packet's `geoHint`. Senders set `geoHint` to `0x8000, 0x8000` on chat and location packets. Only `SOS` keeps a location in clear, on purpose, so medics can read it.
- On every move (at most once a second), every 10 s while standing still, and when leaving ghost mode, a phone sends a `SquadLocation` packet, AEAD-encrypted with the squad key as below. Nothing is sent in ghost mode or with no neighbour in range.
- Plaintext (8 B): `0x00 || 0x03 || dx (Int16) || dy (Int16) || battery % (1 B) || flags (1 B, bit 0 = needs help)`, big-endian. `0x00` means no conversation id; `0x03` is the position subtype, distinct from chat (`0`), meeting (`1`) and status (`2`).
- Receivers identify the sender by the AAD-authenticated `senderKeyId`, never by the neighbour that delivered the packet (a relaying friend must not move). Only friends added by QR are shown; positions older than the last one applied, or more than 2 min in the future, are dropped.
- Relays see the packet type, sender key id and timestamp, but not where the sender is.

### Squad AEAD Encryption (`SquadChat` / `SquadLocation`)
- Key derivation: `squadEncKey = HKDF-SHA256(ikm: squadRootKey, info: "crowdhops-squad-v1")` (`32 bytes`).
- Associated Authenticated Data (`AAD`): header bytes `[0..1] || [4..<24]` (immutable packet header fields — prevents tampering with `type`, `msgId`, `senderKeyId`, `timestamp`, or `geoHint`).
- Payload layout inside `payload[0..<N]`: `nonce (12 B) || ciphertext (M B) || gcmTag (16 B)`.

### Direct Message E2EE (`DirectMessage`)
Only the recipient can decrypt; relays forward it blind. Each user has a long-term X25519 key `S` (sender) / `R` (recipient), exchanged by QR scan.
- Payload layout: `recipientTag (4 B) || ephPub (32 B) || ciphertext (M B) || gcmTag (16 B)`, so at most **103 bytes** of plaintext.
- `pairKey = HKDF-SHA256(ikm: X25519(S, R), salt: empty, info: "crowdhops-dm-tag-v1")`; `recipientTag = HMAC-SHA256(pairKey, msgId)[0..<4]`. Only the two friends can compute it, so relays cannot see who the message is for.
- A fresh ephemeral key `e` is generated per message. `key (32 B) || nonce (12 B) = HKDF-SHA256(ikm: X25519(e, R) || X25519(S, R), salt: ephPub || S_pub || R_pub, info: "crowdhops-dm-v1")`. The nonce is derived, not sent, because the key is never reused.
- AAD: immutable header bytes `[0..1] || [4..<24]` followed by `recipientTag || ephPub`.
- `senderKeyId` = `SHA-256(ephPub)[0..<4]`. It changes per message and hides the sender from relays.
- Receiving node: dedupe by `msgId`, then check `recipientTag` against each contact. On a match, decrypt; on no match or failure, relay it if `ttl > 0`.
- Reference implementation: `app/lib/crypto/dm_cipher.dart`.

### Friend QR Code (key exchange)
Public keys are exchanged only by scanning in person; a key that arrives over the mesh is never trusted.
- Payload: `crowdhops://friend?v=1&n=<name, URL-encoded, max 40 chars>&x=<X25519 pub>&s=<Ed25519 pub>`, with keys as base64url without padding (43 chars each). It contains no secret.
- Contact id: `c-` followed by the hex of `SHA-256(Ed25519 pub)[0..<4]`.
- Both people scan each other: the recipient's key encrypts, and the sender's key lets the recipient authenticate it.
- Safety code: `SHA-256("crowdhops-safety-v1" || min(K_a, K_b) || max(K_a, K_b))`, where `K = X25519 pub || Ed25519 pub` and keys are ordered bytewise. The first 4 bytes are read as a big-endian `UInt32`, then reduced `mod 10^8` and shown as `dddd dddd`. Both phones show the same code; if they differ, a key was swapped.
- Reference implementation: `app/lib/crypto/contact_code.dart`.

### Group Invite QR Code (squad key)
- Payload: `crowdhops://join?v=1&name=<group, URL-encoded, max 40 chars>&k=<squadRootKey>[&id=<conversation id>]`, with the 32-byte key as base64url without padding. This is the format from `docs/CONTRACT.md`, plus the optional `id`.
- `id` is the inviter's conversation id (`group:` + 1..26 of `[A-Za-z0-9_-]`). The conversation id travels inside each encrypted group message, so the joiner files the group under the same id to receive them. An invalid `id` is ignored; codes without it still work.
- **It contains the group secret.** Anyone who scans or photographs it can read every message of the group, so it is shown only face to face, with a warning on screen.
- The joiner derives `squadEncKey` from `k` (§4). The local conversation id is `group:` followed by the first 12 hex characters of `groupTag`, so the same invite always maps to the same conversation. An invite whose `groupTag` the phone already holds is recognised as an existing membership.
- Leaving a group does not revoke the key; that would need a new key, shared by a new invite.
- Reference implementation: `app/lib/crypto/group_invite.dart`.

---

## 5. Smart Routing & Anti-Storm Rules

1. **Strict QoS Ordering:** Outbound scheduler always drains `P0 (Critical)` → `P1 (High)` → `P2 (Normal)` → `P3 (Background)`.
2. **Bounded Deduplication:** LRU / Ring buffer of `msgId`s (capacity e.g. 4,096 entries). Seen packets are dropped immediately.
3. **Battery-Aware Relay Hysteresis:**
   - Enable relaying when `battery >= 45%` or `isCharging == true`.
   - Disable relaying when `battery <= 30%` and `!isCharging`.
   - Enter **Last Breath Mode** at `battery <= 15%`: stop map/relaying; emit final location beacon every 120 s.
   - **Exception:** `P0 (SOS)` and `P1 (OfficialAlert)` bypass normal relay throttling unless battery is critically depleted (`<= 5%`).
4. **Per-Sender Token Bucket Rate Limiter:** Each `senderKeyId` gets bounded burst + sustained tokens (except verified `OfficialAlert` from pinned organizer key), isolating flood/spam attackers locally without a server.
5. **Geo-Directed Forwarding + Digest Sync:**
   - When `geoHint` is valid (`!= 0x8000`) and neighbor positions are known, prefer forwarding to peers closer to `geoHint` (greedy progress) with bounded fallback fanout (`Spray-and-Wait` / controlled flood) when no closer peer exists.
   - On new peer encounter, exchange compact recent `msgId` digests before transferring payloads to avoid duplicate transmissions.

---

## 6. Ditto Transport (document store)

When the build carries the Ditto settings, beacons and packets travel as Ditto documents instead of over the app's own radios (`app/lib/backend/transport/ditto_mesh_transport.dart`). The bytes are the ones defined in §3 and §4, unchanged.

| Collection | `_id` | `p` | `t` |
|---|---|---|---|
| `ch_beacons` | the beacon's `ephemeralNodeId` (hex), replaced on every update | base64 of the 18-byte `BeaconFrame` | writer's UNIX seconds |
| `ch_packets` | the packet's `msgId` (hex), first writer wins; or a slot name for a position, replaced on every update | base64 of the `MeshPacket` | writer's UNIX seconds |

- Every phone subscribes to both collections without a filter, because Ditto passes on only the documents a phone subscribes to. Any phone with the app can therefore read every document; confidentiality comes from §4 alone.
- Ditto relays and stores the documents, so a phone never writes a packet it received from the store (§5 forwarding does not apply).
- A phone reads beacons at most 20 minutes old and packets at most 12 hours old, by `t`.
- A position is written under a slot, `pos-<ephemeralNodeId>-s` for the squad copy and `pos-<ephemeralNodeId>-d<index>` for each friend's copy, so a move replaces the previous position instead of adding a document. The slot rotates with the beacon id and cannot be followed for longer than a beacon.
- A position is sent on every move, at most once a second, and every 10 s while standing still.
- Old documents are not deleted yet.
