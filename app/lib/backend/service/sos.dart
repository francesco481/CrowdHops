part of '../local_mesh_service.dart';

/// SOS: the signed alert with the sender's position and medical card, and
/// what its receiver reads.
mixin _Sos on _ServiceState, _Zones, _Identity, _Outbound, _Messages {
  Future<bool> _verifySelfSignedSos(WireMeshPacket packet) async {
    final pub = WireCodec.sosSenderPublicKey(packet.payload);
    if (pub == null) return false;
    final keyId = await _crypto.computeSenderKeyId(pub);
    if (!constantTimeEquals(keyId, packet.senderKeyId)) return false;
    return _crypto.verifyPacketSignature(packet, pub);
  }

  @override
  void triggerSos({String description = ''}) {
    final note = description.trim();
    final medZones = _snapshot.zones
        .where((z) => z.kind == ZoneKind.medical || z.kind == ZoneKind.lostFound)
        .toList();
    var nearest = medZones.first;
    var bestDist = 1 << 30;
    for (final z in medZones) {
      final d = distanceMeters(_snapshot.me.delta, z.delta);
      if (d < bestDist) {
        bestDist = d;
        nearest = z;
      }
    }

    final delta = _snapshot.me.delta;
    final card = _snapshot.me.medicalCard;
    final msgIdBytes = _crypto.randomBytes(8);
    final sosId = 'sos-${WireCodec.bytesToHex(msgIdBytes.sublist(0, 4))}';
    final dxStr = delta.dx >= 0 ? '+${delta.dx}' : '${delta.dx}';
    final dyStr = delta.dy >= 0 ? '+${delta.dy}' : '${delta.dy}';

    final sosNotif = AppNotification(
      id: 'notif-$sosId',
      // The zones exist only on the Costinești map.
      title: isCostinestiMap ? 'SOS trimis către ${nearest.name}' : 'SOS trimis',
      body: isCostinestiMap
          ? 'Echipajul de prim ajutor (${bestDist}m) și prietenii tăi au primit poziția.'
          : 'Telefoanele din jur și prietenii tăi au primit poziția ta.',
      conversationId: 'group:squad-bp42',
      isOfficial: false,
      isSos: true,
      createdAt: DateTime.now(),
      read: false,
    );

    _snapshot = _copySnapshot(
      activeBanner: _snapshot.me.notificationsEnabled ? sosNotif : null,
      notifications: [sosNotif, ..._snapshot.notifications],
      sos: SosState(
        active: true,
        sentAt: DateTime.now(),
        lastPacketId: sosId,
        nearestSecurityZone: nearest.name,
        nearestSecurityDistM: bestDist,
        hopsToGateway: 2,
      ),
    );
    if (_snapshot.me.notificationsEnabled) {
      _scheduleBannerDismiss();
      LocalPushBridge.showPush(title: sosNotif.title, body: sosNotif.body);
    }

    unawaited(
      _appendUiMessage(
        MeshMessage(
          msgId: sosId,
          conversationId:
              _snapshot.conversations.any((c) => c.id == 'group:squad-bp42')
                  ? 'group:squad-bp42'
                  : 'channel:official',
          type: PacketType.sos,
          priority: QoSPriority.criticalP0,
          ttl: 12,
          hopCount: 0,
          senderId: _snapshot.me.id,
          senderName: 'SOS URGENT (Tu)',
          text:
              '${note.isEmpty ? '' : '„$note” • '}SOS @ (${dxStr}m, ${dyStr}m) • Grupa ${card.bloodType} • Alergii: ${card.allergies.isEmpty ? 'niciuna' : card.allergies}',
          timestamp: DateTime.now(),
          verifiedEd25519: true,
          encryptedE2EE: false,
          hopTrace: ['Tu (P0 Critical)', 'Ed25519 Signed', nearest.name],
        ),
        triggerNotify: false,
      ),
    );

    if (_initialized && _myKeyPair != null) {
      unawaited(_broadcastSignedSos(msgIdBytes, note));
    }
  }

  /// What the receiver of an SOS reads: who, where (distance and direction
  /// from this phone, nearest zone, coordinates) and the medical card.
  String _describeSos(
    ({
      String senderName,
      String bloodType,
      String allergies,
      String emergencyNote,
      String description,
    }) sos,
    GeoDelta4? at,
  ) {
    final parts = <String>['SOS'];
    if (sos.description.trim().isNotEmpty) {
      parts.add('„${sos.description.trim()}”');
    }
    if (at == null) {
      parts.add('poziție necunoscută');
    } else {
      final me = _snapshot.me.delta;
      parts.add(
          'la ${distanceMeters(me, at)} m spre ${cardinalDirection(bearingDegrees(me, at))}');
      FestivalZone? nearest;
      var best = 1 << 30;
      for (final z in _snapshot.zones) {
        final d = distanceMeters(at, z.delta);
        if (d < best) {
          best = d;
          nearest = z;
        }
      }
      // The zones exist only on the Costinești map.
      if (isCostinestiMap && nearest != null && best <= 150) {
        parts.add('lângă ${nearest.name} ($best m)');
      }
      final gps = deltaToLatLng(at);
      parts.add(
          'GPS ${gps.latitude.toStringAsFixed(5)}, ${gps.longitude.toStringAsFixed(5)}');
    }
    parts.add('Grupa ${sos.bloodType.isEmpty ? '?' : sos.bloodType}');
    parts.add('Alergii: ${sos.allergies.isEmpty ? 'niciuna' : sos.allergies}');
    if (sos.emergencyNote.trim().isNotEmpty) {
      parts.add('Notă: ${sos.emergencyNote.trim()}');
    }
    return parts.join(' • ');
  }

  Future<void> _broadcastSignedSos(Uint8List msgIdBytes, String description) async {
    final payload = WireCodec.encodeSosPayload(
      senderPublicKey: _myPubKey,
      senderName: _snapshot.me.fullName,
      bloodType: _snapshot.me.medicalCard.bloodType,
      allergies: _snapshot.me.medicalCard.allergies,
      emergencyNote: _snapshot.me.medicalCard.conditions,
      description: description,
    );
    final unsigned = WireMeshPacket(
      type: PacketType.sos,
      priority: QoSPriority.criticalP0,
      ttl: 12,
      hopCount: 0,
      msgIdBytes: msgIdBytes,
      senderKeyId: _mySenderKeyId,
      timestampSec: _unixSec,
      // Where the sender is, in clear and on purpose: whoever gets an SOS
      // must be able to find the person. It is the one packet that does this.
      geoHint: _snapshot.me.delta,
      payload: payload,
      signature: Uint8List(kEd25519SignatureBytes),
    );
    final signed = await _crypto.signPacket(unsigned, _myKeyPair!);
    await _queueAndSendWirePacket(signed);
    await _publishLocalBeacon();
  }

  @override
  void cancelSos() {
    _snapshot = _copySnapshot(sos: const SosState(active: false));
    notifyListeners();
    if (_initialized) {
      unawaited(_publishLocalBeacon());
    }
  }

  @override
  void updateMedicalCard(MedicalCard card) {
    _snapshot = _copySnapshot(me: _snapshot.me.copyWith(medicalCard: card));
    notifyListeners();
    if (_initialized) unawaited(_persistIdentity());
  }
}
