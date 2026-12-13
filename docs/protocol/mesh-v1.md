# Protocolul mesh v1 · specificație

Protocolul mesh v1 este transportul CrowdHops: duce octeți din telefon în telefon, fără internet și fără coordonator, și îi păstrează până când ajung la destinație. Este protocolul nostru, scris de la zero. Folosește doar primitive criptografice consacrate: Ed25519, X25519, HKDF-SHA256, HMAC-SHA256 și AES-256-GCM.

| Ce | Unde |
|---|---|
| Nucleul folosit de aplicație (Dart) | `packages/mesh_core/` |
| Implementarea de referință (Node), simulatorul, vectorii | `tools/protocol-lab/` |
| Verificatoare de compatibilitate Java și Swift | `tools/protocol-lab/interop/` |
| Legăturile Bluetooth LE | `app/android/.../MeshV1Ble.kt`, `app/ios/Runner/AppDelegate.swift`, `app/lib/backend/transport/mesh_v1_ble.dart` |
| Legătura cu aplicația | `app/lib/backend/transport/mesh_v1_transport.dart` |

Ce transportă protocolul pentru aplicație este descris în [Pachetele aplicației](app-packets.md). **Înainte de o utilizare reală, construcția criptografică trebuie revizuită de un specialist.**

## 1. Idei de bază

- **Clusterul radio nu este grupul autorizat.** Un cluster înseamnă vecini radio temporari. Grupul înseamnă cheie de epocă și listă de membri semnată de administrator. Un releu poate stoca și transporta plicuri, dar nu le poate citi.
- **Evenimente imuabile, cu identificator aleator de 128 de biți.** Eliminarea dublurilor, reluarea și rezumatul se fac pe identificator. Nu există numere de secvență, deci golurile nu contează.
- **Starea este înlocuibilă.** Fiecare membru are un singur slot pe zi pentru fiecare fel de stare, iar numărul de ordine cel mai mare câștigă la fiecare salt. O stare netrimisă este înlocuită de cea nouă chiar pe telefonul expeditorului.
- **Fără coordonator.** Fiecare nod își decide local rolul: membru, rezervă sau releu. Partițiile pot avea relee concurente.
- **Nucleul este separat de transport.** Interfața are cinci apeluri: `linkUp`, `receive`, `pull(buget)`, `linkDown`, `tick`. Aceeași interfață este folosită de simulator, de proba TCP și de Bluetooth LE.

## 2. Un exemplu: A–B–C ↔ D–E–F

```mermaid
flowchart LR
    subgraph C1["Cluster radio 1"]
        A["A (membru G1)"]
        B["B (rezervă)"]
        C["C (releu)"]
        A --- B
        A --- C
        B --- C
    end
    subgraph C2["Cluster radio 2"]
        D["D (releu)"]
        E["E"]
        F["F (membru G1)"]
        D --- E
        D --- F
    end
    C -.->|"C se mută:<br/>stochează, cară, predă"| D
```

A și F sunt singurii membri ai grupului G1. B, C, D și E duc plicurile cifrate fără să le poată deschide.

1. A este singur: scrie un mesaj și două poziții. Totul intră în jurnal; a doua poziție o înlocuiește local pe prima.
2. A întâlnește B și C: `HELLO`, `SUMMARY`, `DATA`, apoi `ACK` de custodie.
3. C pleacă și îl întâlnește pe D. Legătura cade la jumătate; B îl întâlnește pe D și trimite doar fragmentele lipsă.
4. D i le dă lui F. F verifică, afișează mesajul o singură dată și ultima poziție.
5. F trimite o confirmare semnată, care parcurge drumul invers până la A.

Scenariul este executabil: `tools/protocol-lab/scenarios/bridge.js` (93 de verificări), oglindit în `packages/mesh_core/test/bridge_test.dart`.

## 3. Format binar

Toți întregii sunt big-endian.

### 3.1 Plicul (imuabil, autentificat cap la cap)

| Câmp | Octeți | Validare |
|---|---|---|
| `ver` | 1 | = 1 |
| `type` | 1 | 1 MSG · 2 POS · 3 SOS · 4 SOS_CANCEL · 5 RCPT · 6 KEYROT · 7 ROSTER · 8 PRESENCE · 9 APP · 10 APP_STATE |
| `flags` | 1 | Bit 0: înlocuibil (obligatoriu pentru POS, PRESENCE și APP_STATE). Ceilalți biți sunt 0. |
| `id` | 16 | Aleator. |
| `gtag` | 8 | `HMAC(K_epocă, "CHv1 tag" ‖ u32 zi)[0:8]`, unde zi = ⌊created / 86400⌋ |
| `created` | 4 | Secunde Unix, după ceasul expeditorului. |
| `ttlMin` | 2 | 1…10080 |
| `slot`, `seq` | 8 + 4 | Doar la cele înlocuibile: `HMAC(K_epocă, "CHv1 slot" ‖ memberId ‖ u32 zi)[0:8]` |
| `ctLen` | 2 | 16…1984 |
| `ct` | ctLen | AES-256-GCM cu cheia `HKDF(K_epocă, salt = id, "CHv1 evt")`, nonce zero, AAD = toți octeții de mai sus, urmat de eticheta de 16 octeți. |

Text clar: `senderId (8) ‖ sig (64) ‖ corp`, cu `sig = Ed25519(sk, "CHv1 sig" ‖ antet ‖ senderId ‖ corp)` și `memberId = SHA-256("CHv1 member" ‖ pk)[0:8]`. Într-un grup deschis, cheia publică a expeditorului precede corpul, astfel încât oricine are cheia grupului să poată verifica semnătura.

Cheia este unică pentru fiecare eveniment, deci nonce-ul fix nu se repetă niciodată sub aceeași cheie, nici după repornire. Nu există niciun contor de păstrat.

Cost: antet de 35 de octeți (47 la cele înlocuibile) și 88 de octeți de criptografie. Un mesaj de 30 de octeți ocupă 153 de octeți, adică două fragmente.

| Tip | Corp |
|---|---|
| MSG | Text UTF-8, cel mult 280 de caractere și 1024 de octeți. |
| POS | `lat i32 ‖ lon i32` (1e-7°) `‖ acc u16` |
| SOS | `cod u8` |
| SOS_CANCEL | `id (16)` |
| RCPT | `n u8 ‖ id × n` |
| KEYROT | Vezi §6.3. |
| ROSTER | Lista de membri, semnată de administrator. |
| PRESENCE | Numele afișat, cel mult 32 de caractere. |
| APP | Octeți opaci ai aplicației: un pachet imuabil. |
| APP_STATE | Octeți opaci ai aplicației: stare înlocuibilă. |

Tipurile 9 și 10 sunt extensia făcută pentru CrowdHops (§9). Ele există în nucleul Dart; implementarea de referință Node acoperă tipurile 1–8.

### 3.2 Cadre de legătură (de la un salt la altul)

Antet comun: `ver u8 = 1 ‖ tip u8`.

| Tip | Rol | Corp |
|---|---|---|
| `0x01 HELLO` | Descoperire, capabilități, semn de viață la 15 s | Versiuni, capabilități, identificator efemer (8), MTU, debit, baterie, spațiu liber, încărcare, contacte recente, stabilitate, rol. |
| `0x02 SUMMARY` | Rezumat sau verificare | Indicatori (interes total, Bloom, CHECK), etichete de interes, număr de evenimente, filtru Bloom, 16 amprente pe bucket. |
| `0x03 REQ` | Cerere sau reluare | `n ‖ (id 16 ‖ mască de fragmente deja primite u16) × n` |
| `0x04 DATA` | Fragment | `id 16 ‖ idx ‖ cnt ‖ hops ‖ total u16 ‖ bucată` (exact 128 de octeți; ultima, restul) |
| `0x05 ACK` | Custodie durabilă, după scrierea pe disc | `fel ‖ n ‖ id × n` |
| `0x06 CANCEL` | Anulare | Motiv: am deja, refuzat, înlocuit, expirat, fără spațiu. |
| `0x07 IDSREQ` | Cerere de listă exactă pe bucket-uri | Mască `u16` |
| `0x08 IDS` | Listă exactă | `bucket ‖ ultimul ‖ n ‖ id × n` |
| `0x09 INV` | Anunț de eveniment nou | `n ‖ (id 16 ‖ gtag 8 ‖ tip) × n` |
| `0x0F SEG` | Segmentare când cadrul depășește MTU | `seq u16 ‖ idx ‖ cnt (≤ 64) ‖ octeți` |

Validarea este strictă. Un cadru trunchiat, cu octeți în plus, cu versiune sau tip necunoscut, ori cu fragmente incoerente este ignorat fără să oprească nodul. Testele includ 20 000 de cadre aleatorii în codec și 5 000 în nod.

### 3.3 Exemple hex

Din `tools/protocol-lab/vectors/v1.txt` (date sintetice):

```
HELLO   01 01 01 01 0007 e1e1e1e1e1e1e1e1 00b4 00a0 4d 5a 02 05 012c 01
SUMMARY 01 02 02 01 aa174a5c47c7f8df 00000002 07 0008 40800105020c2830 00
REQ     01 03 01 abab…ab 0001          (are deja fragmentul 0, cere restul)
ACK     01 05 01 01 abab…ab
CANCEL  01 06 03 01 abab…ab            (înlocuit)
plic MSG (început) 01 01 00 00112233445566778899aabbccddeeff aa174a5c47c7f8df 6b49d200 0168 008b …
```

Compatibilitate verificată:

- Node și Dart produc plicuri identice octet cu octet.
- Java (calea Android) produce un plic identic, iar Node îl deschide.
- Swift cu CryptoKit (calea iOS) sigilează, iar Node deschide plicul.

## 4. Stări

### 4.1 Sesiunea, pe fiecare legătură

```mermaid
sequenceDiagram
    participant X as Nod X
    participant Y as Nod Y
    X->>Y: HELLO
    Y->>X: HELLO
    X->>Y: SUMMARY (Bloom: ce am)
    Y->>X: SUMMARY (Bloom: ce am)
    X->>Y: DATA … (ce îi lipsește lui Y, în ordinea priorității)
    Y->>X: ACK (după scrierea pe disc)
    X->>Y: CHECK (număr + amprentă pe mulțimea stabilizată)
    alt amprentele diferă
        Y->>X: CHECK complet (16 bucket-uri)
        X->>Y: IDSREQ (bucket-urile diferite)
        Y->>X: IDS (lista exactă)
        X->>Y: REQ / DATA (diferențele)
    end
```

1. La `linkUp` se trimite `HELLO`. Pentru reasamblările începute se trimite `REQ` cu masca fragmentelor deja primite, apoi `SUMMARY`.
2. La `SUMMARY`, nodul trimite evenimentele pe care vecinul le vrea și pe care filtrul lui Bloom nu le conține, în ordinea priorității.
3. Un eveniment nou pe o legătură activă pleacă direct ca `DATA` dacă vecinul este destinatar final și clasa este cel puțin MSG. Altfel pleacă `INV`, urmat de `REQ` și `DATA`.
4. Când coada se golește, se trimite un `CHECK` scurt: numărul și un XOR de 8 octeți peste mulțimea stabilizată (evenimente mai vechi de 10 secunde, fără poziții).
5. La nepotrivire urmează verificarea exactă, pe bucket-uri.
6. Reverificarea are loc după orice schimb de date. Fără schimb de date, ea se repetă la 30 de secunde doar dacă jurnalul s-a schimbat de la ultima egalitate confirmată sau dacă există evenimente mai noi de 15 secunde, care încă pot intra în mulțimea stabilizată. O legătură liniștită, cu jurnale egale, reverifică doar la 120 de secunde.
7. Escaladările consecutive sunt limitate la trei pe o fereastră de 30 de secunde, apoi numărătoarea pornește din nou, astfel încât câteva răspunsuri pierdute nu opresc reconcilierea pentru restul sesiunii.

**Recuperare la pierderea rezumatului inițial.** Fără `SUMMARY`-ul vecinului, un nod nu îi trimite nimic. De aceea, în modurile `sync` și `cluster`, un `REQ` cu `n = 0` (`01 03 00`) cere un `SUMMARY` obișnuit, cu inventarul curent. Prima cerere pleacă după 2 secunde fără rezumat, următoarele după 4, 8, 16 și apoi cel mult 30 de secunde. În coada unei sesiuni există cel mult o cerere goală, iar răspunsul este limitat la unul la 2 secunde. Versiunile mai vechi ignoră lista goală, deci recuperarea are loc doar când ambele capete o cunosc.

**Etichetele de interes la schimbarea zilei.** Etichetele de grup se rotesc zilnic, la miezul nopții UTC. Un nod care își filtrează interesele (membru în modul `cluster`) trimite un `SUMMARY` nou când ziua se schimbă, fără reconectare. Dacă rezumatul vecinului a rămas din ziua precedentă, nodul îl cere cu același `REQ` gol. În primele 120 de secunde ale zilei, un rezumat cu exact aceleași etichete ca ieri nu este socotit reîmprospătat, fiindcă ceasul vecinului poate fi în urmă.

**Repornirea vecinului pe o legătură rămasă deschisă.** Legătura radio poate supraviețui repornirii aplicației de la celălalt capăt. Vecinul repornit are atunci un identificator efemer nou și nicio amintire a sesiunii. Un `HELLO` cu alt identificator efemer decât cel deja primit pe sesiune o repornește: nodul o închide și o deschide din nou, deci trimite imediat `HELLO` și `SUMMARY`, ca pe o legătură nouă. Nu apare niciun cadru nou. Sesiunea nu poartă încredere (conținutul este criptat sau semnat de aplicație), așa că repornirea ei costă doar o resincronizare.

**Legături mute.** Pe telefoane `HELLO` pleacă la 5 secunde (37 de octeți). Stratul de legături Bluetooth închide o legătură pe care nu a sosit nimic timp de 25 de secunde și eliberează adresa, astfel încât cele două telefoane se pot conecta din nou.

**Cadre de control mari.** Un cadru de control mai mare decât MTU-ul legăturii este împărțit în segmente `SEG`, care pot pleca în loturi succesive; ordinea se păstrează, iar datele nu sunt blocate în spatele lui. Un `ACK` conține cel mult atâtea identificatoare câte încap în 64 de segmente, iar filtrul Bloom este limitat la fel. Dintre `HELLO`-urile încă netrimise rămâne doar cel mai nou. Anunțurile `INV` netrimise se țin câte unul pe slot de stare, deci pentru o poziție se anunță doar ultima versiune, și se scot cele expirate sau deja aflate la vecin.

**Falsuri pozitive în filtrul Bloom.** Filtrul poate ascunde un eveniment (aproximativ 1% la 10 biți pe element). Verificarea exactă îl recuperează, dar ea lasă deoparte ultimele 10 secunde. De aceea, la primul `SUMMARY` al unei sesiuni, cel mult opt evenimente urgente mai noi de 10 secunde (SOS, anularea lui și pachetele aplicației) sunt anunțate prin `INV` chiar dacă filtrul spune că vecinul le are. SOS-urile au întâietate în această listă.

**Costul rezumatului.** Filtrul Bloom al jurnalului și ordinea de priorități se calculează o singură dată pentru o stare a jurnalului și se refolosesc pe toate sesiunile până la următoarea schimbare.

### 4.2 Evenimentul, la expeditor

```mermaid
stateDiagram-v2
    [*] --> Salvat: scris pe disc
    Salvat --> InCustodie: ACK de la un releu
    InCustodie --> Confirmat: RCPT semnat de destinatar
    Confirmat --> [*]
```

Starea „livrat” apare numai la ultimul pas. Expeditorul nu șterge evenimentul pe baza unui `ACK`; îl păstrează până la expirare.

- **Custodia** se numără pe vecin, după identificatorul lui efemer, nu pe conexiune: un vecin care se reconectează nu este numărat de două ori.
- **Confirmările de primire (`RCPT`)** se adună în loturi: lotul pleacă după 10 secunde sau imediat ce are 32 de identificatori. Dacă publicarea lotului eșuează (de exemplu, din lipsă de spațiu), confirmările rămân în coadă și pleacă la încercarea următoare.

### 4.3 Reasamblarea

Fragmentele au 128 de octeți și aceleași limite la orice releu, deci reluarea de la alt releu cere doar fragmentele lipsă. Memoria de reasamblare este limitată la 64 KB; cele mai vechi intrări sunt evacuate primele. Reasamblările parțiale nu se păstrează peste repornire.

### 4.4 Primirea unui eveniment

1. Evenimentele din viitor (peste 120 de secunde) sunt respinse.
2. Evenimentele expirate sunt respinse.
3. Se verifică interesul și rata pe vecin.
4. Pentru grupurile proprii, verificarea se face **înainte** de stocare: o copie modificată de un releu nu blochează copia autentică.
5. La stocare se aplică regula slot/seq, cotele și marcajul de „deja văzut”.
6. Urmează `ACK`, livrarea locală, apoi anunțarea celorlalți vecini.

**Curățenia.** O dată pe minut, nodul șterge evenimentele expirate. Curățenia nu depinde de prinderea exactă a începutului de minut, deci un telefon care a stat suspendat o face la prima ocazie. Evenimentele expirate aflate în coada de trimitere nu mai pleacă. Marcajul lăsat de anularea unui SOS se păstrează cât mai poate sosi alerta întârziată, adică valabilitatea unui SOS plus 120 de secunde pentru ceasuri decalate, apoi este șters.

## 5. Politica de cluster

- **Scor:** 0,35 × stabilitate + 0,25 × baterie + 0,2 × capacitate + 0,2 × contacte recente.
- **Baterie:** sub 30% nodul nu este eligibil ca releu, iar sub 45% scorul se înjumătățește.
- **Alegerea:** în vederea locală (nodul și vecinii cu `HELLO`), primul devine releu și al doilea rezervă. Departajarea este deterministă.
- **Histerezis:** rolul se păstrează cel puțin 60 de secunde. Un releu este înlocuit doar de un candidat cu scor mai mare cu peste 15% și își păstrează rolul până când succesorul chiar se anunță ca releu, astfel încât zona nu rămâne nicio clipă fără releu.
- **Vecini tăcuți:** un vecin de la care nu a sosit niciun `HELLO` timp de trei intervale nu mai contează la alegere. Sesiunea lui rămâne deschisă, pentru cazul în care telefonul era doar suspendat.
- **Efect:** releul și rezerva acceptă și duc plicuri străine, în limita a 8 salturi și 4 copii. Membrii acceptă doar plicurile grupurilor proprii.
- **Varianta fără lider (`sync`):** toți duc tot. Este modul folosit de CrowdHops (§9).

## 6. Limite, priorități, securitate

### 6.1 Limite

| Parametru | Valoare |
|---|---|
| Text | 280 de caractere, 1024 de octeți |
| Plic | cel mult 2031 de octeți, 16 fragmente × 128 |
| MTU negociat | minimul dintre cele două capete, cel puțin 64; legăturile mai mici folosesc `SEG` |
| Valabilitate implicită | MSG 6 h · POS 30 min · SOS 2 h · RCPT 1 h · KEYROT 24 h · PRESENCE 10 min · APP 6 h · APP_STATE 2 min |
| Stocare | 4 MB implicit; cotă de 50% pe etichetă străină; evenimentele proprii nu sunt evacuate |
| Reasamblare | 64 KB |
| Rată pe vecin | 240 de evenimente noi pe minut (3000 în aplicație, vezi §9) |
| Salturi / copii | 8 / 4 relee |
| `HELLO` | la 15 secunde implicit; la 5 secunde în aplicație (§9) |
| Reverificare (`CHECK`) | după schimb de date; la 30 de secunde cât jurnalul se schimbă; la 120 de secunde pe o legătură liniștită |
| Cerere de rezumat (`REQ` gol) | după 2, 4, 8, 16 și apoi cel mult 30 de secunde; un răspuns la cel mult 2 secunde |
| Lot de confirmări | 10 secunde sau 32 de identificatori |

### 6.2 Priorități

Clasele sunt: SOS și anularea lui (5), KEYROT și ROSTER (4), MSG și APP (3), RCPT (2), POS, PRESENCE și APP_STATE (1). Programarea folosește Deficit Round Robin cu ponderile 8/4/4/2/2, astfel încât pozițiile să nu fie înfometate de mesaje. La spațiu plin, evacuarea începe cu prioritatea cea mai mică și cu evenimentul cel mai vechi.

### 6.3 Chei, asociere, revocare

- **Asocierea offline.** Administratorul afișează un cod QR de invitație cu cheia de epocă și lista de membri, semnat Ed25519. Codul este secret și se arată doar față în față.
- **Rotația după revocare.** `KEYROT` este semnat de administrator și cifrat cu epoca veche. Conține revocările și noua cheie, împachetată pentru fiecare membru rămas (X25519 efemer, HKDF, AES-GCM). Cel revocat vede că a avut loc o rotație, dar nu primește cheia.
- **Expeditorul.** Identitatea este semnătura Ed25519 a membrului, nu doar cheia de grup. Un membru nu poate semna în numele altuia.
- **Reluări.** Marcajul pe identificator rămâne până la expirare. După expirare, evenimentul este respins ca expirat.

### 6.4 Model de amenințări

| Amenințare | Protecție | Limită cunoscută |
|---|---|---|
| Releul citește conținutul | AES-GCM cu cheia grupului | — |
| Releul modifică un cadru | Antetul este autentificat (AAD), etichetă GCM, semnătură | Un releu poate „otrăvi” identificatorul în alte relee (refuz de serviciu, nu citire). Membrii nu sunt afectați. |
| Un membru se dă drept altul | Ed25519 pe membru | — |
| Străin cu cheia scursă | Listă de membri semnată | Poate citi până la rotație. |
| Membru revocat | `KEYROT` | Revocarea offline ajunge doar prin contact. |
| Reluare sau dublură | Marcaj pe identificator | — |
| Poziție veche sau ceas decalat | Slot + seq, `created ≤ acum + 120 s` | Un ceas rămas în urmă produce poziții marcate ca vechi. |
| Inundare cu date inutile | Rată pe vecin, cotă pe etichetă, evacuare | Releele nu pot autentifica plicurile străine: un atacator cu radio poate consuma spațiu. |
| Metadate | Etichetă și slot rotite zilnic, identificator efemer | Releul vede tipul, mărimea, momentul și faptul că două plicuri din aceeași zi aparțin aceluiași grup. |
| Cadru malformat | Validare strictă, teste cu date aleatorii | — |

## 7. Compromisuri

1. **Cluster sau fără lider.** În cluster, membrii își declară interesul vecinilor, în schimbul unui trafic mai mic. În modul `sync` nimeni nu dezvăluie interese, dar fiecare duce tot.
2. **Verificare exactă fără poziții.** Garanția exactă acoperă mesajele și alertele. Starea înlocuibilă este trimisă cât se poate de bine; următoarea publicare o înlocuiește.
3. **Trimitere directă către destinatar** pentru mesaje și SOS. Latența scade, dar pot apărea fragmente dublate dacă doi vecini trimit simultan; `CANCEL` le oprește.
4. **Fără păstrarea reasamblării peste repornire.** Codul rămâne mai simplu.
5. **Ceasul expeditorului** stabilește momentul, valabilitatea și ordinea. Un ceas greșit poate reordona o conversație, dar nu poate înlocui o stare mai nouă cu una veche.

## 8. Legăturile Bluetooth LE

Fiecare telefon este simultan periferic și central.

| Element | Valoare |
|---|---|
| Serviciu GATT | `4D534810-759B-4B6C-A475-6A6F66666C31` |
| Caracteristica RX | `4D534811-…`, scriere fără răspuns: centralul scrie cadre |
| Caracteristica TX | `4D534812-…`, notificare: perifericul trimite cadre |
| MTU | Cel negociat de sistem (Android cere 517) |

- **Android:** advertiser și server GATT ca periferic; scanner cu filtru pe serviciu și client GATT ca central. O singură operație GATT este în curs pe fiecare conexiune; scrierile și notificările stau într-o coadă.
- **iOS:** `CBPeripheralManager` și `CBCentralManager`. Reconectarea folosește pauze crescătoare cu variație aleatorie (1, 2, 4 … 30 s).
- **Controlul fluxului:** un nou lot de cadre pleacă doar după ce partea nativă raportează că precedentul a fost trimis.
- **Legături duble:** dacă două telefoane se conectează reciproc, după `HELLO` rămâne o singură legătură, cea pornită de telefonul cu identificatorul efemer mai mic. Legăturile fără `HELLO` sunt închise.
- **Legături mute:** o legătură pe care nu a sosit nimic timp de 25 de secunde este închisă și adresa ei este eliberată (§4.1).
- **Închiderea aplicației pe Android:** la dispariția motorului Flutter se închid legăturile, scanarea, anunțarea și serverul GATT. Procesul poate supraviețui interfeței, iar legăturile rămase fără ascultător ar bloca reconectarea.
- **Funcționarea în fundal:** pe Android, un serviciu în prim-plan (`MeshKeepAliveService`, cu notificare permanentă) ține procesul în viață cât legăturile sunt pornite. Pe iOS sunt declarate modurile de fundal pentru Bluetooth central și periferic.
- Adresele radio nu ajung în Dart. Legăturile au identificatori temporari.

## 9. Cum folosește CrowdHops protocolul

Aplicația are propria criptare cap la cap ([Pachetele aplicației](app-packets.md)), așa că folosește protocolul ca transport pentru octeți opaci.

```mermaid
flowchart TB
    P["Pachet al aplicației<br/>(deja criptat sau semnat)"] --> APP["Eveniment APP<br/>imuabil, valabil 6 h"]
    POS["Copiile poziției + beaconul"] --> ST["Eveniment APP_STATE<br/>înlocuibil, valabil 2 min"]
    APP --> G["Grupul purtător<br/>cheie publică, mod sync"]
    ST --> G
    G --> BLE["Legături Bluetooth LE"]
```

- **Grupul purtător.** Fiecare telefon cu aplicația intră într-un singur grup deschis, cu o cheie cunoscută. Grupul este doar plicul: orice telefon îl poate deschide, iar înăuntru găsește pachete pe care doar destinatarul lor le poate citi.
- **Modul `sync`.** Fiecare telefon duce toate plicurile. Limita de evenimente noi pe vecin este ridicată la 3000 pe minut, deoarece un vecin retransmite pozițiile tuturor telefoanelor. `HELLO` pleacă la 5 secunde, ca o legătură moartă să fie recunoscută repede. În acest mod, alegerea de relee și reîmprospătarea etichetelor zilnice nu intervin: nimeni nu își filtrează interesele.
- **Pachete (`APP`).** Mesajele, SOS-ul, cererile de prietenie și anunțurile de deconectare pleacă drept evenimente imuabile. Dacă nucleul nu a pornit încă, ultimele 64 de pachete așteaptă.
- **Pachet refuzat de nucleu.** Dacă jurnalul nu poate primi un pachet (de exemplu, este plin), transportul anunță aplicația, iar pachetul rămâne în coada ei de trimitere și este reîncercat la următoarea golire a cozii.
- **Progresul unui pachet.** Transportul ține legătura dintre identificatorul pachetului și evenimentul din nucleu pentru ultimele 256 de pachete trimise. Aplicația poate afla astfel dacă pachetul este salvat în jurnal și câți vecini au confirmat că îl țin. Ecranul SOS arată aceste două trepte, „salvat pe telefon” și „preluat de N telefoane”, și nu afirmă nicăieri că alerta a fost citită.
- **Stare (`APP_STATE`).** Copiile poziției și beaconul călătoresc împreună, într-un singur eveniment: o listă de `fel (1) ‖ lungime (2) ‖ octeți`, unde felul este 1 pentru pachet și 2 pentru beacon. Evenimentul are cel mult 1700 de octeți. O poziție nereîmprospătată 30 de secunde nu mai este trimisă.
- **Gruparea.** Copiile aceleiași poziții sosesc una după alta și sunt trimise împreună după 300 ms. O schimbare doar a beaconului așteaptă 2 secunde.
- **Fără retransmitere dublă.** Nucleul retransmite singur. Transportul ține minte ultimii 8192 de identificatori sosiți din rețea și nu îi mai trimite o dată când routerul aplicației îi cere acest lucru.
- **Pornirea.** Dacă lipsesc permisiunile sau Bluetooth este oprit, transportul reîncearcă la fiecare 5 secunde.
- **Prioritatea în rețea.** Toate pachetele aplicației au clasa mesajelor (3), iar starea are clasa pozițiilor (1). Un SOS al aplicației pleacă primul de pe telefonul expeditorului, dar între relee nu are încă întâietate față de mesaje. Singura protecție în plus este cea din §4.1: pe o legătură nouă, pachetele aplicației mai noi de 10 secunde sunt anunțate chiar dacă filtrul Bloom le-ar ascunde. Un tip de eveniment separat pentru urgențe rămâne un pas următor.

## 10. Verificare

| Ce | Comandă | Rezultat la ultima rulare |
|---|---|---|
| Nucleul Dart | `cd packages/mesh_core && dart test` | 23 de teste trecute |
| Referința Node | `cd tools/protocol-lab && npm test` | 54 de teste trecute |
| Scenariul A–F | `cd tools/protocol-lab && node scenarios/bridge.js` | 93 din 93 de verificări |
| Simulare la 100 de noduri | `node scenarios/scale.js --n 100 --mode cluster --seed 1` | rezultate păstrate în `tools/protocol-lab/results/` |
| Aplicația peste protocol, trei telefoane în memorie | `cd app && flutter test test/end_to_end_test.dart` | 20 de teste trecute, incluse în suita aplicației |
| Cozile de control și repornirea sesiunii, pe nucleul Dart | `cd app && flutter test test/mesh_control_budget_test.dart` | 10 teste trecute, incluse în suita aplicației |

Simulările folosesc criptografie reală și un model radio simplificat. Nu sunt măsurători pe telefoane.
