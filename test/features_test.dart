import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:watch_party/models.dart';
import 'package:watch_party/room_controller.dart';
import 'package:watch_party/services/library.dart';
import 'package:watch_party/services/settings.dart';
import 'package:watch_party/services/source_picker.dart';
import 'package:watch_party/sync/sync_client.dart';
import 'package:watch_party/sync/sync_server.dart';

MediaInfo movie({String id = 'tt1'}) =>
    MediaInfo(title: 'Dune', url: 'https://x/y.mkv', metaType: 'movie', metaId: id, videoId: id, name: 'Dune');

MediaInfo episode(int ep) => MediaInfo(
  title: 'Show — S01E0$ep',
  url: 'https://x/e$ep.mkv',
  metaType: 'series',
  metaId: 'tt9',
  videoId: 'tt9:1:$ep',
  name: 'Show',
  episodeLabel: 'S1:É$ep',
);

StreamSource src(String name, String desc) =>
    StreamSource(addonName: 'Torrentio', name: name, description: desc, url: 'https://x/$name');

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('Reprendre', () {
    test('mémorise la position et la retrouve après redémarrage', () async {
      final lib = await Library.load();
      lib.record(movie(), 1800, 7200);
      lib.flush(); // à la pause / en quittant le lecteur
      final again = await Library.load();
      final e = again.entryFor('tt1')!;
      expect(e.position, 1800);
      expect(e.fraction, closeTo(0.25, 0.001));
      expect(again.continueWatching.map((e) => e.metaId), ['tt1']);
    });

    test('ignore les tout débuts et retire un film terminé', () async {
      final lib = await Library.load();
      lib.record(movie(), 5, 7200);
      expect(lib.entryFor('tt1'), isNull);
      lib.record(movie(), 3000, 7200);
      expect(lib.entryFor('tt1'), isNotNull);
      lib.record(movie(), 7000, 7200); // 97 % : vu
      expect(lib.entryFor('tt1'), isNull);
      expect(lib.episodeProgress('tt1'), 1.0);
    });

    test('série : épisode fini → marqué pour passer au suivant', () async {
      final lib = await Library.load();
      lib.record(episode(2), 600, 2400);
      expect(lib.entryFor('tt9')!.videoId, 'tt9:1:2');
      expect(lib.entryFor('tt9')!.finished, isFalse);
      lib.record(episode(2), 2350, 2400);
      expect(lib.entryFor('tt9')!.finished, isTrue);
      expect(lib.episodeProgress('tt9:1:2'), 1.0);
    });

    test('« Reprendre » trié du plus récent au plus ancien', () async {
      final lib = await Library.load();
      lib.record(movie(id: 'a'), 100, 7200);
      await Future<void>.delayed(const Duration(milliseconds: 5));
      lib.record(movie(id: 'b'), 100, 7200);
      expect(lib.continueWatching.map((e) => e.metaId), ['b', 'a']);
      lib.remove('b');
      expect(lib.continueWatching.map((e) => e.metaId), ['a']);
    });

    test('« Retirer de Reprendre » peut être annulé', () async {
      final lib = await Library.load();
      lib.record(movie(), 1800, 7200);
      final removed = lib.remove('tt1');
      expect(lib.continueWatching, isEmpty);
      lib.restore(removed!);
      expect(lib.entryFor('tt1')!.position, 1800);
      expect((await Library.load()).entryFor('tt1'), isNotNull);
      expect(lib.remove('inconnu'), isNull);
    });

    test('Ma liste', () async {
      final lib = await Library.load();
      final item = MetaItem(id: 'tt5', type: 'movie', name: 'X', poster: 'p');
      lib.toggleMyList(item);
      expect((await Library.load()).inMyList('tt5'), isTrue);
      lib.toggleMyList(item);
      expect((await Library.load()).inMyList('tt5'), isFalse);
    });
  });

  group('Choix automatique de la source', () {
    test('préfère en cache, en français, en 1080p', () {
      final ranked = SourcePicker.rank([
        src('[TB download] Torrentio\n4k', 'Dune.2021.2160p.MULTi'),
        src('[TB+] Torrentio\n720p', 'Dune.2021.720p.ENG'),
        src('[TB+] Torrentio\n1080p', 'Dune.2021.1080p.TRUEFRENCH'),
        src('[TB+] Torrentio\n1080p', 'Dune.2021.HDCAM.1080p.FRENCH'),
      ]);
      expect(ranked.first.description, 'Dune.2021.1080p.TRUEFRENCH');
      expect(ranked.last.description, contains('HDCAM'));
    });

    test('évite AV1 et TrueHD (souvent illisibles sur PC)', () {
      final ranked = SourcePicker.rank([
        src('[TB+] Torrentio\n1080p', 'Show.S01E03.1080p.AV1.FRENCH'),
        src('[TB+] Torrentio\n1080p', 'Show.S01E03.1080p.TrueHD.Atmos.FRENCH'),
        src('[TB+] Torrentio\n1080p', 'Show.S01E03.1080p.x264.AC3.FRENCH'),
      ]);
      expect(ranked.first.description, contains('x264'));
    });

    test('préférence 4K', () {
      final ranked = SourcePicker.rank([
        src('[TB+] Torrentio\n1080p', 'X.1080p.MULTi'),
        src('[TB+] Torrentio\n4k', 'X.2160p.MULTi'),
      ], pref: QualityPref.uhd);
      expect(SourcePicker.quality(ranked.first), 2160);
    });

    test('ignore les torrents bruts non lisibles', () {
      final raw = StreamSource(addonName: 'T', name: 'T', description: '1080p', infoHash: 'abc');
      expect(SourcePicker.rank([raw]), isEmpty);
    });

    test('détails d\'une source Torrentio', () {
      final s = src(
        '[TB+] Torrentio\n1080p',
        'Pride.And.Prejudice.1995.S01.1080p.BluRay.x264-SADPANDA\n'
            'Pride.And.Prejudice.1995.E03.1080p.BluRay.x264-SADPANDA.mkv\n'
            '👤 42 💾 1.2 GB ⚙️ ThePirateBay',
      );
      expect(SourcePicker.release(s), 'Pride.And.Prejudice.1995.E03.1080p.BluRay.x264-SADPANDA.mkv');
      expect(SourcePicker.releaseGroup(s), 'SADPANDA');
      expect(SourcePicker.size(s), '1,2 Go');
      expect(SourcePicker.seeders(s), 42);
      expect(SourcePicker.language(s), isNull);
      expect(SourcePicker.releaseGroup(src('T', 'Sans groupe 1080p')), isNull);
    });

    test('garde la version choisie pour les autres épisodes', () {
      final list = [
        src('[TB+] Torrentio\n1080p', 'Show.S01E04.1080p.x264.FRENCH-AAA.mkv'),
        src('[TB+] Torrentio\n1080p', 'Show.S01E04.1080p.x264-SADPANDA.mkv'),
      ];
      expect(SourcePicker.rank(list).first.description, contains('AAA'));
      expect(SourcePicker.rank(list, preferGroup: 'sadpanda').first.description, contains('SADPANDA'));
      // Le cache passe quand même avant : une version à télécharger reste derrière.
      final slow = [
        src('[TB+] Torrentio\n1080p', 'Show.S01E04.1080p-AAA.mkv'),
        src('[TB download] Torrentio\n1080p', 'Show.S01E04.1080p-SADPANDA.mkv'),
      ];
      expect(SourcePicker.rank(slow, preferGroup: 'SADPANDA').first.description, contains('AAA'));
    });

    test('résumé lisible', () {
      expect(SourcePicker.badge(src('[TB+] Torrentio\n1080p', 'X.FRENCH')), '1080p · VF · ⚡ instantané');
    });
  });

  group('Invitation', () {
    test('lit le message copié', () {
      final p = RoomController.parseInvitation(
        'Rejoins mon salon Choupiflix 🍿\nAdresse : 100.101.102.103:8642\nCode : K7P2QX',
      );
      expect(p, ('100.101.102.103:8642', 'K7P2QX'));
    });

    test('accepte un nom Tailscale et un code en minuscules', () {
      final p = RoomController.parseInvitation('adresse mon-pc.tail1234.ts.net:8642 code: k7p2qx');
      expect(p, ('mon-pc.tail1234.ts.net:8642', 'K7P2QX'));
    });

    test('refuse un texte sans invitation', () {
      expect(RoomController.parseInvitation('salut ça va ?'), isNull);
    });
  });

  test('code de salon fixe d\'un lancement à l\'autre', () async {
    final a = (await Settings.load()).roomCode;
    final b = (await Settings.load()).roomCode;
    expect(a, hasLength(6));
    expect(b, a);
  });

  test('lancer en reprenant à une position', () async {
    final server = SyncServer(code: 'ABCDEF');
    await server.start(port: 0);
    final c = SyncClient(host: '127.0.0.1', port: server.port!, code: 'ABCDEF');
    final w = c.messages.firstWhere((m) => m['type'] == 'welcome');
    await c.connect(name: 'Boub', isHost: true);
    await w;
    final st = c.messages.firstWhere((m) => m['type'] == 'state');
    c.send({'type': 'load', 'media': movie().toJson(), 'position': 1800.0});
    final state = PlaybackState.fromJson((await st)['state']);
    expect(state.position, 1800.0);
    expect(state.playing, isFalse);
    expect(state.media!.name, 'Dune');
    await c.close();
    await server.stop();
  });
}
