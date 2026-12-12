# Simulare locală CrowdHops

Din rădăcina proiectului, cu Node.js 20+ și fără dependențe externe:

```sh
cd sim
npm start
npm test
```

Dacă PowerShell blochează npm, folosește `node src/demo.js` și `node --test`.

A și C împart o cheie aleatorie temporară. B are propria cheie.
Singurele legături sunt A–B și B–C. A publică trei poziții simulate.
C vede prima, păstrează prima cât timp B este oprit și primește a treia după repornire.

FakeTransport propagă imediat fiecare document prin nodurile conectate.
Nu există stocare persistentă, recuperare a mesajelor pierdute sau model radio.
Rezultatele verifică logica locală. Testul T5 necesită separat telefoane reale.
Compatibilitatea cu Swift se va verifica folosind docs/vectors/crypto.json de la L1.
