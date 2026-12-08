import 'package:flutter_test/flutter_test.dart';
import 'package:watch_party/game/api.dart';
import 'package:watch_party/game/config.dart';
import 'package:watch_party/game/engine.dart';
import 'package:watch_party/game/model.dart';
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

  Offer offerOf(String seller, String title) =>
      g.data.offers.firstWhere((o) => o.sellerId == seller && o.title == title);

  test('exemples proposés à la première ouverture : massage 80, prochaine série 40, petit-déj 120', () {
    final mine = g.data.offers.where((o) => o.sellerId == a).map((o) => (o.title, o.price)).toList();
    expect(mine, [('Un massage', 80), ('Choisir la prochaine série', 40), ('Petit-déj au lit', 120)]);
    // Chacun ne voit en achat que les offres de l'autre.
    final forSale = (g.view(b)['shop']['forSale'] as List).map((o) => o['sellerId']).toSet();
    expect(forSale, {a});
  });

  test('joueur déjà existant (données d\'avant la boutique) : exemples ajoutés une seule fois', () {
    g.data.offers.removeWhere((o) => o.sellerId == a);
    g.data.players[a]!.offersSeeded = false;
    g.ensurePlayer(a, 'Boub');
    g.ensurePlayer(a, 'Boub');
    expect(g.data.offers.where((o) => o.sellerId == a), hasLength(3));
  });

  test('prix entre 10 et 500, offres modifiables par leur seul vendeur', () {
    expect(() => g.createOffer(a, title: 'Rien', price: 9), throwsA(isA<GameError>()));
    expect(() => g.createOffer(a, title: 'Trop', price: 501), throwsA(isA<GameError>()));
    final o = g.createOffer(a, title: 'Choisir le resto', price: 60, stock: 2);
    expect(() => g.updateOffer(b, o.id, title: 'X', price: 10, active: true), throwsA(isA<GameError>()));
    g.updateOffer(a, o.id, title: 'Choisir le resto', price: 70, stock: 2, active: false);
    expect(o.price, 70);
    expect((g.view(b)['shop']['forSale'] as List).any((x) => x['id'] == o.id), isFalse);
  });

  test('on ne peut pas acheter ses propres offres', () {
    expect(() => g.buy(a, offerOf(a, 'Un massage').id), throwsA(isA<GameError>()));
  });

  test('achat : solde débité, stock -1, bon « À honorer », vendeur notifié', () {
    final o = g.createOffer(a, title: 'Café', price: 30, stock: 2);
    final v = g.buy(b, o.id);
    expect(g.balance(b), 70);
    expect(o.stock, 1);
    expect(v.status, VoucherStatus.pending);
    expect(g.data.notices.last.toUserId, a);
    expect(g.data.notices.last.text, contains('Café'));
  });

  test('refus serveur : solde insuffisant ou stock à zéro', () {
    expect(() => g.buy(b, offerOf(a, 'Petit-déj au lit').id), throwsA(isA<GameError>())); // 120 > 100
    expect(g.balance(b), 100);
    final o = g.createOffer(a, title: 'Unique', price: 10, stock: 0);
    expect(() => g.buy(b, o.id), throwsA(isA<GameError>()));
  });

  test('deux achats simultanés du dernier article : un seul débit (via le serveur)', () async {
    final o = g.createOffer(a, title: 'Dernier', price: 20, stock: 1);
    final server = SyncServer(code: 'ABCDEF', game: g);
    await server.start(port: 0);
    // B est connecté depuis deux appareils et appuie en même temps.
    final c1 = SyncClient(host: '127.0.0.1', port: server.port!, code: 'ABCDEF');
    final c2 = SyncClient(host: '127.0.0.1', port: server.port!, code: 'ABCDEF');
    for (final c in [c1, c2]) {
      final w = c.messages.firstWhere((m) => m['type'] == 'welcome');
      await c.connect(name: 'Léa', userId: b);
      await w;
    }
    final r1 = c1.messages.firstWhere((m) => m['type'] == 'gameReply');
    final r2 = c2.messages.firstWhere((m) => m['type'] == 'gameReply');
    c1.send({
      'type': 'game',
      'action': 'buy',
      'req': 1,
      'data': {'offerId': o.id},
    });
    c2.send({
      'type': 'game',
      'action': 'buy',
      'req': 1,
      'data': {'offerId': o.id},
    });
    final replies = await Future.wait([r1, r2]);
    expect(replies.where((r) => r['ok'] == true), hasLength(1));
    expect(replies.where((r) => r['ok'] == false).single['error'], contains('stock'));
    expect(g.balance(b), 80);
    expect(o.stock, 0);
    expect(g.data.vouchers, hasLength(1));
    await Future.wait([c1.close(), c2.close()]);
    await server.stop();
  });

  test('même chose directement sur l\'API, demandes lancées ensemble', () async {
    final o = g.createOffer(a, title: 'Dernier', price: 20, stock: 1);
    final api = GameApi(g);
    final results = await Future.wait([
      for (var i = 0; i < 5; i++)
        api.handle(b, 'buy', {'offerId': o.id}, together: true).then((_) => true).catchError((_) => false),
    ]);
    expect(results.where((ok) => ok), hasLength(1));
    expect(g.balance(b), 80);
  });

  test('relance une fois par jour, badge « En retard » après 7 jours', () {
    final v = g.buy(b, offerOf(a, 'Choisir la prochaine série').id);
    g.remind(b, v.id);
    expect(() => g.remind(b, v.id), throwsA(isA<GameError>()));
    clock.advance(const Duration(days: 1));
    g.remind(b, v.id);
    expect(g.isLate(v), isFalse);
    clock.advance(const Duration(days: 6, hours: 1));
    expect(g.isLate(v), isTrue);
    expect((g.view(b)['shop']['bought'] as List).first['late'], isTrue);
  });

  test('honoré par le vendeur, confirmé par l\'acheteur : les points vont au vendeur', () {
    final v = g.buy(b, offerOf(a, 'Choisir la prochaine série').id);
    expect(() => g.honor(b, v.id), throwsA(isA<GameError>())); // ce n'est pas à l'acheteur
    expect(() => g.confirm(b, v.id), throwsA(isA<GameError>())); // pas encore honoré
    g.honor(a, v.id);
    expect(g.balance(a), 100);
    g.confirm(b, v.id);
    expect(v.status, VoucherStatus.confirmed);
    expect(g.balance(a), 140);
    expect(g.balance(b), 60);
  });

  test('joker solo : 100 points, proposé par l\'app', () {
    expect(() => g.buyJoker(b), returnsNormally);
    expect(g.balance(b), 0);
    expect(g.jokersLeft(b), 1);
    expect(() => g.buyJoker(b), throwsA(isA<GameError>()));
    expect(GameConfig.jokerPrice, 100);
  });

  test('chaque débit et crédit est dans l\'historique consultable', () {
    final v = g.buy(b, offerOf(a, 'Choisir la prochaine série').id);
    g.honor(a, v.id);
    g.confirm(b, v.id);
    final histB = (g.view(b)['ledger'] as List).map((e) => '${e['amount']} ${e['reason']}').toList();
    final histA = (g.view(a)['ledger'] as List).map((e) => '${e['amount']} ${e['reason']}').toList();
    expect(histB, contains('-40 Achat : Choisir la prochaine série'));
    expect(histA, contains('40 Bon honoré : Choisir la prochaine série'));
    for (final u in [a, b]) {
      expect(g.balance(u), g.data.ledger.where((e) => e.userId == u).fold(0, (s, e) => s + e.amount));
    }
  });
}
