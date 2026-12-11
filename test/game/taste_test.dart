import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:watch_party/game/config.dart';
import 'package:watch_party/game/model.dart';
import 'package:watch_party/game/taste.dart';

import 'helpers.dart';

const day = Duration.millisecondsPerDay;

TitleMeta film(
  String id,
  String name, {
  List<String> genres = const [],
  List<String> directors = const [],
  List<String> cast = const [],
  List<String> keywords = const [],
  double? rating,
  int votes = 1000,
  String type = 'movie',
}) => TitleMeta(
  id: id,
  type: type,
  name: name,
  tmdbId: id.hashCode,
  genres: genres,
  directors: directors,
  cast: cast,
  keywords: keywords,
  rating: rating,
  votes: votes,
);

final darkKnight = film(
  'tt0468569',
  'The Dark Knight',
  genres: ['Action', 'Crime', 'Drama'],
  directors: ['Christopher Nolan'],
  cast: ['Christian Bale', 'Heath Ledger', 'Michael Caine'],
  keywords: ['dc comics', 'joker', 'vigilante'],
  rating: 8.5,
);
final inception = film(
  'tt1375666',
  'Inception',
  genres: ['Action', 'Sci-Fi', 'Thriller'],
  directors: ['Christopher Nolan'],
  cast: ['Leonardo DiCaprio', 'Michael Caine', 'Tom Hardy'],
  keywords: ['dream', 'heist', 'subconscious'],
  rating: 8.4,
);
final prestige = film(
  'tt0482571',
  'Le Prestige',
  genres: ['Drama', 'Mystery', 'Sci-Fi'],
  directors: ['Christopher Nolan'],
  cast: ['Hugh Jackman', 'Christian Bale', 'Michael Caine'],
  keywords: ['magician', 'rivalry', 'twist ending'],
  rating: 8.2,
);
final notebook = film(
  'tt0332280',
  'Les Pages de notre amour',
  genres: ['Drama', 'Romance'],
  directors: ['Nick Cassavetes'],
  cast: ['Rachel McAdams', 'Ryan Gosling'],
  keywords: ['love letter', 'first love', 'summer romance'],
  rating: 7.8,
);
final interstellar = film(
  'tt0816692',
  'Interstellar',
  genres: ['Adventure', 'Drama', 'Sci-Fi'],
  directors: ['Christopher Nolan'],
  cast: ['Matthew McConaughey', 'Anne Hathaway', 'Michael Caine'],
  keywords: ['space travel', 'wormhole', 'time'],
  rating: 8.4,
);
final romcom = film(
  'tt9999001',
  'Amour à Noël',
  genres: ['Comedy', 'Romance'],
  directors: ['Inconnu'],
  cast: ['Ryan Gosling'],
  keywords: ['christmas', 'first love', 'small town'],
  rating: 3.9,
);

void rateTitle(GameData d, TitleMeta m, Map<String, int> stars, {required int at}) {
  final rec = EpisodeRec(
    EpisodeInfo(
      key: m.id,
      metaId: m.id,
      seriesName: m.name,
      title: m.name,
      isSeries: m.type == 'series',
      isFinale: true,
    ),
  )..watchedTogetherAt = at;
  for (final s in stars.entries) {
    rec.ratings[s.key] = Rating(stars: s.value, at: at);
  }
  d.episodes[m.id] = rec;
}

CoupleTaste coupleFor(GameData d, int now, List<TitleMeta> known) {
  final signals = Signals(d, now);
  final metas = {for (final m in known) m.id: m};
  final s = {
    for (final p in [a, b]) p: signals.of(p),
  };
  return CoupleTaste(
    profiles: {for (final p in s.entries) p.key: TasteProfile.build(p.value, metas)},
    signals: s,
    names: {for (final m in known) m.id: m.name},
    known: known,
  );
}

void main() {
  final clock = FakeClock();
  late GameData d;

  setUp(() {
    d = GameData();
    final g = newGame(clock);
    d.players.addAll(g.data.players);
  });

  group('signaux', () {
    test('note − 3, votes, moment préféré, bornés à ±2', () {
      rateTitle(d, darkKnight, {a: 5, b: 4}, at: clock.t);
      d.swipe.votes[inception.id] = {a: SwipeVote(SwipeChoice.love, clock.t), b: SwipeVote(SwipeChoice.no, clock.t)};
      d.moments.add(
        Moment(
          id: 'm1',
          userId: a,
          videoId: darkKnight.id,
          metaId: darkKnight.id,
          type: 'movie',
          title: 'x',
          position: 10,
          at: clock.t,
        ),
      );
      final s = Signals(d, clock.t);
      expect(s.of(a), {darkKnight.id: GameConfig.signalMax, inception.id: GameConfig.signalLove});
      expect(s.of(b), {darkKnight.id: 1.0, inception.id: GameConfig.signalNo});
    });

    test('déjà vu ne compte pas', () {
      d.swipe.votes['tt5'] = {a: SwipeVote(SwipeChoice.seen, clock.t)};
      expect(Signals(d, clock.t).of(a), isEmpty);
    });

    test('abandon : commencé, pas fini, plus rien depuis 3 semaines', () {
      final start = clock.t - 40 * day;
      d.segments
        ..add(Segment(start: start, end: start + 1200 * 1000, metaId: 'ttFilm', videoId: 'ttFilm', title: 'Film'))
        ..add(Segment(start: start, end: start + 1200 * 1000, metaId: 'ttFini', videoId: 'ttFini', title: 'Fini'))
        ..add(Segment(start: start, end: start + 60 * 1000, metaId: 'ttCourt', videoId: 'ttCourt', title: 'Court'))
        ..add(
          Segment(
            start: clock.t - 2 * day,
            end: clock.t - 2 * day + 1200 * 1000,
            metaId: 'ttRecent',
            videoId: 'ttRecent',
            title: 'Récent',
          ),
        );
      rateTitle(d, film('ttFini', 'Fini'), {}, at: start + 1300 * 1000);
      final s = Signals(d, clock.t);
      expect(s.abandoned, {'ttFilm'}, reason: 'fini, trop court ou trop récent : pas un abandon');
      expect(s.of(a)['ttFilm'], GameConfig.signalAbandon);
    });

    test('série : abandon après 1 épisode, pas après la saison entière', () {
      final start = clock.t - 60 * day;
      for (final id in ['ttS1', 'ttS2']) {
        d.segments.add(Segment(start: start, end: start + 3000 * 1000, metaId: id, videoId: '$id:1:1', title: id));
      }
      d.episodes['ttS1:1:1'] = EpisodeRec(EpisodeInfo(key: 'ttS1:1:1', metaId: 'ttS1', seriesName: 'S1', title: 'S1'))
        ..watchedTogetherAt = start;
      for (var n = 1; n <= 8; n++) {
        d.episodes['ttS2:1:$n'] = EpisodeRec(
          EpisodeInfo(key: 'ttS2:1:$n', metaId: 'ttS2', seriesName: 'S2', title: 'S2', isFinale: n == 8),
        )..watchedTogetherAt = start;
      }
      expect(Signals(d, clock.t).abandoned, {'ttS1'});
    });
  });

  group('profil et score', () {
    test('un fan de Nolan : Interstellar loin devant une romcom à 1★', () {
      rateTitle(d, darkKnight, {a: 5, b: 5}, at: clock.t);
      rateTitle(d, inception, {a: 5, b: 4}, at: clock.t);
      rateTitle(d, prestige, {a: 4, b: 5}, at: clock.t);
      rateTitle(d, notebook, {a: 1, b: 2}, at: clock.t);
      final c = coupleFor(d, clock.t, [darkKnight, inception, prestige, notebook, interstellar, romcom]);
      final ranked = c.rank([Candidate(romcom), Candidate(interstellar)], random: Random(1));
      expect(ranked.map((r) => r.meta.name), ['Interstellar', 'Amour à Noël']);
      expect(ranked.first.score, greaterThan(0.5));
      expect(ranked.last.score, lessThan(0));
      expect(ranked.first.reason, 'De Christopher Nolan');
    });

    test('le moins enthousiaste des deux décide', () {
      // A adore l'horreur, B déteste.
      final h1 = film('tt1', 'H1', genres: ['Horror'], directors: ['X']);
      final h2 = film('tt2', 'H2', genres: ['Horror'], directors: ['Y']);
      final drama = film('tt3', 'D', genres: ['Drama'], directors: ['Z']);
      final newHorror = film('tt4', 'H3', genres: ['Horror']);
      final newDrama = film('tt5', 'D2', genres: ['Drama']);
      rateTitle(d, h1, {a: 5, b: 1}, at: clock.t);
      rateTitle(d, h2, {a: 5, b: 1}, at: clock.t);
      rateTitle(d, drama, {a: 4, b: 4}, at: clock.t);
      final c = coupleFor(d, clock.t, [h1, h2, drama, newHorror, newDrama]);
      expect(c.personal(newHorror)[a], greaterThan(c.personal(newDrama)[a]!));
      expect(c.score(Candidate(newDrama)), greaterThan(c.score(Candidate(newHorror))));
    });

    test('un mot-clé présent partout compte moins qu\'un mot-clé rare', () {
      final common = List.generate(6, (i) => film('ttc$i', 'C$i', keywords: ['based on novel', if (i == 0) 'heist']));
      final c = CoupleTaste(profiles: const {}, signals: const {}, names: const {}, known: common);
      expect(c.rarity['k:heist'], greaterThan(c.rarity['k:based on novel']!));
    });

    test('résumé : ce que vous aimez tous les deux', () {
      rateTitle(d, darkKnight, {a: 5, b: 5}, at: clock.t);
      rateTitle(d, inception, {a: 5, b: 4}, at: clock.t);
      rateTitle(d, notebook, {a: 5, b: 1}, at: clock.t);
      final c = coupleFor(d, clock.t, [darkKnight, inception, notebook]);
      final t = c.summary();
      expect(t['directors'], ['Christopher Nolan'], reason: 'Nick Cassavetes : seulement A');
      expect(t['genres']!.first, 'Action');
      expect(t['cast']!.first, 'Michael Caine');
    });

    test('élément vu une fois : poids réduit (÷ n + 2)', () {
      final p = TasteProfile.build({darkKnight.id: 2}, {darkKnight.id: darkKnight});
      expect(p.weight('d', 'Christopher Nolan'), closeTo(2 / 3, 1e-9));
      expect(p.weight('d', 'christopher nolan'), p.weight('d', 'Christopher Nolan'));
    });

    test('sans historique : la qualité départage', () {
      final good = film('tt1', 'Bon', rating: 8.5);
      final bad = film('tt2', 'Mauvais', rating: 4.0);
      final fewVotes = film('tt3', 'Confidentiel', rating: 9.9, votes: 3);
      final c = coupleFor(d, clock.t, []);
      final ranked = c.rank([Candidate(bad), Candidate(fewVotes), Candidate(good)], random: Random(1));
      expect(ranked.map((r) => r.meta.id), ['tt1', 'tt3', 'tt2']);
    });
  });

  group('paquet', () {
    test('recommandé par plusieurs titres aimés + raison', () {
      rateTitle(d, darkKnight, {a: 5, b: 5}, at: clock.t);
      rateTitle(d, inception, {a: 4, b: 4}, at: clock.t);
      final c = coupleFor(d, clock.t, [darkKnight, inception]);
      expect(c.seeds(), [darkKnight.id, inception.id]);
      final x = film('tt7', 'Tenet');
      final once = Candidate(x)..recommendedBy.add(inception.id);
      final twice = Candidate(x)..recommendedBy.addAll([inception.id, darkKnight.id]);
      expect(c.score(twice) - c.score(once), closeTo(GameConfig.coRecoBonus, 1e-9));
      expect(c.reason(twice), 'Parce que vous avez aimé The Dark Knight');
    });

    test('listes : bonus et raison', () {
      final c = coupleFor(d, clock.t, []);
      final x = Candidate(film('tt7', 'X'))..inListOf.addAll([a, b]);
      expect(c.score(x), closeTo(2 * GameConfig.listBonus, 1e-9));
      expect(c.reason(x), 'Dans vos listes');
    });

    test('40 meilleurs, 1 carte sur 5 au hasard, puis le reste', () {
      final c = coupleFor(d, clock.t, []);
      // Note décroissante : l'ordre attendu est celui des identifiants.
      final all = [for (var i = 0; i < 100; i++) Candidate(film('tt${1000 + i}', 'T$i', rating: 9.5 - i * 0.04))];
      final ranked = c.rank(all, random: Random(3));
      expect(ranked, hasLength(100));
      expect(ranked.map((r) => r.meta.id).toSet(), hasLength(100));
      final first50 = ranked.take(50).toList();
      final explore = [
        for (var i = 0; i < 50; i++)
          if ((i + 1) % 5 == 0) first50[i],
      ];
      expect(explore, hasLength(10));
      expect(explore.every((r) => int.parse(r.meta.id.substring(2)) >= 1040), isTrue);
      expect(explore.every((r) => r.reason == 'Pour changer un peu'), isTrue);
      final best = [
        for (var i = 0; i < 50; i++)
          if ((i + 1) % 5 != 0) first50[i].meta.id,
      ];
      expect(best, [for (var i = 0; i < 40; i++) 'tt${1000 + i}']);
    });

    test('fiche : aller-retour JSON et carte', () {
      final back = TitleMeta.fromJson(interstellar.toJson());
      expect(back.toJson(), interstellar.toJson());
      expect(interstellar.card()['name'], 'Interstellar');
      expect(interstellar.card().containsKey('id'), isFalse);
      final fromCard = TitleMeta.fromCard('tt1', {
        'type': 'series',
        'name': 'S',
        'genres': ['Drama'],
        'rating': 7.5,
      });
      expect(fromCard.detailed, isFalse);
      expect(fromCard.features['g'], ['Drama']);
      expect(fromCard.votes, GameConfig.qualityMinVotes);
    });
  });
}
