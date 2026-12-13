import 'package:flutter/material.dart';
import '../../domain/geo.dart';
import '../../domain/l10n.dart';
import '../../domain/models.dart';
import '../../services/mesh_service.dart';
import '../theme/crowdhops_theme.dart';

class SmartMeetingSheet extends StatefulWidget {
  final MeshService service;
  final String conversationId;

  const SmartMeetingSheet({
    super.key,
    required this.service,
    required this.conversationId,
  });

  @override
  State<SmartMeetingSheet> createState() => _SmartMeetingSheetState();
}

class _SmartMeetingSheetState extends State<SmartMeetingSheet> {
  int _selectedIdx = 0;

  @override
  Widget build(BuildContext context) {
    final snapshot = widget.service.snapshot;
    final l10n = L10n(snapshot.me.language);
    final isSimulation = widget.service.usesSimulatedLocations;
    final conv = snapshot.conversations
        .where((c) => c.id == widget.conversationId)
        .firstOrNull;

    final List<FriendNode> convFriends;
    if (conv?.kind == ConversationKind.dm && conv?.friendId != null) {
      convFriends =
          snapshot.friends.where((f) => f.id == conv!.friendId).toList();
    } else if (conv?.kind == ConversationKind.group &&
        (conv?.memberIds.isNotEmpty ?? false)) {
      final matched = snapshot.friends
          .where((f) => conv!.memberIds.contains(f.id))
          .toList();
      convFriends = matched.isNotEmpty ? matched : snapshot.friends;
    } else {
      convFriends = snapshot.friends;
    }

    bool friendHasActiveLocation(FriendNode f) =>
        !f.isGhost &&
        !f.isLostPhone &&
        (isSimulation || f.positionUpdatedAt != null);

    final activeFriends = convFriends.where(friendHasActiveLocation).toList();
    final excludedNames = <String>[
      if (snapshot.me.ghostMode || !widget.service.hasLocationFix)
        snapshot.me.firstName.isEmpty ? 'Tu' : snapshot.me.firstName,
      for (final f in convFriends)
        if (f.isGhost || (!isSimulation && f.positionUpdatedAt == null)) f.name,
    ];

    final meActive = !snapshot.me.ghostMode && widget.service.hasLocationFix;
    final options = computeSmartMeetings(
      snapshot.me,
      activeFriends,
      snapshot.zones,
      includeMe: meActive,
      requireActiveFix: !isSimulation,
    ).take(3).toList();

    if (options.isEmpty) {
      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.auto_awesome,
                          size: 18, color: CrowdHopsColors.accent),
                      const SizedBox(width: 7),
                      Text(
                        l10n.smartMeetingTitle,
                        style: const TextStyle(
                            fontWeight: FontWeight.w800, fontSize: 17),
                      ),
                    ],
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Text(
                l10n.smartMeetingNoActiveLocations,
                style: const TextStyle(
                    fontSize: 13, color: CrowdHopsColors.muted, height: 1.4),
              ),
            ],
          ),
        ),
      );
    }
    final selected = options[_selectedIdx.clamp(0, options.length - 1)];

    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Icon(Icons.auto_awesome,
                              size: 18, color: CrowdHopsColors.accent),
                          const SizedBox(width: 7),
                          Text(
                            l10n.smartMeetingTitle,
                            style: const TextStyle(
                                fontWeight: FontWeight.w800, fontSize: 17),
                          ),
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        l10n.smartMeetingSub,
                        style: const TextStyle(
                            fontSize: 12, color: CrowdHopsColors.muted),
                      ),
                      if (excludedNames.isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Row(
                          children: [
                            const Icon(
                              Icons.visibility_off_outlined,
                              size: 13,
                              color: CrowdHopsColors.muted,
                            ),
                            const SizedBox(width: 5),
                            Expanded(
                              child: Text(
                                l10n.smartMeetingActiveOnlyNote(
                                  excludedNames.join(', '),
                                ),
                                style: const TextStyle(
                                  fontSize: 11.5,
                                  color: CrowdHopsColors.muted,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
                IconButton(
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
            const SizedBox(height: 12),
            for (var i = 0; i < options.length; i++) ...[
              _MeetingOptionCard(
                rec: options[i],
                isBest: i == 0,
                isSelected: i == _selectedIdx,
                l10n: l10n,
                onTap: () => setState(() => _selectedIdx = i),
              ),
              const SizedBox(height: 10),
            ],
            Container(
              decoration: BoxDecoration(
                gradient: CrowdHopsColors.igGradient,
                borderRadius: BorderRadius.circular(14),
              ),
              child: ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.transparent,
                  shadowColor: Colors.transparent,
                  foregroundColor: CrowdHopsColors.onAccent,
                  padding: const EdgeInsets.symmetric(vertical: 13),
                ),
                onPressed: () {
                  widget.service.proposeSmartMeeting(
                    widget.conversationId,
                    selected,
                  );
                  Navigator.of(context).pop();
                },
                icon: const Icon(Icons.location_on, size: 17),
                label: Text('${l10n.proposeMeetingBtn}: ${selected.zoneName}'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MeetingOptionCard extends StatelessWidget {
  final MeetingRecommendation rec;
  final bool isBest;
  final bool isSelected;
  final L10n l10n;
  final VoidCallback onTap;

  const _MeetingOptionCard({
    required this.rec,
    required this.isBest,
    required this.isSelected,
    required this.l10n,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final crowdLabel = rec.neighborDensity < 70
        ? l10n.lowCrowdTag
        : rec.neighborDensity < 150
            ? l10n.mediumCrowdTag
            : l10n.busyCrowdTag;
    final crowdColor = rec.neighborDensity < 70
        ? CrowdHopsColors.mint
        : rec.neighborDensity < 150
            ? CrowdHopsColors.gold
            : CrowdHopsColors.red;

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(18),
      child: Container(
        padding: const EdgeInsets.all(13),
        decoration: BoxDecoration(
          color: isSelected
              ? CrowdHopsColors.accent.withValues(alpha: 0.10)
              : CrowdHopsColors.surface2,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: isSelected
                ? CrowdHopsColors.accent
                : CrowdHopsColors.border,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Row(
                    children: [
                      Flexible(
                        child: Text(
                          rec.zoneName,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              fontWeight: FontWeight.w800, fontSize: 15),
                        ),
                      ),
                      if (isBest) ...[
                        const SizedBox(width: 7),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 7, vertical: 2),
                          decoration: BoxDecoration(
                            gradient: CrowdHopsColors.igGradient,
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            l10n.bestSpotBadge,
                            style: const TextStyle(
                              fontSize: 9.5,
                              fontWeight: FontWeight.w900,
                              color: CrowdHopsColors.onAccent,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                Text(
                  crowdLabel,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: crowdColor,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Row(
              children: [
                Text(
                  l10n.avgMaxStats(rec.avgDistM, rec.maxDistM),
                  style: const TextStyle(
                      fontSize: 12, color: CrowdHopsColors.muted),
                ),
                if (rec.priorityFriendName != null) ...[
                  const SizedBox(width: 8),
                  Text(
                    '· ${l10n.nearFriendTag(rec.priorityFriendName!)}',
                    style: const TextStyle(
                      fontSize: 11.5,
                      color: CrowdHopsColors.mint,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final entry in rec.memberDistances.entries)
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.35),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      '${entry.key}: ${entry.value} m',
                      style: const TextStyle(
                          fontSize: 11, fontWeight: FontWeight.w600),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
