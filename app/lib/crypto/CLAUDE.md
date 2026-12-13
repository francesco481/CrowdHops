# CLAUDE.md — `app/lib/crypto/`

Rules for E2EE identity, key storage, DM cipher, group keys, and QR payloads in `app/lib/crypto/`.

## Security Invariants
- **Never Log Secrets:** Never `debugPrint` private seeds, X25519/Ed25519 private keys, `SquadKey` secret bytes, or `DmCipher` shared secrets.
- **Overhead & MTU Limits:** `DmCipher.maxPlaintext` is `103` bytes (`MeshPacket.maxPayload` 155 minus 52 bytes for `recipientTag` + ephemeral X25519 pubkey + AES-GCM MAC). Enforce UTF-8 byte truncation (`WireCodec.encodeUtf8Bounded`) before calling `seal()`.
- **Vector Compatibility:** Any change to key derivation, HKDF labels (`crowdhops-dm-v1`, `crowdhops-dm-tag-v1`), AAD construction, or QR encoding must pass `app/test/crypto_test.dart`, `app/test/crypto_vectors_test.dart`, and `app/test/key_vault_test.dart`.
- **Fresh Keys on Rename:** `KeyVault` persists contacts/group keys in `FlutterSecureStorage` (Keychain/Keystore); profile renames wipe stored keys and rotate identity.
