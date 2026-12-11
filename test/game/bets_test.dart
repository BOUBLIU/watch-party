import 'package:flutter_test/flutter_test.dart';
import 'package:watch_party/game/config.dart';
import 'package:watch_party/game/engine.dart';
import 'package:watch_party/game/model.dart';
import 'package:watch_party/sync/sync_client.dart';
import 'package:watch_party/sync/sync_server.dart';

import 'helpers.dart';

void main() {
  late FakeClock clock;

  group('cotes et gains', () {
    test('exemple : p = 0,25 → cote du oui ×4 ; 20 points sur oui rapportent 80', () {
      expect(GameEngine.oddsYes(0.25), 4.0);
      expect(GameEngine.oddsNo(0.25), 1.3);
      expect(GameEngine.payout(20, GameEngine.oddsTenths(0.25)), 80);
    });

    test('cotes arrondies à 0,1 et bornées entre 1,1 et 10', () {
      expect(GameEngine.oddsYes(0.05), 10.0); // 1/0,05 = 20 → borné à 10
      expect(GameEngine.oddsNo(0.05), 1.1); // 1/0,95 = 1,05 → 1,1
      expect(GameEngine.oddsYes(0.95), 1.1);
      expect(GameEngine.oddsYes(0.3), 3.3);
      expect(GameEngine.oddsNo(0.3), 1.4);
    });

    test('gain arrondi à l\'entier inférieur', () {
      expect(GameEngine.payout(7, GameEngine.oddsTenths(0.3)), 23); // 7 × 3,3 = 23,1
      expect(GameEngine.payout(13, 13), 16); // 13 × 1,3 = 16,9
    });

    test('les probabilités au choix donnent des cotes entre 1,1 et 10', () {
      for (final (p, _) in GameConfig.betLikelihoods) {
        expect(GameEngine.oddsYes(p), inInclusiveRange(GameConfig.minOdds, GameConfig.maxOdds));
        expect(GameEngine.oddsNo(p), inInclusiveRange(GameConfig.minOdds, GameConfig.maxOdds));
      }
    });
  });

  group('paris écrits par vous', () {
    late GameEngine g;

    setUp(() {
      clock = FakeClock();
      g = newGame(clock);
      g.episodeEnded(a, ep(1), together: true);
    });

    Bet propose(String who, String text, [double p = 0.5]) => g.proposeBet(who, 'tt1:1:1', text, p);

    test('chacun écrit ses paris sur l\'épisode suivant (sans attendre les notes)', () {
      final notices = <String>[];
      final bet = propose(a, '  Darcy   sourit enfin ', 0.15);
      expect(bet.text, 'Darcy sourit enfin');
      expect(bet.authorId, a);
      expect(bet.targetKey, 'tt1:1:2');
      expect(bet.targetLabel, 'S1:É2');
      expect(GameEngine.oddsYes(bet.probability), 6.7);
      // L'autre est prévenu·e.
      notices.addAll(g.data.notices.where((n) => n.toUserId == b).map((n) => n.text));
      expect(notices.single, contains('Darcy sourit enfin'));
      final vb = (g.view(b)['bets'] as List).single;
      expect(vb['authorName'], 'Boub');
      expect(vb['byMe'], isFalse);
      expect((g.view(a)['bets'] as List).single['byMe'], isTrue);
    });

    test('vérifications côté serveur : texte, probabilité, limite par personne', () {
      expect(() => propose(a, 'abc'), throwsA(isA<GameError>()));
      expect(() => propose(a, 'x' * (GameConfig.betMaxLength + 1)), throwsA(isA<GameError>()));
      expect(() => propose(a, 'Un bal a lieu', 0.42), throwsA(isA<GameError>()));
      expect(() => g.proposeBet(a, 'inconnu', 'Un bal a lieu', 0.5), throwsA(isA<GameError>()));
      for (var i = 0; i < GameConfig.betsPerPersonPerEpisode; i++) {
        propose(a, 'Pari numéro $i');
      }
      expect(() => propose(a, 'Un pari de trop'), throwsA(isA<GameError>()));
      // La limite est par personne : l'autre peut encore écrire.
      propose(b, 'Il pleut à Pemberley');
      expect(episodeView(g, a, 'tt1:1:1')['proposalsLeft'], 0);
      expect(episodeView(g, b, 'tt1:1:1')['proposalsLeft'], GameConfig.betsPerPersonPerEpisode - 1);
    });

    test('pas de pari : épisode vu seul, dernier épisode, film, épisode suivant déjà lancé', () {
      g.episodeEnded(a, ep(5), together: false);
      expect(() => g.proposeBet(a, 'tt1:1:5', 'Un bal a lieu', 0.5), throwsA(isA<GameError>()));
      g.episodeEnded(a, ep(10, finale: true), together: true);
      expect(() => g.proposeBet(a, 'tt1:1:10', 'Un bal a lieu', 0.5), throwsA(isA<GameError>()));
      expect(episodeView(g, a, 'tt1:1:10')['canPropose'], isFalse);
      g.episodeEnded(
        a,
        EpisodeInfo(key: 'tt9', metaId: 'tt9', seriesName: 'Dune', title: 'Dune', isSeries: false),
        together: true,
      );
      expect(() => g.proposeBet(a, 'tt9', 'Le ver géant apparaît', 0.5), throwsA(isA<GameError>()));
      expect(episodeView(g, a, 'tt1:1:1')['canPropose'], isTrue);
      g.episodeLaunched('tt1:1:2');
      expect(() => propose(a, 'Un bal a lieu'), throwsA(isA<GameError>()));
      expect(episodeView(g, a, 'tt1:1:1')['betsBlocked'], contains('trop tard'));
    });

    test('mise débitée tout de suite ; refus : hors 5-50, au-delà du solde', () {
      final bet = propose(a, 'Darcy sourit');
      final before = g.balance(a);
      g.wager(a, bet.id, yes: true, stake: 20);
      expect(g.balance(a), before - 20);
      expect(() => g.wager(b, bet.id, yes: true, stake: 4), throwsA(isA<GameError>()));
      expect(() => g.wager(b, bet.id, yes: true, stake: 51), throwsA(isA<GameError>()));
      // B dépense presque tout puis tente une mise supérieure à son solde.
      g.wager(b, propose(b, 'Un bal a lieu').id, yes: true, stake: 50);
      g.wager(b, propose(b, 'Lettre secrète').id, yes: true, stake: 50);
      expect(g.balance(b), 10);
      expect(() => g.wager(b, bet.id, yes: false, stake: 20), throwsA(isA<GameError>()));
      expect(g.balance(b), 10);
    });

    test('changer de mise rend l\'ancienne', () {
      final bet = propose(b, 'Darcy sourit');
      final before = g.balance(a);
      g.wager(a, bet.id, yes: true, stake: 20);
      g.wager(a, bet.id, yes: false, stake: 30);
      expect(g.balance(a), before - 30);
      expect(bet.wagers[a]!.yes, isFalse);
    });

    test('l\'auteur peut retirer son pari tant qu\'il est ouvert : mises rendues', () {
      final bet = propose(a, 'Darcy sourit');
      final bBefore = g.balance(b);
      g.wager(b, bet.id, yes: true, stake: 20);
      expect(() => g.deleteBet(b, bet.id), throwsA(isA<GameError>()), reason: 'pas l\'auteur');
      g.deleteBet(a, bet.id);
      expect(g.data.bets, isEmpty);
      expect(g.balance(b), bBefore);
      expect(g.data.notices.last.text, contains('mise est rendue'));
      // Retirer rend une place pour écrire un autre pari.
      expect(episodeView(g, a, 'tt1:1:1')['proposalsLeft'], GameConfig.betsPerPersonPerEpisode);
      final closed = propose(a, 'Un bal a lieu');
      g.episodeLaunched('tt1:1:2');
      expect(() => g.deleteBet(a, closed.id), throwsA(isA<GameError>()));
    });

    test('les paris se ferment au lancement de l\'épisode suivant ; choix révélés', () {
      final bet = propose(b, 'Darcy sourit');
      g.wager(a, bet.id, yes: true, stake: 20);
      var vb = (g.view(b)['bets'] as List).firstWhere((x) => x['id'] == bet.id);
      expect(vb['others'][a], {'placed': true});
      g.episodeLaunched('tt1:1:2');
      expect(() => g.wager(b, bet.id, yes: false, stake: 10), throwsA(isA<GameError>()));
      vb = (g.view(b)['bets'] as List).firstWhere((x) => x['id'] == bet.id);
      expect(vb['others'][a]['yes'], isTrue);
      expect(vb['others'][a]['stake'], 20);
    });

    test('résolution d\'accord : le gagnant reçoit mise × cote', () {
      final bet = propose(a, 'Darcy sourit', 0.15);
      g.wager(a, bet.id, yes: true, stake: 20);
      g.wager(b, bet.id, yes: false, stake: 10);
      final aBefore = g.balance(a), bBefore = g.balance(b);
      g.episodeLaunched('tt1:1:2');
      final events = <String>[];
      g.onEvent = (u, e) => events.add('$u:${(e['steps'] as List?)?.join(',')}');
      g.episodeEnded(a, ep(2), together: true);
      expect(events.first, contains('results'));
      expect(bet.awaitingResults, isTrue);
      g.claim(a, bet.id, realized: true);
      expect(bet.status, BetStatus.closed);
      g.claim(b, bet.id, realized: true);
      expect(bet.verdict, Verdict.realise);
      expect(bet.decidedBy, 'accord');
      expect(g.balance(a), aBefore + 10 + 134); // +10 épisode ensemble, 20 × 6,7 = 134
      expect(g.balance(b), bBefore + 10); // pari perdu : mise déjà débitée
    });

    test('désaccord : on peut changer sa réponse et tomber d\'accord', () {
      final bet = propose(a, 'Darcy sourit');
      g.wager(a, bet.id, yes: true, stake: 20);
      g.episodeLaunched('tt1:1:2');
      g.episodeEnded(a, ep(2), together: true);
      g.claim(a, bet.id, realized: true);
      g.claim(b, bet.id, realized: false);
      expect(bet.disputed, isTrue);
      expect((g.view(a)['bets'] as List).single['disputed'], isTrue);
      g.claim(a, bet.id, realized: false);
      expect(bet.verdict, Verdict.pasRealise);
      expect(() => g.claim(a, bet.id, realized: true), throwsA(isA<GameError>()), reason: 'déjà tranché');
    });

    test('désaccord : l\'un de vous annule, mises rendues', () {
      final bet = propose(a, 'Darcy sourit');
      g.wager(a, bet.id, yes: true, stake: 20);
      g.wager(b, bet.id, yes: false, stake: 30);
      g.episodeLaunched('tt1:1:2');
      g.episodeEnded(a, ep(2), together: true);
      final aBefore = g.balance(a), bBefore = g.balance(b);
      expect(() => g.annulBet(a, bet.id), throwsA(isA<GameError>()), reason: 'pas (encore) en désaccord');
      g.claim(a, bet.id, realized: true);
      g.claim(b, bet.id, realized: false);
      g.annulBet(b, bet.id);
      expect(bet.verdict, Verdict.annule);
      expect(bet.explanation, contains('Léa'));
      expect(g.balance(a), aBefore + 20);
      expect(g.balance(b), bBefore + 30);
    });

    test('personne n\'a misé : rien à trancher', () {
      final bet = propose(a, 'Darcy sourit');
      g.episodeLaunched('tt1:1:2');
      g.episodeEnded(a, ep(2), together: true);
      expect(bet.status, BetStatus.settled);
      expect(bet.decidedBy, 'sans mise');
    });

    test('après une fin de saison : paris sur le 1er épisode de la saison suivante', () {
      g.episodeEnded(a, ep(6, next: 'tt1:2:1'), together: true);
      expect(g.proposeBet(b, 'tt1:1:6', 'Nouvelle saison, nouveau bal', 0.65).targetKey, 'tt1:2:1');
    });

    test('anciens paris (Claude) encore lisibles', () {
      final old = Bet.fromJson({
        'id': 'b1',
        'text': 'Ancien pari',
        'probability': 0.3,
        'category': 'rebondissement',
        'arguments': {'userA': 'blabla'},
        'status': 'settled',
        'verdict': 'realise',
        'decidedBy': 'claude',
      });
      g.data.bets.add(old);
      final v = (g.view(a)['bets'] as List).single;
      expect(v['text'], 'Ancien pari');
      expect(v['authorName'], isNull);
    });
  });

  test('serveur : écrire un pari, mise refusée au-delà du solde et après le lancement', () async {
    final clock = FakeClock();
    final g = newGame(clock)..episodeEnded(a, ep(1), together: true);
    final server = SyncServer(code: 'ABCDEF', game: g);
    await server.start(port: 0);
    final ca = SyncClient(host: '127.0.0.1', port: server.port!, code: 'ABCDEF');
    final w = ca.messages.firstWhere((m) => m['type'] == 'welcome');
    await ca.connect(name: 'Boub', isHost: true, userId: a);
    await w;
    Future<Map<String, dynamic>> send(int req, String action, Map<String, dynamic> data) {
      final r = ca.messages.firstWhere((m) => m['type'] == 'gameReply' && m['req'] == req);
      ca.send({'type': 'game', 'action': action, 'req': req, 'data': data});
      return r.timeout(const Duration(seconds: 5));
    }

    for (var i = 0; i < 3; i++) {
      final ok = await send(10 + i, 'proposeBet', {'key': 'tt1:1:1', 'text': 'Pari numéro $i', 'probability': 0.35});
      expect(ok['ok'], isTrue);
    }
    final badP = await send(20, 'proposeBet', {'key': 'tt1:1:1', 'text': 'Pari bizarre', 'probability': 0.99});
    expect(badP['ok'], isFalse);
    final bets = g.data.bets;
    expect(bets, hasLength(3));

    final first = await send(1, 'wager', {'betId': bets[0].id, 'yes': true, 'stake': 50});
    expect(first['ok'], isTrue);
    g.wager(a, bets[1].id, yes: true, stake: 50);
    final refused = await send(2, 'wager', {'betId': bets[2].id, 'yes': true, 'stake': 30});
    expect(refused['ok'], isFalse);
    expect(refused['error'], contains('solde'));

    ca.send({
      'type': 'load',
      'media': {'title': 'É2', 'url': 'https://x/2.mkv', 'videoId': 'tt1:1:2'},
    });
    await Future<void>.delayed(const Duration(milliseconds: 200));
    final late = await send(3, 'wager', {'betId': bets[2].id, 'yes': true, 'stake': 5});
    expect(late['ok'], isFalse);
    expect(late['error'], contains('fermés'));
    final lateBet = await send(4, 'proposeBet', {'key': 'tt1:1:1', 'text': 'Trop tard ?', 'probability': 0.5});
    expect(lateBet['ok'], isFalse);
    await ca.close();
    await server.stop();
  });
}
