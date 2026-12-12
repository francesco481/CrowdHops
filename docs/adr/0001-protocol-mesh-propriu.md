# ADR 0001 · Protocol mesh propriu ca transport

- **Stare:** acceptată
- **Data:** 12 decembrie 2026

## Context

Aplicația trebuie să ducă date între telefoane fără internet, prin oameni care nu se cunosc. În prima zi am avut trei variante care funcționau în paralel:

| Variantă | Ce face bine | Ce ne-a oprit |
|---|---|---|
| SDK comercial de sincronizare (Ditto) | Funcționa imediat pe iOS și Android. | Dependență externă mare, cu licență; are nevoie de internet la prima pornire; nu controlăm ce se stochează și ce se retransmite. |
| Transport direct propriu (BLE GATT, Nearby Connections, Multipeer) | Doar API-uri ale sistemului. | Dă pachetul doar vecinilor de moment. Nu are stocare în rețea, rezumate sau reluare. |
| Protocol propriu de stocare și retransmitere („mesh v1”) | Stocare la relee, rezumate, fragmente reluabile, stare înlocuibilă. Testat în simulare și cu vectori între patru implementări. | Cel mai nou; cel mai puțin rulat pe telefoane. |

Lucrul în paralel pe trei transporturi ne-a costat ore de integrare.

## Decizie

Aplicația folosește protocolul mesh v1 ca singur transport pe telefoane. SDK-ul comercial și transportul direct au fost scoase din cod.

Backendul vorbește numai cu interfața `MeshTransport`, deci schimbarea transportului nu atinge restul aplicației.

## Consecințe

- Nu mai există chei de configurat, internet la prima pornire sau dependență cu licență. Aplicația are doar cod al nostru și biblioteci deschise.
- Controlăm ce se stochează, cât timp și cu ce prioritate.
- Răspunderea pentru fiabilitatea radio este a noastră. Comportamentul în mulțimi mari este verificat doar în simulare.
- Codul nativ a rămas mic: legăturile Bluetooth LE ale protocolului, GPS-ul și busola.
- Nu mai există o cale de rezervă. Dacă protocolul are o problemă pe un telefon, nu avem alt transport la care să trecem.
