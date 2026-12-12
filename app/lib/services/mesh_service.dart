import 'package:flutter/foundation.dart';
import '../domain/models.dart';

/// Clean transport-agnostic boundary. UI depends only on this interface;
/// swap MockMeshService with NativeBleMeshService without rewriting UI.
abstract class MeshService extends ChangeNotifier {
  MeshSnapshot get snapshot;

  void sendSquadMessage(String text);
  void sendQuickStatus(String status);
  void triggerSos();
  void cancelSos();
  void toggleFindMeFlash([String? targetFriendId]);
  void toggleGhostMode();
  void toggleLostPhone(String friendId);
  void reportZoneVibe(int zoneId, {required bool isHype});
  void updateMedicalCard(MedicalCard card);
  void setBatteryPct(int pct);
  void setCharging(bool charging);
  void setHeadingDeg(double deg);
  void setMyDelta(GeoDelta4 delta);
  void setNetworkMode(NetworkMode mode);
  void injectOfficialAlert(String text, {bool spoofed = false});
  void stepSimulation();
}
