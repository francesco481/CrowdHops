# CrowdHops: planul echipei

> **Îți găsești prietenii la festival chiar și fără semnal.**
> Telefoanele din mulțime transmit pozițiile criptate din aproape în aproape.

| ⏰ Predare | 🎯 Ținta noastră | 👥 Echipa | 📱 Telefoane |
|---|---|---|---|
| **Duminică, 13 dec., 10:00** | **09:00** | 6 persoane, 3 MacBook-uri | 4 iPhone-uri |

**Documente:** [Contractul de date](docs/CONTRACT.md) · [Cum lucrăm](docs/WORKFLOW.md) · [Teste](docs/TESTE.md) · [Pipeline](docs/PIPELINE.md)

---

## 1. Ce construim

```mermaid
flowchart LR
    AI["Afiș + hartă"] -->|"AI, cu internet"| P["Pachet de festival<br/>și plan de grup"]
    P --> A["Telefonul A"]
    A <-->|"date criptate"| B["Telefonul unui străin"]
    B <-->|"date criptate"| C["Telefonul C"]
    C --> U["Radar, hartă, chat"]
    C -.->|"UWB, ultimii metri"| A
```

| Funcție | Ce vede utilizatorul | Etapă |
|---|---|---|
| **Grup prin QR** | Scanează codul și intră în grup | MVP |
| **Radar** | „Ana, 180 m, acum 2 min”, cu săgeată | MVP |
| **Harta festivalului** | Ultimele poziții ale prietenilor și punctul de întâlnire | Extins |
| **Găsire precisă (UWB)** | „Ana, 4,2 m” | Extins |
| **AI: pachet și plan de grup** | Programul festivalului și un plan comun, disponibile offline | Extins |
| **Chat de grup** | Mesaje criptate și răspunsuri rapide | Extins |
| **Anunțuri** | Mesaje semnate de organizator | Dacă e timp |

**Nu facem acum:** chat public, hartă cu străzi (MapLibre), Android, noduri fixe. Nodurile fixe apar în pitch ca pas următor.

---

## 2. Cine ce face

| Rol | Nume | Responsabilitate | Folder |
|---|---|---|---|
| 🍎 **M1: Mesh** | ______ | Ditto, sincronizare, chat | `ios/` |
| 🍎 **M2: Interfață** | ______ | Radar, hartă, design | `ios/` |
| 🍎 **M3: Grup și telefoane** | ______ | QR, testare, instalare, UWB | `ios/` |
| 🐧 **L1: Nucleu** | ______ | Criptare, model de date, calcule, model de mulțime | `core/` |
| 🐧 **L2: Simulare** | ______ | Noduri Node.js, măsurători, anunțuri | `sim/` |
| 🐧 **L3: AI și pitch** | ______ | Server AI, pachet de festival, prezentare, predare | `ai/`, `docs/` |

<details>
<summary><b>Telefoanele și rolul lor în teste</b></summary>

| Telefon | Model | Instalează | Rol |
|---|---|---|---|
| P1 | ______ | M1 | A |
| P2 | ______ | M1 | B (releu) |
| P3 | ______ | M2 | C |
| P4 | ______ | M3 | D / rezervă |

Notați modelul exact. Pentru UWB, considerăm SE și 16e incompatibile până verificăm.
</details>

---

## 3. Programul pe scurt

```mermaid
flowchart LR
    F0["Pregătire<br/>11:00"] --> F1["2 telefoane<br/>12:00"]
    F1 --> G1{"G1<br/>13:30"}
    G1 --> F2["4 telefoane<br/>13:30"]
    F2 --> F3["Test afară<br/>15:00"]
    F3 --> F4["MVP<br/>16:15"]
    F4 --> G2{"G2<br/>19:00"}
    G2 --> F5["Funcții noi<br/>19:00"]
    F5 --> F6["Simulare, finisare<br/>23:00"]
    F6 --> G3{"G3: fără funcții noi<br/>03:00"}
    G3 --> F7["Predare<br/>09:00"]
```

| Poartă | Întrebare | Dacă răspunsul e nu |
|---|---|---|
| **G1, 13:30** | Aplicația noastră trimite date între 2 telefoane, offline? | **T0 a trecut:** problema e în codul nostru, îl comparăm cu quickstart. **Nici T0 nu a trecut:** M1 încearcă Bridgefy, M3 Wi-Fi direct; decidem la 15:00 |
| **G2, 19:00** | Putem arăta evaluatorilor MVP-ul cap-coadă? | Nu începem funcții noi până nu merge |
| **G3, 03:00** | E stabil pe toate cele 4 telefoane? | Oprim funcția cu probleme din `FeatureFlags` |

⚠️ Evaluatorii trec pe la echipe **în timpul lucrului** și aleg maximum 11 finaliste. După G2, `main` trebuie să poată fi arătat oricând.

---

## 4. Task-uri

### Faza 0: pregătire · 11:00–12:00

| ID | Cine | Task |
|---|---|---|
| 0.1 | M1, M2, M3 | **Imediat:** Xcode 26.2+, cont Apple în Xcode, Developer Mode pe iPhone-uri |
| 0.2 | L2 | Cont Ditto, o singură bază de date, date de acces trimise pe canal privat |
| 0.3 | M1 | Proiectul Xcode, `DittoSwiftPackage`, permisiuni, moduri Bluetooth de fundal |
| 0.4 | L1 | Pachetul Swift `core/`, primul test trece |
| 0.5 | L3 | Întrebările pentru organizatori ([secțiunea 6](#6-de-întrebat-organizatorii-acum)). Creează `docs/declaratii.md` |
| 0.6 | Toți | Confirmarea [contractului de date](docs/CONTRACT.md) |

### Faza 1: două telefoane · 12:00–13:30

| ID | Cine | Task |
|---|---|---|
| 1.1 | M3 | **T0:** testul rapid cu aplicația demo Ditto ([pașii](docs/TESTE.md#t0-testul-rapid-cu-aplicația-demo-ditto)). Apoi îl ajută pe M1 |
| 1.2 | M1 | Aplicația minimă: trimite, primește, ecranul cu rețeaua din `DittoSwiftTools`. T1–T3 |
| 1.3 | M2 | Radar cu date false (`FakeTransport`) |
| 1.4 | L1 | Criptarea și exemplele comune de test pentru Swift și Node |
| 1.5 | L2 | Nod Node.js care citește și scrie `positions` |
| 1.6 | L3 | Primul pachet de festival generat din afiș și hartă |

### Faza 2: patru telefoane · 13:30–15:00

| ID | Cine | Task |
|---|---|---|
| 2.1 | M1 | T4–T5, blocarea legăturii A↔C |
| 2.2 | M3 | Creare grup și scanare QR |
| 2.3 | M2 | GPS și busolă reale |
| 2.4 | L1 | Distanță, direcție, vârsta poziției |
| 2.5 | L2 | Sincronizare Node ↔ iPhone |
| 2.6 | L3 | Planul de grup făcut cu AI |

### Test afară · 15:00–16:15

| ID | Cine | Task |
|---|---|---|
| 2.7 | M1, M3, L3 | **Cât e lumină:** T6, T7 și filmarea de rezervă |
| 2.8 | M2, L1, L2 | Continuă integrarea |

### Faza 3: MVP · 16:15–19:00

| ID | Cine | Task |
|---|---|---|
| 3.1 | M1, M2, M3 | Cap-coadă: creez grupul → prietenul scanează → îl văd pe radar printr-un releu |
| 3.2 | L1 | Conversia GPS → punct pe hartă (3 puncte de calibrare), formatul mesajelor |
| 3.3 | L3 | Imaginea hărții, punctele de calibrare, serverul AI |
| 3.4 | L2 | Pregătirea simulării: mai multe noduri pe același laptop |
| 3.5 | M3 | Tag `mvp`, instalare pe toate telefoanele |

### Faza 4: funcții noi · 19:00–23:00

| ID | Ore | Cine | Task | Prioritate |
|---|---|---|---|---|
| 4.1 | 19–21 | M2 | Harta cu ultimele poziții, zoom, punct de întâlnire | 1 |
| 4.2 | 19–22 | M3 | UWB între două telefoane | 1 |
| 4.3 | 21–23 | M2 + L3 | Pachetul AI și planul de grup în aplicație | 1 |
| 4.4 | 19–22 | M1 | Chat de grup și răspunsuri rapide | 2 |
| 4.5 | 22–23 | M3 | „Am nevoie de ajutor” și pauză la partajare | 2 |
| 4.6 | 19–23 | L1 | Modelul de mulțime | 2 |
| 4.7 | 19–22 | L2 | Simularea cu noduri reale: 5 → 20 → 50 | 2 |
| 4.8 | 22–23 | L2 + M1 | Anunțuri semnate | 3 |

### Faza 5: finisare · 23:00–03:00

| ID | Cine | Task |
|---|---|---|
| 5.1 | M1, M2, M3 | Buguri, design, T8–T13 |
| 5.2 | L1, L2 | Rezultatele simulării și graficele |
| 5.3 | L3 | Prezentarea, prima versiune completă |

**03:00–07:00, somn în ture:** minimum 3 ore de persoană. Cine prezintă doarme primul.

### Final · 07:00–10:00

| Ora | Ce facem |
|---|---|
| 07:00 | Retestare completă pe toate telefoanele, tag `final` |
| 08:00 | Trei repetiții cronometrate, de maximum 4 minute |
| **09:00** | **Predarea**, după [lista de verificare](docs/WORKFLOW.md#predarea) |
| 09:00–10:00 | Rezervă. Telefoane la 100% |

---

## 5. Dacă rămânem în urmă

**Tăiem în ordinea asta:** anunțuri → simularea cu 50 de noduri → chat → UWB → planul de grup.

**Nu tăiem:** criptarea, testul A→B→C (T5), radarul, pachetul de festival făcut cu AI (AI e obligatoriu), video-ul de rezervă.

---

## 6. De întrebat organizatorii acum

- [ ] Putem folosi un SDK public, dar cu cod închis (Ditto), dacă îl declarăm?
- [ ] Putem porni un hotspot propriu pentru teste și demo?
- [ ] Când trec evaluatorii pe la echipe?
- [ ] Putem proiecta pe scenă ecranul unui iPhone?
- [ ] Ce conturi GitHub trebuie să primească acces la repo-ul privat?

---

## 7. Demo: maximum 4 minute

| Timp | Ce arătăm |
|---|---|
| 0:30 | **Problema:** ai pierdut grupul și nu ai semnal |
| 0:40 | **AI:** din afiș și hartă iese planul grupului, salvat pe telefon |
| 1:15 | **Mesh:** mod avion. A apare pe harta lui C prin B. Oprim B, se întrerupe. Îl repornim, revine |
| 0:45 | **Găsirea:** un jurat își găsește „prietenul” din sală cu UWB |
| 0:50 | **Cifre și ce urmează:** teste reale, simulare, noduri fixe ale organizatorului |

**Suntem transparenți:** pozițiile simulate sunt marcate pe ecran. Ditto mută datele; noi am construit grupurile, criptarea, radarul, harta, găsirea precisă și partea de AI.

---

## 8. Riscuri

| Risc | Ce facem |
|---|---|
| Xcode nu e gata la timp | Începem pe Mac-ul care îl are deja |
| Contul Apple gratuit limitează instalările | Împărțim telefoanele pe cele 3 Mac-uri |
| Bluetooth instabil în sala plină | Repetăm T5 în sală seara; avem video de rezervă |
| iOS oprește sincronizarea în fundal | Ținem aplicația deschisă în demo și o spunem |
| GPS slab în sală | Poziții simulate, marcate; UWB pentru partea live |
| Prea mulți oameni pentru BLE | ~5.000 de oameni ar depăși viteza BLE. Prezentăm soluția: zone și actualizări mai rare |

---

## Surse tehnice

[Ditto Swift](https://docs.ditto.live/sdk/latest/install-guides/swift) ·
[Ditto Node.js](https://docs.ditto.live/sdk/latest/install-guides/js) ·
[Controlul conexiunilor](https://docs.ditto.live/sdk/latest/sync/handling-connection-requests) ·
[Transporturi](https://docs.ditto.live/sdk/latest/sync/customizing-transport-configurations) ·
[Exemple Ditto](https://github.com/getditto/quickstart) ·
[DittoSwiftTools](https://github.com/getditto/DittoSwiftTools) ·
[Regulament](https://hackstage.ai/rules)
