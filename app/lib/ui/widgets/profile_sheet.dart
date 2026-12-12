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
                        if (snapshot.friends.isNotEmpty) ...[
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
                                      Icons.lock_outline,
                                      size: 15,
                                      color: Color(0xFFFCA5A5),
                                    ),
                                    const SizedBox(width: 6),
                                    Expanded(
                                      child: Text(
                                        l10n.renameLockedNotice(
                                            snapshot.friends.length),
                                        style: const TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w600,
                                          color: Color(0xFFFCA5A5),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 10),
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
                                const SizedBox(height: 10),
                                SizedBox(
                                  width: double.infinity,
                                  child: ElevatedButton.icon(
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor: CrowdHopsColors.red,
                                      foregroundColor: Colors.white,
                                    ),
                                    icon: const Icon(
                                        Icons.link_off_rounded,
                                        size: 16),
                                    label: Text(
                                      l10n.disconnectAllBtn(
                                          snapshot.friends.length),
                                    ),
                                    onPressed: () async {
                                      final names = snapshot.friends
                                          .map((f) => f.name)
                                          .join(', ');
                                      final confirmed = await showDialog<bool>(
                                        context: context,
                                        builder: (ctx) => AlertDialog(
                                          backgroundColor:
                                              CrowdHopsColors.surface,
                                          title: Text(
                                              l10n.disconnectAllConfirmTitle),
                                          content: Text(
                                            l10n.disconnectAllConfirmBody(
                                                names),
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
                                enabled: snapshot.friends.isEmpty,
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
                                enabled: snapshot.friends.isEmpty,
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
                            onPressed: snapshot.friends.isNotEmpty
                                ? null
                                : () {
                                    final nextFirst = _firstCtrl.text.trim();
                                    final nextLast = _lastCtrl.text.trim();
                                    if (nextFirst.isEmpty || nextLast.isEmpty) {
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
