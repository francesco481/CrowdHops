class LeaderCandidate {
  const LeaderCandidate(this.id, this.label, this.battery,
      {this.direct = 0, this.bridges = 0});

  final String id;
  final String label;
  final int battery;
  final int direct;
  final int bridges;
}

class LeaderElection {
  const LeaderElection(this.leader, this.ranked);

  final LeaderCandidate? leader;
  final List<LeaderCandidate> ranked;
}

/// Rank the currently connected physical phones by bridge value, then links,
/// battery, and a stable peer ID tie break.
LeaderElection electLeader(
    List<LeaderCandidate> devices, List<(String, String)> links) {
  final ids = devices.map((d) => d.id).toList()..sort();
  final neighbors = {for (final id in ids) id: <String>{}};
  for (final (a, b) in links) {
    if (a != b && neighbors.containsKey(a) && neighbors.containsKey(b)) {
      neighbors[a]!.add(b);
      neighbors[b]!.add(a);
    }
  }

  bool reachable(String from, String to, String? removed) {
    final seen = <String>{from};
    final queue = <String>[from];
    for (var index = 0; index < queue.length; index++) {
      final id = queue[index];
      for (final next in neighbors[id]!) {
        if (next != removed && seen.add(next)) queue.add(next);
      }
    }
    return seen.contains(to);
  }

  final ranked = devices.map((device) {
    var bridges = 0;
    final others = ids.where((id) => id != device.id).toList();
    for (var i = 0; i < others.length; i++) {
      for (var j = i + 1; j < others.length; j++) {
        if (reachable(others[i], others[j], null) &&
            !reachable(others[i], others[j], device.id)) {
          bridges++;
        }
      }
    }
    return LeaderCandidate(device.id, device.label, device.battery,
        direct: neighbors[device.id]!.length, bridges: bridges);
  }).toList()
    ..sort((a, b) {
      final byBridge = b.bridges.compareTo(a.bridges);
      if (byBridge != 0) return byBridge;
      final byDirect = b.direct.compareTo(a.direct);
      if (byDirect != 0) return byDirect;
      final byBattery = b.battery.compareTo(a.battery);
      return byBattery != 0 ? byBattery : a.id.compareTo(b.id);
    });
  return LeaderElection(ranked.isEmpty ? null : ranked.first, ranked);
}
