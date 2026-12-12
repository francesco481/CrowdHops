# Profil de import §9

Câmpurile obligatorii sunt v, session, node, boot, seq, mono_us, event.
Session, boot și msg sunt tokenuri sintetice alfanumerice, cu _ sau -,
de 1–64 caractere. Node și peer sunt aliasuri A–F. Numerele întregi
încap exact în JavaScript. Lipsa unui câmp opțional înseamnă indisponibil.
Valori nule, chei duplicate și câmpuri necunoscute sunt respinse.

Start poate conține app_version (ex. 1.0.0), protocol_version (întreg),
mode (auto, ble, aware, direct, lan), config cu message_count, duration_s,
rate_hz, message_bytes, position_interval_s, seed, routing (cluster,
leaderless, flooding) și lifecycle (foreground, background, locked,
suspended, terminated, relaunched, low_power). State acceptă aceleași
stări lifecycle. Role acceptă member, relay, backup, none. Cluster este
un număr sintetic 0–9999. lost este contorul monotonic de evenimente pe
care jurnalul sursă declară că le-a pierdut în boot-ul curent.

Clock conține offset_us și uncertainty_us împreună. Un nou clock se
aplică de la mono_us al observației în același boot. Incertitudinea se
extinde cu drift_ppm dacă este furnizat. Dashboard-ul folosește un prag
de analiză de 50 ms per capăt și afișează intervalul rezultat. Ceasul
monoton permite latența locală doar pentru același boot. RTT rămâne
disponibil și fără estimare de offset.

Proveniența synthetic, simulation sau physical este declarată la import
și rămâne fixă per sesiune. Liniile invalide produc contoare, fără
salvarea conținutului respins. Conflictele păstrează prima observație.
Schema nu poate certifica originea tokenurilor, deci exportatorul trebuie
să emită numai tokenuri de laborator, niciodată identificatori permanenți.
