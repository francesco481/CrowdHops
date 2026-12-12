import 'package:flutter_test/flutter_test.dart';
import 'package:crowdhops/domain/leader_election.dart';

void main() {
  const a = LeaderCandidate('A', 'A', 95);
  const b = LeaderCandidate('B', 'B', 85);
  const c = LeaderCandidate('C', 'C', 40);
  const d = LeaderCandidate('D', 'D', 70);

  test('leader changes as phones join and leave the observed graph', () {
    expect(electLeader([a], []).leader?.id, 'A');
    expect(electLeader([a, b], [('A', 'B')]).leader?.id, 'A');
    expect(electLeader([a, b, c], [('A', 'B'), ('B', 'C')]).leader?.id, 'B');
    final four =
        electLeader([a, b, c, d], [('A', 'B'), ('B', 'C'), ('C', 'D')]);
    expect(four.leader?.id, 'B');
    expect(four.leader?.bridges, 2);
    expect(electLeader([a, c, d], [('A', 'C'), ('C', 'D')]).leader?.id, 'C');
  });
}
