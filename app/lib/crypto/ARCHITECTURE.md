# ARCHITECTURE.md — `app/lib/crypto/`

Application-level end-to-end cryptography, QR contact/invite codecs, and secure key persistence.

## Modules
- **`identity.dart`**: Generates and derives paired **X25519** (Diffie-Hellman) + **Ed25519** (signing) identities and 4-byte `keyId`, plus the 8-digit face-to-face `safetyCode(...)` verification helper.
- **`dm_cipher.dart`**: `DmCipher` implements 1-to-1 encrypted direct messages (ephemeral X25519 + static DH, HKDF-SHA256 key/nonce derivation, 4-byte HMAC `recipientTag`, AES-256-GCM with immutable header AAD). Relays cannot correlate sender/recipient or decrypt payloads.
- **`squad_cipher.dart`**: `SquadKey` symmetric AES-256-GCM encryption for private group chats and group location updates.
- **`mesh_packet.dart`**: High-level packet struct used by `DmCipher` and `SquadCipher` (`MeshPacket.maxPayload = 155`).
- **`contact_code.dart` & `group_invite.dart`**: Compact offline QR payload codecs (`ContactCode` carrying public keys + name; `GroupInviteCode` carrying group id, name, key, and optional inviter/admin metadata).
- **`key_vault.dart`**: `KeyVault` abstraction over `FlutterSecureStorage` (on mobile) and `MemorySecretStore` (in tests/web) for private seeds, verified QR contacts, and group keys.
- **`bytes.dart`**: Constant-time comparison (`constantTimeEquals`), concatenation, and hex helpers.
