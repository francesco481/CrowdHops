import 'package:flutter/material.dart';
import '../../domain/l10n.dart';
import '../../domain/models.dart';
import '../../services/mesh_service.dart';
import '../theme/crowdhops_theme.dart';

class ProfileSheet extends StatefulWidget {
  final MeshService service;

  const ProfileSheet({super.key, required this.service});

  @override
  State<ProfileSheet> createState() => _ProfileSheetState();
}

class _ProfileSheetState extends State<ProfileSheet> {
  late final TextEditingController _firstCtrl;
  late final TextEditingController _lastCtrl;
  bool _saved = false;
  bool _lostSent = false;

  @override
  void initState() {
    super.initState();
    final me = widget.service.snapshot.me;
    _firstCtrl = TextEditingController(text: me.firstName);
    _lastCtrl = TextEditingController(text: me.lastName);
  }

  @override
  void dispose() {
    _firstCtrl.dispose();
    _lastCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: widget.service,
      builder: (context, _) {
        final snapshot = widget.service.snapshot;
        final me = snapshot.me;
        final l10n = L10n(me.language);
        final activeGroups = snapshot.conversations
            .where((c) => c.kind == ConversationKind.group)
            .toList();
        final hasConnections =
            snapshot.friends.isNotEmpty || activeGroups.isNotEmpty;

        return SafeArea(
          child: SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(
              16,
              16,
              16,
              16 + MediaQuery.of(context).viewInsets.bottom,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 44,
                          height: 44,
                          decoration: const BoxDecoration(
                            shape: BoxShape.circle,
                            gradient: CrowdHopsColors.igGradient,
                          ),
                          alignment: Alignment.center,
                          child: Text(
                            me.initials,
                            style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w900,
                              fontSize: 16,
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              me.fullName,
                              style: const TextStyle(
                                fontWeight: FontWeight.w800,
                                fontSize: 17,
                              ),
                            ),
                            Text(
                              l10n.yourProfile,
                              style: const TextStyle(
                                fontSize: 12,
                                color: CrowdHopsColors.muted,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                    IconButton(
                      onPressed: () => Navigator.of(context).pop(),
                      icon: const Icon(Icons.close),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 14, vertical: 10),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          l10n.languageTitle,
                          style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 14,
                          ),
                        ),
                        Row(
                          children: [
                            _LangBtn(
                              label: 'RO',
                              selected: me.language == AppLanguage.ro,
                              onTap: () =>
                                  widget.service.setLanguage(AppLanguage.ro),
                            ),
                            const SizedBox(width: 6),
                            _LangBtn(
                              label: 'EN',
                              selected: me.language == AppLanguage.en,
                              onTap: () =>
                                  widget.service.setLanguage(AppLanguage.en),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Expanded(
                              child: Text(
                                l10n.identityTitle,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w800,
                                  fontSize: 14,
                                ),
                              ),
                            ),
                            if (_saved)
                              Text(
                                l10n.saved,
                                style: const TextStyle(
                                  color: CrowdHopsColors.mint,
                                  fontWeight: FontWeight.w700,
                                  fontSize: 12,
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          l10n.identitySub,
                          style: const TextStyle(
                            fontSize: 12,
                            color: CrowdHopsColors.muted,
                          ),
                        ),
                        const SizedBox(height: 12),
                        if (hasConnections) ...[
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.all(11),
                            decoration: BoxDecoration(
                              color: CrowdHopsColors.red.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(
                                color: CrowdHopsColors.red.withValues(alpha: 0.35),
                              ),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    const Icon(
                                      Icons.info_outline,
                                      size: 15,
                                      color: Color(0xFFFCA5A5),
                                    ),
                                    const SizedBox(width: 6),
                                    Expanded(
                                      child: Text(
                                        l10n.renameDisconnectNotice(
                                          snapshot.friends.length,
                                          activeGroups.length,
                                        ),
                                        style: const TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w600,
                                          color: Color(0xFFFCA5A5),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                if (snapshot.friends.isNotEmpty) ...[
                                  const SizedBox(height: 10),
                                  Text(
                                    l10n.connectedFriendsTitle(
                                        snapshot.friends.length),
                                    style: const TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w700,
                                      color: CrowdHopsColors.muted,
                                    ),
                                  ),
                                  const SizedBox(height: 6),
                                  Wrap(
                                    spacing: 6,
                                    runSpacing: 6,
                                    children: [
                                      for (final f in snapshot.friends)
                                        InputChip(
                                          label: Text(
                                            f.name,
                                            style: const TextStyle(
                                              fontSize: 12,
                                              fontWeight: FontWeight.w700,
                                              color: Colors.white,
                                            ),
                                          ),
                                          deleteIcon: const Icon(
                                            Icons.person_remove_outlined,
                                            size: 15,
                                            color: Color(0xFFFCA5A5),
                                          ),
                                          deleteButtonTooltipMessage:
                                              l10n.disconnectFriendBtn,
                                          backgroundColor:
                                              CrowdHopsColors.surface2,
                                          side: const BorderSide(
                                            color: CrowdHopsColors.border,
                                          ),
                                          onDeleted: () =>
                                              widget.service.removeFriend(f.id),
                                        ),
                                    ],
                                  ),
                                ],
                                if (activeGroups.isNotEmpty) ...[
                                  const SizedBox(height: 10),
                                  Text(
                                    l10n.joinedGroupsTitle(activeGroups.length),
                                    style: const TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w700,
                                      color: CrowdHopsColors.muted,
                                    ),
                                  ),
                                  const SizedBox(height: 6),
                                  Wrap(
                                    spacing: 6,
                                    runSpacing: 6,
                                    children: [
                                      for (final g in activeGroups)
                                        InputChip(
                                          label: Text(
                                            g.title,
                                            style: const TextStyle(
                                              fontSize: 12,
                                              fontWeight: FontWeight.w700,
                                              color: Colors.white,
                                            ),
                                          ),
                                          deleteIcon: const Icon(
                                            Icons.logout_rounded,
                                            size: 15,
                                            color: Color(0xFFFCA5A5),
                                          ),
                                          deleteButtonTooltipMessage:
                                              l10n.leaveGroupBtn,
                                          backgroundColor:
                                              CrowdHopsColors.surface2,
                                          side: const BorderSide(
                                            color: CrowdHopsColors.border,
                                          ),
                                          onDeleted: () =>
                                              widget.service.leaveGroup(g.id),
                                        ),
                                    ],
                                  ),
                                ],
                                const SizedBox(height: 10),
                                SizedBox(
                                  width: double.infinity,
                                  child: OutlinedButton.icon(
                                    style: OutlinedButton.styleFrom(
                                      foregroundColor: const Color(0xFFFCA5A5),
                                      side: BorderSide(
                                        color: CrowdHopsColors.red
                                            .withValues(alpha: 0.55),
                                      ),
                                    ),
                                    icon: const Icon(
                                        Icons.link_off_rounded,
                                        size: 16),
                                    label: Text(
                                      l10n.disconnectAllBtn(
                                        snapshot.friends.length,
                                        activeGroups.length,
                                      ),
                                    ),
                                    onPressed: () async {
                                      final items = [
                                        ...snapshot.friends.map((f) => f.name),
                                        ...activeGroups.map((g) => g.title),
                                      ].join(', ');
                                      final confirmed = await showDialog<bool>(
                                        context: context,
                                        builder: (ctx) => AlertDialog(
                                          backgroundColor:
                                              CrowdHopsColors.surface,
                                          title: Text(
                                              l10n.disconnectAllConfirmTitle),
                                          content: Text(
                                            l10n.disconnectAllConfirmBody(
                                                items),
                                            style: const TextStyle(
                                              fontSize: 13,
                                              color: CrowdHopsColors.muted,
                                            ),
                                          ),
                                          actions: [
                                            TextButton(
                                              onPressed: () =>
                                                  Navigator.of(ctx).pop(false),
                                              child: Text(
                                                  l10n.t('Anulează', 'Cancel')),
                                            ),
                                            ElevatedButton(
                                              style: ElevatedButton.styleFrom(
                                                backgroundColor:
                                                    CrowdHopsColors.red,
                                                foregroundColor: Colors.white,
                                              ),
                                              onPressed: () =>
                                                  Navigator.of(ctx).pop(true),
                                              child: Text(
                                                  l10n.disconnectFriendBtn),
                                            ),
                                          ],
                                        ),
                                      );
                                      if (confirmed != true || !mounted) return;
                                      widget.service.disconnectAllFriends();
                                    },
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 12),
                        ],
                        Row(
                          children: [
                            Expanded(
                              child: TextField(
                                controller: _firstCtrl,
                                decoration: InputDecoration(
                                  labelText: l10n.firstName,
                                  filled: true,
                                  fillColor: CrowdHopsColors.surface2,
                                  border: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(14),
                                    borderSide: BorderSide.none,
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: TextField(
                                controller: _lastCtrl,
                                decoration: InputDecoration(
                                  labelText: l10n.lastName,
                                  filled: true,
                                  fillColor: CrowdHopsColors.surface2,
                                  border: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(14),
                                    borderSide: BorderSide.none,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        SizedBox(
                          width: double.infinity,
                          child: ElevatedButton(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: Colors.white,
                              foregroundColor: Colors.black,
                            ),
                            onPressed: () async {
                              final nextFirst = _firstCtrl.text.trim();
                              final nextLast = _lastCtrl.text.trim();
                              if (nextFirst.isEmpty || nextLast.isEmpty) {
                                return;
                              }
                              final nameChanged = nextFirst != me.firstName ||
                                  nextLast != me.lastName;
                              if (!nameChanged) {
                                setState(() => _saved = true);
                                return;
                              }
                              if (hasConnections) {
                                final confirmed = await showDialog<bool>(
                                  context: context,
                                  builder: (ctx) => AlertDialog(
                                    backgroundColor: CrowdHopsColors.surface,
                                    title: Text(l10n.renameConfirmTitle),
                                    content: Text(
                                      l10n.renameConfirmBody(
                                        snapshot.friends.length,
                                        activeGroups.length,
                                      ),
                                      style: const TextStyle(
                                        fontSize: 13,
                                        color: CrowdHopsColors.muted,
                                      ),
                                    ),
                                    actions: [
                                      TextButton(
                                        onPressed: () =>
                                            Navigator.of(ctx).pop(false),
                                        child: Text(
                                            l10n.t('Anulează', 'Cancel')),
                                      ),
                                      ElevatedButton(
                                        style: ElevatedButton.styleFrom(
                                          backgroundColor: CrowdHopsColors.red,
                                          foregroundColor: Colors.white,
                                        ),
                                        onPressed: () =>
                                            Navigator.of(ctx).pop(true),
                                        child: Text(l10n.renameConfirmBtn),
                                      ),
                                    ],
                                  ),
                                );
                                if (confirmed != true || !context.mounted) return;
                                await showDialog<void>(
                                  context: context,
                                  barrierDismissible: false,
                                  builder: (ctx) => _WipeAndRenameDialog(
                                    l10n: l10n,
                                    newFullName: '$nextFirst $nextLast',
                                    onDisconnect: () =>
                                        widget.service.disconnectAllFriends(),
                                    onApplyRename: () =>
                                        widget.service.updateProfile(
                                      firstName: nextFirst,
                                      lastName: nextLast,
                                    ),
                                  ),
                                );
                                if (!mounted) return;
                                setState(() => _saved = true);
                                return;
                              }
                              widget.service.updateProfile(
                                firstName: nextFirst,
                                lastName: nextLast,
                              );
                              setState(() => _saved = true);
                            },
                            child: Text(l10n.saveName),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Card(
                  child: Column(
                    children: [
                      SwitchListTile(
                        title: Text(
                          l10n.pushInAppTitle,
                          style: const TextStyle(
                              fontWeight: FontWeight.w700, fontSize: 14),
                        ),
                        subtitle: Text(
                          l10n.pushInAppSub,
                          style: const TextStyle(
                              fontSize: 12, color: CrowdHopsColors.muted),
                        ),
                        activeThumbColor: CrowdHopsColors.instaRose,
                        value: me.notificationsEnabled,
                        onChanged: (_) => widget.service.toggleNotifications(),
                      ),
                      const Divider(height: 1, color: CrowdHopsColors.border),
                      SwitchListTile(
                        title: Text(
                          l10n.ghostModeTitle,
                          style: const TextStyle(
                              fontWeight: FontWeight.w700, fontSize: 14),
                        ),
                        subtitle: Text(
                          l10n.ghostModeSub,
                          style: const TextStyle(
                              fontSize: 12, color: CrowdHopsColors.muted),
                        ),
                        activeThumbColor: CrowdHopsColors.instaRose,
                        value: me.ghostMode,
                        onChanged: (_) => widget.service.toggleGhostMode(),
                      ),
                      const Divider(height: 1, color: CrowdHopsColors.border),
                      SwitchListTile(
                        title: Text(
                          l10n.batterySaverTitle,
                          style: const TextStyle(
                              fontWeight: FontWeight.w700, fontSize: 14),
                        ),
                        subtitle: Text(
                          l10n.batterySaverSub,
                          style: const TextStyle(
                              fontSize: 12, color: CrowdHopsColors.muted),
                        ),
                        activeThumbColor: CrowdHopsColors.instaRose,
                        value: me.autoBatterySaver,
                        onChanged: (_) =>
                            widget.service.toggleAutoBatterySaver(),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                Card(
                  child: ListTile(
                    leading: const Icon(Icons.inventory_2_outlined,
                        color: CrowdHopsColors.verified),
                    title: Text(
                      l10n.lostItemTestTitle,
                      style: const TextStyle(
                          fontWeight: FontWeight.w700, fontSize: 13.5),
                    ),
                    subtitle: Text(
                      l10n.lostItemTestSub(me.fullName, _lostSent),
                      style: const TextStyle(
                          fontSize: 12, color: CrowdHopsColors.muted),
                    ),
                    trailing: TextButton(
                      onPressed: () {
                        widget.service.notifyLostItemFoundByName();
                        setState(() => _lostSent = true);
                      },
                      child: Text(l10n.testBtn),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _LangBtn extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _LangBtn({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return OutlinedButton(
      onPressed: onTap,
      style: OutlinedButton.styleFrom(
        backgroundColor: selected ? Colors.white : CrowdHopsColors.surface2,
        foregroundColor: selected ? Colors.black : Colors.white,
        side: BorderSide.none,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        minimumSize: Size.zero,
      ),
      child: Text(label,
          style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12)),
    );
  }
}

class _WipeAndRenameDialog extends StatefulWidget {
  final L10n l10n;
  final String newFullName;
  final VoidCallback onDisconnect;
  final VoidCallback onApplyRename;

  const _WipeAndRenameDialog({
    required this.l10n,
    required this.newFullName,
    required this.onDisconnect,
    required this.onApplyRename,
  });

  @override
  State<_WipeAndRenameDialog> createState() => _WipeAndRenameDialogState();
}

class _WipeAndRenameDialogState extends State<_WipeAndRenameDialog>
    with SingleTickerProviderStateMixin {
  late final AnimationController _spinCtrl;
  double _progress = 0.08;
  int _step = 0;
  bool _done = false;

  @override
  void initState() {
    super.initState();
    _spinCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1100),
    )..repeat();
    _runSequence();
  }

  Future<void> _runSequence() async {
    // Step 1: disconnect friends
    await Future<void>.delayed(const Duration(milliseconds: 420));
    if (!mounted) return;
    widget.onDisconnect();
    setState(() {
      _step = 1;
      _progress = 0.42;
    });

    // Step 2: leave groups & wipe local history
    await Future<void>.delayed(const Duration(milliseconds: 480));
    if (!mounted) return;
    setState(() {
      _step = 2;
      _progress = 0.76;
    });

    // Step 3: rotate cryptographic keys & apply new name
    await Future<void>.delayed(const Duration(milliseconds: 480));
    if (!mounted) return;
    widget.onApplyRename();
    setState(() {
      _progress = 1.0;
      _done = true;
    });
    _spinCtrl.stop();
  }

  @override
  void dispose() {
    _spinCtrl.dispose();
    super.dispose();
  }

  String _stepLabel() {
    return switch (_step) {
      0 => widget.l10n.wipingStepFriends,
      1 => widget.l10n.wipingStepGroups,
      _ => widget.l10n.wipingStepKeys,
    };
  }

  @override
  Widget build(BuildContext context) {
    final l10n = widget.l10n;
    final pct = (_progress * 100).round();

    return PopScope(
      canPop: _done,
      child: AlertDialog(
        backgroundColor: CrowdHopsColors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(22),
          side: const BorderSide(color: CrowdHopsColors.border),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 6),
            AnimatedSwitcher(
              duration: const Duration(milliseconds: 260),
              child: _done
                  ? Container(
                      key: const ValueKey('done'),
                      width: 60,
                      height: 60,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: CrowdHopsColors.mint.withValues(alpha: 0.16),
                      ),
                      child: const Icon(
                        Icons.check_circle_rounded,
                        color: CrowdHopsColors.mint,
                        size: 38,
                      ),
                    )
                  : Container(
                      key: const ValueKey('working'),
                      width: 60,
                      height: 60,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: CrowdHopsColors.red.withValues(alpha: 0.14),
                      ),
                      child: RotationTransition(
                        turns: Tween<double>(begin: 0.0, end: 0.5).animate(
                          CurvedAnimation(
                            parent: _spinCtrl,
                            curve: Curves.easeInOut,
                          ),
                        ),
                        child: const Icon(
                          Icons.hourglass_top_rounded,
                          color: Color(0xFFFCA5A5),
                          size: 32,
                        ),
                      ),
                    ),
            ),
            const SizedBox(height: 16),
            Text(
              _done ? l10n.wipingDoneTitle : l10n.wipingTitle,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              _done ? l10n.wipingDoneSub(widget.newFullName) : _stepLabel(),
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 12.5,
                color: CrowdHopsColors.muted,
                height: 1.35,
              ),
            ),
            const SizedBox(height: 16),
            ClipRRect(
              borderRadius: BorderRadius.circular(999),
              child: TweenAnimationBuilder<double>(
                tween: Tween<double>(begin: 0, end: _progress),
                duration: const Duration(milliseconds: 350),
                curve: Curves.easeOut,
                builder: (context, val, _) => LinearProgressIndicator(
                  value: val,
                  minHeight: 9,
                  backgroundColor: CrowdHopsColors.surface2,
                  valueColor: AlwaysStoppedAnimation<Color>(
                    _done ? CrowdHopsColors.mint : CrowdHopsColors.red,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              '$pct%',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w800,
                color: _done ? CrowdHopsColors.mint : const Color(0xFFFCA5A5),
              ),
            ),
            if (_done) ...[
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: CrowdHopsColors.mint,
                    foregroundColor: Colors.black,
                  ),
                  onPressed: () => Navigator.of(context).pop(),
                  child: Text(
                    l10n.doneBtn,
                    style: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
