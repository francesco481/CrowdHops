<div align="center">

# 🎪 CrowdHops

### Îți găsești gașca la festival chiar și fără semnal

Telefoanele din mulțime își trec din aproape în aproape pozițiile și mesajele, criptate.<br/>
Fără internet. Fără cont. Fără server.

![Flutter](https://img.shields.io/badge/Flutter-Android%20%7C%20iOS-02569B?logo=flutter&logoColor=white)
![Offline](https://img.shields.io/badge/internet-nu%20este%20necesar-2ea44f)
![Bluetooth LE](https://img.shields.io/badge/re%C8%9Bea-Bluetooth%20LE%20mesh-0082FC?logo=bluetooth&logoColor=white)
![Criptare](https://img.shields.io/badge/criptare-cap%20la%20cap-8A2BE2)
![Teste](https://img.shields.io/badge/teste-133%20trecute-brightgreen)

[▶ Demo video](https://youtu.be/oVRboQXp_mk) · [📖 Documentație](docs/README.md) · [📱 Ghidul utilizatorului](docs/user-guide.md)

</div>

---

## 🤔 Problema

La un festival cu zeci de mii de oameni, rețeaua mobilă cedează exact când ai nevoie de ea. Mesajul „unde ești?” ajunge după o oră, iar pe prietenul rătăcit îl cauți pe jos.

## 💡 Ideea

Dacă antenele nu mai fac față, **mulțimea devine rețeaua**. Fiecare telefon cu CrowdHops duce mai departe, prin Bluetooth, pachetele celorlalți. Străinii dintre tine și prietenul tău îți transportă poziția, dar nu o pot citi.

```mermaid
flowchart LR
    A["📱 Tu"] -- "Bluetooth" --> S1["📱 un străin"]
    S1 -- "Bluetooth" --> S2["📱 alt străin"]
    S2 -- "Bluetooth" --> B["📱 Ana"]
    B -. "poziția Anei, criptată" .-> A
    style S1 stroke-dasharray: 5 5
    style S2 stroke-dasharray: 5 5
```

Cu cât sunt mai mulți oameni, cu atât rețeaua este mai deasă. Este o rețea care funcționează mai bine tocmai când celelalte cad.

## ✨ Ce poți face

| | Funcție | Cum arată |
|---|---|---|
| 🤝 | **Prieteni printr-un cod QR** | O scanare, față în față. Fără cont, fără număr de telefon. |
| 🗺️ | **Hartă fără internet** | Îți vezi prietenii pe hartă, cu vârsta fiecărei poziții. |
| 🧭 | **Radar** | O săgeată îți arată încotro să mergi și câți metri mai ai. |
| 💬 | **Chat criptat** | Mesaje private și de grup. Dacă nu e nimeni în jur, mesajul așteaptă și pleacă singur. |
| 🆘 | **SOS** | O apăsare lungă trimite poziția ta și fișa medicală tuturor telefoanelor din jur. |
| 👻 | **Mod invizibil** | Oprești trimiterea poziției oricând. |

## 🔒 Confidențialitate

- Pozițiile și mesajele sunt **criptate cap la cap**. Telefoanele care le transportă văd doar octeți.
- Poziția ta o văd **doar prietenii adăugați prin QR** și grupul tău.
- **Nu există server** și nici cont. Datele tale stau pe telefonul tău.
- Singura excepție, aleasă de tine: un SOS pleacă în clar, ca oricine să te poată găsi.

## ⚙️ Cum funcționează

```mermaid
flowchart TB
    UI["Interfața<br/>Hartă · Radar · Chat · SOS"]
    BE["Backendul de pe telefon<br/>criptare · rutare · stocare"]
    MESH["Protocolul mesh v1<br/>stochează · cară · predă"]
    BLE["Bluetooth LE"]
    UI --> BE --> MESH --> BLE
```

Am scris de la zero atât aplicația, cât și protocolul care duce datele între telefoane. Protocolul păstrează fiecare pachet până când întâlnește un telefon care nu îl are, trimite doar ce lipsește și înlocuiește pozițiile vechi cu cele noi, ca rețeaua să nu se aglomereze.

Detalii în [Arhitectură](docs/architecture.md) și [Protocolul mesh v1](docs/protocol/mesh-v1.md).

## 🚀 Pornire rapidă

**În browser, fără telefon** (rulează peste un simulator):

```bash
cd app
flutter pub get
flutter run -d chrome
```

**Pe telefon:**

```bash
cd app
./run-device.sh          # arată telefoanele conectate
./run-device.sh <ID>     # compilează și pornește aplicația
```

**Android, gata compilat:** [CrowdHops.apk](https://github.com/francesco481/CrowdHops/releases/latest/download/CrowdHops.apk)

Nu există chei sau fișiere de configurat. Pașii compleți sunt în [Ghidul de dezvoltare](docs/development.md).

## 📂 Ce este în repository

| Folder | Conținut |
|---|---|
| [`app/`](app) | Aplicația Flutter pentru Android și iOS |
| [`packages/mesh_core/`](packages/mesh_core) | Nucleul protocolului nostru mesh |
| [`tools/protocol-lab/`](tools/protocol-lab) | Implementarea de referință, simulatorul și vectorii de compatibilitate |
| [`landing/`](landing) | Pagina de prezentare |
| [`presentation/`](presentation) | Sursa prezentării; PDF-ul este [`CrowdHops-Prezentare.pdf`](CrowdHops-Prezentare.pdf) |
| [`docs/`](docs/README.md) | Documentația |

## 📖 Documentație

| | |
|---|---|
| 📱 [Ghidul utilizatorului](docs/user-guide.md) | Cum folosești aplicația, pas cu pas |
| 🏗️ [Arhitectura](docs/architecture.md) | Din ce este făcută și cum circulă datele |
| 📦 [Pachetele aplicației](docs/protocol/app-packets.md) | Formatele binare și criptarea |
| 📡 [Protocolul mesh v1](docs/protocol/mesh-v1.md) | Transportul din telefon în telefon |
| 🔐 [Securitate](docs/security.md) | Cine ce vede și care sunt limitele |
| 🛠️ [Ghid de dezvoltare](docs/development.md) | Rulare, teste, structura codului |

## ✅ Stare

| Verificare | Rezultat |
|---|---|
| Testele aplicației | 172 trecute |
| Testele nucleului de protocol | 23 trecute |
| Implementarea de referință | 54 de teste, 93 de verificări în scenariul cu șase telefoane |
| Compatibilitate între implementări | Plicurile produse în Dart, Java și Swift sunt deschise de implementarea de referință (Node) |

Ce nu este încă făcut este scris deschis în [limitările cunoscute](docs/architecture.md#10-limitări-cunoscute).
