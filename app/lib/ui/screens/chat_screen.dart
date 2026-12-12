import 'package:flutter/material.dart';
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
    'La Bar #4 (liber)',
    'Față Main Stage',
    'Am baterie mică!',
  ];

  final _controller = TextEditingController();
  String? _expandedTraceId;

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

    return Column(
      children: [
        if (latestOfficial != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 0),
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: CrowdHopsColors.pink.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: CrowdHopsColors.pink.withValues(alpha: 0.55),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Row(
                        children: [
                          Icon(Icons.verified_user,
                              size: 13, color: CrowdHopsColors.pink),
                          SizedBox(width: 5),
                          Text(
                            'ALERTĂ OFICIALĂ • ED25519 VERIFICATĂ',
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w800,
                              color: CrowdHopsColors.pink,
                            ),
                          ),
                        ],
                      ),
                      Text(
                        'P1 • ${latestOfficial.hopCount} hop-uri',
                        style: const TextStyle(
                            fontSize: 11, color: CrowdHopsColors.muted),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    latestOfficial.text,
                    style: const TextStyle(
                        fontWeight: FontWeight.w700, fontSize: 13.5),
                  ),
                ],
              ),
            ),
          ),
        Expanded(
          child: ListView.separated(
            padding: const EdgeInsets.all(14),
            itemCount: snapshot.messages.length,
            separatorBuilder: (_, __) => const SizedBox(height: 8),
            itemBuilder: (_, idx) {
              final m = snapshot.messages[idx];
              final isMine = m.senderId == snapshot.me.id;
              final isSos = m.type == PacketType.sos;
              final isOfficial = m.type == PacketType.officialAlert;
              final showTrace = _expandedTraceId == m.msgId;

              final borderColor = isSos
                  ? CrowdHopsColors.red
                  : isOfficial
                      ? CrowdHopsColors.pink
                      : isMine
                          ? CrowdHopsColors.neon
                          : CrowdHopsColors.border;

              return InkWell(
                onTap: () => setState(
                    () => _expandedTraceId = showTrace ? null : m.msgId),
                borderRadius: BorderRadius.circular(12),
                child: Container(
                  padding: const EdgeInsets.all(11),
                  decoration: BoxDecoration(
                    color: borderColor.withValues(
                        alpha: isSos || isOfficial || isMine ? 0.11 : 0.0),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: borderColor.withValues(alpha: 0.45),
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            m.senderName,
                            style: const TextStyle(
                                fontSize: 12, fontWeight: FontWeight.w800),
                          ),
                          Row(
                            children: [
                              Text(
                                'P${m.priority.index}',
                                style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w800,
                                  color: isSos
                                      ? CrowdHopsColors.red
                                      : CrowdHopsColors.neon,
                                ),
                              ),
                              if (m.encryptedE2EE) ...[
                                const SizedBox(width: 5),
                                const Icon(Icons.lock,
                                    size: 11, color: CrowdHopsColors.neon),
                              ],
                              if (m.verifiedEd25519) ...[
                                const SizedBox(width: 5),
                                const Icon(Icons.verified_user,
                                    size: 11, color: CrowdHopsColors.pink),
                              ],
                              const SizedBox(width: 5),
                              Text(
                                'TTL ${m.ttl}',
                                style: const TextStyle(
                                    fontSize: 10, color: CrowdHopsColors.muted),
                              ),
                            ],
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(m.text, style: const TextStyle(fontSize: 13)),
                      if (showTrace) ...[
                        const Divider(height: 12, color: CrowdHopsColors.border),
                        Text(
                          'Hop trace: ${m.hopTrace.join(' → ')} (ID ${m.msgId})',
                          style: const TextStyle(
                              fontSize: 11, color: CrowdHopsColors.muted),
                        ),
                      ],
                    ],
                  ),
                ),
              );
            },
          ),
        ),
        SizedBox(
          height: 36,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 14),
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
                  style: const TextStyle(fontSize: 11)),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 8, 14, 12),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _controller,
                  onSubmitted: (_) => _send(),
                  decoration: InputDecoration(
                    hintText: 'Mesaj criptat E2EE în Squad...',
                    isDense: true,
                    filled: true,
                    fillColor: CrowdHopsColors.surface,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide:
                          const BorderSide(color: CrowdHopsColors.border),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: CrowdHopsColors.neon,
                  foregroundColor: Colors.black,
                  padding: const EdgeInsets.all(13),
                  minimumSize: Size.zero,
                ),
                onPressed: _send,
                child: const Icon(Icons.send, size: 18),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
