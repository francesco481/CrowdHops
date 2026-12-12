# Status telemetrie

## 1. Contract BLE

- Implementat — TRANSFER-V1.md cu UUID-urile §9, acord, legătură criptată, fragmente, SHA-256, resume și ACK.
- Verificat — documentele de pornire recitite. Validarea executabilă a vectorilor urmează cu colectorul.
- Comenzi — `cat` pentru AGENTS.md, TASK-DITTO.md și cele patru fișiere de skill (0). Verificarea statusului Claude a indicat că fișierul nu exista încă.
- Netestat — interop și radio.
- Integrare — exportatorul iOS/Android poate prelua acum contractul. Aplică protecția GATT și reconfirmă local fiecare conexiune.
- Următorul pas — colector Swift și probă de întrerupere.

## 2. Colector macOS

- Implementat — CoreBluetooth central, selecție pe un singur telefon, timeout, prefix persistent, SHA-256, publicare atomică, ACK după publicare și octeți GATT TX/RX separați.
- Verificat — build cu SDK macOS și probă sintetică de resume, corupere și ACK după reconectare.
- Comenzi — `swiftc Transfer.swift Collector.swift …` (0), build și rulare `TransferProbe` (0). Vectorul SHA-256 gol recalculat cu Python (0).
- Netestat — permisiunea la rulare, pairing și radio A–F.
- Blocaj fizic — necesită exportatorul telefonului și probă coordonată.
- Următorul pas — import tranzacțional, fixture și API local.

## 3. Import și stocare

- Implementat — profil strict documentat, SQLite/WAL, deduplicare cheie §9, conflicte și număr de linii invalide, proveniență fixă per sesiune, export JSON/CSV și fixture sintetic A–B–F.
- Verificat — 27 observații acceptate în fixture. Probe pentru reimport, restart, gol, proveniență incompatibilă, chei duplicate și linii invalide.
- Comenzi — `telemetry.py … import --kind synthetic synthetic.jsonl` (0), `python3 -m unittest -v` (0).
- Netestat — export real. Integrare — profilul câmpurilor opționale este în SCHEMA.md.
- Următorul pas — dashboard, replay, exporturi grafice și verificarea launcherului.

## 4. Dashboard și replay

- Implementat — server loopback, overview, inspector, comparație, topologie, replay filtrabil și export HTML/PNG.
- Verificat — numitorii, clasele de trafic, alinierea, incertitudinea și refuzul latenței între ceasuri independente pe fixture.
- Comenzi — `node test_metrics.mjs` (0).
- Netestat la această etapă — browser și lansator.
- Următorul pas — verificare integrată și instrucțiuni de probă fizică.

## 5. Lansare și verificarea fluxului Codex2

- Implementat — lansator executabil pentru dashboard, demo, import manual, colectare BLE și monitorizare explicită. README descrie Files/Finder, USB Android, import LAN prin SSH deja autorizat, proba A–F și contraprobe. SSH este opțional și dashboard-ul rămâne pe loopback.
- Verificat — fixture A–B–F: 27 observații, 27 dubluri la reimport și zero observații noi. Exporturile JSON și CSV conțin 27 de observații. Acoperire sintetică 1/2 mesaje, latență estimată 150 ms pentru perechea observată, 480 B TX date, 25 B control și 55 B telemetrie.
- Comenzi (0) — `bash -n Start-Mesh-Dashboard.command`, `node --input-type=module --check < app.js`, `node test_metrics.mjs`, `node test_dashboard.mjs`, `python3 -m unittest -q` (3 teste), import și reimport CLI, export CLI JSON/CSV cu aserțiuni, `plutil -lint Collector-Info.plist`, build colector și `TransferProbe`.
- Verificare refuz — `printf 'NU\n' | Collector --collect …` (2), verificarea absenței directorului (0).
- Blocaj mediu — `telemetry.py serve --port 18765 --live` (1). Un bind direct pe 127.0.0.1 a confirmat `PermissionError [Errno 1]` (1). Rutele și politica Host au trecut cu server substituit. Controalele au trecut cu DOM și fetch simulate.
- Netestat — ascultare HTTP efectivă și randare/descărcare în browser, transfer LAN efectiv, permisiuni Bluetooth la rulare, pairing, interop BLE, export de pe telefon și proba fizică A–F cu Wi-Fi oprit.
- Integrare — exportatorul preia TRANSFER-V1.md și SCHEMA.md. Păstrează același snapshot la reconectare și verifică protecția GATT înainte de a livra octeți. Pentru latență între telefoane, include câte un bound de drift în probele clock și folosește aceeași referință.
- Următorul pas — rulează lansatorul într-un terminal macOS cu acces loopback, apoi urmează proba din README cu exportatorul telefonului.
