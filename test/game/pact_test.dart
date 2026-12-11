import 'package:flutter_test/flutter_test.dart';
import 'package:watch_party/game/engine.dart';
import 'package:watch_party/game/model.dart';

import 'helpers.dart';

void main() {
  late FakeClock clock;
  late GameEngine g;
  const series = 'tt1';
  const e3 = 'tt1:1:3';

  setUp(() {
    clock = FakeClock();
    g = newGame(clock);
  });

  void activate(PactMode mode) {
    g.pactPropose(a, series, 'Pride', mode);
    g.pactAccept(b, series);
  }

  test('le pacte s\'active avec l\'accord des deux : l\'un propose, l\'autre accepte', () {
    g.pactPropose(a, series, 'Pride', PactMode.strict);
    expect(g.data.notices.last.toUserId, b);
    expect(() => g.pactAccept(a, series), throwsA(isA<GameError>()));
    expect(g.isProtected(b, series, e3), isFalse); // pas encore actif
    g.pactAccept(b, series);
    expect(g.data.pacts[series]!.status, PactStatus.active);
    expect(g.isProtected(b, series, e3), isTrue);
    expect(() => g.pactPropose(b, series, 'Pride', PactMode.soft), throwsA(isA<GameError>()));
  });

  test('proposition : l\'affiche part avec le pacte (pop-up chez l\'autre) ; refus prévenu', () {
    g.pactPropose(a, series, 'Pride', PactMode.soft, poster: 'https://img/pride.jpg');
    final seen = (g.view(b)['pacts'] as List).single;
    expect(seen['poster'], 'https://img/pride.jpg');
    expect(seen['status'], 'proposed');
    expect(seen['proposedBy'], a);
    g.pactEnd(b, series);
    expect(g.data.notices.last.toUserId, a);
    expect(g.data.notices.last.text, contains('refusé'));
    expect(g.view(b)['pacts'], isEmpty);
    // Une adresse d'image bizarre n'est pas gardée.
    g.pactPropose(a, series, 'Pride', PactMode.soft, poster: 'javascript:alert(1)');
    expect(g.data.pacts[series]!.poster, isNull);
  });

  test('strict : lancer seul est bloqué tant qu\'aucun joker n\'est utilisé', () {
    activate(PactMode.strict);
    expect(g.pactCheck(a, series, e3)['protected'], isTrue);
    expect(() => g.betray(a, series, e3, 'S1:É3'), throwsA(isA<GameError>()));
    expect(() => g.useJoker(a, series, e3, 'S1:É3'), throwsA(isA<GameError>())); // pas de joker
    expect(g.isProtected(a, series, e3), isTrue);
    g.buyJoker(a);
    g.useJoker(a, series, e3, 'S1:É3');
    expect(g.isProtected(a, series, e3), isFalse);
    expect(g.jokersLeft(a), 0);
    // Le joker vaut pour cet épisode : le relancer ne coûte rien de plus.
    g.useJoker(a, series, e3, 'S1:É3');
    expect(g.isProtected(a, series, 'tt1:1:4'), isTrue);
    expect(g.data.notices.last.text, 'Boub a utilisé un joker sur Pride (S1:É3) 🃏');
    expect(g.data.notices.last.toUserId, b);
  });

  test('souple : l\'autre est prévenu, −30 points une seule fois par épisode', () {
    activate(PactMode.soft);
    final before = g.balance(a);
    expect(g.betray(a, series, e3, 'S1:É3'), 30);
    expect(g.balance(a), before - 30);
    final notice = g.data.notices.last;
    expect(notice.toUserId, b);
    expect(notice.text, contains('a regardé seul Pride (S1:É3)'));
    // Relancer le même épisode : pas de seconde pénalité.
    expect(g.betray(a, series, e3, 'S1:É3'), 0);
    expect(g.balance(a), before - 30);
    expect(g.data.pactEvents.where((e) => e.type == 'betrayal'), hasLength(1));
    // Un autre épisode : nouvelle trahison.
    g.betray(a, series, 'tt1:1:4', 'S1:É4');
    expect(g.balance(a), before - 60);
  });

  test('la pénalité ne fait jamais passer le solde sous zéro', () {
    activate(PactMode.soft);
    g.buyJoker(a); // 100 → 0
    expect(g.balance(a), 0);
    expect(g.betray(a, series, e3, 'S1:É3'), 0);
    expect(g.balance(a), 0);
  });

  test('revoir seul un épisode déjà vu à deux reste libre', () {
    activate(PactMode.strict);
    g.episodeEnded(a, ep(3), together: true);
    expect(g.isProtected(a, series, e3), isFalse);
    expect(g.isProtected(b, series, e3), isFalse);
    expect(g.isProtected(a, series, 'tt1:1:4'), isTrue);
  });

  test('autre série sans pacte : libre', () {
    activate(PactMode.strict);
    expect(g.isProtected(a, 'tt9', 'tt9:1:1'), isFalse);
  });

  test('fin du pacte : il faut l\'accord des deux', () {
    activate(PactMode.strict);
    g.pactEnd(a, series);
    expect(g.data.pacts[series]!.status, PactStatus.active);
    g.pactEnd(a, series); // insister seul ne suffit pas
    expect(g.data.pacts[series]!.status, PactStatus.active);
    g.pactEnd(b, series);
    expect(g.data.pacts[series]!.status, PactStatus.ended);
    expect(g.isProtected(a, series, e3), isFalse);
  });

  test('jokers et trahisons enregistrés pour les stats ; vue pour vérifier hors ligne', () {
    activate(PactMode.soft);
    g.buyJoker(a);
    g.useJoker(a, series, e3, 'S1:É3');
    g.betray(b, series, 'tt1:1:4', 'S1:É4');
    expect(g.data.pactEvents.map((e) => '${e.type}:${e.userId}'), ['joker:$a', 'betrayal:$b']);
    final pact = (g.view(a)['pacts'] as List).single;
    expect(pact['allowed'], contains(e3));
    expect(pact['allowed'], isNot(contains('tt1:1:4')));
  });
}
