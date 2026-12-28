import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:watch_party/game/api.dart';
import 'package:watch_party/game/config.dart';
import 'package:watch_party/game/engine.dart';
import 'package:watch_party/game/model.dart';
import 'package:watch_party/game/swipe.dart';
import 'package:watch_party/game/taste.dart';

import 'helpers.dart';

Map<String, dynamic> card(String id, {String type = 'movie', List<String> genres = const ['Drama'], int? runtime}) => {
  'id': id,
  'type': type,
  'name': 'Titre $id',
  'genres': genres,
  'runtime': ?runtime,
};

/// Fausse source : 30 films et 30 séries populaires, des fiches et des recos
/// par titre.
class FakeSources implements SwipeSources {
  int popularCalls = 0;
  final recoCalls = <String>[];

  /// Fiches connues ; celles de [cached] ne coûtent rien.
  final known = <String, TitleMeta>{};
  final cached = <String>{};
  final recos = <String, List<TitleMeta>>{};
  int fetched = 0;

  @override
  Future<List<Map<String, dynamic>>> popular(String type, {String? genre}) async {
    popularCalls++;
    return [
      for (var i = 0; i < 30; i++)
        card(
          type == 'movie' ? 'tt1$i' : 'tt2$i',
          type: type,
          genres: genre == null ? [i.isEven ? 'Comedy' : 'Horror'] : [genre],
          runtime: 90 + i * 3,
        ),
    ];
  }

  @override
  Future<Map<String, TitleMeta>> metas(List<SignalTitle> titles, FetchBudget budget) async {
    final out = <String, TitleMeta>{};
    for (final t in titles) {
      final m = known[t.id];
      if (m == null) continue;
      if (!cached.contains(t.id)) {
        if (!budget.take()) continue;
        fetched++;
      }
      out[t.id] = m;
    }
    return out;
  }

  @override
  Future<List<TitleMeta>> recommendations(TitleMeta seed, FetchBudget budget, {int limit = 8}) async {
    recoCalls.add(seed.id);
    return (recos[seed.id] ?? const []).take(limit).toList();
  }
}

void main() {
  late FakeClock clock;
  late GameEngine g;
  late List<(String, Map<String, dynamic>)> events;

  setUp(() {
    clock = FakeClock();
    g = newGame(clock);
    events = [];
    g.onEvent = (u, e) => events.add((u, e));
  });

  void pool(List<String> ids) {
    for (final id in ids) {
      g.data.swipe.cards[id] = card(id)..remove('id');
    }
    g.data.swipe.deck.addAll(ids);
    g.data.swipe.deckBuiltAt = clock.t;
  }

  List<String> deck(String who, [SwipeFilters f = const SwipeFilters()]) =>
      g.swipe.deckFor(who, f).map((c) => c['id'] as String).toList();

  group('votes et matchs', () {
    test('Oui + Coup de cœur = match, annoncé aux deux', () {
      pool(['tt1', 'tt2']);
      expect(g.swipe.vote(a, 'tt1', SwipeChoice.yes), {'match': false});
      expect(events, isEmpty, reason: 'un vote seul reste secret');
      expect(g.swipe.vote(b, 'tt1', SwipeChoice.love), {'match': true});
      expect(events.map((e) => e.$1), [b, a]);
      expect(events.first.$2['kind'], 'swipeMatch');
      expect(events.first.$2['match']['id'], 'tt1');
      expect(g.view(a)['swipe']['newMatches'], 1);
    });

    test('Non d\'un côté : pas de match', () {
      pool(['tt1']);
      g.swipe.vote(a, 'tt1', SwipeChoice.yes);
      expect(g.swipe.vote(b, 'tt1', SwipeChoice.no), {'match': false});
      expect(g.data.swipe.matches, isEmpty);
    });

    test('la vue d\'un joueur ne contient jamais les votes de l\'autre', () {
      pool(['tt1']);
      g.swipe.vote(b, 'tt1', SwipeChoice.love);
      final view = g.view(a).toString();
      expect(view, isNot(contains('love')));
      expect(g.view(a)['swipe']['myVotes'], 0);
      expect(g.view(b)['swipe']['myVotes'], 1);
    });

    test('titre inconnu refusé', () {
      expect(() => g.swipe.vote(a, 'tt404', SwipeChoice.yes), throwsA(isA<GameError>()));
    });

    test('annuler un vote, sauf s\'il a fait un match', () {
      pool(['tt1', 'tt2']);
      g.swipe.vote(a, 'tt2', SwipeChoice.no);
      g.swipe.undo(a, 'tt2');
      expect(deck(a), contains('tt2'), reason: 'la carte revient');
      g.swipe.vote(a, 'tt1', SwipeChoice.yes);
      g.swipe.vote(b, 'tt1', SwipeChoice.yes);
      expect(() => g.swipe.undo(b, 'tt1'), throwsA(isA<GameError>()));
    });

    test('match vu puis retiré de la rangée', () {
      pool(['tt1']);
      g.swipe.vote(a, 'tt1', SwipeChoice.yes);
      g.swipe.vote(b, 'tt1', SwipeChoice.yes);
      g.swipe.markSeen(a);
      expect(g.view(a)['swipe']['newMatches'], 0);
      expect(g.view(b)['swipe']['newMatches'], 1);
      g.swipe.dismiss(a, 'tt1');
      expect(g.view(b)['swipe']['matches'], isEmpty);
      expect(g.view(b)['swipe']['matchCount'], 1, reason: 'le match compte toujours');
    });
  });

  group('hors ligne et mes likes', () {
    test('votes hors ligne : enregistrés avec leur date, match annoncé, l\'autre prévenu·e', () {
      pool(['tt1', 'tt2', 'tt3']);
      g.swipe.vote(a, 'tt1', SwipeChoice.yes);
      final at = clock.t - 3600 * 1000;
      final r = g.swipe.voteBatch(b, [
        {'metaId': 'tt1', 'choice': 'love', 'at': at},
        {'metaId': 'tt2', 'choice': 'no', 'at': at},
        {'metaId': 'tt3', 'choice': 'yes', 'at': at},
      ]);
      expect(r, {'count': 3, 'matches': 1});
      expect(g.data.swipe.votes['tt2']![b]!.at, at);
      expect(events.where((e) => e.$2['kind'] == 'swipeMatch').length, 2);
      final notices = events.where((e) => e.$2['kind'] == 'notice').toList();
      expect(notices.single.$1, a);
      expect(notices.single.$2['text'], contains('3 titres'));
      expect(notices.single.$2['text'], isNot(contains('Titre')), reason: 'les choix restent secrets');
    });

    test('carte disparue du paquet : recréée depuis la carte envoyée', () {
      final r = g.swipe.voteBatch(b, [
        {
          'metaId': 'tt9',
          'choice': 'yes',
          'card': {'name': 'Hors ligne', 'type': 'series', 'year': 2020, 'evil': 'x'},
        },
        {'metaId': 'tt8', 'choice': 'yes'},
        {
          'metaId': 'bad',
          'choice': 'yes',
          'card': {'name': 'x'},
        },
      ]);
      expect(r['count'], 1);
      expect(g.data.swipe.cards['tt9'], {'type': 'series', 'name': 'Hors ligne', 'year': 2020});
    });

    test('un vote plus récent fait en ligne n\'est pas écrasé', () {
      pool(['tt1']);
      g.swipe.vote(b, 'tt1', SwipeChoice.no);
      g.swipe.voteBatch(b, [
        {'metaId': 'tt1', 'choice': 'yes', 'at': clock.t - 1000},
      ]);
      expect(g.data.swipe.votes['tt1']![b]!.choice, SwipeChoice.no);
    });

    test('date dans le futur ramenée à maintenant', () {
      pool(['tt1']);
      g.swipe.voteBatch(b, [
        {'metaId': 'tt1', 'choice': 'yes', 'at': clock.t + 999999},
      ]);
      expect(g.data.swipe.votes['tt1']![b]!.at, clock.t);
    });

    test('mes likes : les miens seulement, du plus récent au plus ancien', () {
      pool(['tt1', 'tt2', 'tt3', 'tt4']);
      g.swipe.vote(a, 'tt1', SwipeChoice.yes);
      clock.t += 1000;
      g.swipe.vote(a, 'tt2', SwipeChoice.love);
      g.swipe.vote(a, 'tt3', SwipeChoice.no);
      g.swipe.vote(b, 'tt4', SwipeChoice.love);
      g.swipe.vote(b, 'tt1', SwipeChoice.yes);
      final mine = g.swipe.likes(a);
      expect(mine.map((l) => l['id']), ['tt2', 'tt1']);
      expect(mine.first['love'], isTrue);
      expect(mine.last['match'], isTrue);
      expect(g.swipe.likes(b).map((l) => l['id']), ['tt1', 'tt4']);
    });

    test('paquet hors ligne plus grand via l\'API', () async {
      pool([for (var i = 0; i < 90; i++) 'tt$i']);
      final api = GameApi(g);
      final r = await api.handle(a, 'swipeDeck', {'limit': 500}, together: false) as Map;
      expect((r['cards'] as List).length, GameConfig.swipeOfflineDeck);
    });
  });

  group('paquet', () {
    test('ordre commun, sans les titres votés, vus ensemble ou déjà matchés', () {
      pool(['tt1', 'tt2', 'tt3', 'tt4']);
      g.swipe.vote(a, 'tt1', SwipeChoice.seen);
      g.episodeEnded(
        a,
        EpisodeInfo(key: 'tt3', metaId: 'tt3', seriesName: 'Film', title: 'Film', isSeries: false),
        together: true,
      );
      expect(deck(a), ['tt2', 'tt4']);
      expect(deck(b), ['tt1', 'tt2', 'tt4']);
    });

    test('un Non revient après ${GameConfig.swipeRefuseDays} jours', () {
      pool(['tt1']);
      g.swipe.vote(a, 'tt1', SwipeChoice.no);
      expect(deck(a), isEmpty);
      clock.advance(const Duration(days: GameConfig.swipeRefuseDays + 1));
      expect(deck(a), ['tt1']);
    });

    test('les likes de l\'autre sont glissés dans les premières cartes, jamais révélés', () {
      pool([for (var i = 10; i < 40; i++) 'tt$i']);
      g.swipe.vote(b, 'tt38', SwipeChoice.yes);
      g.swipe.vote(b, 'tt39', SwipeChoice.love);
      final mine = g.swipe.deckFor(a, const SwipeFilters());
      final ids = mine.map((c) => c['id']).toList();
      expect(ids.indexOf('tt38'), lessThan(GameConfig.swipePendingWindow));
      expect(ids.indexOf('tt39'), lessThan(GameConfig.swipePendingWindow));
      expect(ids.toSet().length, ids.length, reason: 'pas de doublon');
      expect(mine.first.keys, isNot(contains('vote')));
      // Pour l'autre, l'ordre commun ne change pas (sans ses propres votes).
      expect(deck(b).take(3), ['tt10', 'tt11', 'tt12']);
    });

    test('filtres propres à chacun : type, genre et durée', () {
      g.data.swipe.cards
        ..['tt1'] = {
          'type': 'movie',
          'genres': ['Comedy'],
          'runtime': 95,
        }
        ..['tt2'] = {
          'type': 'series',
          'genres': ['Comedy'],
        }
        ..['tt3'] = {
          'type': 'movie',
          'genres': ['Horror'],
          'runtime': 150,
        }
        ..['tt4'] = {
          'type': 'movie',
          'genres': ['Comedy'],
        };
      g.data.swipe.deck.addAll(['tt1', 'tt2', 'tt3', 'tt4']);
      expect(deck(a, const SwipeFilters(type: 'movie')), ['tt1', 'tt3', 'tt4']);
      expect(deck(a, const SwipeFilters(genre: 'Comedy')), ['tt1', 'tt2', 'tt4']);
      expect(deck(a, const SwipeFilters(maxMinutes: 120)), ['tt1', 'tt2', 'tt4'], reason: 'durée inconnue gardée');
    });

    test('reconstruction classée par vos goûts, avec la raison de chaque carte', () async {
      final src = FakeSources()
        ..known['tt1'] = TitleMeta(
          id: 'tt1',
          type: 'series',
          name: 'Pride',
          tmdbId: 1,
          genres: ['Romance'],
          directors: ['Joe Wright'],
        )
        ..recos['tt1'] = [
          TitleMeta(
            id: 'tt900',
            type: 'series',
            name: 'Orgueil 2',
            tmdbId: 9,
            genres: ['Romance'],
            directors: ['Joe Wright'],
          ),
        ];
      g.swipe.setList(b, [
        {'id': 'tt777', 'type': 'movie', 'name': 'De sa liste'},
        {'id': 'pas-imdb', 'type': 'movie', 'name': 'Ignoré'},
      ]);
      g.episodeEnded(a, ep(1), together: true);
      g.rate(a, 'tt1:1:1', 5, null);
      g.rate(b, 'tt1:1:1', 5, null);
      expect(g.swipe.needsRefill(), isTrue);
      await g.swipe.refill(src, random: Random(1));
      final cards = g.swipe.deckFor(a, const SwipeFilters());
      expect(src.recoCalls, ['tt1'], reason: 'Pride, aimée par vous deux, sert de départ');
      expect(cards.first['id'], 'tt900');
      expect(cards.first['reason'], 'Parce que vous avez aimé Pride');
      expect(cards.firstWhere((c) => c['id'] == 'tt777')['reason'], 'Dans vos listes');
      expect(cards.any((c) => c['id'] == 'pas-imdb'), isFalse);
      expect(cards.any((c) => c['id'] == 'tt1'), isFalse, reason: 'déjà vue ensemble');
      expect(
        cards.where((c) => c['reason'] == 'Populaire en ce moment' || c['reason'] == 'Pour changer un peu'),
        isNotEmpty,
      );
      expect(g.swipe.needsRefill(), isFalse);
      // Après 12 h, on rafraîchit.
      clock.advance(GameConfig.swipePoolTtl + const Duration(minutes: 1));
      expect(g.swipe.needsRefill(), isTrue);
    });

    test('beaucoup de nouveaux votes : le paquet est reclassé', () async {
      await g.swipe.refill(FakeSources());
      expect(g.swipe.needsRefill(), isFalse);
      clock.advance(const Duration(seconds: 1));
      for (final c in g.swipe.deckFor(a, const SwipeFilters()).take(GameConfig.swipeRebuildVotes)) {
        g.swipe.vote(a, c['id'] as String, SwipeChoice.no);
      }
      expect(g.swipe.needsRefill(), isTrue);
    });

    test('ce que vous avez voté tous les deux ne revient pas dans le paquet', () async {
      pool(['tt5']);
      g.swipe.vote(a, 'tt5', SwipeChoice.no);
      g.swipe.vote(b, 'tt5', SwipeChoice.no);
      await g.swipe.refill(FakeSources());
      expect(g.data.swipe.deck, isNot(contains('tt5')));
      expect(g.data.swipe.cards, contains('tt5'), reason: 'carte gardée pour les votes');
    });

    test('version rapide : peu de téléchargements', () async {
      final src = FakeSources();
      for (var i = 0; i < 30; i++) {
        src.known['tt1$i'] = TitleMeta(id: 'tt1$i', type: 'movie', name: 'F$i', tmdbId: 100 + i, directors: ['R$i']);
      }
      src.known['tt10'] = TitleMeta(id: 'tt10', type: 'movie', name: 'F0', tmdbId: 100, rating: 8, votes: 500);
      src.cached.add('tt10');
      await g.swipe.refill(src, quick: true);
      expect(src.fetched, GameConfig.swipeMetaBudgetQuick);
      expect(g.data.swipe.cards['tt10']!['name'], 'F0', reason: 'fiche du cache utilisée');
    });

    test('deux demandes en même temps : une seule reconstruction', () async {
      final src = FakeSources();
      await Future.wait([g.swipe.refill(src), g.swipe.refill(src)]);
      expect(src.popularCalls, 2, reason: 'films + séries, une seule fois');
    });

    test('par l\'API, comme depuis un appareil', () async {
      final api = GameApi(g, swipeSources: FakeSources());
      final r = await api.handle(a, 'swipeDeck', {
        'filters': {'type': 'series'},
      }, together: true) as Map;
      final cards = (r['cards'] as List).cast<Map<dynamic, dynamic>>();
      expect(cards, isNotEmpty);
      expect(cards.every((c) => c['type'] == 'series'), isTrue);
      final id = cards.first['id'] as String;
      expect(await api.handle(a, 'swipeVote', {'metaId': id, 'choice': 'love'}, together: true), {'match': false});
      expect(await api.handle(b, 'swipeVote', {'metaId': id, 'choice': 'yes'}, together: true), {'match': true});
    });
  });

  test('stats : taux de match, matchs regardés, votes par joueur', () {
    pool(['tt1', 'tt2', 'tt3', 'tt4']);
    for (final id in ['tt1', 'tt2', 'tt3', 'tt4']) {
      g.swipe.vote(a, id, id == 'tt1' ? SwipeChoice.love : SwipeChoice.yes);
    }
    g.swipe.vote(b, 'tt1', SwipeChoice.yes);
    g.swipe.vote(b, 'tt2', SwipeChoice.no);
    g.swipe.vote(b, 'tt3', SwipeChoice.no);
    g.swipe.vote(b, 'tt4', SwipeChoice.love);
    clock.advance(const Duration(days: 1));
    g.episodeEnded(
      a,
      EpisodeInfo(key: 'tt1', metaId: 'tt1', seriesName: 'Film', title: 'Film', isSeries: false),
      together: true,
    );
    final st = g.stats()['swipe'] as Map;
    expect(st['bothVoted'], 4);
    expect(st['matches'], 2);
    expect(st['matchRate'], 0.5);
    expect(st['watched'], 1);
    final pa = (g.stats()['players'] as Map)[a] as Map;
    expect(pa['swipeVotes'], 4);
    expect(pa['swipeLoves'], 1);
  });

  test('sauvegarde et rechargement', () {
    pool(['tt1']);
    g.swipe.vote(a, 'tt1', SwipeChoice.love);
    g.swipe.vote(b, 'tt1', SwipeChoice.yes);
    g.swipe.setList(a, [
      {'id': 'tt5', 'type': 'series', 'name': 'X'},
    ]);
    final copy = GameData.fromJson(g.data.toJson());
    expect(copy.swipe.votes['tt1']![a]!.choice, SwipeChoice.love);
    expect(copy.swipe.matches.single.metaId, 'tt1');
    expect(copy.swipe.lists[a]!.single['type'], 'series');
    expect(copy.swipe.deck, ['tt1']);
    g.data.swipe.taste = {
      'genres': ['Drama'],
    };
    expect(GameData.fromJson(g.data.toJson()).swipe.taste, {
      'genres': ['Drama'],
    });
  });
}
