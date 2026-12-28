import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:watch_party/game/config.dart';
import 'package:watch_party/game/engine.dart';
import 'package:watch_party/game/store.dart';
import 'package:watch_party/sync/sync_client.dart';
import 'package:watch_party/sync/sync_server.dart';

import 'helpers.dart';

void main() {
  late FakeClock clock;
  late GameEngine g;

  setUp(() {
    clock = FakeClock();
    g = newGame(clock);
  });

  test('épisode vu ensemble : ouvre la note chez les deux', () {
    final events = <String>[];
    g.onEvent = (u, e) => events.add('$u:${e['kind']}');
    g.episodeEnded(a, ep(1), together: true);
    expect(events, containsAll(['$a:episodeEnd', '$b:episodeEnd']));
    expect(episodeView(g, a, 'tt1:1:1')['revealed'], isFalse);
  });

  test('note à l\'aveugle : cachée jusqu\'au second vote, puis révélée chez les deux', () {
    g.episodeEnded(a, ep(1), together: true);
    g.rate(a, 'tt1:1:1', 5, 'Génial');

    // Chez B : il voit que A a voté, mais pas sa note.
    final vb = episodeView(g, b, 'tt1:1:1');
    expect(vb['revealed'], isFalse);
    expect(vb['others'][a], {'voted': true});
    expect(jsonEncode(vb), isNot(contains('Génial')));
    // Chez A : sa propre note, pas celle de B (pas encore votée).
    expect(episodeView(g, a, 'tt1:1:1')['mine']['stars'], 5);

    g.rate(b, 'tt1:1:1', 4, null);
    for (final u in [a, b]) {
      final v = episodeView(g, u, 'tt1:1:1');
      expect(v['revealed'], isTrue);
      expect((v['others'] as Map).values.single['stars'], u == a ? 4 : 5);
    }
  });

  test('badge « Gros désaccord » à partir de 3 points d\'écart', () {
    g.episodeEnded(a, ep(1), together: true);
    g.rate(a, 'tt1:1:1', 5, null);
    g.rate(b, 'tt1:1:1', 2, null);
    expect(episodeView(g, a, 'tt1:1:1')['bigDisagreement'], isTrue);

    g.episodeEnded(a, ep(2), together: true);
    g.rate(a, 'tt1:1:2', 4, null);
    g.rate(b, 'tt1:1:2', 2, null);
    expect(episodeView(g, a, 'tt1:1:2')['bigDisagreement'], isFalse);
  });

  test('refus : note hors 1-5, double vote, commentaire trop long, épisode vu seul', () {
    g.episodeEnded(a, ep(1), together: true);
    expect(() => g.rate(a, 'tt1:1:1', 0, null), throwsA(isA<GameError>()));
    expect(() => g.rate(a, 'tt1:1:1', 6, null), throwsA(isA<GameError>()));
    expect(() => g.rate(a, 'tt1:1:1', 3, 'x' * (GameConfig.commentMaxLength + 1)), throwsA(isA<GameError>()));
    g.rate(a, 'tt1:1:1', 3, 'x' * GameConfig.commentMaxLength);
    expect(() => g.rate(a, 'tt1:1:1', 4, null), throwsA(isA<GameError>()));

    g.episodeEnded(a, ep(2), together: false);
    expect(() => g.rate(a, 'tt1:1:2', 4, null), throwsA(isA<GameError>()));
  });

  test('de bout en bout via le serveur : deux apps, note cachée puis révélée', () async {
    final server = SyncServer(code: 'ABCDEF', game: GameEngine());
    await server.start(port: 0);
    SyncClient client() => SyncClient(host: '127.0.0.1', port: server.port!, code: 'ABCDEF');
    final ca = client(), cb = client();
    Future<Map<String, dynamic>> next(SyncClient c, bool Function(Map<String, dynamic>) test) =>
        c.messages.firstWhere(test).timeout(const Duration(seconds: 5));
    var w = next(ca, (m) => m['type'] == 'welcome');
    await ca.connect(name: 'Boub', isHost: true, userId: a);
    await w;
    w = next(cb, (m) => m['type'] == 'welcome');
    await cb.connect(name: 'Léa', userId: b);
    await w;

    final endA = next(ca, (m) => m['type'] == 'gameEvent');
    final endB = next(cb, (m) => m['type'] == 'gameEvent');
    ca.send({
      'type': 'game',
      'action': 'episodeEnd',
      'req': 1,
      'data': {'episode': ep(1).toJson()},
    });
    expect((await endA)['event']['kind'], 'episodeEnd');
    expect((await endB)['event']['key'], 'tt1:1:1');

    // A vote : B ne voit pas la note.
    var viewB = next(
      cb,
      (m) => m['type'] == 'gameView' && ((m['view']['episodes'] as List).first['others'] as Map).isNotEmpty,
    );
    ca.send({
      'type': 'game',
      'action': 'rate',
      'req': 2,
      'data': {'key': 'tt1:1:1', 'stars': 2},
    });
    final hidden = (await viewB)['view']['episodes'].first;
    expect(hidden['revealed'], isFalse);
    expect(hidden['others'][a], {'voted': true});

    // Note invalide : refusée par le serveur avec un message.
    final refused = next(cb, (m) => m['type'] == 'gameReply' && m['req'] == 9);
    cb.send({
      'type': 'game',
      'action': 'rate',
      'req': 9,
      'data': {'key': 'tt1:1:1', 'stars': 9},
    });
    expect((await refused)['ok'], isFalse);

    // B vote : révélé chez les deux en même temps.
    final revealA = next(
      ca,
      (m) => m['type'] == 'gameView' && (m['view']['episodes'] as List).first['revealed'] == true,
    );
    final revealB = next(
      cb,
      (m) => m['type'] == 'gameView' && (m['view']['episodes'] as List).first['revealed'] == true,
    );
    cb.send({
      'type': 'game',
      'action': 'rate',
      'req': 3,
      'data': {'key': 'tt1:1:1', 'stars': 5},
    });
    expect((await revealA)['view']['episodes'].first['others'][b]['stars'], 5);
    expect((await revealB)['view']['episodes'].first['others'][a]['stars'], 2);
    expect((await revealA)['view']['episodes'].first['bigDisagreement'], isTrue);

    await Future.wait([ca.close(), cb.close()]);
    await server.stop();
  });

  test('sauvegarde : les données survivent au redémarrage', () async {
    final dir = await Directory.systemTemp.createTemp('choupi');
    final store = GameStore(File('${dir.path}/jeu.json'));
    g.episodeEnded(a, ep(1), together: true);
    g.rate(a, 'tt1:1:1', 4, 'Bien');
    store.saveNow(g.data);
    final reloaded = GameEngine(data: store.load(), clock: clock.call);
    expect(reloaded.data.episodes['tt1:1:1']!.ratings[a]!.comment, 'Bien');
    expect(reloaded.balance(a), g.balance(a));
    await dir.delete(recursive: true);
  });
}
