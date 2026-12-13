# Arhitectura CrowdHops

Documentul descrie cum este construită aplicația: din ce părți este făcută, cum circulă datele între ele și unde se află fiecare parte în cod. Formatele binare sunt descrise separat, în [Pachetele aplicației](protocol/app-packets.md) și [Protocolul mesh v1](protocol/mesh-v1.md).

## 1. Scop și constrângeri

CrowdHops îi ajută pe oamenii dintr-o mulțime să își găsească prietenii atunci când rețeaua mobilă nu mai face față. Din acest scop rezultă constrângerile care au modelat arhitectura:

| Constrângere | Consecință în arhitectură |
|---|---|
| Nu există internet la fața locului | Nu există server. Fiecare telefon are tot ce îi trebuie: stocare, criptare, rutare, hartă. |
| Telefoanele se văd doar la câțiva zeci de metri | Datele trec din telefon în telefon, prin oameni care nu se cunosc (stocare și retransmitere). |
| Străinii duc datele altora | Tot ce spune ceva despre o persoană este criptat cap la cap. Releul vede doar octeți. |
| Nu există conturi | Identitatea este o pereche de chei generată pe telefon. Prietenii și grupurile se leagă prin coduri QR, față în față. |
| Bluetooth LE are debit mic | Pachetele sunt mici (cel mult 180 de octeți nesemnate, 280 semnate). Pozițiile se înlocuiesc, nu se adună. |
| iPhone și Android trebuie să se înțeleagă | O singură bază de cod (Flutter) și un singur format binar, verificat cu vectori de test. |

## 2. Contextul sistemului

```mermaid
flowchart LR
    U["Utilizatorul<br/>caută un prieten"]
    subgraph Festival["La festival, fără internet"]
        A["Telefonul utilizatorului<br/>CrowdHops"]
        S["Telefoanele străinilor<br/>CrowdHops, pe post de releu"]
        F["Telefonul prietenului<br/>CrowdHops"]
    end
    O["Organizatorul<br/>cheie de semnare"]

    U --> A
    A <-->|"Bluetooth LE<br/>pachete criptate"| S
    S <-->|"Bluetooth LE<br/>pachete criptate"| F
    O -.->|"alerte semnate"| S
```

Nu există niciun serviciu în afara telefoanelor. Organizatorul apare doar ca deținător al unei chei de semnare: aplicația are cheia lui publică și acceptă ca „oficiale” numai alertele semnate cu ea.

## 3. Straturile aplicației

```mermaid
flowchart TB
    subgraph UI["Interfața · app/lib/ui"]
        Screens["Hartă · Radar · Chat · SOS<br/>Profil · Notificări · Cod QR"]
    end

    subgraph Contract["Contractul · app/lib/services/mesh_service.dart"]
        MS["MeshService<br/>o stare de desenat + comenzi"]
    end

    subgraph Backend["Backendul de pe telefon · app/lib/backend"]
        LMS["LocalMeshService"]
        Router["MeshRouter<br/>priorități, dubluri, limită de rată"]
        Codec["WireCodec<br/>octeții pachetelor"]
        Crypto["MeshCrypto · DmCipher · SquadKey"]
        Store["LocalMeshStore<br/>SQLite"]
    end

    subgraph Transport["Transportul · app/lib/backend/transport"]
        MT["MeshTransport (interfață)"]
        V1["MeshV1Transport"]
        Sim["LoopbackSimTransport<br/>(web, desktop, teste)"]
    end

    subgraph Core["Nucleul protocolului · packages/mesh_core"]
        Node["MeshNode<br/>plicuri, rezumate, stocare"]
    end

    subgraph Native["Cod nativ · Kotlin / Swift"]
        BLE["MeshV1Ble<br/>legături BLE GATT"]
        Sensors["GPS · busolă"]
    end

    Screens --> MS
    MS -.->|"implementat de"| LMS
    LMS --> Router
    LMS --> Codec
    LMS --> Crypto
    LMS --> Store
    LMS --> MT
    MT -.-> V1
    MT -.-> Sim
    V1 --> Node
    Node --> BLE
    V1 --> Sensors
```

Regula de dependență este de sus în jos. Interfața cunoaște doar `MeshService`. Backendul cunoaște doar interfața `MeshTransport`. Nucleul protocolului nu știe nimic despre aplicație: primește octeți opaci și îi duce mai departe.

| Strat | Rol | Cod |
|---|---|---|
| Interfața | Desenează starea și trimite comenzi. Nu criptează, nu stochează, nu vorbește cu radioul. | `app/lib/ui/`, `app/lib/main.dart` |
| Contractul | `MeshService`: un `MeshSnapshot` imuabil și lista de comenzi (`sendMessage`, `triggerSos`, `addFriendFromCode` etc.). | `app/lib/services/mesh_service.dart`, `app/lib/domain/models.dart` |
| Backendul | Transformă comenzile în pachete criptate sau semnate și pachetele primite în stare. | `app/lib/backend/` |
| Transportul | Duce octeții între telefoane. | `app/lib/backend/transport/` |
| Nucleul protocolului | Protocolul mesh v1: stocare și retransmitere, rezumate, fragmente, priorități. | `packages/mesh_core/` |
| Codul nativ | Bluetooth LE, GPS și busolă, prin API-urile sistemului. | `app/android/`, `app/ios/` |

## 4. Backendul de pe telefon

`LocalMeshService` este punctul central. Clasa propriu-zisă doar pornește și oprește lucrurile. Comportamentul este împărțit în fișiere, câte unul pe subiect, în `app/lib/backend/service/`:

| Fișier | Ce face |
|---|---|
| `state.dart` | Starea comună: cheile telefonului, cheile prietenilor și ale grupurilor, cronometrele, instantaneul curent. |
| `identity.dart` | Identitatea pentru criptarea cap la cap și restaurarea contactelor și grupurilor din stocarea securizată. |
| `friends.dart` | Schimbul de coduri QR, cererea de prietenie dintr-o singură scanare, deconectarea. |
| `groups.dart` | Crearea grupurilor, invitația prin QR, intrarea, ieșirea, ștergerea. |
| `positions.dart` | Când se trimite poziția proprie și cum se mută marcajul unui prieten. |
| `messages.dart` | Trimiterea mesajelor, lista de conversații, mesajele necitite, notificările. |
| `sos.dart` | Alerta SOS semnată și textul pe care îl citește cel care o primește. |
| `inbound.dart` | Drumul de intrare: verificare, rutare, decriptare, aplicare pe stare. |
| `outbound.dart` | Drumul de ieșire: beaconul public, coada de trimitere și golirea ei. |
| `zones.dart` | Estimarea aglomerației pe zone din ce raportează telefoanele din jur. |
| `profile.dart` | Numele de la prima pornire, redenumirea (care schimbă toate cheile), setările. |

Colaboratorii serviciului sunt independenți între ei și pot fi înlocuiți în teste:

| Componentă | Responsabilitate | Cod |
|---|---|---|
| `MeshRouter` | Coadă pe patru priorități (P0–P3), memorie de 4096 de identificatori deja văzuți, limită de rată pe expeditor, alegerea vecinilor pentru retransmitere. | `backend/routing/mesh_router.dart` |
| `WireCodec` | Codarea și decodarea beaconului de 18 octeți și a pachetului. | `backend/protocol/wire_codec.dart` |
| `MeshCrypto` | Semnături Ed25519, AES-256-GCM cu cheia grupului, identificatorul efemer. | `backend/crypto/mesh_crypto.dart` |
| `DmCipher`, `SquadKey`, `ContactCode`, `GroupInviteCode` | Mesaje directe (X25519), cheia de grup, codurile QR. | `app/lib/crypto/` |
| `KeyVault` | Contactele și cheile de grup, în Keychain (iOS) sau Keystore (Android). | `crypto/key_vault.dart` |
| `LocalMeshStore` | Ce supraviețuiește unei reporniri. SQLite pe telefon, memorie în teste și pe web. | `backend/storage/` |
| `PositionShareThrottle` | Decide când merită trimisă o poziție. | `backend/position_share.dart` |

### Starea

Interfața primește o singură valoare, `MeshSnapshot`, și este anunțată la fiecare schimbare (`ChangeNotifier`). Instantaneul nu se modifică niciodată pe loc: fiecare schimbare produce unul nou.

```mermaid
classDiagram
    class MeshSnapshot {
        LocalUserState me
        List~FriendNode~ friends
        List~Conversation~ conversations
        List~MeshMessage~ messages
        List~AppNotification~ notifications
        List~FestivalZone~ zones
        List~PendingFriendRequest~ pendingFriendRequests
        SosState sos
        MeshTelemetry telemetry
    }
    class FriendNode {
        String name
        GeoDelta4 delta
        DateTime positionUpdatedAt
        int batteryPct
        int hops
    }
    class Conversation {
        ConversationKind kind
        String title
        int unreadCount
    }
    MeshSnapshot --> "0..*" FriendNode
    MeshSnapshot --> "1..*" Conversation
```

## 5. Fluxuri principale

### 5.1 Prietenie printr-un cod QR

Cheile publice se schimbă față în față. O singură scanare este suficientă: telefonul care scanează trimite prin rețea o cerere către cel scanat.

```mermaid
sequenceDiagram
    actor Ana
    participant A as Telefonul Anei
    participant M as Rețeaua mesh
    participant B as Telefonul lui Bob
    actor Bob

    Bob->>B: deschide „Codul meu”
    B-->>Ana: cod QR (nume + chei publice)
    Ana->>A: scanează codul
    A->>A: salvează contactul lui Bob
    A->>M: cerere de prietenie (numele și cheile Anei)
    M->>B: livrează cererea
    B->>Bob: „Cerere de prietenie” + cod de siguranță
    Bob->>B: Acceptă
    Note over A,B: Ambele telefoane au acum cheile celuilalt.<br/>Codul de siguranță de 8 cifre este același pe ambele.
```

### 5.2 Un mesaj direct dus de un străin

```mermaid
sequenceDiagram
    participant A as Ana
    participant C as Străin (releu)
    participant B as Bob

    A->>A: criptează cu cheia publică a lui Bob
    A->>A: salvează în coada de trimitere (SQLite)
    Note over A: Niciun telefon în jur: pachetul așteaptă.
    A->>C: plic cifrat (fragmente de 128 B)
    C->>C: îl stochează, nu îl poate citi
    Note over C: Străinul se plimbă prin mulțime.
    C->>B: plic cifrat
    B->>B: verifică, decriptează, afișează
```

Telefonul străinului păstrează plicul în jurnalul lui și îl dă mai departe oricărui telefon care nu îl are. Dublurile sunt recunoscute după identificator, la fiecare pas.

### 5.3 Viața unei poziții

Poziția este singura informație care se trimite des, deci are un drum propriu, gândit să nu aglomereze rețeaua.

```mermaid
flowchart LR
    GPS["GPS<br/>la 1 s / 1 m"] --> T{"Merită trimisă?<br/>mișcare peste 2 m,<br/>cel mult una pe secundă,<br/>sau 9 s de stat pe loc"}
    T -->|nu| X["nimic"]
    T -->|da| E["Criptare:<br/>o copie pentru grup,<br/>câte una pentru fiecare prieten"]
    E --> S["Stare înlocuibilă<br/>(un singur eveniment pe telefon)"]
    S --> R["La fiecare releu:<br/>poziția nouă o înlocuiește<br/>pe cea veche"]
    R --> F["Prietenul:<br/>decriptează și mută marcajul"]
```

- În modul invizibil nu se trimite nimic.
- Fără nicio poziție GPS validă nu se trimite nimic (nu se trimite o poziție implicită).
- Copiile unei poziții și beaconul telefonului călătoresc împreună, într-un singur eveniment de stare. Releele păstrează doar ultima versiune, deci zece mișcări nu înseamnă zece pachete stocate.
- O poziție mai veche decât ultima aplicată, sau datată cu peste două minute în viitor, este ignorată.

### 5.4 SOS

```mermaid
sequenceDiagram
    actor U as Persoana în dificultate
    participant A as Telefonul ei
    participant M as Orice telefon din jur
    participant F as Prieteni

    U->>A: ține apăsat 3 secunde (+ descriere opțională)
    A->>A: semnează alerta (Ed25519)
    A->>M: SOS, prioritate P0: poziție, nume, fișă medicală
    M->>M: verifică semnătura cu cheia din pachet
    M->>F: îl dă mai departe
    F->>F: afișează „SOS URGENT”, distanța și direcția
```

SOS-ul este singurul pachet care poartă poziția în clar, intenționat: oricine îl primește trebuie să poată găsi persoana. Semnătura poate fi verificată de orice telefon, deoarece pachetul conține cheia publică a expeditorului. Pe telefonul expeditorului, SOS-ul pleacă înaintea oricărui alt pachet.

### 5.5 Pornirea

```mermaid
stateDiagram-v2
    [*] --> Nume: prima pornire
    Nume --> Permisiuni: prenume + nume
    [*] --> Permisiuni: porniri ulterioare
    Permisiuni --> FaraRadio: refuzate sau Bluetooth oprit
    Permisiuni --> Activ: acordate
    FaraRadio --> Activ: reîncercare la 5 s
    Activ --> FaraRadio: Bluetooth oprit
    Activ --> [*]
```

Aplicația nu rămâne blocată dacă Bluetooth este oprit sau permisiunile lipsesc: transportul reîncearcă singur la fiecare cinci secunde, fără să mai întrebe utilizatorul. Pictograma Bluetooth din bara de sus arată dacă există cel puțin un telefon conectat.

## 6. Transporturi

Backendul vorbește doar cu interfața `MeshTransport`. Există două implementări, alese după platformă, nu de utilizator:

| Unde | Implementare | Ce face |
|---|---|---|
| Telefoane | `MeshV1Transport` peste `packages/mesh_core` și legături BLE native | Protocolul nostru: stocare și retransmitere, rezumate, fragmente, poziții înlocuibile. |
| Web, desktop, teste | `LoopbackSimTransport` | Telefoane virtuale care produc pachete reale, criptate și semnate. |

Toate telefoanele folosesc același transport, deci nu pot ajunge din greșeală pe rețele diferite.

Cum folosește aplicația protocolul mesh v1:

- Toate telefoanele intră într-un singur „grup purtător”, cu o cheie publică. Grupul este doar plicul; confidențialitatea vine din criptarea aplicației.
- Nucleul rulează în modul `sync`: fiecare telefon duce toate plicurile.
- Mesajele, alertele și cererile de prietenie pleacă drept evenimente imuabile (`app`), păstrate șase ore.
- Pozițiile și beaconul pleacă drept un eveniment de stare înlocuibil (`appState`), valabil două minute.

## 7. Persistența

| Unde | Ce | De ce acolo |
|---|---|---|
| SQLite (`crowdhops_mesh.db`) | Identitatea, prietenii, conversațiile, mesajele, notificările, identificatorii deja văzuți, coada de trimitere | Trebuie să supraviețuiască repornirii; coada asigură livrarea mesajelor scrise fără niciun telefon în jur. |
| Keychain / Keystore | Contactele (cheile publice ale prietenilor) și cheile grupurilor; identitatea și cheia locală a nucleului mesh v1 | Stocarea securizată a sistemului. |
| Fișier în folderul aplicației (`meshv1/mesh.log`) | Jurnalul nucleului: plicuri cifrate, ale utilizatorului și ale altora | Stocare și retransmitere peste reporniri. |
| Resursele aplicației | Plăcile de hartă, fonturile | Harta funcționează fără nicio cerere în rețea. |

Identificatorii deja văzuți sunt curățați periodic: se păstrează ultimele 30 de minute și se încarcă cel mult 4096 la pornire.

## 8. Harta și poziția

- Pozițiile sunt exprimate ca metri la est și la nord de un punct de referință (`GeoDelta4`, patru octeți). Acoperirea este de ±32,7 km, cu rezoluție de un metru.
- Harta folosește plăci raster incluse în aplicație (zoom 13–17), desenate din date OpenStreetMap cu `app/tool/render_map_tiles.py`.
- Aplicația include o singură hartă: zona Romexpo din București, circa 3,3 km, cu punctul de referință la Romexpo (44,4770 N, 26,0658 E). Pentru alt loc se desenează alte plăci și se schimbă punctul de referință din `app/lib/domain/geo.dart`.
- Direcția de pe ecranul Radar vine din busola telefonului, printr-un canal nativ separat (`crowdhops/heading`).

## 9. Platforme

| Platformă | Ce rulează |
|---|---|
| Android, iOS | Aplicația completă, cu Bluetooth LE, GPS și busolă. |
| Web, desktop | Aceeași interfață și același backend, peste simulator. Util pentru dezvoltare și demonstrații; nu comunică cu telefoane reale. |

## 10. Limitări cunoscute

Lista este scrisă ca să nu existe surprize la evaluare sau la continuarea proiectului.

- **Bateria nu este citită din telefon.** Nivelul afișat și rolul de releu pornesc de la o valoare fixă. Regulile pentru baterie scăzută există și sunt testate, dar nu primesc încă date reale.
- **Notificările de sistem au fost probate doar pe Android.** Cu aplicația în afara ecranului, mesajele primite apar ca notificări grupate pe conversație. Pe Android, un serviciu în prim-plan ține rețeaua și GPS-ul pornite în fundal, cu prețul unei notificări permanente și al unui consum mai mare de baterie. Codul pentru iOS există, dar nu a fost probat.
- **Funcționarea în fundal pe iOS nu a fost măsurată.** Modurile de fundal pentru Bluetooth sunt declarate, dar iOS limitează în continuare Bluetooth LE pentru aplicațiile care nu sunt pe ecran.
- **Reconectarea după repornirea aplicației este verificată doar în simulare.** Regulile din [protocol](protocol/mesh-v1.md) (sesiune repornită la un salut cu identificator nou, legături mute închise după 25 de secunde) au teste, dar nu au fost măsurate între telefoane reale.
- **Starea „telefon pierdut” este locală.** Marcajul nu se transmite prin rețea.
- **Alertele oficiale nu au încă un instrument de trimitere.** Aplicația verifică semnătura organizatorului; există doar generatorul de chei (`app/tool/organizer_keygen.dart`).
- **Sămânța identității stă în baza de date a aplicației**, nu în Keychain sau Keystore.
- **Construcția criptografică nu a fost revizuită de un specialist.** Folosește doar primitive consacrate, dar combinarea lor este a noastră.
- **Între relee, un SOS nu are încă întâietate față de mesaje.** Prioritatea lui se aplică pe telefonul expeditorului; în rețea călătorește cu aceeași clasă ca un mesaj.
- **Cheile de grup sunt simplificate.** Grupurile create pe același telefon împart o cheie, iar poziția se trimite cu cheia ultimului grup în care a intrat telefonul. Ieșirea dintr-un grup nu schimbă cheia.
