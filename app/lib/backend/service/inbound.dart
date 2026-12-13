part of '../local_mesh_service.dart';

/// The way in: every beacon and packet the transport delivers is verified,
/// checked by the router, decrypted if it is for us, and turned into state.
mixin _Inbound on _ServiceState, _Zones, _Identity, _Outbound, _Positions, _Messages, _Friends, _Groups, _Sos {
  void _onPeerCountChanged(int count) {
    if (_disposed) return;
    final prev = _snapshot.telemetry.activeBlePeers;
    final now = _clock();
    final myZoneId = _nearestZoneId(_snapshot.me.delta);
    for (final entry in _zonePeerCounts.values) {
      entry.remove('me-local');
    }
    if (count > 0) {
      (_zonePeerCounts[myZoneId] ??= {})['me-local'] = (count: count, at: now);
    }
    final updatedZones = _computeUpdatedZones(now);
    _snapshot = _copySnapshot(
      zones: updatedZones,
      telemetry: _snapshot.telemetry.copyWith(activeBlePeers: count),
    );
    notifyListeners();
    if (count > 0 && count > prev) {
      unawaited(_flushOutboundQueue());
      unawaited(_maybePublishPosition());
    }
  }

  void _onInboundBeacon(InboundBeaconEvent event) {
    if (_disposed) return;
    final frame = event.frame;
    final now = _clock();

    var friendChanged = false;
    final updatedFriends = _snapshot.friends.map((f) {
      if (f.id == event.peerId || f.ephemeralIdHex == frame.ephemeralIdHex) {
        friendChanged = true;
        // Beacons are unauthenticated and readable by anyone, so their
        // coordinates are ignored: positions come only from encrypted
        // squadLocation packets (see _applyFriendPosition).
        return f.copyWith(
          batteryPct: frame.estimatedBatteryPct,
          lastSeenAt: now,
          rssi: event.rssi,
          isLostPhone: f.isLostPhone || frame.isLostPhone,
          flashSyncActive: frame.flashSyncActive,
        );
      }
      return f;
    }).toList();

    // Update zone density passively from ALL mesh beacons (friends + strangers).
    final zonesChanged = _recordZoneObservation(
      zoneId: frame.zoneId,
      peerId: event.peerId,
      neighborCount: frame.neighborCount,
      now: now,
    );
    final updatedZones = zonesChanged ? _computeUpdatedZones(now) : null;

    if (friendChanged || updatedZones != null) {
      _snapshot = _copySnapshot(
        friends: friendChanged ? updatedFriends : null,
        zones: updatedZones,
      );
      notifyListeners();
    }
  }

  Future<void> _onInboundPacket(InboundPacketEvent event) async {
    if (_disposed) return;
    final epoch = _rekeyEpoch;
    WireMeshPacket packet;
    try {
      packet = WireMeshPacket.decode(event.rawPacket);
    } catch (_) {
      return;
    }

    var signatureVerified = false;
    if (WireMeshPacket.requiresSignature(packet.type)) {
      if (packet.type == PacketType.officialAlert) {
        signatureVerified =
            await _crypto.verifyPacketSignature(packet, _organizerPubKey);
      } else if (packet.type == PacketType.sos) {
        // The SOS carries its signer's key, so strangers can verify and relay
        // it. The key must match the header's senderKeyId, so a forger cannot
        // swap in their own key and keep someone else's id.
        signatureVerified = await _verifySelfSignedSos(packet);
      } else if (packet.type == PacketType.groupLeave ||
          packet.type == PacketType.groupDelete) {
        signatureVerified = await _verifySelfSignedGroupLeave(packet);
      } else if (packet.type == PacketType.unfriend) {
        final pub = _friendPubKeys[packet.senderKeyIdHex];
        signatureVerified = pub != null &&
            await _crypto.verifyPacketSignature(packet, pub);
      } else {
        final pub = _friendPubKeys[packet.senderKeyIdHex] ?? _myPubKey;
        signatureVerified = await _crypto.verifyPacketSignature(packet, pub);
      }
    }
    if (_disposed || epoch != _rekeyEpoch) return;

    final decision = _router.evaluateInbound(
      packet: packet,
      signatureVerified: signatureVerified,
      relayRole: _snapshot.telemetry.relayRole,
      batteryPct: _snapshot.telemetry.batteryPct,
      isCharging: _snapshot.telemetry.isCharging,
      activeNeighbors: _snapshot.telemetry.activeBlePeers,
    );

    if (decision == IngressDecision.dropDuplicate ||
        decision == IngressDecision.dropInvalidSignature ||
        decision == IngressDecision.dropRateLimited) {
      _snapshot = _copySnapshot(
        telemetry: _snapshot.telemetry.copyWith(
          packetsDeduped: _router.packetsDeduped,
          packetsRateLimited: _router.packetsRateLimited,
        ),
      );
      notifyListeners();
      return;
    }

    await _store.recordSeenMsgId(
      packet.msgIdHex,
      DateTime.now().millisecondsSinceEpoch,
    );

    if (_disposed || epoch != _rekeyEpoch) return;
    await _applyDecodedPacketToState(
      packet: packet,
      signatureVerified: signatureVerified,
      peerId: event.peerId,
    );

    if (_disposed || epoch != _rekeyEpoch) return;
    if (decision == IngressDecision.acceptLocalAndForward) {
      await _flushOutboundQueue();
    }
  }

  Future<void> _applyDecodedPacketToState({
    required WireMeshPacket packet,
    required bool signatureVerified,
    required String peerId,
  }) async {
    final ts = DateTime.fromMillisecondsSinceEpoch(packet.timestampSec * 1000);

    switch (packet.type) {
      case PacketType.squadChat:
      case PacketType.squadLocation:
        var plain = await _crypto.decryptSquadPayload(
          squadRootKey: _squadRootKey,
          payload: packet.payload,
          aad: packet.aeadAad(),
        );
        if (plain == null) {
          for (final squad in _groupSquadKeys.values) {
            plain = await _crypto.decryptSquadPayload(
              squadRootKey: squad.rootKey,
              payload: packet.payload,
              aad: packet.aeadAad(),
            );
            if (plain != null) break;
          }
        }
        if (plain == null) return;
        final position = WireCodec.decodePositionPlaintext(plain);
        if (position != null) {
          _applyFriendPosition(
              packet: packet, position: position, peerId: peerId);
          return;
        }
        final decoded = WireCodec.decodeSquadPlaintext(plain);
        final payloadName = decoded.senderName;
        if (payloadName != null && payloadName.isNotEmpty) {
          _knownPeerNames[packet.senderKeyIdHex] = payloadName;
        }
        final senderName = _resolvePeerName(
          peerId,
          packet.senderKeyIdHex,
          fallbackName: payloadName,
        );
        _recordGroupMember(decoded.conversationId, 'f-${packet.senderKeyIdHex}');
        await _appendUiMessage(
          MeshMessage(
            msgId: packet.msgIdHex,
            conversationId: decoded.conversationId,
            type: packet.type,
            priority: packet.priority,
            ttl: packet.ttl,
            hopCount: packet.hopCount,
            senderId: peerId,
            senderName: senderName,
            text: decoded.text,
            timestamp: ts,
            verifiedEd25519: signatureVerified,
            encryptedE2EE: true,
            hopTrace: [senderName, 'Mesh', 'Tu'],
          ),
        );
        break;

      case PacketType.directMessage:
        await _ensureE2eeReady();
        final cipher = _dmCipher;
        if (cipher == null || _qrContacts.isEmpty) return;
        try {
          final opened = await cipher.open(
            MeshPacket.decode(packet.encode()),
            _qrContacts.values.map((c) => c.identity),
          );
          if (opened == null) return;
          final sender = _qrContacts.values.firstWhere(
            (c) => constantTimeEquals(
                c.identity.signPublicKey, opened.sender.signPublicKey),
          );

          // Live location ping sealed with the sender's personal X25519 key.
          final pos = WireCodec.decodePositionPlaintext(opened.plaintext);
          if (pos != null) {
            _applyFriendPosition(
                packet: packet, position: pos, dmSender: sender);
            return;
          }

          // Smart Meeting proposal (subtype 1) or normal encrypted DM text.
          var msgType = PacketType.directMessage;
          var text = opened.text;
          if (opened.plaintext.length >= 2 &&
              opened.plaintext[0] == 0 &&
              opened.plaintext[1] == 1) {
            msgType = PacketType.squadLocation;
            text = utf8.decode(opened.plaintext.sublist(2), allowMalformed: true);
          }

          final dmFriendId = 'f-${sender.identity.keyIdHex}';
          await _appendUiMessage(
            MeshMessage(
              msgId: packet.msgIdHex,
              conversationId: 'dm:$dmFriendId',
              type: msgType,
              priority: packet.priority,
              ttl: packet.ttl,
              hopCount: packet.hopCount,
              senderId: dmFriendId,
              senderName: sender.name,
              text: text,
              timestamp: ts,
              verifiedEd25519: true,
              encryptedE2EE: true,
              hopTrace: [sender.name, 'X25519 E2EE', 'Tu'],
            ),
          );
        } catch (_) {
          return;
        }
        break;

      case PacketType.officialAlert:
        final alert = WireCodec.decodeOfficialPayload(packet.payload);
        await _appendUiMessage(
          MeshMessage(
            msgId: packet.msgIdHex,
            conversationId: 'channel:official',
            type: PacketType.officialAlert,
            priority: packet.priority,
            ttl: packet.ttl,
            hopCount: packet.hopCount,
            senderId: 'org-bp-root',
            senderName: 'Beach, Please! Official & SOS',
            text: alert.text,
            timestamp: ts,
            verifiedEd25519: signatureVerified,
            encryptedE2EE: false,
            hopTrace: const ['Organizer Key (Ed25519)', 'Mesh Relay', 'Tu'],
          ),
        );
        break;

      case PacketType.sos:
        final sos = WireCodec.decodeSosPayload(packet.payload);
        // The SOS header carries where the sender is (see _broadcastSignedSos).
        final sosAt = packet.hasValidGeoHint ? packet.geoHint : null;
        if (sosAt != null && signatureVerified) {
          // A friend in trouble is shown where they are, at once.
          final friends = _snapshot.friends
              .map((f) => f.ephemeralIdHex == packet.senderKeyIdHex
                  ? f.copyWith(
                      delta: sosAt,
                      lastSeenAt: DateTime.now(),
                      positionUpdatedAt: DateTime.now(),
                      isGhost: false,
                    )
                  : f)
              .toList();
          _snapshot = _copySnapshot(friends: friends);
        }
        await _appendUiMessage(
          MeshMessage(
            msgId: packet.msgIdHex,
            // After the first-run name screen the default group is gone; the
            // official channel is the one every phone has.
            conversationId:
                _snapshot.conversations.any((c) => c.id == 'group:squad-bp42')
                    ? 'group:squad-bp42'
                    : 'channel:official',
            type: PacketType.sos,
            priority: QoSPriority.criticalP0,
            ttl: packet.ttl,
            hopCount: packet.hopCount,
            senderId: peerId,
            senderName: 'SOS URGENT (${sos.senderName})',
            text: _describeSos(sos, sosAt),
            timestamp: ts,
            verifiedEd25519: signatureVerified,
            encryptedE2EE: false,
            hopTrace: [sos.senderName, 'P0 Critical', 'Tu'],
          ),
        );
        break;

      case PacketType.zonePulse:
        final zp = WireCodec.decodeZonePulse(packet.payload);
        final pulseNow = _clock();
        if (_recordZoneObservation(
          zoneId: zp.zoneId,
          peerId: peerId,
          neighborCount: zp.neighborCount,
          now: pulseNow,
        )) {
          final updatedZones = _computeUpdatedZones(pulseNow);
          if (updatedZones != null) {
            _snapshot = _copySnapshot(zones: updatedZones);
          }
        }
        reportZoneVibe(zp.zoneId, isHype: zp.isHype);
        break;

      case PacketType.lostPhone:
        final lp = WireCodec.decodeLostPhonePayload(packet.payload);
        final targetHex = WireCodec.bytesToHex(lp.targetKeyId);
        final updatedFriends = _snapshot.friends
            .map(
              (f) => f.ephemeralIdHex == targetHex
                  ? f.copyWith(isLostPhone: lp.isLost, delta: lp.delta)
                  : f,
            )
            .toList();
        _snapshot = _copySnapshot(friends: updatedFriends);
        notifyListeners();
        break;

      case PacketType.friendHandshake:
        try {
          final hs = WireCodec.decodeFriendHandshakePayload(packet.payload);
          final myId = await _ensureE2eeReady();
          final mine = myId.publicIdentity;
          if (!constantTimeEquals(hs.targetKeyId, mine.keyId)) return;
          if (constantTimeEquals(hs.senderSignPub, mine.signPublicKey)) return;

          final senderPub = await PublicIdentity.fromKeys(
            dhPublicKey: hs.senderDhPub,
            signPublicKey: hs.senderSignPub,
          );
          final senderContact = Contact(name: hs.senderName, identity: senderPub);
          final friendId = 'f-${senderPub.keyIdHex}';
          if (_snapshot.friends
                  .any((f) => f.id == friendId || f.id == senderContact.id) ||
              _snapshot.pendingFriendRequests
                  .any((r) => r.contactId == senderContact.id)) {
            return;
          }
          final code = await safetyCode(mine, senderPub);
          final req = PendingFriendRequest(
            contactId: senderContact.id,
            name: senderContact.name,
            dhPublicKey: List<int>.from(hs.senderDhPub),
            signPublicKey: List<int>.from(hs.senderSignPub),
            safetyCode: code,
            receivedAt: DateTime.now(),
          );
          if (!_disposed) {
            _snapshot = _copySnapshot(
              pendingFriendRequests: [..._snapshot.pendingFriendRequests, req],
            );
            notifyListeners();
          }
        } catch (_) {
          return;
        }
        break;

      case PacketType.unfriend:
        if (!signatureVerified) return;
        try {
          final uf = WireCodec.decodeUnfriendPayload(packet.payload);
          final myId = await _ensureE2eeReady();
          final mine = myId.publicIdentity;
          final isForMe = uf.isAllFriends ||
              constantTimeEquals(uf.targetKeyId, mine.keyId) ||
              constantTimeEquals(uf.targetKeyId, _mySenderKeyId);
          if (!isForMe) return;
          await _applyRemoteUnfriend(packet.senderKeyIdHex);
        } catch (_) {
          return;
        }
        break;

      case PacketType.groupLeave:
        if (!signatureVerified) return;
        try {
          final gl = WireCodec.decodeGroupLeavePayload(packet.payload);
          await _applyRemoteGroupLeave(
            gl.conversationId,
            packet.senderKeyIdHex,
          );
        } catch (_) {
          return;
        }
        break;

      case PacketType.groupDelete:
        if (!signatureVerified) return;
        try {
          final gd = WireCodec.decodeGroupDeletePayload(packet.payload);
          final conv = _snapshot.conversations
              .where((c) =>
                  c.id == gd.conversationId && c.kind == ConversationKind.group)
              .firstOrNull;
          if (conv == null) return;
          if (conv.adminKeyIdHex == null ||
              conv.adminKeyIdHex!.toLowerCase() !=
                  packet.senderKeyIdHex.toLowerCase()) {
            return;
          }
          await _removeGroupLocally(gd.conversationId);
        } catch (_) {
          return;
        }
        break;
    }
  }

  Future<bool> _verifySelfSignedGroupLeave(WireMeshPacket packet) async {
    try {
      final gl = WireCodec.decodeGroupLeavePayload(packet.payload);
      final derivedId = await _crypto.computeSenderKeyId(gl.senderPublicKey);
      if (!constantTimeEquals(derivedId, packet.senderKeyId)) return false;
      return await _crypto.verifyPacketSignature(packet, gl.senderPublicKey);
    } catch (_) {
      return false;
    }
  }

  String _resolvePeerName(
    String peerId,
    String senderKeyIdHex, {
    String? fallbackName,
  }) {
    for (final f in _snapshot.friends) {
      if (f.id == peerId || f.ephemeralIdHex == senderKeyIdHex) return f.name;
    }
    final qrName = _qrContacts[senderKeyIdHex]?.name;
    if (qrName != null && qrName.trim().isNotEmpty) return qrName.trim();
    final inline = fallbackName?.trim();
    if (inline != null && inline.isNotEmpty) return inline;
    final cached = _knownPeerNames[senderKeyIdHex];
    if (cached != null && cached.isNotEmpty) return cached;
    return 'Node-$senderKeyIdHex';
  }
}
