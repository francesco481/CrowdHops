# Shared crypto test vectors

`crypto.json` holds fixed inputs and the exact bytes CrowdHops must produce from them. Any implementation (the Flutter app, the Node simulation in `sim/`, a future native client) should load this file in its tests and reproduce every value. If they match, phones and the simulation can read each other's packets.

Byte strings are lowercase hex. The formats are described in `spec/PROTOCOL.md`.

| Entry | What to check |
|---|---|
| `identities` | X25519 / Ed25519 public keys and the 4-byte key id from the two 32-byte seeds |
| `friendQrCode`, `safetyCode` | The friend QR string and the 8-digit safety code |
| `groupInvite` | The invite QR string, `groupTag` and the derived squad encryption key |
| `directMessage` | The DM packet Alice seals for Bob (fixed ephemeral key), and that Bob can open it |
| `squadChat`, `position` | Squad AES-256-GCM packets with a fixed nonce, as sent on the real network |
| `sos` | The signed SOS packet carrying its signer's public key |

The Flutter check is `app/test/crypto_vectors_test.dart`. After an intentional format change, regenerate the file with:

```
cd app
CROWDHOPS_WRITE_VECTORS=1 flutter test test/crypto_vectors_test.dart
```

The fixed ephemeral key and nonces exist only for these vectors. Real messages always use fresh random values.
