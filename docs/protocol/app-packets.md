# Pachetele aplicației CrowdHops · specificație v1

Documentul definește octeții pe care aplicația îi produce și îi înțelege: beaconul public, pachetul de mesaj, criptarea și codurile QR. Octeții sunt aceiași pe Android și pe iOS și nu depind de ce îi transportă. Transportul este descris în [Protocolul mesh v1](mesh-v1.md).

Toți întregii sunt big-endian. Implementarea de referință este în `app/lib/backend/protocol/wire_codec.dart` și `app/lib/crypto/`. Vectorii de test comuni sunt în `app/test/vectors/crypto.json`.

## 1. Două feluri de date

| Fel | Mărime | Cine îl poate citi | Conținut |
|---|---|---|---|
| **Beacon** (`BeaconFrame`) | 18 octeți | Oricine | Stare publică: identificator care se schimbă la 15 minute, baterie aproximativă, zonă, număr de vecini. Fără coordonate. |
| **Pachet** (`MeshPacket`) | cel mult 180 de octeți nesemnat, 280 semnat | Depinde de tip | Mesaje criptate, poziții criptate, SOS și alerte semnate. |

## 2. Poziția în patru octeți (`GeoDelta4`)

Poziția este exprimată față de un punct de referință `(lat0, lon0)` al zonei festivalului:

- `dx = clamp(round((lon − lon0) × 111 320 × cos(lat0)), −32767, 32767)`, `Int16`, metri spre est
- `dy = clamp(round((lat − lat0) × 110 574), −32767, 32767)`, `Int16`, metri spre nord
- Valoarea `0x8000` (−32768) în `dx` sau `dy` înseamnă **necunoscut sau ascuns**.

Acoperirea este de ±32,7 km în jurul punctului de referință, cu rezoluție de un metru. Punctele de referință sunt definite în `app/lib/domain/geo.dart`.

## 3. Beaconul (18 octeți)

| Offset | Mărime | Câmp | Codare |
|---|---|---|---|
| 0 | 1 | `versionAndFlags` | Biții 7–5: versiunea (1). Bit 4: SOS activ. Bit 3: telefon pierdut. Bit 2: poate fi releu. Bit 1: semnal luminos activ. Bit 0: la încărcat. |
| 1 | 1 | `batteryAndZone` | Biții 7–5: treapta de baterie (0–7, pași de 12,5%). Biții 4–0: zona (0–31). |
| 2 | 4 | `ephemeralNodeId` | `HMAC-SHA256(sămânța identității, "ch-ephem" ‖ uint64(unixSec / 900))[0..4]` |
| 6 | 4 | `geoDelta` | **Întotdeauna `0x8000, 0x8000`.** Beaconul este public, deci nu poartă coordonate. Receptorii ignoră orice valoare găsită aici. |
| 10 | 1 | `neighborCount` | Numărul de telefoane din apropiere, cel mult 255. |
| 11 | 1 | `flashColorHue` | Nuanța semnalului luminos, 0–255. |
| 12 | 6 | `squadTag` | `HMAC-SHA256(cheia grupului, ephemeralNodeId)[0..6]` |

Identificatorul efemer se schimbă la fiecare 15 minute, deci un beacon nu poate fi folosit pentru a urmări un telefon pe termen lung.

## 4. Pachetul

### 4.1 Antet

| Offset | Mărime | Câmp | Codare |
|---|---|---|---|
| 0 | 1 | `version` | `0x01` |
| 1 | 1 | `typeAndPriority` | Biții 7–4: tipul. Biții 3–0: prioritatea. |
| 2 | 1 | `ttl` | Salturi rămase. Modificat de relee. |
| 3 | 1 | `hopCount` | Salturi parcurse. Modificat de relee. |
| 4 | 8 | `msgId` | Identificator aleator al mesajului. |
| 12 | 4 | `senderKeyId` | Primii 4 octeți din `SHA-256(cheia publică de semnare)`. |
| 16 | 4 | `timestampSec` | Secunde Unix. |
| 20 | 4 | `geoHint` | `dx`, `dy`. Ascuns (`0x8000`) la toate tipurile, cu excepția SOS. |
| 24 | 1 | `payloadLen` | Cel mult 155 (nesemnat) sau 191 (semnat). |
| 25 | N | `payload` | Corpul. |
| 25+N | 0 sau 64 | `signature` | Semnătură Ed25519, la tipurile semnate. |

### 4.2 Tipuri și priorități

| Tip | Cod | Prioritate | Semnat | Criptat | Rol |
|---|---|---|---|---|---|
| `SOS` | 0 | P0 critic | Da | Nu | Alertă de urgență, cu poziție și fișă medicală. |
| `OfficialAlert` | 1 | P1 ridicat | Da, cheia organizatorului | Nu | Anunț al organizatorului. |
| `SquadChat` | 2 | P2 normal | Nu | Da, cheia grupului | Mesaj de grup. |
| `SquadLocation` | 3 | P2 normal | Nu | Da, cheia grupului | Poziție. |
| `ZonePulse` | 4 | P3 fundal | Nu | Nu | Vot anonim despre o zonă. |
| `LostPhone` | 5 | P3 fundal | Da | Nu | Raport de telefon pierdut. |
| `DirectMessage` | 6 | P2 normal | Nu (autentificat prin ECDH) | Da, cheia destinatarului | Mesaj privat sau poziție pentru un singur prieten. |
| `FriendHandshake` | 7 | P1 ridicat | Nu | Nu | Cerere de prietenie după o scanare. |
| `Unfriend` | 8 | P1 ridicat | Da | Nu | Anunț de deconectare. |
| `GroupLeave` | 9 | P1 ridicat | Da | Nu | Ieșire dintr-un grup. |
| `GroupDelete` | 10 | P1 ridicat | Da | Nu | Ștergerea unui grup de către administrator. |

Coada de trimitere este golită strict în ordinea P0, P1, P2, P3.

### 4.3 Semnătura și releele

Releele scad `ttl` și cresc `hopCount`. Pentru ca semnătura să rămână validă, ea se calculează peste octeții `[0, 25 + payloadLen)` **cu offseturile 2 și 3 puse pe zero**.

| Tip | Cu ce cheie se verifică |
|---|---|
| `OfficialAlert` | Cheia publică a organizatorului, fixată în aplicație (`kOrganizerPublicKeyHex`). Sămânța privată nu este în repository. |
| `SOS`, `GroupLeave`, `GroupDelete` | Cheia publică din pachet, după ce se verifică `SHA-256(cheie)[0..4] == senderKeyId`. Orice telefon poate verifica și retransmite. |
| `Unfriend` | Cheia publică a prietenului, cunoscută din codul QR. |

Un falsificator nu poate pune propria cheie în pachet și păstra `senderKeyId`-ul altcuiva.

### 4.4 Criptarea de grup (`SquadChat`, `SquadLocation`)

- Cheie: `squadEncKey = HKDF-SHA256(ikm: cheia rădăcină a grupului, info: "crowdhops-squad-v1")`, 32 de octeți.
- Algoritm: AES-256-GCM, nonce aleator de 12 octeți la fiecare pachet.
- Date autentificate (AAD): octeții `[0..1] ‖ [4..24)` din antet. Tipul, identificatorul, expeditorul, momentul și `geoHint` nu pot fi modificate fără ca decriptarea să eșueze.
- Corp: `nonce (12) ‖ text cifrat ‖ etichetă GCM (16)`.

Text clar, înainte de criptare:

| Conținut | Structură |
|---|---|
| Mesaj, propunere de întâlnire, stare | `lungime id (1) ‖ id conversație ‖ subtip (1) ‖ text UTF-8`. Subtip: 0 mesaj, 1 întâlnire, 2 stare. |
| Poziție | `0x00 ‖ 0x03 ‖ dx (2) ‖ dy (2) ‖ baterie % (1) ‖ indicatori (1)`. Bitul 0 al indicatorilor: are nevoie de ajutor. |

### 4.5 Mesajul direct (`DirectMessage`)

Doar destinatarul poate decripta. Fiecare utilizator are o cheie X25519 pe termen lung, schimbată prin codul QR: `S` a expeditorului, `R` a destinatarului.

- Corp: `recipientTag (4) ‖ ephPub (32) ‖ text cifrat ‖ etichetă GCM (16)`. Rămân cel mult 103 octeți de text clar.
- `pairKey = HKDF-SHA256(ikm: X25519(S, R), info: "crowdhops-dm-tag-v1")`, iar `recipientTag = HMAC-SHA256(pairKey, msgId)[0..4]`. Doar cei doi prieteni îl pot calcula, deci releele nu văd cui îi este adresat mesajul.
- Pentru fiecare mesaj se generează o cheie efemeră `e`. `cheie (32) ‖ nonce (12) = HKDF-SHA256(ikm: X25519(e, R) ‖ X25519(S, R), salt: ephPub ‖ S_pub ‖ R_pub, info: "crowdhops-dm-v1")`.
- AAD: octeții imuabili ai antetului, urmați de `recipientTag ‖ ephPub`.
- `senderKeyId = SHA-256(ephPub)[0..4]`. Se schimbă la fiecare mesaj și ascunde expeditorul de relee.
- La primire: se elimină dublurile după `msgId`, apoi se compară `recipientTag` cu fiecare contact. La potrivire se decriptează; altfel pachetul este doar dus mai departe.

Textul clar al unui mesaj direct poate fi: text simplu, o propunere de întâlnire (`0x00 0x01 ‖ text`) sau o poziție (aceeași structură ca la §4.4).

### 4.6 Poziția nu apare niciodată în clar

- Beaconul și antetul oricărui pachet poartă `0x8000, 0x8000`.
- Poziția pleacă în două feluri, ambele criptate: o copie `SquadLocation` cu cheia grupului și câte o copie `DirectMessage` pentru fiecare prieten adăugat prin QR.
- Receptorul identifică expeditorul după o cheie autentificată de criptare, niciodată după vecinul care i-a dat pachetul. Un prieten care retransmite poziția altcuiva nu se mișcă pe hartă.
- Singura excepție este `SOS` (§4.7).

### 4.7 SOS

- `geoHint` conține poziția expeditorului, în clar, intenționat.
- Corp: `cheia publică Ed25519 (32) ‖ "nume|grupă|alergii|notă"` (cel mult 59 de octeți de text) sau, cu o descriere scrisă de expeditor, `"nume|grupă|alergii|notă|descriere"`. Descrierea are cel mult 70 de caractere; celelalte câmpuri sunt scurtate ca ea să încapă întotdeauna.
- TTL 12, prioritate P0.

### 4.8 Alte corpuri

| Tip | Corp |
|---|---|
| `OfficialAlert` | `subtip (1) ‖ text UTF-8`. Subtip: 0 urgență, 1 obiect găsit. |
| `ZonePulse` | `zonă (1) ‖ vot (1) ‖ număr de vecini (1)` |
| `LostPhone` | `pierdut (1) ‖ keyId țintă (4) ‖ dx (2) ‖ dy (2)` |
| `FriendHandshake` | `keyId țintă (4) ‖ cheia X25519 (32) ‖ cheia Ed25519 (32) ‖ lungime nume (1) ‖ nume (≤ 40)` |
| `Unfriend` | `keyId țintă (4)`. `0x00000000` înseamnă toți prietenii. |
| `GroupLeave`, `GroupDelete` | `cheia publică (32) ‖ lungime id (1) ‖ id conversație (≤ 40)` |

## 5. Rutare și protecție la inundare

Regulile sunt implementate de `MeshRouter` (`app/lib/backend/routing/mesh_router.dart`).

1. **Ordine strictă pe priorități.** P0 pleacă înaintea oricărui alt pachet.
2. **Dubluri.** Ultimii 4096 de identificatori sunt ținuți minte. Un pachet deja văzut este aruncat.
3. **Limită de rată pe expeditor.** Fiecare `senderKeyId` are un buget de pachete. Aplicația pornește cu 120 de pachete în rafală și 20 pe secundă, suficient pentru o poziție pe secundă către 15 prieteni, plus mesaje. Alertele verificate ale organizatorului nu sunt limitate.
4. **Releu în funcție de baterie.** Telefonul retransmite la peste 45% sau la încărcat, se oprește sub 30% și intră în modul „ultima suflare” sub 15%. SOS și alertele oficiale sunt retransmise oricum, până la 5%.
5. **Semnătură invalidă.** Un pachet semnat care nu trece verificarea este aruncat și nu este retransmis.

Pe transportul mesh v1, stocarea și retransmiterea între telefoane sunt făcute de nucleul protocolului. Regulile de mai sus decid ce acceptă aplicația și ce trimite ea însăși.

## 6. Codurile QR

### 6.1 Codul de prieten

```
crowdhops://friend?v=1&n=<nume>&x=<cheia X25519>&s=<cheia Ed25519>
```

- Cheile sunt în base64url, fără completare (43 de caractere fiecare). Numele are cel mult 40 de caractere.
- **Nu conține niciun secret.**
- Identificatorul contactului: `c-` urmat de `SHA-256(cheia Ed25519)[0..4]` în hex.
- **Codul de siguranță:** `SHA-256("crowdhops-safety-v1" ‖ min(K_a, K_b) ‖ max(K_a, K_b))`, unde `K = cheia X25519 ‖ cheia Ed25519`. Primii 4 octeți, citiți ca întreg și reduși modulo 10⁸, se afișează ca `dddd dddd`. Ambele telefoane arată același cod; dacă diferă, o cheie a fost înlocuită pe drum.

### 6.2 Invitația în grup

```
crowdhops://join?v=1&name=<grup>&k=<cheia rădăcină>[&id=<id conversație>][&by=<keyId>][&adm=<keyId>]
```

- `k` este cheia de 32 de octeți a grupului, în base64url.
- `id` este identificatorul conversației la cel care invită. Identificatorul călătorește în fiecare mesaj criptat, deci ambele telefoane trebuie să îl folosească pe același.
- `by` și `adm` sunt identificatorii celui care invită și ai administratorului.
- **Codul conține secretul grupului.** Cine îl scanează sau îl fotografiază poate citi mesajele și pozițiile grupului. Se arată doar față în față.
- Ieșirea dintr-un grup nu revocă cheia.

## 7. Vectori de test

`app/test/vectors/crypto.json` conține intrări fixe și octeții exacți pe care orice implementare trebuie să îi producă: identități, codul de prieten și codul de siguranță, invitația în grup, un mesaj direct, un mesaj de grup, o poziție și un SOS semnat.

Verificarea este în `app/test/crypto_vectors_test.dart`. După o schimbare intenționată de format, fișierul se regenerează cu:

```bash
cd app
CROWDHOPS_WRITE_VECTORS=1 flutter test test/crypto_vectors_test.dart
```

Cheile efemere și nonce-urile fixe există doar pentru acești vectori. Mesajele reale folosesc întotdeauna valori aleatorii noi.
