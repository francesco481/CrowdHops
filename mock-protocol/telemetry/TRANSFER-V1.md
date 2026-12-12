# Transfer telemetrie v1

Mac-ul este central. Telefonul este periferic și expune serviciul
`4d534800-759b-4b6c-a475-6a6f66666c31`, controlul
`4d534801-759b-4b6c-a475-6a6f66666c31` (write cu răspuns) și datele
`4d534802-759b-4b6c-a475-6a6f66666c31` (notify). Nu fac parte din serviciul
de chat. Nu se includ aliasuri în advertising.

## Acord și protecție

Operatorul selectează un singur telefon, verifică asocierea în interfața
sistemului și pornește exportul explicit pe telefon și pe Mac. Telefonul
permite doar legături asociate și criptate, cu confirmare locală pentru
centralul conectat, la fiecare conexiune, înainte de a servi orice octet. În timpul dialogului telefonul poate
accepta abonamentul criptat și reține prima cerere fără notificare, apoi
răspunde după acord. Centralul acordă până la 90 s pentru conectare și
abonare și până la 90 s pentru prima pereche ATT/notify.
Controlul necesită scrieri criptate, iar datele necesită abonament criptat.
Mac-ul refuză continuarea dacă abonamentul ori scrierea eșuează. Pe iOS
exportatorul trebuie să folosească permisiunea writeEncryptionRequired și
proprietatea notifyEncryptionRequired. Pe Android sunt necesare verificarea
bond-ului și descriptor CCCD cu permisiune criptată. Dacă exportatorul nu
poate impune condițiile pe platformă, dezactivează exportul. CoreBluetooth
central nu expune starea criptării direct aplicației. Confirmarea locală
expiră la deconectare, anulare sau finalizare.

## Cadre

Toate numerele binare sunt fără semn, big-endian. Un write produce cel
mult o notificare. Centralul așteaptă și răspunsul ATT și notificarea
corespunzătoare înainte de a continua, indiferent de ordinea callback-urilor.
Pentru timeout sau eroare închide conexiunea, păstrează prefixul și reia
după o nouă autorizare. Valori în hexazecimal pentru opcodes.

| Control (write) | Date (notify) |
|---|---|
| `01 offset:u32 max:u16` | `81 offset:u32 payload`, fragment din manifest |
| `02 offset:u32 max:u16` | `82 offset:u32 payload`, fragment din snapshot |
| `03` | `83`, confirmare primită |
| `04` | `84`, transfer anulat |
| Cerere invalidă | `ff code:u8` |

Coduri de eroare: 01 versiune/stare, 02 acces refuzat, 03 interval/dimensiune,
04 snapshot indisponibil. Scrierile neautorizate pot primi refuz ATT direct.
Pentru o cerere 01 la offset zero, telefonul fixează un snapshot imuabil.
Manifestul are 38 octeți: versiune u8 (01), compresie u8 (00),
lungime u32 (0–16 MiB) și SHA-256 (32 octeți, hash al JSONL exact).
Compresia v1 este identity. max este între 1 și 512 octeți utili.
Telefonul trimite minimum dintre max, lungimea rămasă și capacitatea
curentă de notificare minus cele 5 octeți de antet. Pentru ATT MTU 23,
notificarea poate avea 20 octeți, dintre care 15 utili. Un răspuns
01/02 are payload nenul și offset egal cu cererea. Nu se cere fragment
la EOF. Telefonul trebuie să păstreze snapshot-ul stabil în cursul
conexiunii și să-l poată prezenta neschimbat după reconectare, cât timp
operatorul lucrează cu același export. Un manifest diferit înseamnă alt
snapshot și colectorul pornește prefixul acestuia de la zero.

După EOF, Mac verifică SHA-256 și publică atomic fișierul complet local
înainte de 03. Confirmarea 03 se referă la snapshot-ul sesiunii GATT și
confirmă scrierea locală a exportului, înainte de importul analitic.
La un eșec după publicare și înainte de 83, reconectarea verifică același
snapshot și repetă 03. Telefonul păstrează jurnalul indiferent de ACK.
Înregistrarea poate continua în jurnal în timpul transferului.

## Vectori sintetici

- Manifest gol: `010000000000e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855`.
- Cerere manifest cu 15 octeți: `0100000000000f`. Răspuns: `8100000000010000000000e3b0c44298fc1c149a`.
- Cerere manifest următor: `010000000f000f`. Răspuns: `810000000ffbf4c8996fb92427ae41e4649b934c`.
- Cerere manifest final: `010000001e000f`. Răspuns: `810000001ea495991b7852b855`.
- Pentru un snapshot sintetic cu prefixul UTF-8 `{"v":1,`: `02000000000007` → `82000000007b2276223a312c`. Dacă legătura cade aici, după același manifest se cere `0200000007000f`.
- Finalizare: `03` → `83`. Anulare: `04` → `84`.
