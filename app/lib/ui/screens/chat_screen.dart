import 'package:flutter/material.dart';
import '../../domain/geo.dart';
import '../../domain/models.dart';
import '../../services/mesh_service.dart';
import '../theme/crowdhops_theme.dart';

class ChatScreen extends StatefulWidget {
  final MeshSnapshot snapshot;
  final MeshService service;

  const ChatScreen({
    super.key,
    required this.snapshot,
    required this.service,
  });

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  static const _quickStatuses = [
    'Ajung în 5 min',
    'La Bar #4',
    'Față Main Stage',
    'Baterie mică!',
  ];

  final _controller = TextEditingController();
  bool _showVibe = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _send() {
    final text = _controller.text.trim();
    if (text.isEmpty) return;
    widget.service.sendSquadMessage(text);
    _controller.clear();
  }

  @override
  Widget build(BuildContext context) {
    final snapshot = widget.snapshot;
    final officialAlerts = snapshot.messages
        .where((m) => m.type == PacketType.officialAlert)
        .toList();
    final latestOfficial =
        officialAlerts.isNotEmpty ? officialAlerts.last : null;
    final chatMessages = snapshot.messages
        .where((m) =>
            m.type == PacketType.squadChat ||
            m.type == PacketType.sos ||
            m.type == PacketType.lostPhone)
        .toList();

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
          child: Container(
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              color: CrowdHopsColors.surface,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: CrowdHopsColors.border),
            ),
            child: Row(
              children: [
                Expanded(
                  child: _SegBtn(
                    label: 'Chat Squad',
                    active: !_showVibe,
                    onTap: () => setState(() => _showVibe = false),
                  ),
                ),
                Expanded(
                  child: _SegBtn(
                    label: 'Baruri & Vibe',
                    active: _showVibe,
                    onTap: () => setState(() => _showVibe = true),
                  ),
                ),
              ],
            ),
          ),
        ),
        if (!_showVibe) ...[
          if (latestOfficial != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: CrowdHopsColors.verified.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(
                      color: CrowdHopsColors.verified.withValues(alpha: 0.28)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Row(
                      children: [
                        Icon(Icons.verified,
                            size: 14, color: CrowdHopsColors.verified),
                        SizedBox(width: 6),
                        Text(
                          'Beach, Please! Official',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: CrowdHopsColors.verified,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(latestOfficial.text,
                        style: const TextStyle(fontSize: 13)),
                  ],
                ),
              ),
            ),
          Expanded(
            child: ListView.separated(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
              itemCount: chatMessages.length,
              separatorBuilder: (_, __) => const SizedBox(height: 8),
              itemBuilder: (_, idx) {
                final m = chatMessages[idx];
                final isMine = m.senderId == snapshot.me.id;
                final isSos = m.type == PacketType.sos;

                return Align(
                  alignment: isMine && !isSos
                      ? Alignment.centerRight
                      : Alignment.centerLeft,
                  child: Container(
                    constraints: const BoxConstraints(maxWidth: 300),
                    padding: const EdgeInsets.symmetric(
                        horizontal: 13, vertical: 10),
                    decoration: BoxDecoration(
                      color: isSos
                          ? CrowdHopsColors.red.withValues(alpha: 0.16)
                          : isMine
                              ? null
                              : CrowdHopsColors.surface2,
                      gradient: isMine && !isSos
                          ? CrowdHopsColors.dmGradient
                          : null,
                      borderRadius: BorderRadius.circular(18),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (!isMine)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 3),
                            child: Text(
                              m.senderName,
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: isSos
                                    ? const Color(0xFFFCA5A5)
                                    : CrowdHopsColors.muted,
                              ),
                            ),
                          ),
                        Text(m.text, style: const TextStyle(fontSize: 14)),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
          SizedBox(
            height: 34,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              itemCount: _quickStatuses.length,
              separatorBuilder: (_, __) => const SizedBox(width: 6),
              itemBuilder: (_, idx) => OutlinedButton(
                onPressed: () =>
                    widget.service.sendQuickStatus(_quickStatuses[idx]),
                style: OutlinedButton.styleFrom(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  minimumSize: Size.zero,
                ),
                child: Text(_quickStatuses[idx],
                    style: const TextStyle(fontSize: 12)),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _controller,
                    onSubmitted: (_) => _send(),
                    decoration: InputDecoration(
                      hintText: 'Scrie grupului...',
                      isDense: true,
                      filled: true,
                      fillColor: CrowdHopsColors.surface2,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                        borderSide:
                            const BorderSide(color: CrowdHopsColors.border),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: CrowdHopsColors.instaRose,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.all(13),
                    minimumSize: Size.zero,
                  ),
                  onPressed: _send,
                  child: const Icon(Icons.send, size: 18),
                ),
              ],
            ),
          ),
        ] else
          Expanded(
            child: ListView.separated(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
              itemCount: snapshot.zones.length,
              separatorBuilder: (_, __) => const SizedBox(height: 10),
              itemBuilder: (_, idx) {
                final z = snapshot.zones[idx];
                final d = distanceMeters(snapshot.me.delta, z.delta);
                final isBusy =
                    z.kind == ZoneKind.bar && z.estimatedWaitMin >= 15;
                return Card(
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(z.name,
                                    style: const TextStyle(
                                        fontWeight: FontWeight.w800,
                                        fontSize: 15)),
                                const SizedBox(height: 3),
                                Text(
                                  z.kind == ZoneKind.bar
                                      ? 'Coadă ~${z.estimatedWaitMin} min'
                                      : '${z.neighborDensity} persoane în zonă',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: isBusy
                                        ? CrowdHopsColors.gold
                                        : CrowdHopsColors.muted,
                                  ),
                                ),
                              ],
                            ),
                            Text('$d m',
                                style: const TextStyle(
                                    color: CrowdHopsColors.muted,
                                    fontWeight: FontWeight.w700)),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            Expanded(
                              child: OutlinedButton(
                                onPressed: () => widget.service
                                    .reportZoneVibe(z.id, isHype: true),
                                child: Text('🔥 Tare (${z.hypeVotes})'),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: OutlinedButton(
                                onPressed: () => widget.service
                                    .reportZoneVibe(z.id, isHype: false),
                                child: Text('Aglomerat (${z.crowdedVotes})'),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
      ],
    );
  }
}

class _SegBtn extends StatelessWidget {
  final String label;
  final bool active;
  final VoidCallback onTap;

  const _SegBtn(
      {required this.label, required this.active, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 8),
        decoration: BoxDecoration(
          color: active ? CrowdHopsColors.surface2 : Colors.transparent,
          borderRadius: BorderRadius.circular(10),
        ),
        alignment: Alignment.center,
        child: Text(
          label,
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w700,
            color: active ? CrowdHopsColors.text : CrowdHopsColors.muted,
          ),
        ),
      ),
    );
  }
}
