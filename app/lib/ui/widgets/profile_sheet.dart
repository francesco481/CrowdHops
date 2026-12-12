import 'package:flutter/material.dart';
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
                            const Text(
                              'Profilul tău',
                              style: TextStyle(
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
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            const Text(
                              'Identitate Festival (Lost & Found + SOS)',
                              style: TextStyle(
                                fontWeight: FontWeight.w800,
                                fontSize: 14,
                              ),
                            ),
                            if (_saved)
                              const Text(
                                'Salvat',
                                style: TextStyle(
                                  color: CrowdHopsColors.mint,
                                  fontWeight: FontWeight.w700,
                                  fontSize: 12,
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        const Text(
                          'Numele și prenumele sunt folosite doar ca Beach, Please! SOS & Lost & Found să îți poată da mesaj dacă ai pierdut un act, telefon sau bun personal.',
                          style: TextStyle(
                            fontSize: 12,
                            color: CrowdHopsColors.muted,
                          ),
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(
                              child: TextField(
                                controller: _firstCtrl,
                                decoration: InputDecoration(
                                  labelText: 'Prenume',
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
                                  labelText: 'Nume',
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
                            onPressed: () {
                              widget.service.updateProfile(
                                firstName: _firstCtrl.text,
                                lastName: _lastCtrl.text,
                              );
                              setState(() => _saved = true);
                            },
                            child: const Text('Salvează numele'),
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
                        title: const Text(
                          'Notificări Push & In-App',
                          style: TextStyle(
                              fontWeight: FontWeight.w700, fontSize: 14),
                        ),
                        subtitle: const Text(
                          'Alerte instant pentru mesaje, SOS și Lost & Found',
                          style: TextStyle(
                              fontSize: 12, color: CrowdHopsColors.muted),
                        ),
                        activeThumbColor: CrowdHopsColors.instaRose,
                        value: me.notificationsEnabled,
                        onChanged: (_) => widget.service.toggleNotifications(),
                      ),
                      const Divider(height: 1, color: CrowdHopsColors.border),
                      SwitchListTile(
                        title: const Text(
                          'Mod Invizibil (Ghost Mode)',
                          style: TextStyle(
                              fontWeight: FontWeight.w700, fontSize: 14),
                        ),
                        subtitle: const Text(
                          'Prietenii nu îți mai văd poziția pe hartă',
                          style: TextStyle(
                              fontSize: 12, color: CrowdHopsColors.muted),
                        ),
                        activeThumbColor: CrowdHopsColors.instaRose,
                        value: me.ghostMode,
                        onChanged: (_) => widget.service.toggleGhostMode(),
                      ),
                      const Divider(height: 1, color: CrowdHopsColors.border),
                      SwitchListTile(
                        title: const Text(
                          'Economisire automată sub 15%',
                          style: TextStyle(
                              fontWeight: FontWeight.w700, fontSize: 14),
                        ),
                        subtitle: const Text(
                          'Păstrează ultimul tău loc vizibil grupului când bateria e critică',
                          style: TextStyle(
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
                    title: const Text(
                      'Notificare Lost & Found pe numele meu',
                      style:
                          TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5),
                    ),
                    subtitle: Text(
                      _lostSent
                          ? 'Mesaj primit în „Beach, Please! Official & SOS”'
                          : 'Exemplu mesaj când un bun pe numele ${me.fullName} este găsit',
                      style: const TextStyle(
                          fontSize: 12, color: CrowdHopsColors.muted),
                    ),
                    trailing: TextButton(
                      onPressed: () {
                        widget.service.notifyLostItemFoundByName();
                        setState(() => _lostSent = true);
                      },
                      child: const Text('Testează'),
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
