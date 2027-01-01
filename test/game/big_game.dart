import 'dart:math';

import 'package:watch_party/game/config.dart';
import 'package:watch_party/game/engine.dart';
import 'package:watch_party/game/model.dart';

import 'helpers.dart';

/// Une année de jeu bien remplie (25 séries × 10 épisodes vus ensemble,
/// notes, paris misés et réglés, moments, séances, pactes, bons, swipe) :
/// sert à vérifier que la vue du jeu reste rapide quand les données grossissent.
GameEngine bigGame(FakeClock clock, {int series = 25}) {
  final g = newGame(clock);
  final rnd = Random(1);
  void tryIt(void Function() f) {
    try {
      f();
    } on GameError catch (_) {
      // Donnée de test tirée au hasard : une action refusée est simplement sautée.
    }
  }

  for (var s = 1; s <= series; s++) {
    final meta = 'tt$s';
    if (s.isEven) {
      tryIt(() => g.pactPropose(a, meta, 'Série $s', PactMode.soft));
      tryIt(() => g.pactAccept(b, meta));
    }
    g.data.swipe.cards[meta] = {'type': 'series', 'name': 'Série $s', 'year': 2020};
    tryIt(() => g.swipe.vote(a, meta, [SwipeChoice.yes, SwipeChoice.love, SwipeChoice.no][rnd.nextInt(3)]));
    tryIt(() => g.swipe.vote(b, meta, [SwipeChoice.yes, SwipeChoice.love, SwipeChoice.no][rnd.nextInt(3)]));
    for (var n = 1; n <= 10; n++) {
      clock.advance(Duration(hours: 20 + rnd.nextInt(30)));
      final info = EpisodeInfo(
        key: '$meta:1:$n',
        metaId: meta,
        seriesName: 'Série $s',
        title: 'Série $s · S1:É$n',
        season: 1,
        episode: n,
        nextKey: n == 10 ? null : '$meta:1:${n + 1}',
        nextLabel: n == 10 ? null : 'S1:É${n + 1}',
        isFinale: n == 10,
      );
      tryIt(() => g.episodeLaunched(info.key));
      g.recordTogether(2400, metaId: meta, videoId: info.key, title: info.title);
      g.episodeEnded(a, info, together: true);
      for (final bet in g.data.bets.where((x) => x.targetKey == info.key && x.awaitingResults).toList()) {
        final yes = rnd.nextBool();
        tryIt(() => g.claim(a, bet.id, realized: yes));
        tryIt(() => g.claim(b, bet.id, realized: rnd.nextInt(5) == 0 ? !yes : yes));
      }
      tryIt(() => g.rate(a, info.key, 1 + rnd.nextInt(5), rnd.nextBool() ? 'Trop bien' : null));
      if (n != 10 || s.isOdd) tryIt(() => g.rate(b, info.key, 1 + rnd.nextInt(5), null));
      if (n.isOdd) {
        final pos = 600.0 * n;
        g.addMoment(a, videoId: info.key, metaId: meta, type: 'series', title: info.title, position: pos);
        if (rnd.nextBool()) {
          g.addMoment(b, videoId: info.key, metaId: meta, type: 'series', title: info.title, position: pos + 10);
        }
      }
      for (final who in [a, b]) {
        for (var k = 0; k < GameConfig.betsPerPersonPerEpisode; k++) {
          tryIt(() {
            final p = GameConfig.betLikelihoods[rnd.nextInt(GameConfig.betLikelihoods.length)].$1;
            final bet = g.proposeBet(who, info.key, 'Pari $k de $who sur $s:$n', p);
            g.wager(a, bet.id, yes: rnd.nextBool(), stake: 10);
            g.wager(b, bet.id, yes: rnd.nextBool(), stake: 10);
          });
        }
      }
    }
    if (s % 5 == 0) {
      tryIt(() {
        final o = g.createOffer(s.isEven ? a : b, title: 'Massage $s', price: 20);
        final v = g.buy(s.isEven ? b : a, o.id);
        g.honor(o.sellerId, v.id);
        g.confirm(v.buyerId, v.id);
      });
    }
  }
  return g;
}
