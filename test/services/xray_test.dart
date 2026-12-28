import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:watch_party/models.dart';
import 'package:watch_party/services/tmdb.dart';
import 'package:watch_party/sync/sync_client.dart';
import 'package:watch_party/sync/sync_server.dart';

const v3Key = 'abcdef0123456789abcdef0123456789';

/// Faux TMDB : vérifie la clé et répond comme l'API.
Future<HttpServer> fakeTmdb(List<String> seen) async {
  final s = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  s.listen((req) async {
    final q = req.uri.queryParameters;
    final auth = q['api_key'] == v3Key || (req.headers.value('authorization') ?? '').startsWith('Bearer ');
    seen.add('${req.uri.path} lang=${q['language']} key=${q['api_key'] != null}');
    final p = req.uri.path;
    Object? body;
    if (!auth) {
      req.response.statusCode = 401;
      body = {'status_message': 'Invalid API key'};
    } else if (p == '/3/find/tt1392170') {
      body = {
        'movie_results': [
          {'id': 70160},
        ],
        'tv_results': <Object?>[],
      };
    } else if (p == '/3/find/tt0112130') {
      body = {
        'movie_results': <Object?>[],
        'tv_results': [
          {'id': 1407, 'overview': 'Série'},
        ],
      };
    } else if (p == '/3/movie/70160') {
      body = {'title': 'Hunger Games', 'overview': 'Katniss…', 'vote_average': 7.2, 'runtime': 142};
    } else if (p == '/3/movie/70160/credits') {
      body = {
        'cast': [
          {'id': 72129, 'name': 'Jennifer Lawrence', 'character': 'Katniss Everdeen', 'profile_path': '/jl.jpg'},
          {'id': 72129, 'name': 'Jennifer Lawrence', 'character': 'doublon'},
          {'id': 2, 'name': 'Josh Hutcherson', 'character': 'Peeta'},
        ],
        'crew': [
          {'job': 'Director', 'name': 'Gary Ross'},
        ],
      };
    } else if (p == '/3/tv/1407') {
      body = {
        'name': 'Orgueil et Préjugés',
        'overview': 'Série',
        'number_of_seasons': 1,
        'number_of_episodes': 6,
        'episode_run_time': [55],
        'vote_average': 8.3,
        'created_by': [
          {'name': 'Andrew Davies'},
        ],
      };
    } else if (p == '/3/tv/1407/aggregate_credits') {
      body = {
        'cast': [
          {
            'id': 1,
            'name': 'Colin Firth',
            'roles': [
              {'character': 'Mr. Darcy'},
            ],
          },
        ],
      };
    } else if (p == '/3/tv/1407/season/1/episode/3') {
      body = q['language'] == 'fr-FR'
          ? {
              'name': 'Épisode 3',
              'overview': '',
              'crew': [
                {'job': 'Director', 'name': 'Simon Langton'},
              ],
            }
          : {'name': 'Episode 3', 'overview': 'English overview'};
    } else if (p == '/3/tv/1407/season/1/episode/3/credits') {
      body = {
        'cast': [
          {'id': 10, 'name': 'Colin Firth', 'character': 'Mr. Darcy'},
        ],
        'guest_stars': [
          {'id': 11, 'name': 'Invité', 'character': 'Passant'},
        ],
      };
    } else if (p == '/3/person/72129') {
      body = {
        'name': 'Jennifer Lawrence',
        'biography': q['language'] == 'fr-FR' ? '' : 'Bio EN',
        'birthday': '1990-08-15',
      };
    } else if (p == '/3/person/72129/combined_credits') {
      body = {
        'cast': [
          {'id': 1, 'media_type': 'movie', 'title': 'Peu connu', 'popularity': 1.0},
          {
            'id': 70160,
            'media_type': 'movie',
            'title': 'Hunger Games',
            'popularity': 90.0,
            'release_date': '2012-03-12',
          },
          {'id': 70160, 'media_type': 'movie', 'title': 'Hunger Games', 'popularity': 90.0},
        ],
      };
    } else if (p == '/3/configuration') {
      body = {'images': <String, Object?>{}};
    } else {
      req.response.statusCode = 404;
      body = {};
    }
    req.response.headers.contentType = ContentType.json;
    req.response.write(jsonEncode(body));
    await req.response.close();
  });
  return s;
}

void main() {
  late HttpServer tmdbServer;
  final seen = <String>[];
  String base() => 'http://127.0.0.1:${tmdbServer.port}/3';

  setUp(() async {
    seen.clear();
    tmdbServer = await fakeTmdb(seen);
  });
  tearDown(() => tmdbServer.close(force: true));

  MediaInfo movie() => MediaInfo(title: 'HG', url: 'x', metaType: 'movie', metaId: 'tt1392170', videoId: 'tt1392170');

  test('film : titre, résumé, réalisateur, acteurs (sans doublon)', () async {
    final t = Tmdb(key: () => v3Key, relay: () => null, apiBase: base());
    final x = await t.xray(movie());
    expect(x.title, 'Hunger Games');
    expect(x.directors, ['Gary Ross']);
    expect(x.cast.map((c) => c.name), ['Jennifer Lawrence', 'Josh Hutcherson']);
    expect(x.cast.first.character, 'Katniss Everdeen');
    expect(x.cast.first.photo, 'https://image.tmdb.org/t/p/w185/jl.jpg');
    expect(x.rating, 7.2);
    expect(x.runtime, 142, reason: 'durée visible avant de lancer');
  });

  test('épisode : acteurs + invités, résumé anglais si pas de français', () async {
    final t = Tmdb(key: () => v3Key, relay: () => null, apiBase: base());
    final x = await t.xray(
      MediaInfo(title: 'P&P', url: 'x', metaType: 'series', metaId: 'tt0112130', videoId: 'tt0112130:1:3', name: 'P&P'),
    );
    expect(x.title, 'S1:É3 · Épisode 3');
    expect(x.overview, 'English overview');
    expect(x.cast.map((c) => c.name), ['Colin Firth', 'Invité']);
    expect(x.directors, ['Simon Langton']);
  });

  test('série entière (depuis la fiche) : saisons, épisodes, durée, créateurs', () async {
    final t = Tmdb(key: () => v3Key, relay: () => null, apiBase: base());
    final x = await t.xray(MediaInfo(title: 'P&P', url: '', metaType: 'series', metaId: 'tt0112130', name: 'P&P'));
    expect(x.seasons, 1);
    expect(x.episodes, 6);
    expect(x.runtime, 55);
    expect(x.directors, ['Andrew Davies']);
    expect(x.cast.single.name, 'Colin Firth');
  });

  test('jeton v4 envoyé en en-tête', () async {
    final t = Tmdb(key: () => 'eyJ${'x' * 60}', relay: () => null, apiBase: base());
    expect((await t.xray(movie())).cast, isNotEmpty);
    expect(seen.every((l) => l.endsWith('key=false')), isTrue);
  });

  test('fiche acteur : bio en anglais si besoin, films triés sans doublon', () async {
    final t = Tmdb(key: () => v3Key, relay: () => null, apiBase: base());
    final p = await t.person(72129);
    expect(p.bio, 'Bio EN');
    expect(p.knownFor.map((k) => k.title), ['Hunger Games', 'Peu connu']);
    expect(p.knownFor.first.year, '2012');
  });

  test('sans clé ni salon : indisponible', () async {
    final t = Tmdb(key: () => '', relay: () => null, apiBase: base());
    expect(t.available, isFalse);
    expect(() => t.xray(movie()), throwsA(isA<TmdbUnavailable>()));
  });

  test('clé refusée : message clair', () async {
    final t = Tmdb(key: () => 'mauvaise', relay: () => null, apiBase: base());
    expect(() => t.xray(movie()), throwsA(predicate((e) => e.toString().contains('Clé TMDB refusée'))));
    expect(await t.check('mauvaise'), isFalse);
    expect(await t.check(v3Key), isTrue);
  });

  test('invité·e sans clé : passe par le PC de l\'hôte, qui ajoute sa clé', () async {
    final server = SyncServer(code: 'ABCDEF', tmdbKey: () => v3Key, tmdbApi: base());
    await server.start(port: 0);
    final client = SyncClient(host: '127.0.0.1', port: server.port!, code: 'ABCDEF');
    final guest = Tmdb(key: () => '', relay: () => client.tmdbRelay, apiBase: base());
    expect(guest.available, isTrue);
    final x = await guest.xray(movie());
    expect(x.cast.first.name, 'Jennifer Lawrence');
    // La requête vers TMDB contient bien la clé (ajoutée par l'hôte).
    expect(seen.where((l) => l.startsWith('/3/movie/70160/credits')).single, endsWith('key=true'));

    // Mauvais code : refusé ; chemin non autorisé : refusé.
    final http = HttpClient();
    var res = await (await http.getUrl(Uri.parse('http://127.0.0.1:${server.port}/tmdb/movie/1?code=NOPE00'))).close();
    expect(res.statusCode, HttpStatus.forbidden);
    await res.drain<void>();
    res = await (await http.getUrl(Uri.parse('http://127.0.0.1:${server.port}/tmdb/account/1?code=ABCDEF'))).close();
    expect(res.statusCode, HttpStatus.notFound);
    await res.drain<void>();
    http.close(force: true);
    await server.stop();
  });

  test('hôte sans clé : l\'invité·e reçoit une erreur (pas de plantage)', () async {
    final server = SyncServer(code: 'ABCDEF', tmdbKey: () => '', tmdbApi: base());
    await server.start(port: 0);
    final client = SyncClient(host: '127.0.0.1', port: server.port!, code: 'ABCDEF');
    final guest = Tmdb(key: () => '', relay: () => client.tmdbRelay, apiBase: base());
    expect(() => guest.xray(movie()), throwsException);
    await server.stop();
  });
}
