import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:watch_party/game/engine.dart';
import 'package:watch_party/game/views.dart';

import 'helpers.dart';

/// Contrat entre le moteur (`GameEngine.view`) et la lecture typée
/// (`GameView`) : chaque clé lue par les écrans existe, avec le bon type, sur
/// le PC de l'hôte (vue directe) comme chez l'invitée (vue passée en JSON).
void main() {
  late FakeClock clock;

  Map<String, dynamic> viewOf(String me) {
    clock = FakeClock();
    final g = newGame(clock);
    g.notify(me, 'Coucou');
    return g.view(me);
  }

  void keysPresent(Map<dynamic, dynamic> json, List<String> keys, String where) {
    for (final k in keys) {
      expect(json.containsKey(k), isTrue, reason: '$where : clé « $k » absente de la vue du moteur');
    }
  }

  for (final (name, transport) in [
    ('PC de l\'hôte', (Map<String, dynamic> v) => v),
    ('invitée (JSON)', (Map<String, dynamic> v) => jsonDecode(jsonEncode(v)) as Map<String, dynamic>),
  ]) {
    test('joueurs, points et notifications : $name', () {
      final raw = transport(viewOf(a));
      keysPresent(raw, ['me', 'balance', 'players', 'ledger', 'notices'], 'vue');
      final v = GameView(raw);

      expect(v.me, a);
      expect(v.players.map((p) => p.name), ['Boub', 'Léa']);
      for (final p in v.players) {
        keysPresent(p.json, ['id', 'name', 'balance'], 'joueur');
      }
      expect(v.partner?.id, b);
      expect(v.nameOf(b), 'Léa');
      expect(v.nameOf('inconnu'), isNull);
      expect(v.balance, v.players.first.balance);
      expect(v.balance, greaterThan(0));

      expect(v.ledger, isNotEmpty);
      for (final e in v.ledger) {
        keysPresent(e.json, ['amount', 'reason', 'at'], 'mouvement');
      }
      expect(v.ledger.fold<int>(0, (sum, e) => sum + e.amount), v.balance);

      expect(v.notices.single.text, 'Coucou');
      keysPresent(v.notices.single.json, ['text', 'at', 'read'], 'notification');
      expect(v.notices.single.read, isFalse);
    });
  }

  for (final (name, transport) in [
    ('PC de l\'hôte', (Map<String, dynamic> v) => v),
    ('invitée (JSON)', (Map<String, dynamic> v) => jsonDecode(jsonEncode(v)) as Map<String, dynamic>),
  ]) {
    test('épisodes vus ensemble, notes cachées puis révélées : $name', () {
      clock = FakeClock();
      final g = newGame(clock);
      g.episodeEnded(a, ep(1), together: true);
      g.addMoment(
        a,
        videoId: 'tt1:1:1',
        metaId: 'tt1',
        type: 'series',
        title: 'Pride',
        position: 61.5,
        note: 'Ce baiser',
      );
      g.rate(a, 'tt1:1:1', 5, 'Génial');

      // Chez B : A a noté, mais sa note est cachée.
      final vb = GameView(transport(g.view(b)));
      final eb = vb.episode('tt1:1:1')!;
      keysPresent(eb.json, [
        'key',
        'title',
        'seriesName',
        'metaId',
        'isSeries',
        'season',
        'episode',
        'moments',
        'watchedTogetherAt',
        'revealed',
        'bigDisagreement',
        'nextLabel',
        'canPropose',
        'proposalsLeft',
        'mine',
        'others',
      ], 'épisode');
      expect(eb.title, 'Pride · S1:É1');
      expect(eb.seriesName, 'Pride');
      expect((eb.isSeries, eb.season, eb.episode, eb.nextLabel), (true, 1, 1, 'S1:É2'));
      expect(eb.watchedTogetherAt, greaterThan(0));
      expect(eb.revealed, isFalse);
      expect(eb.mine, isNull);
      expect(eb.others.keys, [a]);
      expect(eb.others[a]!.stars, isNull, reason: 'note de A encore cachée chez B');
      final m = eb.moments.single;
      keysPresent(m.json, ['author', 'mine', 'position', 'note'], 'moment');
      expect((m.author, m.mine, m.position, m.note), ('Boub', false, 61.5, 'Ce baiser'));

      // B note : tout est révélé chez A.
      g.rate(b, 'tt1:1:1', 3, null);
      final ea = GameView(transport(g.view(a))).episode('tt1:1:1')!;
      expect(ea.revealed, isTrue);
      keysPresent(ea.mine!.json, ['stars'], 'note');
      expect((ea.mine!.stars, ea.mine!.comment), (5, 'Génial'));
      expect((ea.others[b]!.stars, ea.others[b]!.comment), (3, null));
      expect(ea.moments.single.mine, isTrue);
      expect(GameView(transport(g.view(a))).episode('inconnu'), isNull);
    });
  }

  test('vue vide ou incomplète : des valeurs vides, pas de plantage', () {
    const v = GameView({});
    expect(v.me, '');
    expect(v.balance, 0);
    expect(v.players, isEmpty);
    expect(v.partner, isNull);
    expect(v.ledger, isEmpty);
    expect(v.notices, isEmpty);
    expect(v.episodes, isEmpty);
    const e = EpisodeView({});
    expect((e.key, e.isSeries, e.proposalsLeft), ('', true, 0));
    expect(e.mine, isNull);
    expect(e.others, isEmpty);
    expect(e.moments, isEmpty);
  });
}
