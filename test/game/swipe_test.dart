import 'package:flutter_test/flutter_test.dart';
import 'package:watch_party/game/api.dart';
import 'package:watch_party/game/config.dart';
import 'package:watch_party/game/engine.dart';
import 'package:watch_party/game/model.dart';
import 'package:watch_party/game/swipe.dart';

import 'helpers.dart';

Map<String, dynamic> card(String id, {String type = 'movie', List<String> genres = const ['Drama'], int? runtime}) => {
  'id': id,
  'type': type,
  'name': 'Titre $id',
  'genres': genres,
  'runtime': ?runtime,
};

/// Fausse source : 30 films et 30 séries populaires, et des recos par titre.
class FakeSources implements SwipeSources {
  int popularCalls = 0;
  final recoCalls = <String>[];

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
  Future<List<Map<String, dynamic>>> recommendations(String metaId, String type) async {
    recoCalls.add(metaId);
    return [card('tt9${metaId.hashCode % 100}'), card('tt8${metaId.hashCode % 100}')];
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

    test('reconstruction : vos listes, puis les recos, puis le populaire', () async {
      final src = FakeSources();
      g.swipe.setList(b, [
        {'id': 'tt777', 'type': 'movie', 'name': 'De sa liste'},
        {'id': 'pas-imdb', 'type': 'movie', 'name': 'Ignoré'},
      ]);
      g.episodeEnded(a, ep(1), together: true);
      expect(g.swipe.needsRefill(a, const SwipeFilters()), isTrue);
      await g.swipe.refill(src);
      final cards = g.swipe.deckFor(a, const SwipeFilters());
      expect(cards.first['id'], 'tt777');
      expect(cards.first['reason'], 'Dans vos listes');
      expect(src.recoCalls, ['tt1'], reason: 'un appel par titre vu');
      expect(cards[1]['reason'], 'Parce que vous avez regardé Pride');
      expect(cards.last['reason'], 'Populaire en ce moment');
      expect(g.swipe.needsRefill(a, const SwipeFilters()), isFalse);
      // Après 12 h, on rafraîchit.
      clock.advance(GameConfig.swipePoolTtl + const Duration(minutes: 1));
      expect(g.swipe.needsRefill(a, const SwipeFilters()), isTrue);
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
      final cards = (r['cards'] as List).cast<Map>();
      expect(cards, isNotEmpty);
      expect(cards.every((c) => c['type'] == 'series'), isTrue);
      final id = cards.first['id'] as String;
      expect(await api.handle(a, 'swipeVote', {'metaId': id, 'choice': 'love'}, together: true), {'match': false});
      expect(await api.handle(b, 'swipeVote', {'metaId': id, 'choice': 'yes'}, together: true), {'match': true});
    });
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
  });
}
