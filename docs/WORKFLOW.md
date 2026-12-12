# Cum lucrăm

## Drumul unui task

```mermaid
flowchart LR
    T["Iau un task"] --> B["Branch scurt"]
    B --> C["Cod + test local"]
    C --> V{"Verificarea<br/>manuală trece?"}
    V -->|nu| C
    V -->|da| PR["PR mic"]
    PR --> R["Verifică perechea"]
    R --> M["Merge în main"]
    M --> D["Test pe telefon"]
```

1. **Iau un singur task** din [PLAN.md](../PLAN.md#4-task-uri) și anunț ID-ul pe canalul echipei.
2. **Branch:** `<rol>/<id>-<nume>`, de exemplu `m2/4.1-harta`.
3. **PR mic**, ideal sub 300 de linii. Titlu: `[4.1] Harta cu ultimele poziții`.
4. **Squash merge** după [verificarea manuală](#verificarea-manuală-înainte-de-pr) și acordul perechii. Ștergem branch-ul.

**Integrăm cel puțin o dată la 2 ore**, chiar dacă funcția e încă oprită din `FeatureFlags`.

## Verificarea manuală, înainte de PR

Nu avem pipeline automat. Autorul verifică local, în câteva minute, și scrie în PR ce a rulat.

| Am modificat | Verific |
|---|---|
| `ios/` | Compilează și pornește pe un iPhone |
| `core/` | `swift test` trece |
| `sim/` sau `ai/` | Testele din folder trec |
| Criptarea sau `docs/vectors/` | Trec **și** testele Swift (L1), **și** cele Node (L2) |
| Orice | Mă uit prin `git diff main` să nu conțină chei |

Cei fără Mac nu pot compila aplicația. Dacă o schimbare din `core/` afectează `ios/`, **M2 compilează branch-ul înainte de merge**.

## Cine verifică pe cine

| Pereche | De ce |
|---|---|
| M1 ↔ M3 | Mesh, grup, telefoane |
| M2 ↔ L1 | Interfața folosește calculele din `core/` |
| L2 ↔ L3 | Simulare, server AI |

- Dacă perechea nu răspunde în **10 minute**, autorul face merge singur, dacă verificarea manuală a trecut.
- **Excepție:** [contractul de date](CONTRACT.md) cere mereu acordul lui L1 și M1.

## Când e gata un task

- [ ] Merge pe un **iPhone real**, dacă atinge aplicația
- [ ] Are test automat, dacă e logică în `core/`, `sim/` sau `ai/`
- [ ] Nu strică demo-ul de pe `main`
- [ ] Nu conține chei
- [ ] Bibliotecile noi și uneltele AI sunt trecute în `docs/declaratii.md`

## Regulile pentru `main`

- **Nimeni nu face push direct pe `main`.** E o regulă între noi: pe un repo privat gratuit, GitHub s-ar putea să nu o poată impune.
- După G2, `main` trebuie să poată fi arătat oricând.
- Dacă `main` se strică, **întâi dăm revert**, apoi reparăm pe branch.
- Tag-uri: `mvp` la 19:00, `demo-N` după fiecare versiune testată, `final` la 07:00.
- Pe telefoane instalăm **doar din tag-uri**. M3 ține evidența versiunilor.

## Funcțiile care se pot opri

Fiecare funcție nouă are un comutator în `FeatureFlags.swift`: `map`, `uwb`, `chat`, `plan`, `announcements`. Dacă una face probleme înainte de demo, o oprim fără să umblăm la restul.

## Ca să nu ne călcăm pe picioare

- Fiecare modifică doar folderul lui. Pentru altul, întrebăm întâi.
- **Doar M1 modifică proiectul Xcode** (`.xcodeproj`). Folosim foldere sincronizate, ca fișierele noi să nu modifice proiectul.
- M2 lucrează cu `FakeTransport` și nu așteaptă după mesh.
- Cine e blocat **30 de minute** cere ajutor.

## Ditto, la fel pentru toți

- Fiecare Mac are propriul Bundle ID (`ro.crowdhops.m1`), dar **aceeași bază de date**.
- Oprim sincronizarea prin cloud, înainte de `ditto.sync.start()`. Internetul rămâne necesar la prima autentificare.

```swift
ditto.updateTransportConfig { $0.connect.webSocketURLs.removeAll() }
```

## Cheile

| Ce | Unde stă |
|---|---|
| Datele Ditto | `.env` local, ignorat de git |
| Cheia AI | Doar pe serverul AI, **niciodată în aplicație** |
| Cheia privată a organizatorului | Doar la L2 |

Dacă o cheie ajunge în git, **o înlocuim imediat**. Ștergerea din ultimul commit nu ajunge.

## Lucrul cu agenți AI

Începem fiecare sesiune cu:

> Citește `PLAN.md`, `docs/CONTRACT.md` și `docs/WORKFLOW.md`. Lucrez la task-ul **[ID]**, rolul **[rol]**. Modifică doar folderul **[folder]**. Nu schimba contractul de date și nu pune chei în cod. Scrie teste pentru logică. La final, spune ce ai verificat și ce nu.

Citim diff-ul înainte de PR. Autorul răspunde pentru cod, chiar dacă l-a scris un agent.

## Sincronizări

**5 minute, în picioare: 13:30 · 16:15 · 19:00 · 23:00 · 07:00.** Fiecare spune ce a terminat, ce urmează și ce îl blochează.

## Predarea

L3 răspunde, M3 verifică.

- [ ] Link către repo, **cu acces de citire pentru juriu și organizator** (repo-ul e privat)
- [ ] README actualizat: cel vechi descrie încă aplicația SOS
- [ ] Prezentarea și video-ul demo
- [ ] `docs/declaratii.md`: biblioteci (inclusiv Ditto și `DittoSwiftTools`), seturi de date, unelte AI, ce a fost generat cu AI
- [ ] Nicio cheie în repo sau în istoric
- [ ] Tag `final`, aceeași versiune pe toate telefoanele
- [ ] Trimis la **09:00**, confirmare primită
