import 'package:flutter_test/flutter_test.dart';
import 'package:watch_party/game/config.dart';
import 'package:watch_party/game/engine.dart';

import 'helpers.dart';

void main() {
  late FakeClock clock;
  late GameEngine g;

  setUp(() {
    clock = FakeClock();
    g = newGame(clock);
  });

  int sumOfMovements(String u) => g.data.ledger.where((e) => e.userId == u).fold(0, (s, e) => s + e.amount);

  test('solde de départ : 100 points chacun, inscrit comme mouvement', () {
    expect(g.balance(a), GameConfig.startingBalance);
    expect(g.balance(b), GameConfig.startingBalance);
    expect(g.data.ledger.where((e) => e.reason == 'Solde de départ'), hasLength(2));
    // Revenir dans le salon ne recrédite pas.
    g.ensurePlayer(a, 'Boub');
    expect(g.balance(a), GameConfig.startingBalance);
  });

  test('+10 chacun par épisode vu ensemble jusqu\'au bout, une seule fois', () {
    g.episodeEnded(a, ep(1), together: true);
    g.episodeEnded(b, ep(1), together: true); // l'autre app signale aussi la fin
    expect(g.balance(a), 110);
    expect(g.balance(b), 110);
  });

  test('épisode vu seul : pas de points', () {
    g.episodeEnded(a, ep(1), together: false);
    expect(g.balance(a), 100);
  });

  test('+5 pour avoir noté, une seule fois par épisode', () {
    g.episodeEnded(a, ep(1), together: true);
    g.rate(a, 'tt1:1:1', 4, null);
    expect(g.balance(a), 115);
    expect(g.balance(b), 110);
  });

  test('le solde est toujours la somme des mouvements (montant, motif, date)', () {
    g.episodeEnded(a, ep(1), together: true);
    g.rate(a, 'tt1:1:1', 4, null);
    g.rate(b, 'tt1:1:1', 2, null);
    clock.advance(const Duration(days: 1));
    g.episodeEnded(a, ep(2), together: true);
    for (final u in [a, b]) {
      expect(g.balance(u), sumOfMovements(u));
    }
    final e = g.data.ledger.last;
    expect(e.reason, isNotEmpty);
    expect(e.at, clock.t);
  });

  test('vue : soldes des deux, historique personnel seulement', () {
    g.episodeEnded(a, ep(1), together: true);
    g.rate(a, 'tt1:1:1', 4, null);
    final v = g.view(b);
    expect(v['balance'], 110);
    expect((v['players'] as List).firstWhere((p) => p['id'] == a)['balance'], 115);
    expect((v['ledger'] as List).every((e) => e['userId'] == b), isTrue);
    expect((v['ledger'] as List).first['reason'], startsWith('Épisode vu ensemble'));
  });
}
