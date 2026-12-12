import 'package:flutter/material.dart';
import '../../domain/geo.dart';
import '../../domain/l10n.dart';
import '../../domain/models.dart';
import '../../services/mesh_service.dart';
import '../theme/crowdhops_theme.dart';
import '../widgets/group_invite_sheet.dart';
import '../widgets/smart_meeting_sheet.dart';

class ChatScreen extends StatefulWidget {
  final MeshSnapshot snapshot;
  final MeshService service;
  final String? initialConversationId;

  const ChatScreen({
    super.key,
    required this.snapshot,
    required this.service,
    this.initialConversationId,
  });

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final _controller = TextEditingController();
  final _groupController = TextEditingController();
  bool _showVibe = false;
  bool _showNewGroup = false;
  String? _activeConvId;
  ConversationKind? _filterKind;
  String _query = '';

  @override
  void initState() {
    super.initState();
    _activeConvId = widget.initialConversationId;
  }

  @override
  void didUpdateWidget(covariant ChatScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialConversationId != null &&
        widget.initialConversationId != oldWidget.initialConversationId) {
      _showVibe = false;
      _activeConvId = widget.initialConversationId;
      widget.service.markConversationRead(widget.initialConversationId!);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    _groupController.dispose();
    super.dispose();
  }

  static Gradient _convGradient(String id) {
    return switch (id) {
      'group:squad-bp42' || 'dm:f-alex' => const LinearGradient(
          colors: [CrowdHopsColors.flare, CrowdHopsColors.flareDark]),
      'dm:f-mara' => const LinearGradient(
          colors: [CrowdHopsColors.sky, Color(0xFF7FC4F0)]),
      'dm:f-vlad' =>
        const LinearGradient(colors: [CrowdHopsColors.mint, CrowdHopsColors.sky]),
      'channel:official' =>
        const LinearGradient(colors: [CrowdHopsColors.sky, CrowdHopsColors.flare]),
      _ => CrowdHopsColors.dmGradient,
    };
  }

  void _openConversation(String id) {
    setState(() => _activeConvId = id);
    widget.service.markConversationRead(id);
  }

  void _send() {
    final convId = _activeConvId;
    final text = _controller.text.trim();
    if (convId == null || text.isEmpty) return;
    widget.service.sendMessage(convId, text);
    _controller.clear();
  }

  void _createGroup() {
    final name = _groupController.text.trim();
    if (name.isEmpty) return;
    final id = widget.service.createGroup(name);
    _groupController.clear();
    setState(() => _showNewGroup = false);
    _openConversation(id);
  }

  @override
  Widget build(BuildContext context) {
    final snapshot = widget.snapshot;
    final l10n = L10n(snapshot.me.language);
    final quickStatuses = l10n.quickStatuses;

    if (!_showVibe && _activeConvId != null) {
      final convIdx =
          snapshot.conversations.indexWhere((c) => c.id == _activeConvId);
      if (convIdx != -1) {
        final activeConv = snapshot.conversations[convIdx];
        final threadMsgs = snapshot.messages
            .where((m) => m.conversationId == activeConv.id)
            .toList();
        final friend = activeConv.friendId == null
            ? null
            : snapshot.friends
                .where((f) => f.id == activeConv.friendId)
                .firstOrNull;
        final sub = l10n.localizeSubtitle(activeConv.subtitle);

        return Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
              child: Row(
                children: [
                  IconButton(
                    style: IconButton.styleFrom(
                      backgroundColor: CrowdHopsColors.surface2,
                      foregroundColor: Colors.white,
                    ),
                    onPressed: () => setState(() => _activeConvId = null),
                    icon: const Icon(Icons.arrow_back, size: 18),
                  ),
                  const SizedBox(width: 10),
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: _convGradient(activeConv.id),
                    ),
                    alignment: Alignment.center,
                    child: Text(
                      activeConv.avatarText,
                      style: const TextStyle(
                        color: CrowdHopsColors.onAccent,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                activeConv.title,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                    fontWeight: FontWeight.w800, fontSize: 15),
                              ),
                            ),
                            if (activeConv.verified) ...[
                              const SizedBox(width: 5),
                              const Icon(Icons.verified,
                                  size: 14, color: CrowdHopsColors.verified),
                            ],
                            if (activeConv.kind == ConversationKind.group &&
                                widget.service.isGroupAdmin(activeConv.id)) ...[
                              const SizedBox(width: 6),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 6, vertical: 2),
                                decoration: BoxDecoration(
                                  color: CrowdHopsColors.mint
                                      .withValues(alpha: 0.14),
                                  borderRadius: BorderRadius.circular(6),
                                  border: Border.all(
                                    color: CrowdHopsColors.mint
                                        .withValues(alpha: 0.35),
                                  ),
                                ),
                                child: const Text(
                                  'ADMIN',
                                  style: TextStyle(
                                    fontSize: 9.5,
                                    fontWeight: FontWeight.w800,
                                    color: CrowdHopsColors.mint,
                                    letterSpacing: 0.4,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                        Text(
                          friend != null
                              ? '${distanceMeters(snapshot.me.delta, friend.delta)} m · $sub'
                              : sub,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              fontSize: 12, color: CrowdHopsColors.muted),
                        ),
                      ],
                    ),
                  ),
                  if (activeConv.kind == ConversationKind.group) ...[
                    IconButton(
                      tooltip: l10n.inviteToGroup,
                      onPressed: () => showModalBottomSheet(
                        context: context,
                        isScrollControlled: true,
                        backgroundColor: CrowdHopsColors.surface,
                        builder: (_) => GroupInviteSheet(
                          service: widget.service,
                          conversationId: activeConv.id,
                          groupName: activeConv.title,
                          l10n: l10n,
                        ),
                      ),
                      icon: const Icon(Icons.qr_code, size: 20),
                    ),
                    if (widget.service.isGroupAdmin(activeConv.id))
                      PopupMenuButton<String>(
                        tooltip: l10n.t('Opțiuni grup', 'Group options'),
                        icon: const Icon(Icons.more_vert_rounded, size: 20),
                        color: CrowdHopsColors.surface2,
                        onSelected: (choice) async {
                          final id = activeConv.id;
                          if (choice == 'leave') {
                            widget.service.leaveGroup(id);
                            setState(() => _activeConvId = null);
                          } else if (choice == 'delete') {
                            final confirmed = await showDialog<bool>(
                              context: context,
                              builder: (ctx) => AlertDialog(
                                backgroundColor: CrowdHopsColors.surface,
                                title: Text(
                                  l10n.t(
                                    'Ștergi grupul pentru toți?',
                                    'Delete group for everyone?',
                                  ),
                                  style: const TextStyle(
                                    fontSize: 17,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                                content: Text(
                                  l10n.t(
                                    'Ești adminul grupului „${activeConv.title}”. Grupul va fi șters offline pentru toți membrii.',
                                    'You are the admin of "${activeConv.title}". The group will be deleted offline for all members.',
                                  ),
                                  style: const TextStyle(
                                    fontSize: 13.5,
                                    color: CrowdHopsColors.muted,
                                    height: 1.4,
                                  ),
                                ),
                                actions: [
                                  TextButton(
                                    onPressed: () => Navigator.pop(ctx, false),
                                    child: Text(l10n.t('Anulează', 'Cancel')),
                                  ),
                                  FilledButton(
                                    style: FilledButton.styleFrom(
                                      backgroundColor: CrowdHopsColors.red,
                                    ),
                                    onPressed: () => Navigator.pop(ctx, true),
                                    child: Text(
                                      l10n.t('Șterge grupul', 'Delete group'),
                                    ),
                                  ),
                                ],
                              ),
                            );
                            if (confirmed == true && mounted) {
                              widget.service.deleteGroup(id);
                              setState(() => _activeConvId = null);
                            }
                          }
                        },
                        itemBuilder: (_) => [
                          PopupMenuItem(
                            value: 'leave',
                            child: Row(
                              children: [
                                const Icon(Icons.logout_rounded, size: 18),
                                const SizedBox(width: 8),
                                Text(l10n.leaveGroupBtn),
                              ],
                            ),
                          ),
                          PopupMenuItem(
                            value: 'delete',
                            child: Row(
                              children: [
                                const Icon(
                                  Icons.delete_forever_rounded,
                                  size: 18,
                                  color: Color(0xFFFCA5A5),
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  l10n.t(
                                    'Șterge grupul (Admin)',
                                    'Delete group (Admin)',
                                  ),
                                  style: const TextStyle(
                                    color: Color(0xFFFCA5A5),
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      )
                    else
                      IconButton(
                        tooltip: l10n.leaveGroupBtn,
                        onPressed: () {
                          final id = activeConv.id;
                          widget.service.leaveGroup(id);
                          setState(() => _activeConvId = null);
                        },
                        icon: const Icon(
                          Icons.logout_rounded,
                          size: 19,
                          color: Color(0xFFFCA5A5),
                        ),
                      ),
                  ],
                  if (!activeConv.readOnly)
                    OutlinedButton.icon(
                      onPressed: () => showModalBottomSheet(
                        context: context,
                        isScrollControlled: true,
                        backgroundColor: CrowdHopsColors.surface,
                        builder: (_) => SmartMeetingSheet(
                          service: widget.service,
                          conversationId: activeConv.id,
                        ),
                      ),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: CrowdHopsColors.mint,
                        side: BorderSide(
                          color: CrowdHopsColors.mint.withValues(alpha: 0.4),
                        ),
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 6),
                        minimumSize: Size.zero,
                      ),
                      icon: const Icon(Icons.auto_awesome, size: 14),
                      label: Text(l10n.smartMeetingTitle,
                          style: const TextStyle(fontSize: 11.5)),
                    ),
                ],
              ),
            ),
            Expanded(
              child: threadMsgs.isEmpty
                  ? Center(
                      child: Text(
                        l10n.emptyThread,
                        style: const TextStyle(color: CrowdHopsColors.muted),
                      ),
                    )
                  : ListView.separated(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
                      itemCount: threadMsgs.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 8),
                      itemBuilder: (_, idx) {
                        final m = threadMsgs[idx];
                        final isMine = m.senderId == snapshot.me.id;
                        final isSos = m.type == PacketType.sos;
                        final isMeeting = m.type == PacketType.squadLocation;

                        return Align(
                          alignment: isMeeting
                              ? Alignment.center
                              : isMine && !isSos
                                  ? Alignment.centerRight
                                  : Alignment.centerLeft,
                          child: Container(
                            constraints: BoxConstraints(
                              maxWidth: isMeeting ? double.infinity : 300,
                            ),
                            padding: const EdgeInsets.symmetric(
                                horizontal: 13, vertical: 10),
                            decoration: BoxDecoration(
                              color: isMeeting
                                  ? CrowdHopsColors.mint.withValues(alpha: 0.12)
                                  : isSos
                                      ? CrowdHopsColors.red
                                          .withValues(alpha: 0.16)
                                      : isMine
                                          ? null
                                          : CrowdHopsColors.surface2,
                              gradient: isMine && !isSos && !isMeeting
                                  ? CrowdHopsColors.dmGradient
                                  : null,
                              border: isMeeting
                                  ? Border.all(
                                      color: CrowdHopsColors.mint
                                          .withValues(alpha: 0.45),
                                    )
                                  : null,
                              borderRadius: BorderRadius.circular(18),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                if (isMeeting)
                                  Padding(
                                    padding: const EdgeInsets.only(bottom: 4),
                                    child: Text(
                                      '${l10n.smartMeetingTitle} · ${m.senderName}',
                                      style: const TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w800,
                                        color: CrowdHopsColors.mint,
                                      ),
                                    ),
                                  )
                                else if (!isMine &&
                                    activeConv.kind != ConversationKind.dm)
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
                                Text(m.text,
                                    style: const TextStyle(fontSize: 14)),
                                if (m.wireTrace.isNotEmpty)
                                  _WireTrace(
                                    trace: m.wireTrace,
                                    isEn: l10n.isEn,
                                  ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
            ),
            if (activeConv.readOnly)
              Container(
                width: double.infinity,
                margin: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                padding: const EdgeInsets.all(13),
                decoration: BoxDecoration(
                  color: CrowdHopsColors.surface,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Text(
                  l10n.officialReadOnlyNote,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                      fontSize: 12.5, color: CrowdHopsColors.muted),
                ),
              )
            else ...[
              SizedBox(
                height: 34,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  itemCount: quickStatuses.length,
                  separatorBuilder: (_, __) => const SizedBox(width: 6),
                  itemBuilder: (_, idx) => OutlinedButton(
                    onPressed: () => widget.service
                        .sendQuickStatus(activeConv.id, quickStatuses[idx]),
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 4),
                      minimumSize: Size.zero,
                    ),
                    child: Text(quickStatuses[idx],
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
                          hintText: l10n.writeIn(activeConv.title),
                          isDense: true,
                          filled: true,
                          fillColor: CrowdHopsColors.surface2,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(16),
                            borderSide: BorderSide.none,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    ElevatedButton(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: CrowdHopsColors.accent,
                        foregroundColor: CrowdHopsColors.onAccent,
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
          ],
        );
      }
    }

    final filteredConversations = snapshot.conversations.where((c) {
      if (_filterKind != null && c.kind != _filterKind) return false;
      if (_query.trim().isNotEmpty) {
        return c.title.toLowerCase().contains(_query.trim().toLowerCase());
      }
      return true;
    }).toList();

    final now = DateTime.now();

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
          child: Container(
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              color: CrowdHopsColors.surface,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Row(
              children: [
                Expanded(
                  child: _SegBtn(
                    label: l10n.tabMessages,
                    active: !_showVibe,
                    onTap: () => setState(() => _showVibe = false),
                  ),
                ),
                Expanded(
                  child: _SegBtn(
                    label: l10n.tabBarsVibe,
                    active: _showVibe,
                    onTap: () => setState(() => _showVibe = true),
                  ),
                ),
              ],
            ),
          ),
        ),
        if (!_showVibe) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    onChanged: (v) => setState(() => _query = v),
                    decoration: InputDecoration(
                      hintText: l10n.searchChatsHint,
                      prefixIcon: const Icon(Icons.search, size: 18),
                      isDense: true,
                      filled: true,
                      fillColor: CrowdHopsColors.surface2,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(16),
                        borderSide: BorderSide.none,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: CrowdHopsColors.accent,
                    foregroundColor: CrowdHopsColors.onAccent,
                  ),
                  onPressed: () =>
                      setState(() => _showNewGroup = !_showNewGroup),
                  icon: const Icon(Icons.add, size: 16),
                  label: Text(l10n.newGroupBtn),
                ),
              ],
            ),
          ),
          if (_showNewGroup)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _groupController,
                      decoration: InputDecoration(
                        hintText: l10n.newGroupHint,
                        isDense: true,
                        filled: true,
                        fillColor: CrowdHopsColors.surface2,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(14),
                          borderSide: BorderSide.none,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  ElevatedButton(
                    onPressed: _createGroup,
                    child: Text(l10n.createBtn),
                  ),
                ],
              ),
            ),
          SizedBox(
            height: 34,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              children: [
                _FilterChip(
                  label: l10n.filterAll,
                  selected: _filterKind == null,
                  onTap: () => setState(() => _filterKind = null),
                ),
                _FilterChip(
                  label: l10n.filterDm,
                  selected: _filterKind == ConversationKind.dm,
                  onTap: () => setState(() => _filterKind = ConversationKind.dm),
                ),
                _FilterChip(
                  label: l10n.filterGroups,
                  selected: _filterKind == ConversationKind.group,
                  onTap: () =>
                      setState(() => _filterKind = ConversationKind.group),
                ),
                _FilterChip(
                  label: l10n.filterOfficial,
                  selected: _filterKind == ConversationKind.channel,
                  onTap: () =>
                      setState(() => _filterKind = ConversationKind.channel),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: ListView.separated(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              itemCount: filteredConversations.length,
              separatorBuilder: (_, __) => const SizedBox(height: 8),
              itemBuilder: (_, idx) {
                final c = filteredConversations[idx];
                final msgs = snapshot.messages
                    .where((m) => m.conversationId == c.id)
                    .toList();
                final lastMsg = msgs.isNotEmpty ? msgs.last : null;
                final age = lastMsg == null
                    ? ''
                    : formatAgeSeconds(lastMsg.timestamp, now, isEn: l10n.isEn);

                return InkWell(
                  onTap: () => _openConversation(c.id),
                  borderRadius: BorderRadius.circular(20),
                  child: Container(
                    padding: const EdgeInsets.all(13),
                    decoration: BoxDecoration(
                      color: CrowdHopsColors.surface,
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Row(
                      children: [
                        Container(
                          width: 46,
                          height: 46,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            gradient: _convGradient(c.id),
                          ),
                          alignment: Alignment.center,
                          child: Text(
                            c.avatarText,
                            style: const TextStyle(
                              color: CrowdHopsColors.onAccent,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                children: [
                                  Expanded(
                                    child: Row(
                                      children: [
                                        Flexible(
                                          child: Text(
                                            c.title,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              fontWeight: FontWeight.w800,
                                              fontSize: 14.5,
                                            ),
                                          ),
                                        ),
                                        if (c.verified) ...[
                                          const SizedBox(width: 5),
                                          const Icon(Icons.verified,
                                              size: 14,
                                              color: CrowdHopsColors.verified),
                                        ],
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Text(
                                    age,
                                    style: const TextStyle(
                                      fontSize: 11,
                                      color: CrowdHopsColors.muted,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 3),
                              Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      lastMsg?.text ??
                                          l10n.localizeSubtitle(c.subtitle),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 12.5,
                                        color: c.unreadCount > 0
                                            ? Colors.white
                                            : CrowdHopsColors.muted,
                                        fontWeight: c.unreadCount > 0
                                            ? FontWeight.w600
                                            : FontWeight.w400,
                                      ),
                                    ),
                                  ),
                                  if (c.unreadCount > 0)
                                    Container(
                                      margin: const EdgeInsets.only(left: 8),
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 6, vertical: 2),
                                      decoration: BoxDecoration(
                                        color: CrowdHopsColors.accent,
                                        borderRadius:
                                            BorderRadius.circular(999),
                                      ),
                                      child: Text(
                                        '${c.unreadCount}',
                                        style: const TextStyle(
                                          color: CrowdHopsColors.onAccent,
                                          fontSize: 10.5,
                                          fontWeight: FontWeight.w800,
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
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
                                      ? l10n.queueWait(z.estimatedWaitMin)
                                      : l10n.peopleAround(z.neighborDensity),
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
                                child: Text(l10n.hypeBtn(z.hypeVotes)),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: OutlinedButton(
                                onPressed: () => widget.service
                                    .reportZoneVibe(z.id, isHype: false),
                                child: Text(l10n.crowdedBtn(z.crowdedVotes)),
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

/// Collapsible "what each phone saw" view under an encrypted message.
class _WireTrace extends StatefulWidget {
  final List<HopObservation> trace;
  final bool isEn;

  const _WireTrace({required this.trace, required this.isEn});

  @override
  State<_WireTrace> createState() => _WireTraceState();
}

class _WireTraceState extends State<_WireTrace> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final isEn = widget.isEn;
    final relays = widget.trace.where((h) => h.role == HopRole.relay).length;
    final summary = isEn
        ? 'E2EE · $relays ${relays == 1 ? 'relay' : 'relays'}'
        : 'E2EE · $relays ${relays == 1 ? 'releu' : 'relee'}';

    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
            onTap: () => setState(() => _expanded = !_expanded),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.lock, size: 11, color: Colors.white70),
                const SizedBox(width: 4),
                Text(
                  summary,
                  style: const TextStyle(fontSize: 10.5, color: Colors.white70),
                ),
                Icon(
                  _expanded ? Icons.expand_less : Icons.expand_more,
                  size: 14,
                  color: Colors.white70,
                ),
              ],
            ),
          ),
          if (_expanded)
            for (final hop in widget.trace) _hopRow(hop, isEn),
        ],
      ),
    );
  }

  Widget _hopRow(HopObservation hop, bool isEn) {
    final status = switch (hop.role) {
      HopRole.sender => isEn ? 'encrypted' : 'a criptat',
      HopRole.recipient => isEn ? 'decrypted ✓' : 'a decriptat ✓',
      HopRole.relay => hop.canRead
          ? (isEn ? 'READ IT ⚠' : 'A CITIT ⚠')
          : (isEn ? 'forwarded, cannot read' : 'a transmis, nu poate citi'),
    };
    final color = hop.role == HopRole.relay
        ? (hop.canRead ? CrowdHopsColors.red : Colors.white60)
        : CrowdHopsColors.mint;

    return Padding(
      padding: const EdgeInsets.only(top: 5),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${hop.node} · $status',
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: color,
            ),
          ),
          Text(
            'ttl ${hop.ttl} · hop ${hop.hopCount} · ${hop.bytesOnAir} B · ${hop.wirePreview}',
            style: const TextStyle(
              fontSize: 10,
              fontFamily: 'monospace',
              color: Colors.white60,
            ),
          ),
        ],
      ),
    );
  }
}

class _FilterChip extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _FilterChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: OutlinedButton(
        style: OutlinedButton.styleFrom(
          backgroundColor: selected ? Colors.white : CrowdHopsColors.surface2,
          foregroundColor: selected ? Colors.black : Colors.white,
          side: BorderSide.none,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          minimumSize: Size.zero,
        ),
        onPressed: onTap,
        child: Text(label, style: const TextStyle(fontSize: 12)),
      ),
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
          borderRadius: BorderRadius.circular(12),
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
