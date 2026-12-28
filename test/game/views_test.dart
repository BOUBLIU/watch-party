import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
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

  test('vue vide ou incomplète : des valeurs vides, pas de plantage', () {
    const v = GameView({});
    expect(v.me, '');
    expect(v.balance, 0);
    expect(v.players, isEmpty);
    expect(v.partner, isNull);
    expect(v.ledger, isEmpty);
    expect(v.notices, isEmpty);
  });
}
