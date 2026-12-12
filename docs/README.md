# Documentația CrowdHops

| Document | Pentru cine | Ce găsești |
|---|---|---|
| [Ghidul utilizatorului](user-guide.md) | Oricine folosește aplicația | Cum adaugi prieteni, cum îi găsești, cum scrii, cum ceri ajutor. |
| [Arhitectura](architecture.md) | Dezvoltatori, evaluatori | Straturile aplicației, componentele, fluxurile principale, limitările cunoscute. |
| [Pachetele aplicației](protocol/app-packets.md) | Dezvoltatori | Octeții beaconului și ai pachetului, criptarea, codurile QR. |
| [Protocolul mesh v1](protocol/mesh-v1.md) | Dezvoltatori | Transportul nostru: plicuri, cadre de legătură, stări, limite, Bluetooth LE. |
| [Securitate și confidențialitate](security.md) | Evaluatori, dezvoltatori | Cine ce vede, chei, model de amenințări, limite. |
| [Ghid de dezvoltare](development.md) | Dezvoltatori | Pornire, opțiuni de compilare, structura codului, teste, unelte, declarații. |

## Decizii de arhitectură

| Nr. | Decizie |
|---|---|
| [0001](adr/0001-protocol-mesh-propriu.md) | Protocol mesh propriu ca transport |
| [0002](adr/0002-doua-straturi-de-protectie.md) | Criptarea cap la cap rămâne în aplicație |
| [0003](adr/0003-pozitia-ca-stare-inlocuibila.md) | Poziția este stare înlocuibilă, nu mesaj |
| [0004](adr/0004-o-singura-baza-de-cod.md) | O singură bază de cod, cu nativ doar pentru radio și senzori |

## De unde începi

```mermaid
flowchart LR
    Q{"Ce vrei să afli?"}
    Q -->|"Cum folosesc aplicația"| U["Ghidul utilizatorului"]
    Q -->|"Cum este construită"| A["Arhitectura"]
    Q -->|"Cât de sigură este"| S["Securitate"]
    Q -->|"Cum o rulez și o modific"| D["Ghid de dezvoltare"]
    A --> P1["Pachetele aplicației"]
    A --> P2["Protocolul mesh v1"]
```
