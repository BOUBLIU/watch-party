import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'big_game.dart';
import 'helpers.dart';

void main() {
  // Le salon recalcule la vue du jeu de chaque appareil à chaque action : avec
  // une année de jeu, elle prenait près d'une seconde par appareil et figeait le
  // PC de l'hôte (les stats de chaque série terminée reparcouraient tous les
  // paris pour chaque mouvement de points).
  test('une année de jeu : la vue reste rapide', () {
    final g = bigGame(FakeClock());
    expect(g.data.bets.length, greaterThan(1000));
    expect(g.data.ledger.length, greaterThan(4000));
    var best = double.infinity;
    for (var i = 0; i < 3; i++) {
      final sw = Stopwatch()..start();
      g.view(a);
      final ms = sw.elapsedMicroseconds / 1000;
      if (ms < best) best = ms;
    }
    // Environ 10 ms aujourd'hui, 700 ms avant : large marge pour une CI lente.
    expect(best, lessThan(250), reason: 'vue du jeu calculée en ${best.round()} ms');
  });

  test('vues de plusieurs joueurs : identiques aux vues une par une', () {
    final g = bigGame(FakeClock(), series: 4);
    final both = g.views([a, b, a]);
    expect(both.keys, [a, b], reason: 'une seule vue par joueur, même avec deux appareils');
    expect(jsonEncode(both[a]), jsonEncode(g.view(a)));
    expect(jsonEncode(both[b]), jsonEncode(g.view(b)));
    expect(both[a]!['me'], a);
    expect(both[b]!['me'], b);
  });
}
