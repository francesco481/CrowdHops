# Securitate și confidențialitate

CrowdHops trimite pozițiile și mesajele unor oameni prin telefoanele altor oameni. Documentul arată ce vede fiecare participant, cum sunt protejate datele și unde sunt limitele. Formatele exacte sunt în [Pachetele aplicației](protocol/app-packets.md) și [Protocolul mesh v1](protocol/mesh-v1.md).

## 1. Principii

1. **Nimeni nu trebuie crezut pe cuvânt.** Orice telefon din mulțime poate fi al unui curios. Un releu primește doar octeți pe care nu îi poate citi.
2. **Două straturi, cu roluri diferite.** Transportul duce plicuri; aplicația criptează cap la cap. Stratul de transport nu este cel care ține secretul.
3. **Cheile se schimbă față în față.** Prietenia și grupul pornesc de la un cod QR arătat în persoană.
4. **Poziția nu pleacă niciodată în clar**, cu o singură excepție aleasă de utilizator: SOS.
5. **Fără conturi și fără server.** Nu există o bază de date centrală care să poată fi spartă sau cerută.

## 2. Cine ce vede

| Informație | Prietenul | Membrul grupului | Releul (un străin) | Oricine în raza Bluetooth |
|---|---|---|---|---|
| Textul unui mesaj direct | Da | Nu | Nu | Nu |
| Textul unui mesaj de grup | — | Da | Nu | Nu |
| Poziția ta | Da | Da | Nu | Nu |
| Cui îi scrii | — | — | Nu | Nu |
| Că un pachet este al tău | Da | Da | Parțial (vezi §6) | Parțial |
| Beaconul: baterie aproximativă, număr de vecini | Da | Da | Da | Da |
| Un SOS: nume, poziție, fișă medicală | Da | Da | **Da** | **Da** |
| O alertă oficială | Da | Da | Da | Da |

## 3. Chei

```mermaid
flowchart TB
    Seed["Sămânța identității<br/>32 de octeți aleatorii, generată pe telefon"]
    Seed --> Sign["Cheie de semnare Ed25519<br/>SOS, deconectare, ieșire din grup"]
    Seed -->|HKDF| DH["Cheie X25519<br/>mesaje directe"]
    Seed -->|"HMAC, la 15 minute"| Eph["Identificator efemer<br/>beacon"]
    Squad["Cheia de grup<br/>32 de octeți aleatorii"] -->|HKDF| Enc["Cheie AES-256-GCM<br/>mesaje și poziții de grup"]
    Org["Cheia publică a organizatorului<br/>fixată în aplicație"] --> Ver["Verificarea alertelor oficiale"]
```

| Cheie | Unde se naște | Cum ajunge la alții |
|---|---|---|
| Identitatea (Ed25519 + X25519) | Pe telefon, la prima pornire | Doar partea publică, prin codul QR de prieten. |
| Cheia de grup | Pe telefonul care creează grupul | Prin codul QR de invitație, care **conține secretul**. |
| Cheia organizatorului | La organizator (`app/tool/organizer_keygen.dart`) | Partea publică este fixată în aplicație. Partea privată nu este în repository. |

Schimbarea numelui din profil generează o identitate nouă și o cheie de grup nouă. Înainte de asta, telefonul anunță prietenii și grupurile, semnat cu vechea identitate, că pleacă.

## 4. Mecanisme

### 4.1 Mesaje directe

Fiecare mesaj este criptat cu o cheie obținută din două schimburi X25519: unul cu o cheie efemeră nouă și unul între cheile pe termen lung ale celor doi prieteni. Doar destinatarul poate decripta, iar decriptarea reușită dovedește cine a trimis. Releul nu vede nici expeditorul (identificatorul din antet se schimbă la fiecare mesaj), nici destinatarul (eticheta de destinatar poate fi calculată doar de cei doi).

### 4.2 Mesaje și poziții de grup

AES-256-GCM cu o cheie derivată din cheia de grup. Antetul pachetului este autentificat: un releu nu poate schimba tipul, expeditorul sau momentul fără ca decriptarea să eșueze.

### 4.3 Poziția

- Beaconul public nu conține coordonate.
- Antetul niciunui pachet nu conține coordonate, cu excepția SOS.
- Poziția pleacă doar criptată, către grup și către fiecare prieten.
- În modul invizibil nu pleacă deloc.
- Un prieten care retransmite poziția altcuiva nu este mutat pe hartă: expeditorul este recunoscut după cheie, nu după telefonul care a livrat pachetul.
- Pozițiile mai vechi decât ultima primită și cele datate în viitor sunt ignorate.

### 4.4 SOS

SOS-ul inversează regula, intenționat: poartă poziția, numele și fișa medicală în clar, pentru că oricine îl primește trebuie să poată ajuta. Este semnat, iar pachetul conține cheia publică a expeditorului, verificată față de identificatorul din antet. Astfel, orice telefon îl poate verifica, iar un falsificator nu poate trimite un SOS în numele altcuiva.

### 4.5 Alerte oficiale

Sunt acceptate doar dacă semnătura se verifică față de cheia publică a organizatorului, fixată în aplicație. O alertă nesemnată sau semnată cu altă cheie nu ajunge pe canalul oficial.

### 4.6 Protecția rețelei

- **Limită de rată pe expeditor:** un telefon care inundă rețeaua este ignorat local, fără server.
- **Dubluri:** fiecare pachet este prelucrat o singură dată.
- **Semnături invalide:** pachetul este aruncat și nu este retransmis.
- **Cadre malformate:** validare strictă, verificată cu zeci de mii de cadre aleatorii.

## 5. Codurile QR

| Cod | Conține un secret? | Ce se întâmplă dacă îl vede un străin |
|---|---|---|
| Codul de prieten | Nu | Poate trimite o cerere de prietenie. Utilizatorul trebuie să o accepte. |
| Invitația în grup | **Da** | Poate citi mesajele și pozițiile grupului. |

**Codul de siguranță.** După adăugarea unui prieten, ambele telefoane afișează un cod de 8 cifre calculat din cheile celor doi. Dacă cele două coduri sunt identice, nimeni nu a înlocuit o cheie pe drum. Verificarea contează mai ales la cererea de prietenie dintr-o singură scanare: cheile celui care a scanat sosesc prin rețea, iar codul de siguranță este dovada că sunt ale lui.

## 6. Model de amenințări

| Amenințare | Protecție | Limită cunoscută |
|---|---|---|
| Un releu citește mesaje sau poziții | Criptare cap la cap | — |
| Un releu modifică un pachet | Antet autentificat, etichetă GCM, semnătură | Poate refuza să îl ducă mai departe. Alte telefoane îl duc. |
| Cineva urmărește un telefon după beacon | Identificator efemer, schimbat la 15 minute | În interiorul celor 15 minute, beaconul este legabil. |
| Cineva urmărește un telefon după pachete | Mesajele directe ascund expeditorul și destinatarul | Pachetele de grup poartă un identificator stabil al expeditorului (4 octeți), vizibil releelor. |
| Un străin se dă drept prieten | Chei schimbate față în față, cod de siguranță | Utilizatorul trebuie să compare codul. |
| SOS fals în numele altcuiva | Semnătură legată de identificatorul expeditorului | Oricine poate trimite un SOS în nume propriu. |
| Alertă oficială falsă | Cheia organizatorului fixată în aplicație | Securitatea depinde de păstrarea cheii private a organizatorului. |
| Inundarea rețelei | Limită de rată, cote de stocare, evacuare | Un atacator cu radio poate consuma spațiu pe relee. |
| Cod de invitație fotografiat | Avertisment; se arată doar față în față | Cheia de grup nu se poate revoca fără un grup nou. |
| Telefon pierdut sau furat | Stocarea securizată a sistemului pentru contacte și chei de grup | Sămânța identității și istoricul sunt în baza de date a aplicației, protejată doar de sistemul de operare. |

## 7. Limite pe care le cunoaștem

- Construcția criptografică nu a fost revizuită de un specialist. Folosim doar primitive consacrate, prin biblioteca `cryptography`, dar combinarea lor este a noastră.
- Nu există secret în avans (forward secrecy) pentru mesajele de grup: cine află cheia grupului poate citi și mesajele vechi pe care le-a înregistrat.
- Ieșirea dintr-un grup nu schimbă cheia grupului.
- Grupul purtător al transportului are o cheie publică. Este o alegere, nu o scăpare: transportul nu ascunde nimic, doar duce.
- Metadatele rămân parțial vizibile: mărimea pachetelor, momentul și, pentru pachetele de grup, un identificator de expeditor.
- Aplicația nu este un înlocuitor pentru 112.
