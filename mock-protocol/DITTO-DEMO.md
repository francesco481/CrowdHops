# demoapp-chat · analiză comportamentală Ditto

Data: 2026-12-12 · Exemplu: `getditto/demoapp-chat` @ `252e655` (2026-10-27, notă de arhivare în README) · iOS `DittoSwiftPackage 5.1.0` (Package.resolved), `DittoSwiftTools 10.0.0` · Android `com.ditto:ditto-kotlin:5.1.0`, `ditto-tools-android:6.0.0` (`app/build.gradle:176,179`).
Modificări locale: doar echipa de semnare și bundle ID-ul în `project.pbxproj` (valori omise).
Sursă: citire de cod (**C**). Trasarea detaliată a fost făcută de codex2 (read-only), iar afirmațiile-cheie au fost reverificate manual (✓). Măsurători pe telefon (**O**): **niciuna încă**. **?** = necunoscut. Analiza nu folosește CrowdHops.

## Întrebarea și ce ar infirma-o

Este demo-ul un martor valid pentru mesaje offline A↔F (iPhone↔Samsung): fiecare mesaj apare o singură dată, persistă după restart și ajunge printr-un releu?
Ipoteza „martor valid” cade dacă oricare dintre acestea se întâmplă: o reîncercare produce o dublură, un mesaj scris înainte de kill nu mai apare, A↔F nu se văd fără Wi-Fi comun sau un releu fără cameră deschisă nu transportă.

## Flux mesaj text (C)

```
UI ChatScreen ─▶ ChatScreenVM.sendMessage ─▶ DataManager ─▶ DittoService.createMessage      (iOS)
UI UserInput  ─▶ MainViewModel.onCreateNewMessageClick ─▶ RepositoryImpl.createMessageForRoom (Android)
   └─ store.execute("INSERT INTO <messagesId> DOCUMENTS (:newDoc) ON ID CONFLICT DO UPDATE")
      newDoc = {createdOn (ISO-8601, ceasul expeditorului), roomId, text, userId}   ← FĂRĂ _id
   └─ sync: toți peer-ii abonați la "SELECT * FROM <messagesId>" (fără WHERE)
   └─ receptor: registerObserver "SELECT * … ORDER BY createdOn ASC" (fără LIMIT) ─▶ listă UI
```
Surse: `DittoService.swift:308–327` ✓, `RepositoryImpl.kt:158–178` ✓, `DittoService.swift:279–304`, `RepositoryImpl.kt:277–284`.

## Un mesaj iPhone (A) → Android (F), camera publică (C = cod, S = garanție SDK documentată, ? = ipoteză)

```
A · iPhone                                              F · Samsung
ChatScreenVM.sendMessage()                    [C ChatScreenVM.swift:74]
 └ Task { await DataManager.createMessage }   UI golește inputText după return
    └ DittoService.createMessage()            [C DittoService.swift:308]
       └ Task { store.execute(INSERT …) }     ← Task NEAȘTEPTAT: createMessage revine
                                                 înainte de commit; eroarea doar print
          doc {createdOn,roomId,text,userId}, _id generat de SDK
          ── commit în store-ul local ─────── [S: scriere locală, ? fsync/kill]
 sync.start() + abonament "SELECT * FROM <messagesId>" (ambele părți)  [C :179 / RepositoryImpl.kt:279]
          ── transport LAN/BLE/AWDL ales de SDK ──▶ [S: replicare pe abonament; ? ruta, ? latența]
                                                 store local F (scriere replicată)
                                                 registerObserver "… ORDER BY createdOn ASC"
                                                   [C RepositoryImpl.kt:281]
                                                 allMessagesForRoom ← listă nouă → Compose UI
```

**Ce trebuie să existe ca mesajul să supraviețuiască unui restart**
1. Pe A, `execute` trebuie să se termine. În demo, UI-ul nu așteaptă commitul: `inputText` se golește după ce `createMessage` revine, deși scrierea rulează încă în `Task`-ul interior. Un kill în fereastra respectivă poate pierde mesajul fără nicio eroare vizibilă (**?**, testul D4).
2. După relansare, SDK-ul redeschide același director. Abonamentul și sync-ul pornesc din `init`/`DittoHandler`, deci mesajele locale nereplicate se oferă din nou la următorul contact (S, de confirmat în D4/D5).
3. Pe F, mesajul persistă în store-ul local. Observer-ul îl recitește la deschiderea camerei (C).
4. Ce lipsește pentru „exact o dată”: un `_id` stabil scris în document. Android generează `UUID.randomUUID()` în `MainViewModel.kt:306`, dar `RepositoryImpl.createMessageForRoom` nu îl copiază în `newDoc` (C `RepositoryImpl.kt:164–169`). Fără acest câmp, o reîncercare creează un document nou.

**Constatări noi la recitire (C):**
- Ordonarea folosește șiruri. iOS scrie `ISO8601DateFormatter` cu precizie la secundă (`Utils.swift:20`). Android scrie `LocalDateTime.toString()` fără fracțiuni, urmat de „Z” (`DateExtensions.kt:35`). Două mesaje din aceeași secundă au ordine nedefinită. Când secundele și fracțiunile sunt zero, `java.time` omite câmpul de secunde și produce `…T10:00Z`. Acest șir se sortează după `…T10:00:59Z`, deci rezultă un caz rar de ordine greșită iOS↔Android.
- Pe Android, sync-ul pornește în `DittoHandler.kt:88` indiferent dacă login-ul reușește. Rezultatul `login` nu este verificat (`:73–78`).

## Etape: ce face demo-ul și ce rămâne de observat

| Etapă | iOS | Android | Stare |
|---|---|---|---|
| Init | `Ditto.openSync(DittoConfig .server(url))`, director implicit | `DittoFactory.create(DittoConfig Connect.Server)` | C `DittoService.swift:17–47`, `DittoHandler.kt:62–68` ✓ |
| Auth | `expirationHandler` → `login(.development)`; eroarea doar `print` | același handler; rezultatul login-ului e ignorat | C ✓. **?** relansare offline, sesiune expirată |
| Server sync oprit | `connect.webSocketURLs.removeAll()` | `websocketUrls = mutableSetOf()` | C ✓. **?** dacă URL-ul de auth produce trafic de sync |
| Transporturi | implicite (comentariul spune LAN/BLE/AWDL) | implicite + `ALTER SYSTEM SET mesh_chooser_avoid_redundant_bluetooth = false` | C ✓ `RepositoryImpl.kt:361`. **Asimetrie de topologie iOS/Android** |
| Control topologie | fără `syncGroup`, `routingHint`, `connectionRequestHandler`, `peerMetadata` | la fel | C |
| Abonamente | `users`, `rooms`, mesajele fiecărei camere publice nearhivate și private, **inclusiv camerele care nu sunt deschise pe ecran** | `users`, `rooms`; mesaje **doar pentru camera încărcată**, înlocuite fără `close()` | C `DittoService.swift:64–129`, `RepositoryImpl.kt:267–284`. Un Android pe alt ecran poate să nu fie releu pentru altă cameră |
| Scriere | fără `_id` → SDK generează unul nou la fiecare apel. Erorile doar `print`. Fără outbox | la fel | C ✓ |
| Recepție | observer, `removeDuplicates()` doar pentru emisii consecutive egale | observer, înlocuiește lista; fără dedup pe `_id` | C |
| Ordine | `ORDER BY createdOn` (șir, ceasul expeditorului) | la fel | C. Un ceas decalat reordonează conversația |
| „Livrat” | inexistent | inexistent | C |
| Prezență | `PeersListView`/`PresenceView` (DittoSwiftTools) | `DittoToolsViewer` | **?** dacă numără vizibili sau direcți: de observat în UI |
| Retenție | arhivare = `cancel()` + `EVICT` local; ștergere mesaj = `UPDATE` cu marcaj / `tombstone()` | arhivare/ștergere `TODO` | C. Fără TTL pe nicio platformă |
| Securitate | text și JPEG în clar în Ditto; „privat” = nume de colecție distribuit prin QR | la fel | C. Orice peer care a replicat colecția o poate citi |
| Fundal | `UIBackgroundModes`: `bluetooth-central`, `bluetooth-peripheral`; fără hook de lifecycle | fără foreground service, fără `sync.stop()` | C `Info.plist:16–20` ✓, `AndroidManifest.xml` ✓ |
| Interop | aceleași colecții `rooms`/`users`/mesaje publice; imaginea iOS omite `text` (Android → șir gol); `largeImageToken` doar pe iOS | doar `thumbnailImageToken` | C. Textul simplu este interoperabil |

## Constatări

1. **Nu există idempotență.** Fără `_id` stabil, `ON ID CONFLICT DO UPDATE` nu are efect. O retrimitere manuală produce două documente, iar receptorul le afișează pe amândouă. Pentru un martor de „o singură dată” se numără doar mesajele trimise o dată.
2. **Durabilitatea este a SDK-ului.** Mesajul există doar după ce `execute` se termină. O eroare se pierde în `print`. **?** dacă un kill între tap și commit pierde mesajul.
3. **Releul Android depinde de ecran.** Fără abonament la camera respectivă, Android nu e releu pentru ea. Testul A–B–C cu B = Samsung trebuie făcut cu B în aceeași cameră.
4. **Asimetrie.** Flag-ul `mesh_chooser_avoid_redundant_bluetooth=false` există numai pe Android. O diferență iOS↔Android poate veni din acest flag și nu doar din OS.
5. **Nu are confidențialitate față de relee.** Demo-ul nu poate servi drept martor pentru „releul nu citește”.

## Rulări propuse (A–E iPhone, F Samsung; 3 repetări; mesaje sintetice „D-<rulare>-<n>”; un singur parametru per rulare)

| ID | Condiție | Parametrul schimbat | Observă |
|---|---|---|---|
| D0 | A↔F, ambele online, camera publică implicită | — | timpul de apariție pe cronometru comun, ce afișează vizualizatorul de prezență |
| D1 | ca D0, Wi-Fi fără internet | internet | 10/10 în fiecare sens, timp sub 10 s |
| D2 | ca D1, Wi-Fi oprit | doar BLE | idem; tipul conexiunii din vizualizatorul de prezență |
| D3 | A↔B (iPhone↔iPhone) doar BLE | perechea | compară cu D2 (efectul OS vs flag) |
| D4 | kill A imediat după trimitere, relansare offline | proces | mesajul există la A? apare o dată la F? |
| D5 | relansare offline după prima autentificare | auth online | sync pornește? mesajele circulă? |
| D6 | A–B–C liniar, B în aceeași cameră, A↔C fără rută directă | releu | livrare la C prin B |
| D7 | ca D6, cu B (Android) pe alt ecran / altă cameră | abonamentul releului | livrarea cade? |
| D8 | ecranul lui A blocat 10 min, fundal, kill manual | starea aplicației | ce sosește în fundal vs după revenire |
| D9 | ceasul lui F decalat cu +5 min | ceas | ordinea afișată în conversație |

## Tabel de predare

| Ipoteză | Dovadă | Limită | Cost | Următorul test |
|---|---|---|---|---|
| Reîncercarea dublează mesajul | lipsește `_id`: `DittoService.swift:315–322`, `RepositoryImpl.kt:164–176` | doar cod | mic | D1: același text trimis de două ori → două bule |
| Android e releu numai pentru camera deschisă | abonamentul de mesaje se creează la încărcarea camerei: `RepositoryImpl.kt:267–284` | nu se știe dacă SDK păstrează abonamentul anterior fără `close()` | mediu (3 telefoane) | D6 vs D7 |
| Diferența iOS/Android poate fi de configurare, nu doar de OS | flag-ul de la `RepositoryImpl.kt:361` | efectul flag-ului nu este documentat | mic | D2 vs D3 |
| Mesh-ul offline nu depinde de un login reușit | login la lansare, cu sync care pornește oricum | nu e verificat | mic | D5 |
| În fundal, iOS livrează doar pe BLE | `UIBackgroundModes` BLE | iOS poate suspenda aplicația | mediu | D8 |
| Demo-ul nu poate fi martor de confidențialitate | text în clar: `DittoService.swift:315–319` | — | — | nu se testează. Se notează |
