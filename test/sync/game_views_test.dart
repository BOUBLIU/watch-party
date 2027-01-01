import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:watch_party/sync/sync_client.dart';
import 'package:watch_party/sync/sync_server.dart';

import '../game/big_game.dart';
import '../game/helpers.dart';

void main() {
  test('chaque appareil reçoit la vue du jeu de son joueur, à jour', () async {
    final g = bigGame(FakeClock(), series: 3);
    final server = SyncServer(code: 'ABCDEF', game: g);
    await server.start(port: 0);
    SyncClient client() => SyncClient(host: '127.0.0.1', port: server.port!, code: 'ABCDEF');
    Future<Map<String, dynamic>> next(SyncClient x, bool Function(Map<String, dynamic>) test) =>
        x.messages.firstWhere(test).timeout(const Duration(seconds: 5));
    final host = client(), guest = client(), tablet = client();
    for (final (c, name, user, isHost) in [
      (host, 'Boub', a, true),
      (guest, 'Léa', b, false),
      (tablet, 'Léa', b, false),
    ]) {
      final w = next(c, (m) => m['type'] == 'welcome');
      await c.connect(name: name, isHost: isHost, userId: user);
      await w;
    }

    // Une action du jeu : tous les appareils reçoivent la nouvelle vue.
    bool withMoment(Map<String, dynamic> m) =>
        m['type'] == 'gameView' && (m['view']['moments'] as List).any((x) => x['note'] == 'Ici !');
    final views = [next(host, withMoment), next(guest, withMoment), next(tablet, withMoment)];
    guest.send({
      'type': 'game',
      'action': 'moment',
      'req': 1,
      'data': {'videoId': 'tt1:1:1', 'metaId': 'tt1', 'title': 'Série 1', 'position': 42.0, 'note': 'Ici !'},
    });
    final [forHost, forGuest, forTablet] = [for (final v in await Future.wait(views)) v['view']];
    expect(forHost['me'], a);
    expect(forGuest['me'], b);
    expect(jsonEncode(forHost), jsonEncode(g.view(a)), reason: 'la vue envoyée est celle du moteur');
    expect(jsonEncode(forGuest), jsonEncode(g.view(b)));
    expect(jsonEncode(forTablet), jsonEncode(forGuest), reason: 'même joueur, même vue');

    // Laisse passer les mesures d'horloge du départ (600 ms) avant de fermer.
    await Future<void>.delayed(const Duration(milliseconds: 700));
    await Future.wait([host.close(), guest.close(), tablet.close()]);
    await server.stop();
  });
}
