# Transporturi pentru Mesh Chat · sugestii

Stare la 2026-12-12. Protocolul v1 e independent de transport. Fiecare legătură are aceeași interfață: `linkUp(mtu) · receive · pull(buget) · linkDown`. Un telefon poate avea simultan legături BLE și Wi-Fi. Evenimentele au ID unic, deci un mesaj sosit pe două căi apare o singură dată.

## Ce avem acum

| Transport | Stare | Dovadă |
|---|---|---|
| BLE (CoreBluetooth / Android GATT), central + periferic | funcționează între iPhone și Android, 2–4 telefoane | probe fizice P1–P2 în `STATUS-MESH.md`, jurnale §9 |
| LAN TCP (cadre `len u16 ‖ cadru`) | implementat în nucleu (`mesh_core/lib/src/transport_tcp.dart`), probă Node↔Dart pe loopback | `scenarios/lan-probe.js`, `bin/lan_probe.dart` |
| Wi-Fi Direct / Multipeer / Wi-Fi Aware | neimplementate | — |

## Variante Wi-Fi

| Variantă | Compatibilitate | Viteză / rază (estimat) | Limite |
|---|---|---|---|
| LAN (Wi-Fi existent) | toți, inclusiv iPhone ↔ Android | foarte rapid; acoperirea routerului | cere infrastructură; rețelele de eveniment au des izolare între clienți; pe iPhone descoperirea multicast cere entitlement Apple, iar Bonjour (`NSBonjourServices`) merge fără |
| Wi-Fi Direct | Android ↔ Android | rapid, 50–100 m | indisponibil pe iPhone |
| Multipeer Connectivity (AWDL) | iPhone ↔ iPhone | rapid, 30–60 m | indisponibil pe Android |
| Wi-Fi Aware (NAN) | Android ↔ Android; iPhone doar pe iOS recent și hardware compatibil | rapid, fără router | interop iPhone–Android neverificat, de testat pe telefoanele echipei |
| BLE | toți | zeci de KB/s; 5–30 m în mulțime, 30–80 m afară | lent pentru volume mari; marginea razei produce reconectări |

## Recomandare

1. **BLE mereu pornit.** Asigură descoperirea, consumul mic și interop universal. Rămâne calea de bază.
2. **Wi-Fi doar ca accelerator, în modul AUTO**, ales după volum, latență, debit, stabilitate, baterie și durata contactului, cu histerezis. Comutarea reia doar fragmentele lipsă (fragmente canonice de 128 B, `have_mask`).
3. **Ordinea implementării:**
   1. **LAN în aplicație.** Transportul TCP există deja; lipsește descoperirea (Bonjour pe iOS, NSD pe Android) plus un comutator „LAN opțional”. Trebuie verificat pe loc dacă rețeaua sălii permite trafic între clienți.
   2. **Multipeer** pentru iPhone ↔ iPhone (API public Apple).
   3. **Wi-Fi Direct** pentru Android ↔ Android.
   4. **Wi-Fi Aware.** Întâi inventarul de suport pe telefoanele echipei, apoi un prototip.
4. **Deduplicare între transporturi.** Aceeași regulă ca la BLE: un telefon este identificat după identitatea din prezență (tip 8) sau după ID-ul efemer, nu după legătură. Se trimite pe calea cea mai bună, iar celelalte rămân de rezervă.

## Îmbunătățiri BLE propuse (din probele de azi)

- **Prag de semnal la conectare** (de exemplu RSSI > −90 dBm, cu histerezis): mai puține legături rupte la marginea razei și mai puțină baterie.
- **Coded PHY (Long Range)** pe Android ↔ Android, pentru rază mai mare. CoreBluetooth nu expune alegerea PHY-ului, deci pe iPhone nu se poate garanta.
- **Mai puține fragmente duplicate.** În modul `sync`, mai mulți vecini împing același eveniment. Se poate reduce prin INV→REQ pentru vecinii care nu sunt destinatari finali.
- **Fundal și ecran blocat.** Probe separate (§8.5), fără promisiunea conectivității continue pe iOS.

## Testul din sală (≈1.200 de oameni)

Aplicația rămâne deschisă pe ecran, telefoanele se distribuie prin sală, se trimit mesaje numerotate, iar cineva face o probă de mers spre capăt și înapoi. Jurnalele §9 se colectează la final (fără text). Dacă se adaugă LAN, rulările BLE ONLY și BLE+LAN se compară pe aceeași sarcină.
