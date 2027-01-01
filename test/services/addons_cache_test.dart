import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:watch_party/services/addons.dart';
import 'package:watch_party/services/diag.dart';

const key = 'CLE-SECRETE-123';
const torbox = 'https://stremio.torbox.app/$key';
const other = 'https://autre.addon.test';

void main() {
  late List<String> requests;
  late DateTime now;
  late int failCatalog;
  late bool noStreams;

  setUp(() {
    requests = [];
    now = DateTime(2027, 1, 1, 20);
    failCatalog = 0;
    noStreams = false;
  });

  http.Client client() => MockClient((r) async {
    requests.add(r.url.toString());
    // Un peu de réseau : les requêtes lancées ensemble se chevauchent.
    await Future<void>.delayed(const Duration(milliseconds: 20));
    final path = r.url.path;
    if (path.endsWith('/manifest.json')) {
      final name = r.url.host.startsWith('stremio') ? 'TorBox' : 'Autre';
      return http.Response(
        jsonEncode({
          'name': name,
          'resources': ['stream'],
          'types': ['movie', 'series'],
        }),
        200,
      );
    }
    if (path.contains('/stream/')) {
      final streams = noStreams
          ? <Object?>[]
          : [
              {'name': 'TorBox 1080p', 'title': 'Film.1080p.mkv', 'url': 'https://cdn.test/${r.url.host}/film.mkv'},
            ];
      return http.Response(jsonEncode({'streams': streams}), 200);
    }
    if (path.contains('/catalog/')) {
      if (failCatalog-- > 0) return http.Response('panne', 500);
      return http.Response(jsonEncode({'metas': <Object?>[]}), 200);
    }
    return http.Response('?', 404);
  });

  AddonService service() => AddonService(client: client(), now: () => now);
  int count(String part) => requests.where((u) => u.contains(part)).length;

  test('manifestes lus au démarrage : la recherche ne fait plus qu\'une requête par addon', () async {
    final s = service();
    await s.warmUp([torbox, other]);
    expect(count('manifest.json'), 2);
    requests.clear();
    final res = await s.streams([torbox, other], 'movie', 'tt1');
    expect(res.streams, hasLength(2));
    expect(requests, hasLength(2), reason: 'seulement les sources, plus les manifestes');
    expect(count('/stream/'), 2);
  });

  test('un manifeste demandé plusieurs fois en même temps : une seule requête', () async {
    final s = service();
    await Future.wait([s.manifest(torbox), s.manifest(torbox), s.manifest('$torbox/manifest.json')]);
    expect(count('manifest.json'), 1);
  });

  test('sources cherchées à l\'ouverture de la fiche : « Lecture » les trouve prêtes', () async {
    final s = service();
    final early = s.streams([torbox], 'movie', 'tt1'); // fiche ouverte
    final click = s.streams([torbox], 'movie', 'tt1'); // clic pendant la recherche
    expect(identical(await early, await click), isTrue, reason: 'une seule recherche partagée');
    expect(count('/stream/'), 1);
    await s.streams([torbox], 'movie', 'tt1'); // clic plus tard
    expect(count('/stream/'), 1, reason: 'gardées quelques minutes');
    await s.streams([torbox], 'movie', 'tt2');
    expect(count('/stream/'), 2, reason: 'autre titre : nouvelle recherche');
  });

  test('sources gardées 10 minutes, et jamais quand une source vient de lâcher', () async {
    final s = service();
    await s.streams([torbox], 'movie', 'tt1');
    await s.streams([torbox], 'movie', 'tt1', fresh: true);
    expect(count('/stream/'), 2, reason: 'source en panne : liste à jour');
    now = now.add(AddonService.streamCacheTtl);
    await s.streams([torbox], 'movie', 'tt1');
    expect(count('/stream/'), 3, reason: 'après 10 min : nouvelle recherche');
  });

  test('aucune source trouvée : rien n\'est gardé, on recherchera', () async {
    final s = service();
    noStreams = true;
    expect((await s.streams([torbox], 'movie', 'tt1')).streams, isEmpty);
    await Future<void>.delayed(Duration.zero);
    noStreams = false;
    expect((await s.streams([torbox], 'movie', 'tt1')).streams, hasLength(1));
    expect(count('/stream/'), 2);
  });

  test('catalogue en panne : l\'erreur n\'est pas gardée', () async {
    final s = service();
    failCatalog = 1;
    await expectLater(s.catalog('movie'), throwsA(isA<Exception>()));
    expect(await s.catalog('movie'), isEmpty);
    expect(count('/catalog/'), 2);
    await s.catalog('movie');
    expect(count('/catalog/'), 2, reason: 'réussite gardée 30 min');
  });

  test('le journal dit quel addon fait attendre, sans jamais écrire la clé', () async {
    final dir = Directory.systemTemp.createTempSync('journal');
    addTearDown(() => dir.deleteSync(recursive: true));
    Diag.useFile(File('${dir.path}/journal.log'));
    await service().streams([torbox, other], 'movie', 'tt1');
    final log = Diag.read();
    expect(log, contains('Sources : 2 en'));
    expect(log, contains('TorBox'));
    expect(log, contains('Autre'));
    expect(log, isNot(contains(key)));
  });
}
