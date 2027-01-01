import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:watch_party/game/engine.dart' show GameError;
import 'package:watch_party/models.dart';
import 'package:watch_party/services/addons.dart';
import 'package:watch_party/services/library.dart';
import 'package:watch_party/sync/host_services.dart';

MediaInfo _movie(String id) =>
    MediaInfo(title: 'Film $id', url: 'http://x', metaType: 'movie', metaId: id, videoId: id, name: 'Film $id');

Future<Library> _fresh() async {
  SharedPreferences.setMockInitialValues({});
  return Library.load();
}

void main() {
  group('bibliothèque sauvegardée sur l\'hôte', () {
    test('donnée abîmée : le reste de la bibliothèque est gardé', () async {
      SharedPreferences.setMockInitialValues({
        'lib.entries': '{pas du json',
        'lib.myList': '[{"id":"tt2","type":"movie","name":"Deux"}]',
        'lib.episodes': '{"tt1": "oups", "tt3": 0.5}',
      });
      final lib = await Library.load();
      expect(lib.myList.map((m) => m.id), ['tt2']);
      expect(lib.episodeProgress('tt3'), 0.5);
      expect(lib.episodeProgress('tt1'), isNull);
    });

    test('appareil réinstallé : tout revient', () async {
      final old = await _fresh();
      old.record(_movie('tt1'), 1200, 6000);
      old.toggleMyList(MetaItem(id: 'tt2', type: 'movie', name: 'Deux'));
      final backup = old.exportJson();

      final fresh = await _fresh();
      expect(fresh.isEmpty, isTrue);
      expect(fresh.merge(backup), isTrue);
      expect(fresh.entryFor('tt1')!.position, 1200);
      expect(fresh.inMyList('tt2'), isTrue);
      expect(fresh.merge(backup), isFalse, reason: 'déjà à jour');
    });

    test('la position la plus récente gagne, un titre retiré ne revient pas', () async {
      final lib = await _fresh();
      lib.record(_movie('tt1'), 1200, 6000);
      final backup = lib.exportJson();
      lib.record(_movie('tt1'), 3000, 6000);
      lib.record(_movie('tt3'), 500, 6000);
      lib.remove('tt3');
      final backup2 = {
        ...backup,
        'entries': [
          ...(backup['entries'] as List),
          {'metaId': 'tt3', 'videoId': 'tt3', 'position': 400, 'duration': 6000, 'updatedAt': 1},
        ],
      };
      lib.merge(backup2);
      expect(lib.entryFor('tt1')!.position, 3000);
      expect(lib.entryFor('tt3'), isNull);
    });

    test('Ma liste : la version la plus récente l\'emporte', () async {
      final a = await _fresh();
      a.toggleMyList(MetaItem(id: 'tt1', type: 'movie', name: 'Un'));
      final older = a.exportJson();
      await Future<void>.delayed(const Duration(milliseconds: 5));
      a.toggleMyList(MetaItem(id: 'tt1', type: 'movie', name: 'Un'));
      a.merge(older);
      expect(a.inMyList('tt1'), isFalse, reason: 'retiré après la sauvegarde');
    });
  });

  group('services de l\'hôte', () {
    late Directory dir;
    late HostServices host;
    setUp(() {
      dir = Directory.systemTemp.createTempSync('hote');
      host = HostServices(dir: dir, addonUrls: () => const []);
    });
    tearDown(() => dir.deleteSync(recursive: true));

    test('sauvegarde puis restauration, par appareil', () async {
      expect(await host.handle('lea', 'Léa', 'host.libraryRestore', {}), isNull);
      await host.handle('lea', 'Léa', 'host.libraryBackup', {
        'library': {'myListAt': 3},
      });
      final r = await host.handle('lea', 'Léa', 'host.libraryRestore', {}) as Map;
      expect(r['library'], {'myListAt': 3});
      expect(await host.handle('autre', 'X', 'host.libraryRestore', {}), isNull);
    });

    test('identifiant dangereux nettoyé', () async {
      await host.handle('../../etc', 'X', 'host.libraryBackup', {'library': <String, Object?>{}});
      expect(File('${dir.path}/choupiflix-sauvegarde-etc.json').existsSync(), isTrue);
      expect(
        () => host.handle('../', 'X', 'host.libraryBackup', {'library': <String, Object?>{}}),
        throwsA(isA<GameError>()),
      );
    });

    test('journal de l\'invitée gardé et listé', () async {
      await host.handle('lea', 'Léa', 'host.diag', {
        'lines': ['a', 'b'],
      });
      await host.handle('lea', 'Léa', 'host.diag', {
        'lines': ['c'],
      });
      final d = host.diagnostics().single;
      expect(d.name, 'Léa');
      expect(d.file.readAsLinesSync(), ['# Journal de Léa', 'a', 'b', 'c']);
    });

    test('sources pour l\'invitée : gardées, sauf si elle demande une liste à jour', () async {
      var searches = 0;
      final addons = AddonService(
        client: MockClient((r) async {
          if (r.url.path.endsWith('/manifest.json')) {
            return http.Response(
              jsonEncode({
                'name': 'Addon',
                'resources': ['stream'],
                'types': ['movie'],
              }),
              200,
            );
          }
          searches++;
          return http.Response(
            jsonEncode({
              'streams': [
                {'name': 'A', 'title': 'Film.mkv', 'url': 'https://cdn.test/film.mkv'},
              ],
            }),
            200,
          );
        }),
      );
      final h = HostServices(dir: dir, addonUrls: () => const ['https://addon.test'], addons: addons);
      await h.handle('lea', 'Léa', 'host.streams', {'type': 'movie', 'id': 'tt1'});
      await h.handle('lea', 'Léa', 'host.streams', {'type': 'movie', 'id': 'tt1'});
      expect(searches, 1, reason: 'même titre : recherche gardée');
      await h.handle('lea', 'Léa', 'host.streams', {'type': 'movie', 'id': 'tt1', 'fresh': true});
      expect(searches, 2, reason: 'source en panne chez elle : nouvelle recherche');
    });

    test('sans addon sur l\'hôte : erreur claire', () {
      expect(
        () => host.handle('lea', 'Léa', 'host.streams', {'type': 'movie', 'id': 'tt1'}),
        throwsA(isA<GameError>()),
      );
    });
  });
}
