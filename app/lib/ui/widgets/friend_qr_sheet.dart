import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../domain/l10n.dart';
import '../../domain/models.dart';
import '../../services/mesh_service.dart';
import '../theme/crowdhops_theme.dart';
import 'micro_interactions.dart';

/// Face-to-face key exchange: show my QR code, or scan a friend's.
class FriendQrSheet extends StatefulWidget {
  final MeshService service;
  final L10n l10n;
  final ValueChanged<String> onOpenChat;

  /// Tests set this to false: there is no camera in the test environment.
  final bool enableCamera;

  const FriendQrSheet({
    super.key,
    required this.service,
    required this.l10n,
    required this.onOpenChat,
    this.enableCamera = true,
  });

  @override
  State<FriendQrSheet> createState() => _FriendQrSheetState();
}

class _FriendQrSheetState extends State<FriendQrSheet> {
  late final Future<String> _myCode = widget.service.myContactCode();
  final _pasteController = TextEditingController();
  bool _scanning = false;
  bool _busy = false;
  String? _error;
  int _shakeTrigger = 0;
  FriendAddResult? _result;
  GroupJoinResult? _groupResult;

  static bool _isCrowdHopsCode(String raw) =>
      raw.startsWith('crowdhops://friend') || raw.startsWith('crowdhops://join');

  L10n get l10n => widget.l10n;

  @override
  void dispose() {
    _pasteController.dispose();
    super.dispose();
  }

  Future<void> _submit(String code) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      // One scanner for both kinds of code: friend keys or a group invite.
      if (code.trim().startsWith('crowdhops://join')) {
        final joined = await widget.service.joinGroupFromCode(code);
        if (!mounted) return;
        setState(() => _groupResult = joined);
      } else {
        final result = await widget.service.addFriendFromCode(code);
        if (!mounted) return;
        setState(() => _result = result);
      }
    } on FormatException catch (e) {
      if (!mounted) return;
      setState(() {
        _shakeTrigger++;
        _error =
            e.message.contains('own code') ? l10n.ownCode : l10n.invalidCode;
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(
          20, 20, 20, 20 + MediaQuery.of(context).viewInsets.bottom),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              l10n.addFriendsTitle,
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 4),
            Text(
              l10n.addFriendsSub,
              style: const TextStyle(fontSize: 12, color: CrowdHopsColors.muted),
            ),
            const SizedBox(height: 12),
            SegmentedButton<bool>(
              segments: [
                ButtonSegment(
                  value: false,
                  icon: const Icon(Icons.qr_code_2, size: 16),
                  label: Text(l10n.myCodeTab),
                ),
                ButtonSegment(
                  value: true,
                  icon: const Icon(Icons.qr_code_scanner, size: 16),
                  label: Text(l10n.scanTab),
                ),
              ],
              selected: {_scanning},
              onSelectionChanged: (s) => setState(() {
                _scanning = s.first;
                _result = null;
                _groupResult = null;
                _error = null;
              }),
            ),
            const SizedBox(height: 14),
            if (_groupResult != null)
              _groupResultView(_groupResult!)
            else if (_result != null)
              _resultView(_result!)
            else if (_scanning)
              _scanView()
            else
              _myCodeView(),
          ],
        ),
      ),
    );
  }

  Widget _myCodeView() {
    return FutureBuilder<String>(
      future: _myCode,
      builder: (context, snap) {
        final code = snap.data;
        return Column(
          children: [
            TouchTilt3D(
              glareRadius: BorderRadius.circular(14),
              child: Container(
                width: 232,
                height: 232,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(14),
                ),
                alignment: Alignment.center,
                child: code == null
                    ? const CircularProgressIndicator()
                    : QrImageView(
                        data: code,
                        backgroundColor: Colors.white,
                        errorCorrectionLevel: QrErrorCorrectLevel.M,
                      ),
              ),
            ),
            const SizedBox(height: 10),
            Text(
              widget.service.snapshot.me.fullName,
              style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
            ),
          ],
        );
      },
    );
  }

  Widget _scanView() {
    return Column(
      children: [
        if (widget.enableCamera)
          ClipRRect(
            borderRadius: BorderRadius.circular(14),
            child: SizedBox(
              width: 260,
              height: 260,
              // No controller: the widget owns and disposes its camera.
              child: MobileScanner(
                onDetect: (capture) {
                  for (final b in capture.barcodes) {
                    final raw = b.rawValue;
                    if (raw != null && _isCrowdHopsCode(raw)) {
                      _submit(raw);
                      return;
                    }
                  }
                },
                errorBuilder: (context, error) => Container(
                  color: CrowdHopsColors.surface2,
                  padding: const EdgeInsets.all(16),
                  alignment: Alignment.center,
                  child: Text(
                    l10n.cameraUnavailable,
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: CrowdHopsColors.muted),
                  ),
                ),
              ),
            ),
          ),
        const SizedBox(height: 8),
        Text(
          l10n.scanAnyHint,
          style: const TextStyle(fontSize: 12, color: CrowdHopsColors.muted),
        ),
        const SizedBox(height: 8),
        ErrorShake(
          errorText: _error,
          shakeTrigger: _shakeTrigger,
          child: Column(
            children: [
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _pasteController,
                      onChanged: (_) => setState(() {}),
                      decoration: InputDecoration(
                        hintText: l10n.pasteCodeHint,
                        isDense: true,
                        suffixIcon: DissolveClearButton(
                          visible: _pasteController.text.isNotEmpty,
                          onClear: () => setState(() {
                            _pasteController.clear();
                            _error = null;
                          }),
                        ),
                      ),
                      onSubmitted: _submit,
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed:
                        _busy ? null : () => _submit(_pasteController.text),
                    child: Text(l10n.addFriendBtn),
                  ),
                ],
              ),
              if (_busy)
                const Padding(
                  padding: EdgeInsets.only(top: 10),
                  child: LinearProgressIndicator(),
                ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Text(
                    _error!,
                    style: const TextStyle(color: CrowdHopsColors.red),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _groupResultView(GroupJoinResult r) {
    return Column(
      children: [
        const ConfettiSuccessCheck(),
        const SizedBox(height: 6),
        Text(
          r.alreadyMember ? l10n.alreadyInGroup(r.name) : l10n.joinedGroup(r.name),
          textAlign: TextAlign.center,
          style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
        ),
        const SizedBox(height: 14),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            OutlinedButton(
              onPressed: () => setState(() {
                _groupResult = null;
                _pasteController.clear();
              }),
              child: Text(l10n.scanAgain),
            ),
            const SizedBox(width: 8),
            FilledButton(
              onPressed: () {
                Navigator.of(context).pop();
                widget.onOpenChat(r.conversationId);
              },
              child: Text(l10n.openChat),
            ),
          ],
        ),
      ],
    );
  }

  Widget _resultView(FriendAddResult r) {
    return Column(
      children: [
        const ConfettiSuccessCheck(),
        const SizedBox(height: 6),
        Text(
          r.alreadyKnown ? l10n.alreadyFriend(r.name) : l10n.friendAdded(r.name),
          style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
        ),
        const SizedBox(height: 12),
        Text(
          l10n.safetyCodeLabel,
          style: const TextStyle(fontSize: 12, color: CrowdHopsColors.muted),
        ),
        TouchTilt3D(
          child: PopNumberText(
            r.safetyCode,
            style: const TextStyle(
              fontSize: 28,
              fontWeight: FontWeight.w800,
              letterSpacing: 3,
              fontFamily: 'monospace',
            ),
          ),
        ),
        const SizedBox(height: 6),
        Text(
          l10n.compareSafetyCode,
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 12, color: CrowdHopsColors.muted),
        ),
        const SizedBox(height: 6),
        Text(
          l10n.scanBack,
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 12, color: CrowdHopsColors.muted),
        ),
        const SizedBox(height: 14),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            OutlinedButton(
              onPressed: () => setState(() {
                _result = null;
                _pasteController.clear();
              }),
              child: Text(l10n.scanAgain),
            ),
            const SizedBox(width: 8),
            FilledButton(
              onPressed: () {
                Navigator.of(context).pop();
                widget.onOpenChat('dm:${r.friendId}');
              },
              child: Text(l10n.openChat),
            ),
          ],
        ),
      ],
    );
  }
}
