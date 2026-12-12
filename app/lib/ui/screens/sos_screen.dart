import 'package:flutter/material.dart';
import '../../domain/models.dart';
import '../../services/mesh_service.dart';
import '../theme/crowdhops_theme.dart';

class SosScreen extends StatefulWidget {
  final MeshSnapshot snapshot;
  final MeshService service;

  const SosScreen({
    super.key,
    required this.snapshot,
    required this.service,
  });

  @override
  State<SosScreen> createState() => _SosScreenState();
}

class _SosScreenState extends State<SosScreen>
    with SingleTickerProviderStateMixin {
  late final AnimationController _holdCtrl;
  late final TextEditingController _bloodCtrl;
  late final TextEditingController _allergiesCtrl;
  late final TextEditingController _condCtrl;
  late final TextEditingController _contactCtrl;
  bool _saved = false;

  @override
  void initState() {
    super.initState();
    final card = widget.snapshot.me.medicalCard;
    _bloodCtrl = TextEditingController(text: card.bloodType);
    _allergiesCtrl = TextEditingController(text: card.allergies);
    _condCtrl = TextEditingController(text: card.conditions);
    _contactCtrl = TextEditingController(text: card.emergencyContact);

    _holdCtrl = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 3),
    )..addStatusListener((status) {
        if (status == AnimationStatus.completed) {
          _holdCtrl.reset();
          widget.service.triggerSos();
        }
      });
  }

  @override
  void dispose() {
    _holdCtrl.dispose();
    _bloodCtrl.dispose();
    _allergiesCtrl.dispose();
    _condCtrl.dispose();
    _contactCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final sos = widget.snapshot.sos;
    final me = widget.snapshot.me;
    final telemetry = widget.snapshot.telemetry;

    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        Card(
          color: sos.active
              ? CrowdHopsColors.red.withValues(alpha: 0.14)
              : CrowdHopsColors.surface,
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Column(
              children: [
                const Text(
                  'PRIORITATE P0 • BYPASS RELEU BATERIE • ED25519 SEMNAT',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                    color: CrowdHopsColors.red,
                  ),
                ),
                const SizedBox(height: 14),
                if (!sos.active) ...[
                  GestureDetector(
                    onTapDown: (_) => _holdCtrl.forward(from: 0),
                    onTapUp: (_) => _holdCtrl.reset(),
                    onTapCancel: () => _holdCtrl.reset(),
                    child: AnimatedBuilder(
                      animation: _holdCtrl,
                      builder: (_, __) {
                        final left =
                            (3 * (1 - _holdCtrl.value)).ceil().clamp(1, 3);
                        final holding = _holdCtrl.isAnimating;
                        return Stack(
                          alignment: Alignment.center,
                          children: [
                            SizedBox(
                              width: 170,
                              height: 170,
                              child: CircularProgressIndicator(
                                value: holding ? _holdCtrl.value : 1.0,
                                strokeWidth: 6,
                                color: CrowdHopsColors.red,
                                backgroundColor:
                                    CrowdHopsColors.red.withValues(alpha: 0.2),
                              ),
                            ),
                            Container(
                              width: 154,
                              height: 154,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: CrowdHopsColors.red
                                    .withValues(alpha: holding ? 0.35 : 0.18),
                              ),
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  const Icon(Icons.warning_amber_rounded,
                                      size: 36, color: Colors.white),
                                  const SizedBox(height: 4),
                                  Text(
                                    holding ? '${left}s...' : 'HOLD SOS',
                                    style: const TextStyle(
                                      fontSize: 22,
                                      fontWeight: FontWeight.w900,
                                      color: Colors.white,
                                    ),
                                  ),
                                  Text(
                                    holding
                                        ? 'Nu ridica degetul'
                                        : 'Ține apăsat 3 sec',
                                    style: const TextStyle(
                                        fontSize: 11, color: Colors.white70),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        );
                      },
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'Anti-declanșare din buzunar. Trimite coordonatele (dx: ${me.delta.dx}m, dy: ${me.delta.dy}m), bateria (${telemetry.batteryPct}%) și fișa medicală.',
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                        fontSize: 12, color: CrowdHopsColors.muted),
                  ),
                ] else ...[
                  const Icon(Icons.shield, size: 42, color: CrowdHopsColors.red),
                  const SizedBox(height: 8),
                  Text(
                    'SOS ACTIV — PACHET ${sos.lastPacketId}',
                    style: const TextStyle(
                        fontSize: 18, fontWeight: FontWeight.w900),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Direcționat spre ${sos.nearestSecurityZone} (${sos.nearestSecurityDistM} m) • ${sos.hopsToGateway} hop-uri până la Gateway',
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontSize: 13),
                  ),
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: CrowdHopsColors.red,
                        foregroundColor: Colors.white,
                      ),
                      onPressed: widget.service.cancelSos,
                      child: const Text('Anulează Alerta SOS (Sunt în siguranță)'),
                    ),
                  ),
                ],
                const SizedBox(height: 10),
                const Text(
                  'Nu înlocuiește apelul de urgență 112 acolo unde există semnal celular.',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 11, color: CrowdHopsColors.muted),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(13),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text(
                      'FIȘĂ MEDICALĂ OFFLINE',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: CrowdHopsColors.muted,
                      ),
                    ),
                    if (_saved)
                      const Text(
                        'Salvat',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: CrowdHopsColors.green,
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _bloodCtrl,
                        decoration:
                            const InputDecoration(labelText: 'Grupă sangvină'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: _allergiesCtrl,
                        decoration: const InputDecoration(labelText: 'Alergii'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: _condCtrl,
                  decoration:
                      const InputDecoration(labelText: 'Condiții medicale'),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: _contactCtrl,
                  decoration:
                      const InputDecoration(labelText: 'Contact urgență'),
                ),
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: CrowdHopsColors.neon,
                      foregroundColor: Colors.black,
                    ),
                    onPressed: () {
                      widget.service.updateMedicalCard(
                        MedicalCard(
                          bloodType: _bloodCtrl.text,
                          allergies: _allergiesCtrl.text,
                          conditions: _condCtrl.text,
                          emergencyContact: _contactCtrl.text,
                        ),
                      );
                      setState(() => _saved = true);
                    },
                    child: const Text('Salvează local pe telefon'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
