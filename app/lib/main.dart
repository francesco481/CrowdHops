import 'package:flutter/material.dart';
import 'domain/models.dart';
import 'services/mesh_service.dart';
import 'services/mock_mesh_service.dart';
import 'ui/screens/chat_screen.dart';
import 'ui/screens/map_screen.dart';
import 'ui/screens/radar_screen.dart';
import 'ui/screens/sos_screen.dart';
import 'ui/theme/crowdhops_theme.dart';
import 'ui/widgets/diagnostics_sheet.dart';
import 'ui/widgets/top_status_bar.dart';

void main() {
  runApp(const CrowdHopsRoot());
}

class CrowdHopsRoot extends StatefulWidget {
  final MeshService? service;

  const CrowdHopsRoot({super.key, this.service});

  @override
  State<CrowdHopsRoot> createState() => _CrowdHopsRootState();
}

class _CrowdHopsRootState extends State<CrowdHopsRoot> {
  late final MeshService _service;
  late final bool _ownsService;
  int _tabIndex = 0;

  @override
  void initState() {
    super.initState();
    _ownsService = widget.service == null;
    _service = widget.service ?? MockMeshService();
  }

  @override
  void dispose() {
    if (_ownsService) {
      _service.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'CrowdHops — Beach, Please!',
      debugShowCheckedModeBanner: false,
      theme: buildCrowdHopsTheme(),
      home: AnimatedBuilder(
        animation: _service,
        builder: (context, _) {
          final snapshot = _service.snapshot;
          return Scaffold(
            body: SafeArea(
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 440),
                  child: Column(
                    children: [
                      TopStatusBar(
                        snapshot: snapshot,
                        onOpenDiagnostics: () => showModalBottomSheet(
                          context: context,
                          isScrollControlled: true,
                          backgroundColor: CrowdHopsColors.surface,
                          builder: (_) => DiagnosticsSheet(service: _service),
                        ),
                      ),
                      if (snapshot.telemetry.relayRole == RelayRole.lastBreath)
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.symmetric(
                              horizontal: 14, vertical: 6),
                          color: CrowdHopsColors.red.withValues(alpha: 0.22),
                          child: const Text(
                            'LAST BREATH MODE ACTIV (≤15%): hartă și releu oprite; beacon trimis la 2 min.',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFFFF9AA8),
                            ),
                          ),
                        ),
                      Expanded(
                        child: switch (_tabIndex) {
                          0 => RadarScreen(
                              snapshot: snapshot, service: _service),
                          1 =>
                            MapScreen(snapshot: snapshot, service: _service),
                          2 =>
                            ChatScreen(snapshot: snapshot, service: _service),
                          _ =>
                            SosScreen(snapshot: snapshot, service: _service),
                        },
                      ),
                    ],
                  ),
                ),
              ),
            ),
            bottomNavigationBar: NavigationBar(
              selectedIndex: _tabIndex,
              onDestinationSelected: (i) => setState(() => _tabIndex = i),
              destinations: const [
                NavigationDestination(
                  icon: Icon(Icons.explore),
                  label: 'Radar',
                ),
                NavigationDestination(
                  icon: Icon(Icons.map),
                  label: 'Hartă',
                ),
                NavigationDestination(
                  icon: Icon(Icons.chat_bubble_outline),
                  label: 'Mesh Chat',
                ),
                NavigationDestination(
                  icon: Icon(Icons.warning_amber_rounded,
                      color: CrowdHopsColors.red),
                  label: 'SOS',
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}
