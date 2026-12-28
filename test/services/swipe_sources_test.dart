import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:watch_party/game/config.dart';
import 'package:watch_party/game/swipe.dart';
import 'package:watch_party/game/taste.dart';
import 'package:watch_party/services/addons.dart';
import 'package:watch_party/services/meta_cache.dart';
import 'package:watch_party/services/swipe_sources.dart';
import 'package:watch_party/services/tmdb.dart';

const day = Duration.millisecondsPerDay;

Map<String, dynamic> movie(int id, String imdb, String title, {List<int> recos = const []}) => {
  'id': id,
  'title': title,
  'imdb_id': imdb,
  'release_date': '2014-11-05',
  'runtime': 169,
  'vote_average': 8.43,
  'vote_count': 35000,
  'poster_path': '/p.jpg',
  'overview': 'Résumé',
  'genres': [
    {'id': 878},
    {'id': 18},
  ],
  'credits': {
    'cast': [
      for (var i = 6; i >= 0; i--) {'name': 'Acteur $i', 'order': i},
    ],
    'crew': [
      {'name': 'Christopher Nolan', 'job': 'Director'},
      {'name': 'Hans Zimmer', 'job': 'Original Music Composer'},
    ],
  },
  'keywords': {
    'keywords': [
      for (var i = 0; i < 14; i++) {'name': 'mot $i'},
    ],
  },
  'recommendations': {
    'results': [
      for (final r in recos) {'id': r},
    ],
  },
  'external_ids': {'imdb_id': imdb},
};

void main() {
  late List<String> requests;
  late int now;
  late Directory dir;

  setUp(() {
    requests = [];
    now = DateTime(2026, 12, 11).millisecondsSinceEpoch;
    dir = Directory.systemTemp.createTempSync('meta');
  });
  tearDown(() => dir.deleteSync(recursive: true));

  http.Client client() => MockClient((r) async {
    final path = r.url.path.replaceFirst('/3/', '');
    requests.add(path);
    final body = switch (path) {
      'find/tt0816692' => {
        'movie_results': [
          {'id': 157336},
        ],
      },
      'find/tt0944947' => {
        'tv_results': [
          {'id': 1399},
        ],
      },
      'find/tt0000404' => {'movie_results': <Object?>[]},
      'movie/157336' => movie(157336, 'tt0816692', 'Interstellar', recos: [27205, 404]),
      'movie/27205' => movie(27205, 'tt1375666', 'Inception'),
      'movie/404' => {'id': 404, 'title': 'Sans IMDb', 'external_ids': <String, Object?>{}},
      'tv/1399' => {
        'id': 1399,
        'name': 'Game of Thrones',
        'first_air_date': '2011-04-17',
        'episode_run_time': [60],
        'vote_average': 8.4,
        'vote_count': 20000,
        'genres': [
          {'id': 10765},
        ],
        'created_by': [
          {'name': 'David Benioff'},
          {'name': 'D. B. Weiss'},
        ],
        'credits': {
          'cast': [
            {'name': 'Emilia Clarke', 'order': 0},
          ],
        },
        'keywords': {
          'results': [
            {'name': 'dragon'},
          ],
        },
        'external_ids': {'imdb_id': 'tt0944947'},
      },
      _ => null,
    };
    return body == null ? http.Response('{}', 404) : http.Response.bytes(utf8.encode(jsonEncode(body)), 200);
  });

  StremioTmdbSources sources(MetaCache cache) => StremioTmdbSources(
    addons: AddonService(),
    tmdb: Tmdb(key: () => 'cle', relay: () => null, apiBase: 'http://tmdb.test/3', client: client()),
    cache: cache,
    clock: () => now,
  );

  test('fiche d\'un film : réalisateur, 5 acteurs, 10 mots-clés, recos', () async {
    final src = sources(MetaCache(null, clock: () => now));
    final m = (await src.metas([(id: 'tt0816692', type: 'movie')], FetchBudget(5)))['tt0816692']!;
    expect(m.name, 'Interstellar');
    expect(m.tmdbId, 157336);
    expect(m.genres, ['Sci-Fi', 'Drama']);
    expect(m.directors, ['Christopher Nolan']);
    expect(m.cast, ['Acteur 0', 'Acteur 1', 'Acteur 2', 'Acteur 3', 'Acteur 4'], reason: 'par ordre d\'affiche');
    expect(m.keywords, hasLength(GameConfig.tasteTopKeywords));
    expect(m.recos, [27205, 404]);
    expect(m.rating, 8.4);
    expect(m.votes, 35000);
    expect(m.runtime, 169);
    expect(m.year, '2014');
    expect(m.poster, contains('/w500/p.jpg'));
  });

  test('fiche d\'une série : créateurs et mots-clés', () async {
    final src = sources(MetaCache(null, clock: () => now));
    final m = (await src.metas([(id: 'tt0944947', type: 'series')], FetchBudget(5)))['tt0944947']!;
    expect(m.type, 'series');
    expect(m.directors, ['David Benioff', 'D. B. Weiss']);
    expect(m.keywords, ['dragon']);
    expect(m.genres, ['Sci-Fi', 'Fantasy']);
    expect(m.runtime, 60);
  });

  test('cache : rien n\'est retéléchargé, budget respecté, titres introuvables notés', () async {
    final cache = MetaCache(null, clock: () => now);
    final src = sources(cache);
    final titles = [
      (id: 'tt0000404', type: 'movie'),
      (id: 'tt0816692', type: 'movie'),
      (id: 'tt0944947', type: 'series'),
    ];
    final budget = FetchBudget(2);
    final first = await src.metas(titles, budget);
    expect(first.keys, ['tt0816692'], reason: 'budget de 2 : le 3e attendra');
    expect(budget.left, 0);
    requests.clear();
    final again = await src.metas(titles, FetchBudget(5));
    expect(again.keys.toSet(), {'tt0816692', 'tt0944947'});
    expect(requests, ['find/tt0944947', 'tv/1399'], reason: 'Interstellar en cache, tt0000404 connu comme introuvable');
  });

  test('recommandations : fiches détaillées, sans les titres sans IMDb', () async {
    final cache = MetaCache(null, clock: () => now);
    final src = sources(cache);
    final seed = (await src.metas([(id: 'tt0816692', type: 'movie')], FetchBudget(5)))['tt0816692']!;
    final recos = await src.recommendations(seed, FetchBudget(5));
    expect(recos.map((m) => m.name), ['Inception']);
    expect(cache.byTmdb('movie', 27205)?.id, 'tt1375666');
    requests.clear();
    await src.recommendations(seed, FetchBudget(5));
    expect(requests, isEmpty, reason: 'tout vient du cache, même le titre sans IMDb');
  });

  test('fichier : relu au démarrage, oublié après 30 jours', () async {
    final file = File('${dir.path}/choupiflix-meta.json');
    final cache = MetaCache(file, clock: () => now);
    cache.put(TitleMeta(id: 'tt1', type: 'movie', name: 'Un', tmdbId: 1, fetchedAt: now));
    await cache.flush();
    expect(MetaCache(file, clock: () => now).get('tt1')?.name, 'Un');
    now += (GameConfig.metaCacheDays + 1) * day;
    expect(MetaCache(file, clock: () => now).get('tt1'), isNull);
  });

  test('fermer sans rien avoir lu n\'efface pas le cache', () async {
    final file = File('${dir.path}/choupiflix-meta.json');
    final cache = MetaCache(file, clock: () => now)
      ..put(TitleMeta(id: 'tt1', type: 'movie', name: 'Un', tmdbId: 1, fetchedAt: now));
    await cache.flush();
    await MetaCache(file, clock: () => now).flush();
    expect(MetaCache(file, clock: () => now).get('tt1'), isNotNull);
  });

  test('sans clé TMDB : seulement le cache', () async {
    final cache = MetaCache(null, clock: () => now)
      ..put(TitleMeta(id: 'tt1', type: 'movie', name: 'Un', tmdbId: 1, fetchedAt: now));
    final src = StremioTmdbSources(
      addons: AddonService(),
      tmdb: Tmdb(key: () => '', relay: () => null, client: client()),
      cache: cache,
      clock: () => now,
    );
    final r = await src.metas([(id: 'tt1', type: 'movie'), (id: 'tt0816692', type: 'movie')], FetchBudget(5));
    expect(r.keys, ['tt1']);
    expect(requests, isEmpty);
  });
}
