# Contractul de date

**Se îngheață sâmbătă la 12:00.** Toți scriu cod după acest document. Orice schimbare trece prin PR, cu acordul lui L1 și M1, și se anunță echipei.

## Reguli generale

- **Toate telefoanele se abonează la toate colecțiile** (`SELECT * FROM <colecție>`). Un telefon retransmite doar datele la care e abonat el însuși.
- **Orice date despre oameni sunt criptate** înainte să ajungă în Ditto. Străinii le transmit, dar nu le pot citi.
- Aplicația ignoră, fără eroare, ce nu poate decripta sau verifica.
- Timpul (`ts`) este în milisecunde Unix. Ignorăm valorile cu peste 2 minute în viitor.

## Colecțiile

| Colecție | Conținut | `_id` | Protecție | Etapă |
|---|---|---|---|---|
| `positions` | Ultima poziție; un document per persoană, suprascris | UUID aleatoriu al membrului | Criptat | MVP |
| `uwb` | Token pentru găsirea precisă | `pairId` (mai jos) | Criptat | Extins |
| `messages` | Chat de grup; un document per mesaj | UUID nou | Criptat | Extins |
| `plans` | Planul grupului și punctul de întâlnire | `groupTag` | Criptat | Extins |
| `packs` | Pachetul de festival | ID-ul festivalului | Semnat, public | Extins |
| `announcements` | Anunțurile organizatorului | UUID nou | Semnat, public | Dacă e timp |

## Documentele criptate

```json
{ "_id": "<id>", "v": 1, "g": "<groupTag>", "blob": "<base64>" }
```

`g` apare **doar** în `messages` și `plans`.

| Element | Definiție |
|---|---|
| Cheia grupului | 32 de bytes aleatorii, din codul QR |
| Algoritm | AES-256-GCM, cu nonce nou de 12 bytes la fiecare scriere |
| `blob` | base64(nonce ‖ text criptat ‖ tag de 16 bytes) |
| Date autentificate (AAD) | Textul UTF-8 `<colecție>:<_id>` |
| `groupTag` | Primii 16 bytes din HMAC-SHA256(cheie, `"group"`), în hex |
| `pairId` | Primii 16 bytes din HMAC-SHA256(cheie, `"uwb:<de la>:<către>"`), în hex |

**Limită cunoscută:** `groupTag` e constant, deci un străin poate vedea că două mesaje aparțin aceluiași grup, dar nu ce scrie în ele.

### Conținutul, înainte de criptare

**`positions`**, la ~30 s (5 s în demo):
```json
{ "name": "Ana", "lat": 44.4268, "lon": 26.1025, "acc": 8,
  "ts": 1797066000000, "bat": 64, "flag": "ok", "sim": false }
```
- `acc`: precizia în metri. `flag`: `ok` sau `help`. `sim`: `true` pentru o poziție simulată, marcată pe ecran.
- Păstrăm doar poziția cu cel mai mare `ts`.
- După 30 de minute prietenul apare „pierdut”, dar ultima lui poziție rămâne pe hartă, ștearsă.

**`messages`**, maximum 280 de caractere:
```json
{ "from": "<UUID membru>", "name": "Ana", "kind": "text",
  "text": "Vin acum", "ts": 1797066000000 }
```
- `kind`: `text` sau `quick` (răspuns rapid).
- Livrarea nu e garantată. Interfața nu afișează „livrat”.

**`plans`**
```json
{ "ts": 1797066000000,
  "items": [{ "artist": "...", "stage": "main", "start": 1797098400000, "end": 1797102000000 }],
  "meet": { "label": "Ne vedem aici", "x": 0.42, "y": 0.61 } }
```

**`uwb`**
```json
{ "token": "<base64>", "ts": 1797066000000 }
```

## Documentele semnate

```json
{ "_id": "<id>", "v": 1, "payload": "<text JSON>", "sig": "<base64>" }
```

- `sig` = semnătură Ed25519 peste bytes UTF-8 ai textului `<colecție>:<_id>:<payload>`. Verificăm textul exact primit, **înainte** să îl interpretăm.
- Cheia publică a organizatorului e inclusă în aplicație. Cheia privată stă doar la L2, în afara git-ului.

**`announcements`**: `{ "text": "...", "ts": 0, "exp": 0 }`

**`packs`**:
```json
{ "name": "Festival Demo", "mapImage": "demo-map",
  "calibration": [{ "x": 0.1, "y": 0.2, "lat": 44.1, "lon": 28.6 }],
  "stages": [{ "id": "main", "name": "Scena Mare", "x": 0.5, "y": 0.3 }],
  "schedule": [{ "artist": "...", "stage": "main", "start": 0, "end": 0 }] }
```
- `x` și `y` sunt între 0 și 1, măsurate din colțul stânga sus al imaginii.
- `calibration` are **exact 3 puncte necoliniare**, verificate manual. Nu le luăm direct de la AI.
- Pentru demo, imaginea hărții e inclusă în aplicație.

## Codul QR

```
crowdhops://join?v=1&name=<grup, URL-encoded>&k=<cheia, base64url fără padding>[&id=<id conversație>]
```

Codul conține cheia grupului: cine îl fotografiază poate citi datele grupului.

`id` este opțional: ID-ul conversației celui care invită (`group:...`), ca ambele telefoane să pună mesajele grupului în aceeași conversație. Codurile fără `id` funcționează în continuare.

## Interfața dintre mesh și aplicație

Interfața nu apelează Ditto direct, ca să îl putem înlocui.

```swift
struct Envelope: Codable, Sendable {
    var id: String
    var v: Int
    var g: String?
    var blob: String?
    var payload: String?
    var sig: String?
}

protocol Transport: Sendable {
    func start() async throws
    func publish(_ doc: Envelope, to collection: String) async throws
    func updates(in collection: String) -> AsyncStream<[Envelope]>
}
```

În Ditto, câmpul `id` se salvează ca `_id`.

## Exemple comune de test

L1 creează `docs/vectors/crypto.json`: cheie, nonce, AAD, text și rezultatul așteptat. Testele Swift și cele Node citesc **același fișier**. Așa știm că telefoanele și simularea se înțeleg.
