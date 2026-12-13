part of '../local_mesh_service.dart';

/// The way out: the public beacon, the outbound queue and its flush to the
/// transport (store, carry, forward).
mixin _Outbound on _ServiceState, _Zones {
  Future<void> _publishLocalBeacon() async {
    if (_disposed) return;
    final ephem =
        await _crypto.computeEphemeralNodeId(_myIdentitySeed, _unixSec);
    final squadTag = await _crypto.computeSquadTag(_squadRootKey, ephem);
    // The beacon is broadcast in clear to anyone in Bluetooth range, so it
    // never carries coordinates. Friends get them from publishEncryptedPosition.
    const delta = _hiddenGeo;

    final frame = BeaconFrame(
      isSos: _snapshot.sos.active,
      isLostPhone: false,
      isRelayEligible: _snapshot.telemetry.relayRole == RelayRole.relay,
      flashSyncActive: _snapshot.me.flashSyncActive,
      isCharging: _snapshot.telemetry.isCharging,
      batteryBucket:
          BeaconFrame.batteryPctToBucket(_snapshot.telemetry.batteryPct),
      zoneId: _snapshot.me.ghostMode ? 0 : _nearestZoneId(_snapshot.me.delta),
      ephemeralNodeId: ephem,
      geoDelta: delta,
      neighborCount: _snapshot.telemetry.activeBlePeers.clamp(0, 255),
      flashColorHue: (_snapshot.me.flashHue * 255 / 360).round().clamp(0, 255),
      squadTag: squadTag,
    );
    await _transport.updateLocalBeacon(frame.encode());
  }

  Future<void> _queueAndSendWirePacket(WireMeshPacket packet) async {
    if (_disposed) return;
    final raw = packet.encode();
    _router.enqueueOutbound(packet);
    await _store.recordSeenMsgId(
      packet.msgIdHex,
      DateTime.now().millisecondsSinceEpoch,
    );
    if (_disposed) return;
    await _store.enqueueOutboundPacket(
      StoredOutboundPacket(
        msgIdHex: packet.msgIdHex,
        priority: packet.priority,
        rawBytes: raw,
        createdAtMs: DateTime.now().millisecondsSinceEpoch,
      ),
    );
    if (_disposed) return;
    // The SOS is now in the outbox on disk: only from here is "saved" true.
    final sos = _snapshot.sos;
    if (sos.active && !sos.saved && sos.lastPacketId == packet.msgIdHex) {
      _snapshot = _copySnapshot(sos: sos.copyWith(saved: true));
      notifyListeners();
    }
    await _flushOutboundQueue();
  }

  Future<void> _flushOutboundQueue() async {
    if (_disposed || !_initialized) return;
    final activePeers = _transport.connectedPeerCount;
    if (activePeers == 0) {
      // Sparse DTN Store-Carry-Forward: keep packets persisted in SQLite until
      // at least 1 neighbor enters Bluetooth range.
      return;
    }

    final policy = MeshRegimePolicy.forNeighbors(activePeers);
    final batch = _router.drainOutbound(maxCount: 6);
    if (batch.isEmpty) return;

    final peers = _snapshot.friends
        .map(
          (f) => PeerRouteHint(
            peerId: f.id,
            delta: f.delta,
            isRelayEligible: f.batteryPct >= policy.minRelayBatteryPct,
          ),
        )
        .toList();

    for (final pkt in batch) {
      if (_disposed) return; // the store is closed after dispose()
      if (_blockedPositionIds.remove(pkt.msgIdHex)) continue;
      final raw = pkt.encode();
      final selectedPeers = _router.selectForwardPeers(
        packet: pkt,
        myDelta: _snapshot.me.delta,
        peers: peers,
        maxFanout: policy.maxRelayFanout,
      );
      if (_transport.isNativeHardware ||
          selectedPeers.isEmpty ||
          pkt.priority == QoSPriority.criticalP0 ||
          pkt.priority == QoSPriority.highP1) {
        try {
          await _transport.broadcastPacket(
            raw,
            slot: _positionSlots[pkt.msgIdHex],
          );
          _positionSlots.remove(pkt.msgIdHex);
        } on MeshPublishFailed {
          // Still in the outbox on disk: tried again at the next flush, with
          // the same id and bytes.
          if (!_disposed) _router.enqueueOutbound(pkt, markAsSeen: false);
          continue;
        }
      } else {
        for (final target in selectedPeers) {
          if (_blockedPositionIds.remove(pkt.msgIdHex)) break;
          await _transport.sendPacketToPeer(
            target.peerId,
            raw,
            slot: _positionSlots[pkt.msgIdHex],
          );
        }
      }
      if (_disposed) return;
      await _store.deleteOutboundPacket(pkt.msgIdHex);
    }

    _snapshot = _copySnapshot(
      telemetry: _snapshot.telemetry.copyWith(
        seenCacheSize: _router.seenCacheSize,
        packetsForwarded: _router.packetsForwarded,
        packetsDeduped: _router.packetsDeduped,
        packetsRateLimited: _router.packetsRateLimited,
      ),
    );
    if (!_disposed) {
      notifyListeners();
    }
  }
}
