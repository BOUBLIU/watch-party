import 'package:flutter_test/flutter_test.dart';
import 'package:watch_party/game/config.dart';
import 'package:watch_party/game/engine.dart';
import 'package:watch_party/game/model.dart';

import 'helpers.dart';

/// Les 24 chiffres de la page Stats, chacun vérifié sur un cas simple.
void main() {
  late FakeClock clock;
  late GameEngine g;

  setUp(() {
    clock = FakeClock(); // mardi 8 décembre 2026, 20 h
    g = newGame(clock);
  });

  /// [minutes] de lecture ensemble (ticks de 15 s, comme le serveur).
  void watch(int minutes, {String video = 'v', String meta = 'tt1'}) {
    final ticks = minutes * 60 ~/ GameConfig.togetherTick.inSeconds;
    for (var i = 0; i < ticks; i++) {
      clock.advance(GameConfig.togetherTick);
      g.recordTogether(GameConfig.togetherTick.inSeconds, metaId: meta, videoId: video, title: 'x');
    }
  }

  /// Regarde l'épisode [n] ensemble (45 min) jusqu'au bout.
  void episode(int n, {bool finale = false, String meta = 'tt1', String name = 'Pride'}) {
    watch(45, video: '$meta:1:$n', meta: meta);
    g.episodeEnded(
      a,
      EpisodeInfo(
        key: '$meta:1:$n',
        metaId: meta,
        seriesName: name,
        title: '$name · S1:É$n',
        season: 1,
        episode: n,
        nextKey: finale ? null : '$meta:1:${n + 1}',
        isFinale: finale,
      ),
      together: true,
    );
  }

  void rateBoth(String key, int sa, int sb) {
    g.rate(a, key, sa, null);
    g.rate(b, key, sb, null);
  }

  group('Visionnage', () {
    test('séances, soirées et record de binge', () {
      episode(1);
      clock.advance(const Duration(minutes: 20)); // petite pause : même séance
      episode(2);
      clock.advance(const Duration(minutes: 90)); // nouvelle séance, même soirée
      episode(3);
      clock.advance(const Duration(days: 1));
      episode(4);
      final s = g.stats();
      expect(s['episodesTogether'], 4);
      expect(s['sessions'], 3);
      expect(s['bingeRecord']['episodes'], 3);
      expect(s['favoriteDay'], {'day': 'mardi', 'sessions': 2});
    });

    test('semaines d\'affilée : en cours et record', () {
      for (final week in [0, 1, 2, 4]) {
        clock.t = DateTime(2026, 11, 2 + week * 7, 21).millisecondsSinceEpoch; // des lundis
        watch(30);
      }
      clock.t = DateTime(2026, 12, 3, 21).millisecondsSinceEpoch; // la semaine suivante
      expect(g.stats()['weekStreak'], {'current': 1, 'record': 3});
      clock.t = DateTime(2026, 12, 20).millisecondsSinceEpoch; // deux semaines sans séance
      expect(g.stats()['weekStreak'], {'current': 0, 'record': 3});
    });

    test('heure moyenne de lancement : 23 h et 1 h donnent minuit', () {
      clock.t = DateTime(2026, 12, 1, 23).millisecondsSinceEpoch;
      watch(30);
      clock.t = DateTime(2026, 12, 3, 1).millisecondsSinceEpoch;
      watch(30);
      expect(g.stats()['averageStartTime'], '0:00');
    });

    test('série la plus vite terminée', () {
      episode(1);
      clock.advance(const Duration(days: 2));
      episode(2, finale: true); // Pride : 3 jours
      episode(1, meta: 'tt2', name: 'Dash');
      episode(2, meta: 'tt2', name: 'Dash', finale: true); // Dash : 1 jour
      final s = g.stats();
      expect(s['seriesFinished'], 2);
      expect(s['fastestSeries'], {'seriesName': 'Dash', 'days': 1});
    });
  });

  group('Notes', () {
    test('compatibilité, plus gros désaccord, mieux noté', () {
      for (final (n, sa, sb) in [(1, 4, 4), (2, 5, 4), (3, 5, 2)]) {
        episode(n);
        rateBoth('tt1:1:$n', sa, sb);
      }
      final s = g.stats();
      expect(s['compatibility'], {'rate': 2 / 3, 'agree': 2, 'total': 3});
      expect(s['biggestDisagreement']['gap'], 3);
      expect(s['bestEpisode']['key'], 'tt1:1:2');
      expect(s['players'][a]['averageRating'], closeTo(14 / 3, 0.001));
      expect(s['players'][b]['averageRating'], closeTo(10 / 3, 0.001));
    });

    test('une note encore cachée ne compte pas dans la compatibilité', () {
      episode(1);
      g.rate(a, 'tt1:1:1', 5, null);
      expect(g.stats()['compatibility'], isNull);
    });

    test('classement des séries et série qui s\'est effondrée', () {
      for (var n = 1; n <= 6; n++) {
        episode(n);
        rateBoth('tt1:1:$n', n <= 3 ? 5 : 2, n <= 3 ? 5 : 2);
      }
      episode(1, meta: 'tt2', name: 'Dash');
      rateBoth('tt2:1:1', 4, 4);
      final s = g.stats();
      expect((s['seriesRanking'] as List).map((r) => r['seriesName']), ['Dash', 'Pride']);
      expect(s['seriesRanking'][1]['average'], 3.5);
      expect(s['collapse'], {'seriesName': 'Pride', 'first': 5.0, 'last': 2.0, 'drop': 3.0});
    });

    test('moins de 6 épisodes notés : pas d\'effondrement', () {
      for (var n = 1; n <= 5; n++) {
        episode(n);
        rateBoth('tt1:1:$n', n <= 3 ? 5 : 1, 5);
      }
      expect(g.stats()['collapse'], isNull);
    });
  });

  group('Paris', () {
    Bet bet(double p, {String meta = 'tt1', String name = 'Pride'}) {
      final x = Bet(
        id: 'b${g.data.bets.length}',
        metaId: meta,
        seriesName: name,
        sourceKey: '$meta:1:1',
        targetKey: '$meta:1:2',
        text: 'Pari ${g.data.bets.length}',
        probability: p,
        createdAt: clock.t,
      );
      g.data.bets.add(x);
      return x;
    }

    void settle(String meta, List<Bet> bets, {required bool realized}) {
      g.episodeLaunched('$meta:1:2');
      g.episodeEnded(a, ep(2), together: true);
      for (final x in bets) {
        g.claim(a, x.id, realized: realized);
        g.claim(b, x.id, realized: realized);
      }
    }

    test('taux de réussite, mise moyenne, plus grosse cote, série imprévisible', () {
      final bets = [for (var i = 0; i < 5; i++) bet(0.5)];
      for (final x in bets) {
        g.wager(a, x.id, yes: true, stake: 10);
        g.wager(b, x.id, yes: false, stake: 15);
      }
      final long = bet(0.1);
      g.wager(a, long.id, yes: true, stake: 5);
      settle('tt1', [...bets, long], realized: true);
      final s = g.stats();
      expect(s['players'][a]['winRate'], 1.0);
      expect(s['players'][b]['winRate'], 0.0);
      expect(s['players'][a]['averageStake'], closeTo(55 / 6, 0.001));
      expect(s['players'][b]['averageStake'], 15.0);
      expect(s['longshot']['odds'], 10.0);
      expect(s['longshot']['text'], long.text);
      // 6 paris tranchés : 6 mises gagnées sur 11.
      expect(s['unpredictable']['seriesName'], 'Pride');
      expect(s['unpredictable']['winRate'], closeTo(6 / 11, 0.001));
    });

    test('pas de série imprévisible sous 5 paris tranchés', () {
      final x = bet(0.5);
      g.wager(a, x.id, yes: true, stake: 10);
      settle('tt1', [x], realized: false);
      expect(g.stats()['unpredictable'], isNull);
    });
  });

  group('Boutique et points', () {
    test('délai pour honorer, article le plus acheté, bons honorés et en attente', () {
      final choose = g.data.offers.firstWhere((o) => o.sellerId == a && o.price == 40);
      final v1 = g.buy(b, choose.id);
      clock.advance(const Duration(hours: 10));
      g.honor(a, v1.id);
      final v2 = g.buy(b, choose.id);
      clock.advance(const Duration(hours: 20));
      g.honor(a, v2.id);
      episode(1);
      episode(2); // Léa regagne de quoi acheter une troisième fois
      g.buy(b, choose.id);
      final s = g.stats();
      expect(s['players'][a]['honorDelayHours'], closeTo(15, 0.01));
      expect(s['players'][a]['vouchersHonored'], 2);
      expect(s['players'][a]['vouchersPending'], 1);
      expect(s['mostBought'], {'title': choose.title, 'count': 3});
    });

    test('points gagnés et dépensés : une mise rendue ne compte pas', () {
      episode(1); // +10 chacun
      final offer = g.data.offers.firstWhere((o) => o.sellerId == a && o.price == 40);
      final v = g.buy(b, offer.id); // Léa dépense 40
      g.honor(a, v.id);
      g.confirm(b, v.id); // Boub gagne 40
      final x = Bet(
        id: 'r',
        metaId: 'tt1',
        seriesName: 'Pride',
        sourceKey: 'tt1:1:1',
        targetKey: 'tt1:1:2',
        text: 'Retiré',
        probability: 0.5,
        createdAt: clock.t,
        authorId: a,
      );
      g.data.bets.add(x);
      g.wager(a, x.id, yes: true, stake: 20);
      g.deleteBet(a, x.id); // mise rendue
      final s = g.stats();
      expect(s['players'][a]['pointsEarned'], 50);
      expect(s['players'][a]['pointsSpent'], 0);
      expect(s['players'][b]['pointsEarned'], 10);
      expect(s['players'][b]['pointsSpent'], 40);
    });
  });

  group('Pacte', () {
    test('taux de fidélité, jokers et trahisons', () {
      g.pactPropose(a, 'tt1', 'Pride', PactMode.soft);
      g.pactAccept(b, 'tt1');
      for (var n = 1; n <= 3; n++) {
        episode(n);
      }
      g.betray(b, 'tt1', 'tt1:1:4', 'S1:É4');
      final s = g.stats();
      expect(s['fidelity'], {'rate': 0.75, 'together': 3, 'total': 4});
      expect(s['players'][b]['betrayals'], 1);
      expect(s['players'][a]['jokersUsed'], 0);
    });

    test('sans pacte : pas de taux de fidélité', () {
      episode(1);
      expect(g.stats()['fidelity'], isNull);
    });
  });
}
