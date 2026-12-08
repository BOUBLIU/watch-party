import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:watch_party/game/claude.dart';
import 'package:watch_party/game/engine.dart';
import 'package:watch_party/game/model.dart';
import 'package:watch_party/sync/sync_client.dart';
import 'package:watch_party/sync/sync_server.dart';

import 'helpers.dart';

String parisJson(List<(String, double)> bets) => jsonEncode({
  'paris': [
    for (final b in bets) {'texte': b.$1, 'probabilite': b.$2, 'categorie': 'rebondissement'},
  ],
});

final fourBets = parisJson([('Darcy sourit', 0.25), ('Un bal a lieu', 0.6), ('Lettre secrète', 0.3), ('Pluie', 0.5)]);

Future<void> settle() async {
  for (var i = 0; i < 20; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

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
  });

  group('cycle d\'un épisode', () {
    late FakeAI ai;
    late GameEngine g;

    setUp(() {
      clock = FakeClock();
      ai = FakeAI([fourBets]);
      g = newGame(clock, ai: ai);
      g.episodeEnded(a, ep(1), together: true);
    });

    Future<List<Bet>> rateBoth() async {
      g.rate(a, 'tt1:1:1', 5, 'Superbe');
      g.rate(b, 'tt1:1:1', 3, null);
      await settle();
      return g.data.bets.where((x) => x.sourceKey == 'tt1:1:1').toList();
    }

    test('après les deux notes, Claude propose 4 paris sur l\'épisode suivant', () async {
      final bets = await rateBoth();
      expect(bets, hasLength(4));
      expect(bets.every((x) => x.targetKey == 'tt1:1:2' && x.status == BetStatus.open), isTrue);
      final prompt = ai.prompts.single;
      expect(prompt, contains('Série : Pride. Ils viennent de finir la saison 1, épisode 1.'));
      expect(prompt, contains('Leurs notes : Boub 5/5, Léa 3/5.'));
      expect(prompt, contains('Boub : « Superbe »'));
      expect(prompt, contains('Propose 4 paris'));
    });

    test('sans seconde note après 10 min : paris générés avec la seule note', () async {
      g.rate(a, 'tt1:1:1', 4, null);
      clock.advance(const Duration(minutes: 9));
      g.tick();
      await settle();
      expect(ai.prompts, isEmpty);
      clock.advance(const Duration(minutes: 1));
      g.tick();
      await settle();
      expect(ai.prompts.single, contains('Boub 4/5, Léa pas noté/5'));
      expect(g.data.bets, hasLength(4));
    });

    test('mise débitée tout de suite ; refus : hors 5-50, au-delà du solde', () async {
      final bet = (await rateBoth()).first;
      final before = g.balance(a);
      g.wager(a, bet.id, yes: true, stake: 20);
      expect(g.balance(a), before - 20);
      expect(() => g.wager(b, bet.id, yes: true, stake: 4), throwsA(isA<GameError>()));
      expect(() => g.wager(b, bet.id, yes: true, stake: 51), throwsA(isA<GameError>()));
      // B dépense presque tout puis tente une mise supérieure à son solde.
      final others = g.data.bets.where((x) => x.id != bet.id).toList();
      g.wager(b, others[0].id, yes: true, stake: 50);
      g.wager(b, others[1].id, yes: true, stake: 50);
      expect(g.balance(b), 15);
      expect(() => g.wager(b, bet.id, yes: false, stake: 20), throwsA(isA<GameError>()));
      expect(g.balance(b), 15);
    });

    test('changer de mise rend l\'ancienne', () async {
      final bet = (await rateBoth()).first;
      final before = g.balance(a);
      g.wager(a, bet.id, yes: true, stake: 20);
      g.wager(a, bet.id, yes: false, stake: 30);
      expect(g.balance(a), before - 30);
      expect(bet.wagers[a]!.yes, isFalse);
    });

    test('les paris se ferment au lancement de l\'épisode suivant ; choix révélés', () async {
      final bet = (await rateBoth()).first;
      g.wager(a, bet.id, yes: true, stake: 20);
      var vb = (g.view(b)['bets'] as List).firstWhere((x) => x['id'] == bet.id);
      expect(vb['others'][a], {'placed': true});
      g.episodeLaunched('tt1:1:2');
      expect(() => g.wager(b, bet.id, yes: false, stake: 10), throwsA(isA<GameError>()));
      vb = (g.view(b)['bets'] as List).firstWhere((x) => x['id'] == bet.id);
      expect(vb['others'][a]['yes'], isTrue);
      expect(vb['others'][a]['stake'], 20);
    });

    test('résolution d\'accord : le gagnant reçoit mise × cote (exemple du cahier)', () async {
      final bet = (await rateBoth()).firstWhere((x) => x.probability == 0.25);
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
      expect(g.balance(a), aBefore + 10 + 80); // +10 épisode ensemble, +80 de gain
      expect(g.balance(b), bBefore + 10); // pari perdu : mise déjà débitée
    });

    test('désaccord : chacun argumente, Claude tranche avec une explication', () async {
      final bet = (await rateBoth()).first;
      g.wager(a, bet.id, yes: true, stake: 20);
      g.episodeEnded(a, ep(2), together: true);
      g.claim(a, bet.id, realized: true);
      g.claim(b, bet.id, realized: false);
      expect(bet.disputed, isTrue);
      ai.answers.add(jsonEncode({'verdict': 'pas_realise', 'explication': 'Un rictus n\'est pas un sourire.'}));
      await g.argue(a, bet.id, 'Il a souri à la fin !');
      expect(bet.verdict, isNull);
      await g.argue(b, bet.id, 'C\'était une grimace.');
      expect(bet.verdict, Verdict.pasRealise);
      expect(bet.explanation, contains('rictus'));
      expect(ai.prompts.last, contains('Boub dit : réalisé. Son argument : "Il a souri à la fin !"'));
      expect(ai.prompts.last, contains('Léa dit : pas réalisé.'));
    });

    test('réponse d\'arbitrage mal formée (deux fois) : pari annulé, mises rendues', () async {
      final bet = (await rateBoth()).first;
      g.wager(a, bet.id, yes: true, stake: 20);
      final before = g.balance(a);
      g.episodeEnded(a, ep(2), together: true);
      g.claim(a, bet.id, realized: true);
      g.claim(b, bet.id, realized: false);
      ai.answers.addAll(['pas du json', '{"verdict": "peut-être"}']);
      await g.argue(a, bet.id, 'Oui');
      await g.argue(b, bet.id, 'Non');
      expect(bet.verdict, Verdict.annule);
      expect(g.balance(a), before + 10 + 20);
    });

    test('« Spoiler ? » : retiré chez les deux, mises rendues, nouveau pari, 2 max', () async {
      final bets = await rateBoth();
      g.wager(a, bets[0].id, yes: true, stake: 20);
      final before = g.balance(a);
      ai.answers.addAll([
        parisJson([('Nouveau 1', 0.4)]),
        parisJson([('Nouveau 2', 0.4)]),
      ]);
      await g.spoiler(b, bets[0].id);
      expect(bets[0].status, BetStatus.replaced);
      expect(g.balance(a), before + 20);
      expect(g.data.bets.where((x) => x.status == BetStatus.open && x.sourceKey == 'tt1:1:1'), hasLength(4));
      expect((g.view(a)['bets'] as List).any((x) => x['id'] == bets[0].id), isFalse);
      await g.spoiler(a, bets[1].id);
      expect(() => g.spoiler(a, bets[2].id), throwsA(isA<GameError>()));
    });
  });

  group('réponses de Claude mal formées : jamais bloquant', () {
    setUp(() => clock = FakeClock());

    test('un nouvel essai si le JSON est invalide', () async {
      final ai = FakeAI(['oups', fourBets]);
      final g = newGame(clock, ai: ai)..episodeEnded(a, ep(1), together: true);
      g.rate(a, 'tt1:1:1', 4, null);
      g.rate(b, 'tt1:1:1', 4, null);
      await settle();
      expect(ai.prompts, hasLength(2));
      expect(g.data.bets, hasLength(4));
    });

    test('deux échecs : « Pas de paris pour cet épisode »', () async {
      final ai = FakeAI(['{"paris": "non"}', '[]']);
      final g = newGame(clock, ai: ai)..episodeEnded(a, ep(1), together: true);
      g.rate(a, 'tt1:1:1', 4, null);
      g.rate(b, 'tt1:1:1', 4, null);
      await settle();
      final rec = g.data.episodes['tt1:1:1']!;
      expect(rec.betsState, BetsState.failed);
      expect(rec.betsMessage, 'Pas de paris pour cet épisode.');
      expect(g.data.bets, isEmpty);
    });

    test('sans clé Claude : message, pas de blocage', () async {
      final g = newGame(clock)..episodeEnded(a, ep(1), together: true);
      g.rate(a, 'tt1:1:1', 4, null);
      g.rate(b, 'tt1:1:1', 4, null);
      await settle();
      expect(g.data.episodes['tt1:1:1']!.betsMessage, startsWith('Pas de paris pour cet épisode'));
    });

    test('pas de paris après le dernier épisode d\'une série', () async {
      final ai = FakeAI([fourBets]);
      final g = newGame(clock, ai: ai)..episodeEnded(a, ep(8, finale: true), together: true);
      g.rate(a, 'tt1:1:8', 4, null);
      g.rate(b, 'tt1:1:8', 4, null);
      await settle();
      expect(ai.prompts, isEmpty);
      expect(g.data.episodes['tt1:1:8']!.betsState, BetsState.skipped);
    });

    test('après une fin de saison : paris sur le 1er épisode de la saison suivante', () async {
      final ai = FakeAI([fourBets]);
      final g = newGame(clock, ai: ai)..episodeEnded(a, ep(6, next: 'tt1:2:1'), together: true);
      g.rate(a, 'tt1:1:6', 4, null);
      g.rate(b, 'tt1:1:6', 4, null);
      await settle();
      expect(g.data.bets.every((x) => x.targetKey == 'tt1:2:1'), isTrue);
    });
  });

  test('probabilités ramenées entre 0,05 et 0,95, JSON entouré de ``` toléré', () {
    final bets = parseBets('```json\n${parisJson([('a', 0.0), ('b', 1.0), ('c', 0.4)])}\n```');
    expect(bets.map((x) => x.probability), [0.05, 0.95, 0.4]);
    expect(() => parseBets('{"paris": [{"texte": "", "probabilite": 0.3}]}'), throwsFormatException);
  });

  test('serveur : mise refusée au-delà du solde et après le lancement de l\'épisode suivant', () async {
    final clock = FakeClock();
    final g = newGame(clock, ai: FakeAI([fourBets]))..episodeEnded(a, ep(1), together: true);
    g.rate(a, 'tt1:1:1', 4, null);
    g.rate(b, 'tt1:1:1', 4, null);
    await settle();
    final bet = g.data.bets.first;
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

    final tooBig = await send(1, 'wager', {'betId': bet.id, 'yes': true, 'stake': 50});
    expect(tooBig['ok'], isTrue);
    g.wager(a, g.data.bets[1].id, yes: true, stake: 50);
    final refused = await send(2, 'wager', {'betId': g.data.bets[2].id, 'yes': true, 'stake': 30});
    expect(refused['ok'], isFalse);
    expect(refused['error'], contains('solde'));

    ca.send({
      'type': 'load',
      'media': {'title': 'É2', 'url': 'https://x/2.mkv', 'videoId': 'tt1:1:2'},
    });
    await Future<void>.delayed(const Duration(milliseconds: 200));
    final late = await send(3, 'wager', {'betId': g.data.bets[3].id, 'yes': true, 'stake': 5});
    expect(late['ok'], isFalse);
    expect(late['error'], contains('fermés'));
    await ca.close();
    await server.stop();
  });
}
