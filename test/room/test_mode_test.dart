import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:watch_party/game/engine.dart';
import 'package:watch_party/game/model.dart';
import 'package:watch_party/game/store.dart';
import 'package:watch_party/models.dart';
import 'package:watch_party/services/library.dart';
import 'package:watch_party/services/settings.dart';
import 'package:watch_party/sync/sync_client.dart';
import 'package:watch_party/sync/sync_server.dart';

MediaInfo movie(String id) =>
    MediaInfo(title: 'Film $id', url: 'https://x/$id.mkv', metaType: 'movie', metaId: id, videoId: id, name: 'Film');

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('désactivé par défaut', () async {
    final s = await Settings.load();
    expect(s.testMode, isFalse);
    expect(s.testAsPartner, isFalse);
  });

  test('« Reprendre » et « Ma liste » du mode test sont à part des vrais', () async {
    final lib = await Library.load();
    lib.record(movie('tt1'), 1800, 7200);
    lib.toggleMyList(MetaItem(id: 'tt1', type: 'movie', name: 'Vrai'));
    lib.flush();

    lib.useTestProfile(true);
    expect(lib.continueWatching, isEmpty);
    expect(lib.myList, isEmpty);
    lib.record(movie('tt2'), 900, 7200);
    lib.toggleMyList(MetaItem(id: 'tt2', type: 'movie', name: 'Essai'));

    lib.useTestProfile(false);
    expect(lib.continueWatching.map((e) => e.metaId), ['tt1']);
    expect(lib.myList.map((m) => m.id), ['tt1']);

    // Effacer les données de test ne touche pas aux vraies.
    lib.clearTestProfile();
    expect(lib.continueWatching.map((e) => e.metaId), ['tt1']);
    lib.useTestProfile(true);
    expect(lib.continueWatching, isEmpty);
    expect(lib.myList, isEmpty);

    // Après redémarrage, les vraies données sont intactes.
    final again = await Library.load();
    expect(again.entryFor('tt1')!.position, 1800);
    expect(again.entryFor('tt2'), isNull);
  });

  test('le fichier de test s\'efface sans toucher au vrai fichier', () {
    final dir = Directory.systemTemp.createTempSync('choupiflix');
    addTearDown(() => dir.deleteSync(recursive: true));
    final real = GameStore(File('${dir.path}/choupiflix-jeu.json'));
    final fake = GameStore(File('${dir.path}/choupiflix-jeu-test.json'));
    final data = GameData();
    real.saveNow(data);
    fake.saveNow(data);
    fake.delete();
    expect(File('${dir.path}/choupiflix-jeu-test.json').existsSync(), isFalse);
    expect(File('${dir.path}/choupiflix-jeu.json').existsSync(), isTrue);
  });

  test('salon de test : seul·e sur l\'appareil, le partenaire compte comme présent', () async {
    final engine = GameEngine();
    engine.ensurePlayer('test-moi', 'Boub (test)');
    engine.ensurePlayer('test-partenaire', 'Partenaire test');
    final server = SyncServer(code: 'TEST00', game: engine, simulatePartner: true);
    await server.start(port: 0, loopbackOnly: true);
    expect(server.connectedPlayers, 0);

    final c = SyncClient(host: '127.0.0.1', port: server.port!, code: 'TEST00');
    final view = c.messages.firstWhere((m) => m['type'] == 'gameView').timeout(const Duration(seconds: 5));
    await c.connect(name: 'Boub (test)', isHost: true, userId: 'test-moi');
    expect((await view)['view']['me'], 'test-moi');
    expect(server.connectedPlayers, 2);
    expect(engine.data.players.length, 2);

    await c.close();
    await server.stop();
  });

  test('sans simulation, un seul appareil ne compte que pour un', () async {
    final server = SyncServer(code: 'ABCDEF', game: GameEngine());
    await server.start(port: 0);
    final c = SyncClient(host: '127.0.0.1', port: server.port!, code: 'ABCDEF');
    final view = c.messages.firstWhere((m) => m['type'] == 'gameView').timeout(const Duration(seconds: 5));
    await c.connect(name: 'Boub', isHost: true, userId: 'a');
    await view;
    expect(server.connectedPlayers, 1);
    await c.close();
    await server.stop();
  });
}
