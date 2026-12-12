# Teste pe dispozitive reale

## Regula de bază

**Mod avion → repornim Bluetooth și Wi-Fi → nu ne conectăm la nicio rețea Wi-Fi.**

Altfel, datele pot trece prin rețeaua sălii sau prin cloud și credem degeaba că mesh-ul merge.

## Rezultate

Completați imediat după test. Cifrele intră direct în pitch.

| # | Test | Trece dacă | Cine | Rezultat |
|---|---|---|---|---|
| **T0** | **Aplicația demo Ditto, 2 telefoane, offline** | **Mesajele din camera publică ajung în ambele sensuri** | M3 | |
| T1 | Aplicația noastră, 2 telefoane, cu internet | Datele ajung în ambele sensuri | M1 | |
| **T2** | **Aplicația noastră, 2 telefoane, offline** | **10 din 10 actualizări ajung, sub 10 s fiecare** | M1 | |
| T3 | Aplicația închisă și repornită offline | Se reconectează fără internet | M1 | |
| T4 | 4 telefoane, offline | Fiecare le vede pe celelalte 3 | M1 | |
| **T5** | **A→B→C, cu A↔C blocat** | **C primește de la A; dacă oprim B, nu mai primește** | M1 | |
| T6 | Afară, 2 telefoane | Notăm distanța maximă: câmp deschis / printre oameni | M3 | |
| T7 | Afară, A→B→C prin distanță reală | C primește de la A doar prin B | M3 | |
| T8 | Telefon blocat în buzunar, 10 minute | Notăm ce se întâmplă; nu ne blochează | M3 | |
| T9 | Baterie | Notăm procentele consumate într-o oră | M3 | |
| T10 | UWB în condițiile de demo | Distanța apare; verificăm și în mod avion | M3 | |
| T11 | Harta, în 3 locuri cunoscute afară | Punctul cade la cel mult ~20 m de locul real | M2 | |
| T12 | Chat A→B→C, offline | C citește mesajul; B nu îl poate citi | M1 | |
| T13 | Anunț cu semnătură greșită | Aplicația îl ignoră | L2 | |

## T0: testul rapid cu aplicația demo Ditto

Ne spune dacă Ditto merge offline pe telefoanele noastre, înainte să scriem cod.

1. Clonăm [demoapp-chat](https://github.com/getditto/demoapp-chat) **în afara** proiectului nostru.
2. Copiem `.env.template` în `.env` și completăm cele 3 valori de la L2.
3. În Xcode 26.2+ schimbăm *Team* și *Bundle Identifier*, apoi instalăm pe P1 și P2.
4. Deschidem aplicația **o dată cu internet**, pentru autentificare.
5. Aplicăm regula de bază de mai sus.
6. Scriem în **camera publică** și verificăm legătura în Presence Viewer.

**Limită: 30 de minute pentru compilare.** Apoi trecem la exemplul Swift din [quickstart](https://github.com/getditto/quickstart). Repo-ul e arhivat și e doar un test: **nu copiem cod din el**.

## T5: cum blocăm legătura A↔C

1. Fiecare telefon își pune rolul (`A`, `B`, `C`) în `peerMetadata`.
2. `connectionRequestHandler` răspunde `.deny` pentru perechea A–C și `.allow` în rest.
3. Regula se pune pe **ambele** telefoane.

## Simulare, după G2

| | A. Noduri Ditto reale (L2) | B. Model de mulțime (L1) |
|---|---|---|
| **Ce e** | Telefoane virtuale în Node.js, pe laptopuri | Program simplu, fără Ditto |
| **Scară** | 5 → 20 → 50 | 100 → 1.000 → 5.000 de oameni |
| **Răspunde la** | Aplicația face față mai multor noduri? | De câți oameni cu aplicația e nevoie? |
| **Nu arată** | Cum se comportă Bluetooth în mulțime | Comportamentul real al lui Ditto |

**Pentru A:**
- întâi verificăm că mai multe instanțe pot rula pe același laptop, fiecare cu folderul ei de date;
- impunem legăturile prin TCP, ca să formăm lanțuri, nu o rețea în care toți văd pe toți;
- folosim hotspot propriu, dacă organizatorii îl permit.

**Pentru B:** raza măsurată la T6, pierderi, viteza BLE (~20 kB/s), procentul de oameni cu aplicația.

**Măsurăm:** poziții ajunse (%), întârziere (mediană și p95), salturi, trafic per telefon.

**În pitch separăm clar ce am măsurat pe telefoane de ce am simulat.**
