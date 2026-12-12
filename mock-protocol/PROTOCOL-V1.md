# Protocol mesh offline v1 · specificație

Stare: prototip executabil, 2026-12-12. Implementarea de referință este Node (`lab/src/`). Există un port Dart byte-compatibil (`lab/dart/mesh_core/`), folosit de aplicația Flutter unică pentru iOS și Android (`lab/flutter_app/`). Verificatoarele de compatibilitate sunt Java (JCA, calea Android) și Swift (CryptoKit, calea iOS), în `lab/interop/`.
Protocolul este independent de Ditto, nu urmărește compatibilitatea binară cu Ditto și nu folosește cod din SDK. Criptografia folosește doar primitive consacrate: Ed25519, X25519, HKDF-SHA256, HMAC-SHA256 și AES-256-GCM. **Înainte de utilizare reală, construcția trebuie revizuită de un criptograf.**

## 1. Idei de bază

- **Clusterul radio nu este grupul autorizat.** Un cluster înseamnă vecini radio temporari. Grupul înseamnă cheie de epocă și roster semnat de admin. Un releu poate stoca și transporta plicuri, dar nu le poate citi.
- **Evenimente imuabile, ID aleator de 128 biți.** Deduplicarea, reluarea și rezumatul se fac pe ID. Nu folosim numere de secvență, deci golurile nu contează.
- **Pozițiile sunt înlocuibile.** Fiecare membru are un singur slot pe zi, iar seq-ul cel mai mare câștigă la fiecare hop. P1 netransmis este înlocuit de P2 chiar pe telefonul expeditorului.
- **Fără coordonator.** Fiecare nod își decide local rolul: membru, rezervă sau releu. Partițiile pot avea relee concurente.
- **Nucleul este separat de transport.** Interfața are 5 apeluri: `linkUp`, `receive`, `pull(budget)`, `linkDown`, `tick`. Există transporturi pentru simulator și TCP/LAN. BLE este pasul următor, pe aceeași interfață.

## 2. Diagrama A–B–C ↔ D–E–F

```
 cluster radio 1                         cluster radio 2
 ┌───────────────┐                       ┌───────────────┐
 │ A* ── B(rez)  │                       │ D(rel) ── E   │
 │  \    /       │     C se mută         │   \      /    │
 │   C(rel) ─────┼──────────────────────▶│ C ── D   F*   │
 └───────────────┘   (stochează-cară-    └───────────────┘
 * = membri G1 (A, F): singurii care decriptează M/P2
 B, C, D, E = G2: fără cheia G1, cară plicuri cifrate

 1. A offline: M, P1, P2 → jurnal (fsync); P2 înlocuiește P1 local; restart A
 2. A↔B, A↔C: HELLO → SUMMARY(Bloom) → DATA(M, P2) → ACK custodie
 3. C pleacă; C↔D: SUMMARY → DATA → (cădere) → B↔D: REQ have_mask → doar fragmentele lipsă
 4. D → F (tag G1 în interesul lui F): push direct → F verifică (GCM+Ed25519) → afișează M o dată, P2
 5. F → RCPT(M) semnat → drumul invers prin D/C → A: „confirmat de F”
```
Execuția acestei diagrame este `lab/scenarios/bridge.js` (93 de verificări), oglindit în `lab/dart/mesh_core/test/bridge_test.dart`.

## 3. Format binar (toți întregii big-endian)

### 3.1 Plic (imuabil, autentificat end-to-end)

| Câmp | Octeți | Validare |
|---|---|---|
| ver | 1 | = 1 |
| type | 1 | 1 MSG · 2 POS · 3 SOS · 4 SOS_CANCEL · 5 RCPT · 6 KEYROT |
| flags | 1 | bit0 REPLACEABLE (obligatoriu pentru POS); ceilalți biți = 0 |
| id | 16 | aleator (CSPRNG) |
| gtag | 8 | `HMAC(K_epoch, "CHv1 tag"‖u32 zi)[0:8]`, zi = ⌊created/86400⌋ |
| created | 4 | secunde Unix (ceasul expeditorului) |
| ttlMin | 2 | 1…10080 |
| slot, seq | 8 + 4 | doar dacă REPLACEABLE: `HMAC(K_epoch,"CHv1 slot"‖memberId‖u32 zi)[0:8]` |
| ctLen | 2 | 16…1984 |
| ct | ctLen | AES-256-GCM(cheie = `HKDF(K_epoch, salt=id, "CHv1 evt")`, nonce = 0¹², AAD = toți octeții de mai sus) ‖ tag 16 |

Text clar = `senderId(8) ‖ sig(64) ‖ corp`, iar `sig = Ed25519(sk, "CHv1 sig" ‖ antet ‖ senderId ‖ corp)` și `memberId = SHA-256("CHv1 member" ‖ pk)[0:8]`.
Corpuri: MSG UTF-8 (≤280 caractere, ≤1024 B) · POS `lat i32 ‖ lon i32 (1e-7°) ‖ acc u16` · SOS `cod u8` · SOS_CANCEL `id 16` · RCPT `n u8 ‖ id×n` · KEYROT §6.3.
Cheia este unică per eveniment, deci nonce-ul fix nu se repetă niciodată sub aceeași cheie, nici după restart. Nu există contor de persistat.
Cost: antet 35 B (+12 POS), iar suprasarcina criptografică este de 88 B. Un MSG de 30 B ocupă 153 B, adică 2 fragmente.

### 3.2 Cadre de legătură (hop-cu-hop, neautentificate end-to-end)

Antet comun: `ver u8 = 1 ‖ tip u8`.

| Tip | Rol | Corp |
|---|---|---|
| 0x01 HELLO | descoperire, capabilități, heartbeat 15 s | verMin, verMax u8 · caps u16 · eph 8 (ID temporar, rotit la 15 min fără sesiuni) · mtu u16 · kbps u16 · baterie u8 (255 = necunoscut) · stocare liberă % u8 · încărcare u8 · contacte recente u8 · stabilitate s u16 · rol u8 |
| 0x02 SUMMARY | rezumat / verificare | flags u8 (1 = interes total, 2 = Bloom, 4 = CHECK) · nTags u8 · tag×8 · held u32 · [CHECK: cutoff u32] · k u8 · bloomLen u16 · bloom · nBuckets u8 (0 sau 16) · (count u16 ‖ fp 8)× |
| 0x03 REQ | cerere / reluare | n u8 · (id 16 ‖ have u16 = mască fragmente deja primite)× |
| 0x04 DATA | fragment | id 16 · idx u8 · cnt u8 · hops u8 · total u16 · chunk (exact 128 B, ultimul rest) |
| 0x05 ACK | custodie durabilă (după fsync) | kind u8 · n u8 · id×16 |
| 0x06 CANCEL | anulare | motiv u8 (1 am deja · 2 refuzat · 3 înlocuit · 4 expirat · 5 fără spațiu) · n u8 · id× |
| 0x07 IDSREQ | listă exactă pe bucket-uri | mască u16 |
| 0x08 IDS | listă exactă | bucket u8 · last u8 · n u8 · id× |
| 0x09 INV | anunț de eveniment nou | n u8 · (id 16 ‖ gtag 8 ‖ tip u8)× |
| 0x0F SEG | segmentare când cadrul > MTU | seq u16 · idx u8 · cnt u8 (≤64) · octeți |

Validarea este strictă: trunchierea, octeții în plus, o versiune sau un tip necunoscut, ori fragmente incoerente (`cnt ≠ ⌈total/128⌉`, lungime greșită) produc `CodecError`. Cadrul este ignorat fără să oprească nodul (fuzz: 20k cadre în codec, 5k în nod). SEG are coadă variabilă, deci trunchierea lui se detectează abia la decodarea cadrului reasamblat.

### 3.3 Exemple hex (sintetice, din `lab/vectors/v1.txt`)

```
HELLO   01 01 01 01 0007 e1e1e1e1e1e1e1e1 00b4 00a0 4d 5a 02 05 012c 01
SUMMARY 01 02 02 01 aa174a5c47c7f8df 00000002 07 0008 40800105020c2830 00
CHECK   01 02 04 00 00000003 6b49d200 00 0008 1111111111111111 00
REQ     01 03 01 abab…ab 0001          (cere fragmentele lipsă; are deja fragmentul 0)
ACK     01 05 01 01 abab…ab
CANCEL  01 06 03 01 abab…ab            (înlocuit)
IDSREQ  01 07 0005                     (bucket-urile 0 și 2)
plic MSG (început) 01 01 00 00112233445566778899aabbccddeeff aa174a5c47c7f8df 6b49d200 0168 008b …
```
Compatibilitate verificată:
- Node ↔ Dart produc plicuri identice octet cu octet.
- Java produce un plic identic, iar Node îl deschide.
- Swift/CryptoKit sigilează cu semnătură randomizată, iar Node deschide plicul.
- Probe TCP Node ↔ Dart rulate în ambele sensuri.

## 4. Stări

**Sesiune (per legătură):**
1. `linkUp` → HELLO. Pentru reasamblările parțiale se trimite REQ cu `have`, apoi SUMMARY cu Bloom.
2. La SUMMARY, nodul trimite evenimentele pe care peer-ul le vrea (interes) și pe care Bloom-ul nu le conține, în ordinea priorității.
3. Un eveniment nou pe o legătură activă pleacă direct ca DATA dacă peer-ul este destinatar final (tag în interes) și clasa este ≥ MSG. Altfel pleacă INV, urmat de REQ și DATA.
4. Când coada de date se golește, se trimite CHECK lite: count + XOR pe 8 B peste mulțimea stabilizată (`created < cutoff = now−10 s`, fără poziții).
5. Peer-ul compară mulțimea proprie filtrată identic. La nepotrivire trimite CHECK complet (16 bucket-uri), apoi IDSREQ pentru bucket-urile diferite. IDS dă lista exactă, iar diferențele pleacă prin REQ și push.
6. Reverificarea are loc după orice schimb de date sau la 30 s. Escaladările consecutive sunt limitate la 3.

Rezumatul Bloom poate ascunde un eveniment prin fals pozitiv (~1% la 10 biți/element). Verificarea exactă îl recuperează: testul `node.test.js` forțează un Bloom plin.

**Eveniment (expeditor):**
`salvat` (fsync, înainte de afișarea stării) → `custodie la k relee` (ACK după fsync la releu) → `confirmat de membrul X` (RCPT cifrat și semnat). Starea „livrat” apare numai la ultimul pas. Originea nu șterge evenimentul pe baza unui ACK, ci îl păstrează până la expirare.

**Reasamblare:** fragmentele canonice de 128 B au aceleași limite la orice releu, deci reluarea de la alt releu cere doar biții lipsă. Memoria de reasamblare este limitată la 64 KB, iar cele mai vechi intrări sunt evacuate primele. Reasamblările parțiale nu se persistă peste restart.

**Ingestie:**
1. Evenimentele din viitor (> +120 s) sunt respinse.
2. Evenimentele expirate sunt respinse.
3. Nodul verifică interesul și rata per peer (240/min).
4. Pentru grupurile proprii, nodul verifică **înainte** de stocare: o copie modificată de un releu nu lasă tombstone, iar copia autentică rămâne acceptabilă.
5. La stocare se aplică regula slot/seq, cotele și tombstone-ul.
6. ACK, livrare locală, apoi INV/push către ceilalți vecini.

## 5. Politica de cluster

- **Scor:** 0,35·stabilitate (mediana duratei legăturilor/300 s) + 0,25·baterie + 0,2·capacitate (spațiu liber × (1 − încărcare)) + 0,2·contacte recente (10 min).
- **Baterie:** sub 30% nodul nu este eligibil, iar sub 45% scorul se înjumătățește.
- **Alegerea:** în vederea locală (eu + vecini cu HELLO), primul devine releu și al doilea rezervă. Departajarea folosește `eph`, deci este deterministă.
- **Histerezis:** rolul se păstrează minimum 60 s. Un releu existent este înlocuit doar de un candidat cu scor mai mare cu peste 15%.
- **Efect:** releul și rezerva au „interes total”, deci acceptă și cară plicuri străine, cu limitele `hops ≤ 8` și `≤ 4` relee-copii. Membrii acceptă doar tagurile grupurilor proprii.
- **Varianta fără lider (`sync`):** toți cară tot. Retransmiterea simplă (`flood`) este linia de bază: fără rezumate, retrimite tot la fiecare contact.
- **Ce rămâne la latitudinea transportului:** alegerea vecinilor fizici și numărul de conexiuni. Protocolul controlează ce se stochează, ce se cere, prioritatea, TTL-ul, hop-urile și copiile.

## 6. Limite, priorități, securitate

### 6.1 Limite

| Parametru | Valoare v1 |
|---|---|
| text | 280 caractere / 1024 B |
| plic | ≤ 2031 B, ≤ 16 fragmente × 128 B |
| MTU negociat | min(propriu, peer) ≥ 64; DATA = 151 B; legături mai mici → SEG |
| TTL implicit | MSG 6 h · POS 30 min · SOS 2 h · RCPT 1 h · KEYROT 24 h |
| stocare | 4 MB implicit (2 MB în simulare); cotă de 50% per tag străin; evenimentele proprii nu sunt evacuate |
| reasamblare | 64 KB |
| rată per peer | 240 evenimente noi/min |
| hops / copii | 8 / 4 relee |

### 6.2 Priorități

Clasele sunt SOS/anulare (5), KEYROT (4), MSG (3), RCPT (2) și POS (1). Programarea folosește Deficit Round Robin cu ponderile 8/4/4/2/2. Poziția în rundă se păstrează între apeluri `pull`. Fără acest lucru, pozițiile erau înfometate (bug găsit de test). Evacuarea la spațiu plin începe cu cea mai mică prioritate și cu cel mai vechi eveniment.

### 6.3 Chei, asociere, revocare

- **Asocierea offline.** Adminul afișează un QR de invitație: `gid ‖ epocă ‖ K_epoch ‖ start ‖ pk_admin ‖ roster(memberId, pk_sign, pk_dh)`, semnat Ed25519 de admin. QR-ul este secret și se arată doar față în față. Membrul nou își arată QR-ul cu cheile publice. Adminul îl adaugă și emite un roster nou (în prototip: invitație nouă).
- **Rotația după revocare.** KEYROT este semnat de admin și cifrat cu epoca veche. Conține lista revocărilor (memberId, momentul) și noua cheie, împachetată per membru rămas: X25519 efemer → HKDF → AES-GCM, după modelul HPKE Base. Revocatul vede că a avut loc o rotație, dar nu primește cheia.
- **Expeditorul.** Identitatea este semnătura Ed25519 a membrului, nu doar cheia de grup. Un membru nu poate semna în numele altuia (`BAD_SIG`). Cine are doar cheia grupului, fără să fie în roster, primește `UNKNOWN_SENDER`.
- **Reluări.** Tombstone-ul per ID rămâne până la expirare. După expirare, evenimentul este respins ca `EXPIRED`.
- **Secretele pe dispozitiv.** Jurnalul conține doar plicuri cifrate. Starea afișată (`msg:` din KV) și cheile de grup sunt însă în clar în stocarea aplicației. **De făcut înainte de utilizare reală:** chei în Keychain/Keystore și criptarea KV-ului cu o cheie de dispozitiv. Prototipul nu face asta.

### 6.4 Model de amenințări

| Amenințare | Protecție | Dovadă (test) | Neverificat / limită |
|---|---|---|---|
| Releul citește M/P | AES-GCM cu cheie de grup | `bridge.js` „nu o poate deschide” + „textul nu apare pe disc” (B, C, D, E) | — |
| Releul modifică un cadru | AAD = antet, tag GCM, semnătură | `crypto.test.js` (fiecare octet), `node.test.js` „releu care modifică” | Un releu poate „otrăvi” ID-ul în **alte relee** (DoS, nu citire). Membrii nu sunt afectați |
| Membru care se dă drept altul | Ed25519 per membru | `BAD_SIG` | — |
| Străin cu cheia scursă | roster semnat | `UNKNOWN_SENDER` | Poate citi până la rotație |
| Membru revocat | KEYROT + `revokedAt` | `crypto.test.js` revocare | Revocarea offline ajunge doar prin contact. Revocatul poate antedata `created`. Mesajele scrise de membri neactualizați cu epoca veche rămân lizibile pentru el (marcate `staleEpoch`) |
| Reluare / dublură | tombstone per ID, dedup în KV | `store.test.js`, `node.test.js` | După expirare, ID-ul poate fi uitat, dar evenimentul e respins ca expirat |
| Poziție veche / ceas decalat | slot + seq, `created ≤ now + 120 s` | `node.test.js` poziții, `store.test.js` | Un ceas expeditor rămas în urmă produce poziții marcate „veche” |
| SOS reactivat | anulare persistentă înaintea alertei | `node.test.js` SOS | — |
| Inundare cu gunoi | rată per peer, cotă per tag, evacuare | `store.test.js` cotă | Releele nu pot autentifica plicurile străine: un atacator cu radio poate consuma spațiu |
| Metadate | tag/slot rotite zilnic, eph rotit | `crypto.test.js` | Releul vede tipul, mărimea, `created`, legabilitatea în aceeași zi, interesul pe taguri (doar membrii în modul cluster) și ID-ul efemer |
| Cadru malformat | validare strictă | fuzz codec 20k, nod 5k | — |

## 7. Compromisuri

1. **Cluster vs. fără lider.** În cluster, membrii își declară tagurile de interes vecinilor (legabile într-o zi), în schimbul unui trafic mai mic. În modul `sync`, nimeni nu dezvăluie interese, dar fiecare cară tot.
2. **Verificare exactă fără poziții.** Garanția exactă acoperă MSG/SOS/RCPT/KEYROT. Pozițiile sunt best-effort, iar următoarea publicare le înlocuiește.
3. **Push direct către destinatar** pentru MSG/SOS. Latența scade, dar pot apărea fragmente dublate dacă doi vecini trimit simultan; CANCEL le oprește după primul fragment.
4. **Fără persistența reasamblării peste restart.** Codul rămâne mai simplu, iar după restart reluarea începe de la zero.
5. **Ceasul expeditorului** stabilește `created`, TTL-ul și ordinea. Afișarea ordonează după `created` și ID, deterministic. Un ceas greșit poate reordona conversația, la fel ca în demo, dar nu poate înlocui o poziție mai nouă cu una veche (seq).
6. **Port Dart asincron.** Ed25519 din `package:cryptography` este asincron. Lanțul serial per nod păstrează ordinea. Confirmările din Dart se trimit la `tick`, nu imediat la 32.
