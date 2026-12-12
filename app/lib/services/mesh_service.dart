import 'package:flutter/foundation.dart';
import '../domain/models.dart';

/// Clean transport-agnostic boundary. UI depends only on this interface;
/// swap MockMeshService with NativeBleMeshService without rewriting UI.
abstract class MeshService extends ChangeNotifier {
  MeshSnapshot get snapshot;

  bool get usesSimulatedLocations => false;
  bool get hasLocationFix => usesSimulatedLocations;

  void sendMessage(String conversationId, String text);
  void sendSquadMessage(String text);
  void sendQuickStatus(String conversationId, String status);
  void markConversationRead(String conversationId);
  String createGroup(String title);

  /// This device's friend QR payload (public keys only, no secrets).
  Future<String> myContactCode();

  /// Adds a friend from their scanned QR payload and broadcasts a 1-scan handshake.
  /// Throws [FormatException] if the code is invalid or is this device's own.
  Future<FriendAddResult> addFriendFromCode(String code);

  /// Accepts an incoming 1-scan friend request popup from [contactId].
  Future<void> acceptFriendRequest(String contactId);

  /// Declines and dismisses an incoming friend request from [contactId].
  void declineFriendRequest(String contactId);

  /// QR payload that lets someone join group [conversationId].
  /// It contains the group key. Throws [ArgumentError] if not a group.
  Future<String> groupInviteCode(String conversationId);

  /// Joins a group from its scanned invite QR payload.
  /// Throws [FormatException] if the code is invalid.
  Future<GroupJoinResult> joinGroupFromCode(String code);
  /// [description]: a few words from the person in trouble, sent with the SOS.
  void triggerSos({String description = ''});
  void cancelSos();
  void toggleFindMeFlash([String? targetFriendId]);
  void toggleGhostMode();
  void toggleAutoBatterySaver();
  void toggleNotifications();
  void setLanguage(AppLanguage language);
  void dismissNotificationBanner();
  void markAllNotificationsRead();
  void simulateIncomingMessage();
  void proposeSmartMeeting(String conversationId, MeetingRecommendation rec);
  void clearActiveMeeting();
  void completeOnboarding({required String firstName, required String lastName});
  void removeFriend(String friendId);
  void leaveGroup(String conversationId);
  bool isGroupAdmin(String conversationId);
  void deleteGroup(String conversationId);
  void disconnectAllFriends();
  void updateProfile({required String firstName, required String lastName});
  void notifyLostItemFoundByName();
  void toggleLostPhone(String friendId);
  void reportZoneVibe(int zoneId, {required bool isHype});
  void updateMedicalCard(MedicalCard card);
  void setBatteryPct(int pct);
  void setCharging(bool charging);
  void setHeadingDeg(double deg);
  void setMyDelta(GeoDelta4 delta);
  Future<void> flushLastKnownLocation();
  void setNetworkMode(NetworkMode mode);
  void injectOfficialAlert(String text, {bool spoofed = false});
  void stepSimulation();
}
