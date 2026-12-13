import 'package:flutter/material.dart';
import '../../backend/protocol/wire_codec.dart';
import '../../domain/l10n.dart';
import '../../domain/models.dart';
import '../../services/mesh_service.dart';
import '../theme/crowdhops_theme.dart';
import '../widgets/micro_interactions.dart';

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
  final TextEditingController _noteCtrl = TextEditingController();

  /// What was written when the SOS went out, shown while it is active.
  String _sentNote = '';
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
          final note = _noteCtrl.text.trim();
          setState(() => _sentNote = note);
          widget.service.triggerSos(description: note);
          _noteCtrl.clear();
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
    _noteCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final sos = widget.snapshot.sos;
    final l10n = L10n(widget.snapshot.me.language);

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
                if (!sos.active) ...[
                  TextField(
                    controller: _noteCtrl,
                    maxLength: WireCodec.kSosDescriptionChars,
                    minLines: 1,
                    maxLines: 2,
                    textCapitalization: TextCapitalization.sentences,
                    decoration: InputDecoration(
                      labelText: l10n.sosNoteLabel,
                      hintText: l10n.sosNoteHint,
                    ),
                  ),
                  const SizedBox(height: 14),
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
                                  PopNumberText(
                                    holding ? '${left}s...' : 'SOS',
                                    style: const TextStyle(
                                      fontSize: 22,
                                      fontWeight: FontWeight.w900,
                                      color: Colors.white,
                                    ),
                                  ),
                                  Text(
                                    holding
                                        ? l10n.dontLift
                                        : l10n.hold3Sec,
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
                    l10n.sosDescription,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                        fontSize: 12.5, color: CrowdHopsColors.muted),
                  ),
                ] else ...[
                  const SwapIcon(
                      icon: Icons.shield, size: 42, color: CrowdHopsColors.red),
                  const SizedBox(height: 8),
                  Text(
                    l10n.sosActiveTitle,
                    style: const TextStyle(
                        fontSize: 19, fontWeight: FontWeight.w800),
                  ),
                  // What is actually known, never "delivered": on this
                  // phone's disk, then held by N phones nearby.
                  const SizedBox(height: 6),
                  Text(
                    sos.custodyCount > 0
                        ? l10n.sosHeldBy(sos.custodyCount)
                        : sos.saved
                            ? l10n.sosSavedLocal
                            : l10n.sosSending,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                        fontSize: 12.5, color: CrowdHopsColors.muted),
                  ),
                  if (_sentNote.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Text(
                      '„$_sentNote”',
                      textAlign: TextAlign.center,
                      style: const TextStyle(fontSize: 13),
                    ),
                  ],
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: CrowdHopsColors.red,
                        foregroundColor: Colors.white,
                      ),
                      onPressed: widget.service.cancelSos,
                      child: Text(l10n.cancelSos),
                    ),
                  ),
                ],
                const SizedBox(height: 10),
                Text(
                  l10n.emergency112,
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 11, color: CrowdHopsColors.muted),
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
                    Text(
                      l10n.medicalCardTitle,
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    if (_saved)
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const SwapIcon(
                            icon: Icons.check_circle_rounded,
                            size: 14,
                            color: CrowdHopsColors.mint,
                          ),
                          const SizedBox(width: 4),
                          PopNumberText(
                            l10n.saved,
                            style: const TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: CrowdHopsColors.mint,
                            ),
                          ),
                        ],
                      ),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _bloodCtrl,
                        decoration: InputDecoration(labelText: l10n.bloodType),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: _allergiesCtrl,
                        decoration: InputDecoration(labelText: l10n.allergies),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: _condCtrl,
                  decoration: InputDecoration(labelText: l10n.medicalConditions),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: _contactCtrl,
                  decoration: InputDecoration(labelText: l10n.emergencyContact),
                ),
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.white,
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
                    child: Text(l10n.saveOnPhone),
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
