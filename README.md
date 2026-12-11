# CrowdHops

# Festival mesh SOS app: technical summary

Dec 11, 2026

## Technologies

The core stack is Core Bluetooth for the mesh, MapLibre for the offline map, Noise/MLS-style encryption, and a small MQTT/HTTPS backend for the organizer dashboard. Figures and links come from memory and were not re-opened; verify before presenting.

| Layer | Choice | Link |
| --- | --- | --- |
| Phone-to-phone radio | Core Bluetooth (BLE, L2CAP). The only dependable background option on iOS. | [docs](https://developer.apple.com/documentation/corebluetooth) |
| Fast burst transfer | Multipeer Connectivity (BLE + peer Wi-Fi, Apple-only, about 8 peers, foreground-oriented) | [docs](https://developer.apple.com/documentation/multipeerconnectivity) |
| New in iOS 26 | Wi-Fi Aware (check supported devices and OS versions) | [docs](https://developer.apple.com/documentation/wifiaware) |
| Close-range finding | Nearby Interaction (UWB) | [docs](https://developer.apple.com/documentation/nearbyinteraction) |
| Offline map | MapLibre Native with PMTiles/MBTiles from OpenStreetMap (MapKit has no real offline mode) | [MapLibre](https://maplibre.org/maplibre-native/), [PMTiles](https://docs.protomaps.com/pmtiles/), [Planetiler](https://github.com/onthegomap/planetiler) |
| Crypto | CryptoKit or libsodium; Noise Protocol for hops and pairing; MLS or a sender key for the group key | [CryptoKit](https://developer.apple.com/documentation/cryptokit), [Noise](https://noiseprotocol.org), [MLS RFC 9420](https://www.rfc-editor.org/rfc/rfc9420), [OpenMLS](https://github.com/openmls/openmls) |
| Wire format | Protobuf or CBOR, packets under about 180 bytes to fit one BLE write |  |
| Gateway uplink | HTTPS or MQTT, APNs push for announcements | [MQTT](https://mqtt.org) |
| Backend and dashboard | Supabase (Postgres/PostGIS, realtime) and a Next.js dashboard with MapLibre | [Supabase](https://supabase.com) |
| Reference code | Bitchat (Swift BLE mesh with Noise) | [GitHub](https://github.com/permissionlesstech/bitchat) |
| Related projects | Meshtastic (LoRa), Briar, Berty | [Meshtastic](https://meshtastic.org), [Briar](https://briarproject.org), [Berty](https://berty.tech) |

Biggest technical risk: iOS limits BLE in the background (throttled advertising, required scan filters, state restoration). Test it in the first hour; see [Apple's background BLE guide](https://developer.apple.com/library/archive/documentation/NetworkingInternetWeb/Conceptual/CoreBluetooth_concepts/CoreBluetoothBackgroundProcessingForIOSApps/PerformingTasksWhileYourAppIsInTheBackground.html).

## Licences and legal

You need an Apple Developer account and several Info.plist permissions; BLE and Wi-Fi need no radio licence. Location data brings GDPR duties.

| Item | Notes | Link |
| --- | --- | --- |
| Apple Developer Program | About $99/year. Needed for TestFlight and long-lived device builds. | [link](https://developer.apple.com/programs/) |
| Info.plist permissions | Bluetooth, Location, Local Network, background modes (bluetooth-central, bluetooth-peripheral, location) |  |
| Critical Alerts entitlement | Lets an SOS override silent mode. Apple must approve the request. | [request](https://developer.apple.com/contact/request/notifications-critical-alerts-entitlement/) |
| App Review | Safety apps and always-on location get scrutiny. Add a "not a replacement for 112" disclaimer. | [guidelines](https://developer.apple.com/app-store/review/guidelines/) |
| Encryption export | Declare ITSAppUsesNonExemptEncryption; standard crypto usually qualifies for an exemption | [link](https://developer.apple.com/documentation/security/complying-with-encryption-export-regulations) |
| GDPR | Location is personal data: consent, short retention, a data-processing agreement with organizers | [gdpr.eu](https://gdpr.eu) |
| Map data | OSM is ODbL (attribution required); MapLibre is BSD-3 | [OSM](https://www.openstreetmap.org/copyright) |
| Open-source code | Check each licence before copying. Meshtastic is GPL (viral). Bitchat is, I believe, public domain; verify. |  |
| Radio spectrum | BLE and Wi-Fi are unlicensed ISM bands. LoRa is licence-free with duty-cycle limits (about 1% in EU868). |  |
| Offline Protocol SDK | Commercial. Ask about pricing, per-user fees and what you may modify. | [link](https://www.offlineprotocol.com/technology/mesh-networking) |

## Protocols and speeds

BLE is the right main transport: payloads are about 130 bytes, so even 10 KB/s is plenty, and latency, battery and reliability matter more than throughput. Speeds are rough real-world figures; a dense crowd will be worse.

| Protocol | Raw speed | Realistic on iPhone | Range | Fit |
| --- | --- | --- | --- | --- |
| BLE 4.2 / 5 (1M PHY) | 1 Mbps | About 10–100 KB/s (L2CAP best) | 10–30 m in a crowd | Main transport |
| BLE 5 Coded PHY | 125–500 kbps | Not controllable by iOS apps | Up to about 4× further | Not usable |
| Multipeer Connectivity | Wi-Fi class | 1–10+ MB/s in good conditions, about 8 peers, weak in background | 30–60 m | Map or tile bursts |
| Wi-Fi Aware | 100+ Mbps | New API; verify | 50–100 m | Experimental |
| Bluetooth SIG Mesh | 1 Mbps (BLE) | Not exposed on iOS | n/a | Not usable |
| LoRa | 0.3–50 kbps | Needs external hardware (for example ESP32) | 1–10 km | Stretch goal |

**Routing ideas to cite or implement**

- Baselines: flooding, Epidemic, Spray-and-Wait.
- Delay-tolerant: [PRoPHET RFC 6693](https://www.rfc-editor.org/rfc/rfc6693), [Bundle Protocol v7 RFC 9171](https://www.rfc-editor.org/rfc/rfc9171).
- Classic ad-hoc: [AODV RFC 3561](https://www.rfc-editor.org/rfc/rfc3561), [OLSR RFC 3626](https://www.rfc-editor.org/rfc/rfc3626).
- Geographic (your core idea): GPSR, greedy forwarding toward last-known coordinates.
- Cluster leader election: Bully algorithm, lowest-ID or highest-battery rule, WCA.

## Offline Protocol SDK

Treat the [Offline Protocol mesh SDK](https://www.offlineprotocol.com/technology/mesh-networking) as an option, not a given: its page was not read for this summary. Answer these in the first 2 hours.

1. Does it work in the iOS background, and how well?
2. Can you plug in your own routing (geographic, cluster leader), or is it fixed?
3. Is there end-to-end encryption, and who holds the keys?
4. What are the price and licence terms?
5. Can you hook in your own gateway and uplink logic?
6. Does it support Android as well as iOS?

Recommendation: put your own `Transport` interface in front of it. You can then swap between the SDK, raw Core Bluetooth and an in-memory simulator, which protects you if the SDK does not fit.

## Simulation

The iOS Simulator has no Bluetooth, so simulate the routing logic in software and confirm radio behaviour on real phones.

| Layer | Tool | Purpose |
| --- | --- | --- |
| Logic simulation (best value) | Your Swift routing code on an in-memory `Transport` with simulated range, packet loss and mobility; 100–1000 nodes in unit tests | Proves routing, cluster election, delivery rate |
| Research simulators | [The ONE](https://akeranen.github.io/the-one/) (delay-tolerant networks), [ns-3](https://www.nsnam.org), [OMNeT++](https://omnetpp.org), Python with [SimPy](https://simpy.readthedocs.io) or [Mesa](https://mesa.readthedocs.io) | Charts for the pitch |
| Crowd mobility | Random waypoint or Lévy walk with stage and gate attractors; [SUMO](https://eclipse.dev/sumo) for pedestrians | Realistic movement |
| Real devices | 4–8 iPhones via TestFlight; Xcode GPX files for fake GPS | The only true BLE test |
| Debug tools | nRF Connect or LightBlue; Apple PacketLogger (Additional Tools for Xcode, [downloads](https://developer.apple.com/download/all/)) | See what is on the air |
| Bad network | Network Link Conditioner (Xcode tools) | Slow or no data |

Metrics to report: delivery ratio, latency by hop count, overhead (transmissions per message) against flooding, and battery drain per hour.

## 20-hour plan

The plan builds the simulator first, then real BLE, then encryption, map, SOS and the pitch. If time runs short, cut Wi-Fi Aware, LoRa, UWB and MLS (use a pre-shared group key). Do not cut the simulator, the encryption or the real-phone test.

| Hours | Goal | Deliverable |
| --- | --- | --- |
| 0–2 | Evaluate the Offline Protocol SDK; run a Core Bluetooth background test on 2 phones; decide build or buy | Go/no-go note |
| 2–4 | Define the packet format (group ID, type, TTL, geo-hint, sequence number); write the `Transport` protocol and in-memory simulator | Project skeleton |
| 4–8 | Routing: flooding baseline, then geo-directed forwarding with cluster leaders; run simulations | Comparison graphs |
| 8–11 | BLE transport on real phones: advertise, scan, L2CAP link; test with 3–4 phones | Message crosses 2+ hops |
| 11–13 | Crypto: group key, encrypted location and messages, signed SOS | Relays cannot read content |
| 13–15 | Offline map with MapLibre and PMTiles of one festival area; friends' last-known positions with age | Map screen |
| 15–17 | SOS button, gateway mode, MQTT/HTTPS backend, minimal organizer dashboard with announcements | End-to-end SOS demo |
| 17–19 | Field test, crowd-density test, battery measurement, bug fixing | Real metrics |
| 19–20 | Pitch: architecture diagram, simulation graphs, demo video, privacy and legal slide | Final deck |

## Risks and extras

The main risks are iOS background limits and battery drain; the main differentiators are geographic routing, cluster leaders, organizer integration and encrypted location.

**Risks to address in the pitch**

- iOS background BLE limits.
- Battery drain: adaptive scan duty cycles, location updates every 30–60 s.
- Radio congestion in a dense crowd.
- Spoofed or false SOS: signatures and rate limits.
- Metadata leaks to relays: rotate BLE identifiers.
- Bridgefy was publicly broken on security; search the paper "Mesh Messaging in Large-scale Protests: Breaking Bridgefy" and cite it as a lesson.

**Product extras**

- Pre-download the map by QR code or Wi-Fi at the gate.
- Ghost mode to stop sharing location.
- Organizer crowd-density heatmap from anonymized data only.
- Group "meet here" pins and low-battery alerts.
- SOS countdown to prevent accidental triggers.

**Competitors to compare against:** Bitchat, Bridgefy, Meshtastic, Find My.
