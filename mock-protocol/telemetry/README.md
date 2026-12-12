# Telemetrie mesh pe Mac

Din `investigatie/`, deschide `Start-Mesh-Dashboard.command` sau rulează
`./Start-Mesh-Dashboard.command --demo` pentru fixture. Python 3 este
necesar. Colectorul cere un SDK macOS cu Swift și permisiunea Bluetooth
acordată terminalului dacă macOS o solicită. Starea rămâne locală în
`telemetry/.local/`. Serverul ascultă exclusiv pe `127.0.0.1:8765`.
Serverul livrează HTML, CSS, JS și date direct de pe Mac.

## Import și export

- iPhone — în exportator salvează JSONL în Files, apoi copiază pe Mac
  prin Finder → telefon → Files, dacă aplicația expune File Sharing.
  Alege o destinație locală din Files. Disponibilitatea depinde de app.
- Android — exportă în Downloads, conectează prin USB și selectează File
  Transfer. Copiază JSONL de pe Android cu un client MTP disponibil
  local sau cu `adb pull` dacă telefonul de test are debugging USB deja
  autorizat. Folosește aliasurile A–F în notițe.
- Import din Finder/Terminal — rulează colectorul local sau din terminal
  `./Start-Mesh-Dashboard.command --import physical "/cale/export.jsonl"`.
  Calea se interpretează relativ la directorul de apel. Codul 2 la import
  semnalează linii invalide sau conflicte. Observațiile valide sunt salvate.
  Codul 1 semnalează eșecul operației.
- Export — din `telemetry/`, `python3 telemetry.py export json` sau
  `python3 telemetry.py export csv`. Redirecționează ieșirea într-un
  fișier local dacă ai nevoie de o copie. Butoanele din dashboard
  descarcă HTML autonom și grafice PNG.

## Colectare BLE și proba fizică

1. Dezactivează Wi-Fi pe Mac și Wi-Fi/date mobile pe telefoane. Lasă
   Bluetooth pornit. Înregistrează un run nou cu Mac-ul deconectat.
   Notează doar tipul probei și aliasurile.
2. Oprește generarea și fixează exportul pe A. Asociază cu Mac prin fluxul
   platformei. Activează advertising-ul dedicat pe un singur telefon.
   Rulează `./Start-Mesh-Dashboard.command --collect`, confirmă cu
   `DA`, apoi aprobă conexiunea curentă pe telefon.
3. Pentru resume, întrerupe linkul înainte de terminare, pornește din nou
   colectorul și reautorizează același snapshot. Colectorul păstrează
   prefixul în `.local/ble/`. După verificare publică JSONL în același
   director și raportează octeții GATT aplicație pentru fiecare încercare.
   Suma încercărilor include reluările, fără antetele radio/ATT.
4. Repetă succesiv pentru A–F. Importă fișierul complet al fiecărui telefon
   din `.local/ble/` cu `--import physical`, apoi repetă importul.
   Compară numărul de observații noi și dublurile. Deschide dashboard-ul
   și verifică replay-ul, aliasurile și referința de ceas folosită.
5. Contraprobe — refuză autorizarea, activează două exportatoare și testează
   exportul după schimbarea snapshot-ului. Notează rezultatul pentru
   fiecare încercare, inclusiv ce nu a putut fi măsurat.

Colectorul folosește API-urile publice CoreBluetooth pentru
[abonament](https://developer.apple.com/documentation/corebluetooth/cbperipheral/setnotifyvalue(_:for:))
și [dimensiunea scrierii](https://developer.apple.com/documentation/corebluetooth/cbperipheral/maximumwritevaluelength(for:)).
Exportatorul aplică [protecția notificărilor](https://developer.apple.com/documentation/corebluetooth/cbcharacteristicproperties/notifyencryptionrequired)
și [protecția scrierilor](https://developer.apple.com/documentation/corebluetooth/cbattributepermissions/writeencryptionrequired).

## LAN opțional și monitorizare live

Pentru o probă LAN separată, un operator poate trimite un snapshot prin
SSH către importator, folosind numai un serviciu SSH deja autorizat și
verificând cheia gazdei după configurația echipei. Cu calea absolută a
checkout-ului pe Mac, comanda este de forma

```sh
ssh mac-test 'python3 /cale/checkout/investigatie/telemetry/telemetry.py import --kind physical -' < export.jsonl
```

Pornește `./Start-Mesh-Dashboard.command --live` dacă vrei ca dashboard-ul
să recitească stocarea locală la 3 secunde. Transferă periodic snapshot-uri
prin fluxul ales, importă-le și urmărește datele noi. Browserul rămâne pe
loopback. Aceasta este monitorizare prin snapshot-uri, cu inițiere și
acord explicite, fără captură radio continuă. Într-o probă LAN,
`wc -c < export.jsonl` măsoară octeții de telemetrie ai exportului pe
încercare, separat de octeții mesh. Înregistrează separat overhead-ul
transportului dacă îl măsori la un alt nivel. Dashboard-ul clasifică
evenimentele TX cu `traffic=telemetry` separat. Nu însuma aceleași
măsurători la niveluri diferite.

## Interpretare

„Fără afișare observată” se raportează la mesajele create în captură și
la selecția din dashboard. Pentru un verdict de livrare sunt necesare
lista destinatarilor așteptați și un termen de observare. Legăturile din
replay provin din link_up și link_down observate până la cursor. Urmele
mesajelor provin din evenimente raportate. Restul traseului este necunoscut.
Referința comună include doar observațiile cu incertitudine delimitată.
Pentru boot-uri independente selectează ceasul local din replay. Bateria
afișează probe înregistrate. Estimarea consumului suplimentar cere martor.

## Verificări locale

Din `telemetry/`:

```sh
PYTHONDONTWRITEBYTECODE=1 python3 -m unittest -v
node test_metrics.mjs
node test_dashboard.mjs
swiftc -module-cache-path /tmp/mesh-telemetry-swift-cache Transfer.swift TransferProbe.swift -o /tmp/mesh-telemetry-probe
/tmp/mesh-telemetry-probe
```
