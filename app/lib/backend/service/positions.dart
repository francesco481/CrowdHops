part of '../local_mesh_service.dart';

/// Live positions: when this phone's own position is sent (encrypted, never
/// in clear) and how a friend's marker moves when theirs arrives.
mixin _Positions on _ServiceState, _Zones, _Identity, _Outbound {
  Future<void> _maybePublishPosition() async {
    if (_disposed || !_initialized || _snapshot.me.ghostMode) return;
    if (_transport.connectedPeerCount == 0) return;
    if (!_positionThrottle.shouldSend(_snapshot.me.delta, _clock())) return;
    await publishEncryptedPosition();
  }

  @override
  Future<void> flushLastKnownLocation() async {
    if (_disposed || !_initialized || _snapshot.me.ghostMode) return;
    _positionThrottle.reset();
    await publishEncryptedPosition();
  }

  /// Sends this phone's position, encrypted with the squad key and personal X25519
  /// keys. Relays see a `squadLocation` / `directMessage` packet with a hidden
  /// geoHint and random-looking bytes. Nothing is sent in ghost mode, or with no
  /// neighbour to hear it (a stale position is not worth storing and forwarding later).
  @visibleForTesting
  Future<void> publishEncryptedPosition() async {
    if (_disposed || !_initialized || _snapshot.me.ghostMode) return;
    // Without a GPS fix the position is a default, not where the phone is.
    if (!hasLocationFix) return;
    if (_transport.connectedPeerCount == 0) return;
    final epoch = _rekeyEpoch;
    final generation = _positionGeneration;
    // The slot rotates with the 15-minute beacon id, so a stored position
    // cannot be followed for longer than a beacon.
    final slotBase =
        'pos-${WireCodec.bytesToHex(await _crypto.computeEphemeralNodeId(
      _myIdentitySeed,
      _unixSec,
    ))}';
    if (_positionSlots.length > 256) _positionSlots.clear();
    final sentDelta = _snapshot.me.delta;
    _positionThrottle.markSent(sentDelta, _clock());

    final plain = WireCodec.encodePositionPlaintext(
      delta: sentDelta,
      batteryPct: _snapshot.telemetry.batteryPct,
      needsHelp: _snapshot.sos.active,
    );
    final stub = WireMeshPacket(
      type: PacketType.squadLocation,
      priority: QoSPriority.normalP2,
      ttl: 6,
      hopCount: 0,
      msgIdBytes: _crypto.randomBytes(8),
      senderKeyId: _mySenderKeyId,
      timestampSec: _unixSec,
      geoHint: _hiddenGeo,
      payload: Uint8List(0),
    );
    final enc = await _crypto.encryptSquadPayload(
      squadRootKey: _squadRootKey,
      plaintext: plain,
      aad: stub.aeadAad(),
    );
    final packet = stub.withPayload(enc);
    if (_disposed ||
        _snapshot.me.ghostMode ||
        epoch != _rekeyEpoch ||
        generation != _positionGeneration) return;
    _positionSlots[packet.msgIdHex] = '$slotBase-s';
    _router.enqueueOutbound(packet);
    await _store.recordSeenMsgId(
      packet.msgIdHex,
      DateTime.now().millisecondsSinceEpoch,
    );

    // Also seal our live position with personal X25519 keys (`DmCipher`) for
    // every QR-exchanged 1-to-1 friend, so friends without a shared group key
    // still receive authenticated, encrypted positions on Map & Radar offline.
    await _ensureE2eeReady();
    if (_disposed ||
        _snapshot.me.ghostMode ||
        epoch != _rekeyEpoch ||
        generation != _positionGeneration) return;
    final cipher = _dmCipher;
    if (cipher != null && _qrContacts.isNotEmpty) {
      var slotIndex = 0;
      for (final contact in _qrContacts.values.toList()) {
        if (_disposed ||
            _snapshot.me.ghostMode ||
            epoch != _rekeyEpoch ||
            generation != _positionGeneration) return;
        final sealed = await cipher.seal(
          recipient: contact.identity,
          plaintext: plain,
          priority: QoSPriority.normalP2,
          ttl: 6,
          geoHint: MeshPacket.unknownGeo,
        );
        final wire = WireMeshPacket.decode(sealed.encode());
        if (_disposed ||
            _snapshot.me.ghostMode ||
            epoch != _rekeyEpoch ||
            generation != _positionGeneration) return;
        _positionSlots[wire.msgIdHex] = '$slotBase-d${slotIndex++}';
        _router.enqueueOutbound(wire);
        await _store.recordSeenMsgId(
          wire.msgIdHex,
          DateTime.now().millisecondsSinceEpoch,
        );
      }
    }

    if (!_snapshot.me.ghostMode && generation == _positionGeneration) {
      await _flushOutboundQueue();
    }
  }

  /// Moves a friend's marker from a decrypted position update: the copy
  /// sealed to this phone alone ([dmSender] set) or the group copy. The
  /// sender is identified by a key the encryption authenticates, never by the
  /// neighbour that handed the packet over: a friend relaying someone else's
  /// position must not move. Only at hopCount 0 is the neighbour the sender.
  void _applyFriendPosition({
    required WireMeshPacket packet,
    required ({GeoDelta4 delta, int batteryPct, bool needsHelp}) position,
    Contact? dmSender,
    String? peerId,
  }) {
    if (_disposed) return;
    if (packet.timestampSec > _unixSec + 120) return; // from the future
    final keyHex = dmSender?.identity.keyIdHex ?? packet.senderKeyIdHex;
    if (keyHex == WireCodec.bytesToHex(_mySenderKeyId)) return; // our own echo
    if (packet.timestampSec < (_lastPositionSec[keyHex] ?? 0)) return; // replay

    final idx = _snapshot.friends.indexWhere((f) =>
        f.ephemeralIdHex == keyHex ||
        (dmSender != null && (f.id == 'f-$keyHex' || f.id == dmSender.id)) ||
        (dmSender == null && packet.hopCount == 0 && f.id == peerId));
    if (idx == -1) return; // a squad member who is not a friend: ignore
    _lastPositionSec[keyHex] = packet.timestampSec;

    final sentAt =
        DateTime.fromMillisecondsSinceEpoch(packet.timestampSec * 1000);
    final updated = _snapshot.friends[idx].copyWith(
      delta: position.delta,
      batteryPct: position.batteryPct,
      lastSeenAt: sentAt,
      positionUpdatedAt: sentAt,
      hops: packet.hopCount,
    );
    final friends = [..._snapshot.friends]..[idx] = updated;
    _snapshot = _copySnapshot(friends: friends);
    notifyListeners();
    unawaited(_store.upsertFriend(updated));
  }

  @override
  void toggleGhostMode() {
    _snapshot = _copySnapshot(
      me: _snapshot.me.copyWith(ghostMode: !_snapshot.me.ghostMode),
    );
    notifyListeners();
    if (_snapshot.me.ghostMode) {
      _positionGeneration++;
      _positionSoonTimer?.cancel();
      _positionSoonTimer = null;
      _positionThrottle.reset();
      _blockedPositionIds.addAll(_positionSlots.keys);
      _router.removeOutboundIds(_blockedPositionIds);
      _positionSlots.clear();
    }
    if (_initialized) {
      unawaited(_persistIdentity());
      unawaited(_publishLocalBeacon());
      // Leaving ghost mode: let friends see you again right away.
      if (!_snapshot.me.ghostMode) {
        _positionThrottle.reset();
        unawaited(publishEncryptedPosition());
      }
    }
  }

  @override
  void setHeadingDeg(double deg) {
    _snapshot = _copySnapshot(
      me: _snapshot.me.copyWith(headingDeg: (deg % 360 + 360) % 360),
    );
    notifyListeners();
  }

  @override
  void setMyDelta(GeoDelta4 delta) {
    _hasLocationFix = true;
    final clamped = clampGeoDelta4(delta.dx, delta.dy);
    String? nearestAnchorName;
    var bestAnchorDist = 45;
    for (final z in _snapshot.zones) {
      if (!z.hasAnchorBeacon) continue;
      final d = distanceMeters(clamped, z.delta);
      if (d < bestAnchorDist) {
        bestAnchorDist = d;
        nearestAnchorName = '${z.name} Beacon';
      }
    }
    _snapshot = _copySnapshot(
      me: _snapshot.me.copyWith(delta: clamped),
      telemetry: _snapshot.telemetry.copyWith(
        anchorCorrected: nearestAnchorName != null,
        nearestAnchorName: nearestAnchorName,
        clearAnchorName: nearestAnchorName == null,
      ),
    );
    notifyListeners();
    if (_initialized) {
      unawaited(_publishLocalBeacon());
      if (!_snapshot.me.ghostMode) {
        if (_positionThrottle.shouldSend(clamped, _clock())) {
          unawaited(publishEncryptedPosition());
        } else {
          // A move inside the minimum interval goes out as soon as it ends,
          // not at the next heartbeat.
          _positionSoonTimer ??= Timer(_positionThrottle.minInterval, () {
            _positionSoonTimer = null;
            unawaited(_maybePublishPosition());
          });
        }
      }
    }
  }
}
