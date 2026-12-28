import 'package:flutter_test/flutter_test.dart';
import 'package:watch_party/game/config.dart';
import 'package:watch_party/game/engine.dart';
import 'package:watch_party/game/model.dart';
import 'package:watch_party/sync/sync_client.dart';
import 'package:watch_party/sync/sync_server.dart';

import 'helpers.dart';

const c = 'userTablette';

void main() {
  late FakeClock clock;
  late GameEngine g;

  setUp(() {
    clock = FakeClock();
    g = newGame(clock);
  });

  /// Ancienne sauvegarde : la tablette avait créé un 3ᵉ profil.
  void addOldThirdProfile() {
    clock.advance(const Duration(minutes: 1));
    g.data.players[c] = Player(id: c, name: 'Tablette', joinedAt: clock.t, offersSeeded: true);
    g.data.ledger.add(
      LedgerEntry(id: 'old1', userId: c, amount: GameConfig.startingBalance, reason: 'Solde de départ', at: clock.t),
    );
  }

  test('un 3ᵉ appareil ne crée pas de 3ᵉ joueur', () {
    expect(g.ensurePlayer(c, 'Tablette'), isNull);
    expect(g.data.players.keys, [a, b]);
    expect(g.balance(c), 0);
    // Les deux joueurs gardent leur profil (et peuvent changer de nom).
    expect(g.ensurePlayer(b, 'Léa ❤')?.name, 'Léa ❤');
  });

  test('ancienne sauvegarde à 3 profils : seul le couple compte', () {
    addOldThirdProfile();
    final before = g.balance(c);
    g.episodeEnded(a, ep(1), together: true);
    expect(g.balance(c), before, reason: 'pas de récompense pour le profil en trop');
    expect(g.othersOf(a), [b]);
    g.rate(a, 'tt1:1:1', 4, null);
    g.rate(b, 'tt1:1:1', 3, null);
    expect(episodeView(g, a, 'tt1:1:1')['revealed'], isTrue, reason: 'pas besoin de la note de la tablette');
  });

  test('fusion : la tablette est rattachée à Léa (points, notes, moments)', () {
    addOldThirdProfile();
    g.episodeEnded(a, ep(1), together: true);
    g.rate(c, 'tt1:1:1', 5, 'Vu sur la tablette');
    g.addMoment(c, videoId: 'tt1:1:1', metaId: 'tt1', type: 'series', title: 'Pride', position: 42);
    final gained = g.balance(c) - GameConfig.startingBalance;
    final leaBefore = g.balance(b);

    expect(() => g.mergePlayer(c, c, b), throwsA(isA<GameError>()));
    g.mergePlayer(a, c, b);

    expect(g.data.players.keys, [a, b]);
    expect(g.balance(b), leaBefore + gained, reason: 'tout sauf le solde de départ de la tablette');
    expect(g.balance(c), 0);
    expect(g.data.episodes['tt1:1:1']!.ratings[b]?.comment, 'Vu sur la tablette');
    expect(g.data.moments.single.userId, b);
    expect(g.data.offers.where((o) => o.sellerId == c), isEmpty);
    // Désormais à deux : la note de Léa (venue de la tablette) révèle tout.
    g.rate(a, 'tt1:1:1', 2, null);
    expect(episodeView(g, a, 'tt1:1:1')['revealed'], isTrue);
  });

  test('de bout en bout : la tablette doit choisir qui l\'utilise', () async {
    final server = SyncServer(code: 'ABCDEF', game: GameEngine());
    await server.start(port: 0);
    SyncClient client() => SyncClient(host: '127.0.0.1', port: server.port!, code: 'ABCDEF');
    Future<Map<String, dynamic>> next(SyncClient x, bool Function(Map<String, dynamic>) test) =>
        x.messages.firstWhere(test).timeout(const Duration(seconds: 5));
    final ca = client(), cb = client(), ct = client();
    var w = next(ca, (m) => m['type'] == 'welcome');
    await ca.connect(name: 'Boub', isHost: true, userId: a);
    await w;
    w = next(cb, (m) => m['type'] == 'welcome');
    await cb.connect(name: 'Léa', userId: b);
    await w;

    final ask = next(ct, (m) => m['type'] == 'gameIdentity');
    await ct.connect(name: 'Tablette', userId: c);
    final players = ((await ask)['players'] as List).map((p) => p['name']).toList();
    expect(players, ['Boub', 'Léa']);
    expect(server.game!.data.players.length, 2);

    // Sans identité, la tablette ne peut pas jouer.
    final refused = next(ct, (m) => m['type'] == 'gameReply' && m['req'] == 1);
    ct.send({'type': 'game', 'action': 'noticesRead', 'req': 1, 'data': <String, dynamic>{}});
    expect((await refused)['ok'], isFalse);

    // Elle reprend le profil de Léa : même solde.
    await ct.close();
    final ct2 = client();
    final view = next(ct2, (m) => m['type'] == 'gameView');
    await ct2.connect(name: 'Léa', userId: b);
    expect((await view)['view']['me'], b);

    await Future.wait([ca.close(), cb.close(), ct2.close()]);
    await server.stop();
  });
}
