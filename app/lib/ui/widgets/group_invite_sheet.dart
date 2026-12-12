import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../domain/l10n.dart';
import '../../services/mesh_service.dart';

/// Shows the QR code that lets someone join a group. It carries the group
/// key, so the sheet says plainly who should see it.
class GroupInviteSheet extends StatefulWidget {
  final MeshService service;
  final String conversationId;
  final String groupName;
  final L10n l10n;

  const GroupInviteSheet({
    super.key,
    required this.service,
    required this.conversationId,
    required this.groupName,
    required this.l10n,
  });

  @override
  State<GroupInviteSheet> createState() => _GroupInviteSheetState();
}

class _GroupInviteSheetState extends State<GroupInviteSheet> {
  late final Future<String> _code =
      widget.service.groupInviteCode(widget.conversationId);

  @override
  Widget build(BuildContext context) {
    final l10n = widget.l10n;
    return Padding(
      padding: const EdgeInsets.all(20),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              l10n.inviteToGroup,
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 14),
            FutureBuilder<String>(
              future: _code,
              builder: (context, snap) => Container(
                width: 232,
                height: 232,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(14),
                ),
                alignment: Alignment.center,
                child: snap.hasData
                    ? QrImageView(
                        data: snap.data!,
                        backgroundColor: Colors.white,
                        errorCorrectionLevel: QrErrorCorrectLevel.M,
                      )
                    : const CircularProgressIndicator(),
              ),
            ),
            const SizedBox(height: 10),
            Text(
              widget.groupName,
              style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
            ),
          ],
        ),
      ),
    );
  }
}
