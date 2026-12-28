import 'package:flutter_test/flutter_test.dart';
import 'package:watch_party/game/config.dart';
import 'package:watch_party/game/engine.dart';
import 'package:watch_party/game/model.dart';

import 'helpers.dart';

void main() {
  late FakeClock clock;
  late GameEngine g;

  setUp(() {
    clock = FakeClock();
    g = newGame(clock);
  });

  /// Simule [minutes] de lecture ensemble (ticks de 15 s, comme le serveur).
  void watch(int minutes, {String video = 'tt1:1:1', String title = 'Pride · S1:É1'}) {
    final ticks = minutes * 60 ~/ GameConfig.togetherTick.inSeconds;
    for (var i = 0; i < ticks; i++) {
      clock.advance(GameConfig.togetherTick);
      g.recordTogether(GameConfig.togetherTick.inSeconds, metaId: 'tt1', videoId: video, title: title);
    }
  }

  test('heures ensemble : somme des séances enregistrées', () {
    watch(30);
    watch(90, video: 'tt1:1:2');
    expect(g.stats()['hoursTogether'], closeTo(2.0, 0.01));
    expect(g.data.segments, hasLength(2)); // séances contiguës fusionnées
  });

  test('chaque chiffre se recalcule à partir des données (pas de compteur à part)', () {
    g.episodeEnded(a, ep(1), together: true);
    g.rate(a, 'tt1:1:1', 5, null);
    g.rate(b, 'tt1:1:1', 2, null);
    var s = g.stats();
    expect(s['episodesTogether'], 1);
    expect(s['players'][a]['averageRating'], 5.0);
    expect(s['biggestDisagreement']['gap'], 3);
    // On retire un enregistrement : les stats suivent immédiatement.
    g.data.episodes['tt1:1:1']!.ratings.remove(b);
    s = g.stats();
    expect(s['players'][b]['averageRating'], isNull);
    expect(s['biggestDisagreement'], isNull);
  });

  test('épisode le mieux noté, note moyenne de chacun', () {
    for (final (n, sa, sb) in [(1, 3, 4), (2, 5, 5), (3, 2, 1)]) {
      g.episodeEnded(a, ep(n), together: true);
      g.rate(a, 'tt1:1:$n', sa, null);
      g.rate(b, 'tt1:1:$n', sb, null);
    }
    final s = g.stats();
    expect(s['bestEpisode']['key'], 'tt1:1:2');
    expect(s['players'][a]['averageRating'], closeTo(10 / 3, 0.001));
    expect(s['players'][b]['averageRating'], closeTo(10 / 3, 0.001));
  });

  test('meilleur parieur et pari le plus improbable gagné', () {
    Bet bet(double p) {
      final b0 = Bet(
        id: 'x${g.data.bets.length}',
        metaId: 'tt1',
        seriesName: 'Pride',
        sourceKey: 'tt1:1:1',
        targetKey: 'tt1:1:2',
        text: 'Pari $p',
        probability: p,
        createdAt: clock.t,
      );
      g.data.bets.add(b0);
      return b0;
    }

    g.episodeEnded(a, ep(1), together: true);
    final long = bet(0.1);
    final safe = bet(0.8);
    g.wager(a, long.id, yes: true, stake: 10);
    g.wager(b, safe.id, yes: false, stake: 10);
    g.episodeLaunched('tt1:1:2');
    g.episodeEnded(a, ep(2), together: true);
    for (final x in [long, safe]) {
      g.claim(a, x.id, realized: true);
      g.claim(b, x.id, realized: true);
    }
    final s = g.stats();
    expect(s['players'][a]['winRate'], 1.0);
    expect(s['players'][b]['winRate'], 0.0);
    expect(s['bestBettor'], 'Boub');
    expect(s['longshot']['odds'], 10.0);
    expect(s['longshot']['gain'], 100);
    expect(s['players'][a]['betGains'], 100);
  });

  test('boutique et pacte dans les compteurs', () {
    final v = g.buy(b, g.data.offers.firstWhere((o) => o.sellerId == a && o.price == 40).id);
    g.honor(a, v.id);
    g.confirm(b, v.id);
    g.pactPropose(a, 'tt1', 'Pride', PactMode.soft);
    g.pactAccept(b, 'tt1');
    g.betray(b, 'tt1', 'tt1:1:5', 'S1:É5');
    final s = g.stats();
    expect(s['players'][b]['purchases'], 1);
    expect(s['players'][a]['vouchersHonored'], 1);
    expect(s['players'][b]['betrayals'], 1);
  });

  test('souvenirs : première séance, paliers 10 h / 50 h, série terminée, bon honoré', () {
    watch(60);
    expect(g.memories().map((m) => m['title']), ['Première séance ensemble']);
    watch(9 * 60 + 1, video: 'tt1:1:2');
    expect(g.memories().map((m) => m['title']), contains('10 h de séries ensemble'));
    expect(g.memories().map((m) => m['title']), isNot(contains('50 h de séries ensemble')));
    g.episodeEnded(a, ep(8, finale: true), together: true);
    expect(g.memories().first['title'], 'Série terminée : Pride');
  });

  test('paliers : 10, 50, 100, puis toutes les 100 h', () {
    for (var i = 0; i < 205; i++) {
      watch(60, video: 'v$i');
    }
    final titles = g.memories().map((m) => m['title']).where((t) => (t as String).endsWith('de séries ensemble'));
    expect(titles.toList().reversed, [
      '10 h de séries ensemble',
      '50 h de séries ensemble',
      '100 h de séries ensemble',
      '200 h de séries ensemble',
    ]);
  });

  test('moment préféré ; même passage à 30 s près = moment partagé', () {
    g.addMoment(a, videoId: 'tt1:1:1', metaId: 'tt1', type: 'series', title: 'Pride', position: 600, note: 'La danse');
    g.addMoment(b, videoId: 'tt1:1:1', metaId: 'tt1', type: 'series', title: 'Pride', position: 640);
    expect(g.view(a)['moments'].every((dynamic m) => m['shared'] == false), isTrue);
    g.addMoment(b, videoId: 'tt1:1:1', metaId: 'tt1', type: 'series', title: 'Pride', position: 625);
    final shared = (g.view(a)['moments'] as List).where((m) => m['shared'] == true).toList();
    expect(shared, hasLength(2));
    expect(g.memories().where((m) => m['icon'] == '💞'), hasLength(1));
    expect(g.data.notices.last.text, contains('Moment partagé'));
  });

  test('carte de fin de série', () {
    for (var n = 1; n <= 3; n++) {
      clock.advance(const Duration(days: 1));
      g.episodeEnded(a, ep(n, finale: n == 3), together: true);
      g.rate(a, 'tt1:1:$n', n + 2, null);
      g.rate(b, 'tt1:1:$n', n + 1, null);
    }
    g.addMoment(a, videoId: 'tt1:1:2', metaId: 'tt1', type: 'series', title: 'Pride', position: 100);
    final card = g.seriesCards().single;
    expect(card['seriesName'], 'Pride');
    expect(card['episodes'], 3);
    expect(card['averageRating'], closeTo(3.5, 0.001));
    expect(card['bestEpisode']['key'], 'tt1:1:3');
    expect(card['moments'], hasLength(1));
    expect((card['end'] as int) - (card['start'] as int), const Duration(days: 2).inMilliseconds);
  });

  test('bilan annuel : seulement l\'année demandée', () {
    g.episodeEnded(a, ep(1), together: true);
    clock.t = DateTime(2027, 1, 5).millisecondsSinceEpoch;
    g.episodeEnded(a, ep(2), together: true);
    expect(g.stats(year: 2026)['episodesTogether'], 1);
    expect(g.stats(year: 2027)['episodesTogether'], 1);
    expect(g.stats()['episodesTogether'], 2);
  });

  test('frise : épisodes et films vus ensemble, affiche, notes et commentaires', () {
    g.episodeEnded(
      a,
      EpisodeInfo(
        key: 'tt1:1:1',
        metaId: 'tt1',
        seriesName: 'Pride',
        title: 'Pride · S1:É1',
        season: 1,
        episode: 1,
        nextKey: 'tt1:1:2',
        poster: 'https://img/pride.jpg',
      ),
      together: true,
    );
    clock.advance(const Duration(hours: 1));
    g.episodeEnded(a, ep(2), together: true); // ancienne version : sans affiche
    clock.advance(const Duration(hours: 1));
    g.episodeEnded(
      b,
      EpisodeInfo(key: 'tt9', metaId: 'tt9', seriesName: 'Dune', title: 'Dune', isSeries: false),
      together: true,
    );
    g.episodeEnded(a, ep(3), together: false); // vu seul : pas dans la frise
    g.rate(a, 'tt1:1:1', 5, 'Le bal !');
    g.rate(b, 'tt1:1:1', 4, 'Trop mignon');
    g.rate(a, 'tt9', 3, null);
    g.addMoment(b, videoId: 'tt1:1:1', metaId: 'tt1', type: 'series', title: 'Pride', position: 754, note: 'La danse');

    final frise = (g.view(a)['episodes'] as List).cast<Map<String, dynamic>>();
    expect(frise.map((e) => e['key']), ['tt9', 'tt1:1:2', 'tt1:1:1']);
    expect(frise[0]['isSeries'], isFalse);
    expect(frise[1]['poster'], 'https://img/pride.jpg', reason: 'affiche de la série reprise');
    final e1 = frise[2];
    expect(e1['mine']['comment'], 'Le bal !');
    expect(e1['others'][b]['comment'], 'Trop mignon');
    expect((e1['moments'] as List).single['note'], 'La danse');
    // Chez Léa, ma note du film reste cachée tant qu'elle n'a pas noté.
    final dune = (g.view(b)['episodes'] as List).first;
    expect(dune['others'][a], {'voted': true});
  });
}
