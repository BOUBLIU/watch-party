import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:watch_party/models.dart';
import 'package:watch_party/room/youtube_room.dart';
import 'package:watch_party/room_controller.dart';
import 'package:watch_party/services/library.dart';
import 'package:watch_party/services/settings.dart';
import 'package:watch_party/sync/sync_client.dart';
import 'package:watch_party/sync/sync_server.dart';

/// Film → YouTube → film, avec le vrai [RoomController] et le vrai lecteur mpv.
///
/// Sauté si mpv n'est pas installé (`apt install libmpv2`) ; toujours lancé par
/// `.github/workflows/essai-youtube.yml`.
const _mpv = 'libmpv.so.2';

String? _missing() {
  try {
    DynamicLibrary.open(_mpv);
    return null;
  } on ArgumentError {
    return Platform.environment['MPV_OBLIGATOIRE'] == '1' ? null : 'mpv n\'est pas installé';
  }
}

/// Deux minutes de silence (WAV, 8 kHz) : un « film » sans réseau ni fichier à télécharger.
File silentFilm(Directory dir, int n) {
  const rate = 8000, bytes = rate * 120;
  final header = ByteData(44);
  void text(int at, String s) {
    for (var i = 0; i < s.length; i++) {
      header.setUint8(at + i, s.codeUnitAt(i));
    }
  }

  text(0, 'RIFF');
  header.setUint32(4, 36 + bytes, Endian.little);
  text(8, 'WAVEfmt ');
  header
    ..setUint32(16, 16, Endian.little)
    ..setUint16(20, 1, Endian.little)
    ..setUint16(22, 1, Endian.little)
    ..setUint32(24, rate, Endian.little)
    ..setUint32(28, rate, Endian.little)
    ..setUint16(32, 1, Endian.little)
    ..setUint16(34, 8, Endian.little);
  text(36, 'data');
  header.setUint32(40, bytes, Endian.little);
  return File('${dir.path}/film$n.wav')
    ..writeAsBytesSync([...header.buffer.asUint8List(), ...Uint8List(bytes)..fillRange(0, bytes, 128)]);
}

/// Une page YouTube simulée, déjà ouverte sur une vidéo.
class _Page implements YoutubeScreen {
  @override
  String? videoId = 'aqz-KE-bpKQ';
  @override
  String? title = 'Lapin';
  @override
  bool ready = true, refused = false, buffering = false, playing = false;
  @override
  double duration = 600, rate = 1;
  double _pos = 0;
  int _since = 0;
  int get _now => DateTime.now().millisecondsSinceEpoch;
  @override
  double get position => _pos + (playing ? (_now - _since) / 1000 : 0);
  void _put(double p) {
    _pos = p;
    _since = _now;
  }

  void _set(bool on) {
    final p = position;
    playing = on;
    _put(p);
  }

  @override
  void open(String id) => videoId = id;
  @override
  Future<void> play() async => _set(true);
  @override
  Future<void> pause() async => _set(false);
  @override
  Future<void> seek(double seconds) async => _put(seconds);
  @override
  Future<void> setRate(double rate) async {}
}

Future<void> until(bool Function() done, String what) async {
  final limit = DateTime.now().add(const Duration(seconds: 15));
  while (!done()) {
    if (DateTime.now().isAfter(limit)) fail('Toujours pas : $what');
    await Future<void>.delayed(const Duration(milliseconds: 25));
  }
}

MediaInfo film(Directory dir, int n) => MediaInfo(
  title: 'Film $n',
  url: '${silentFilm(dir, n).uri}',
  metaType: 'movie',
  metaId: 'tt$n',
  videoId: 'tt$n',
  name: 'Film $n',
);

/// Le vrai contrôleur, avec un lecteur sans image ni son.
Future<(RoomController, Directory)> start({required bool testMode}) async {
  final dir = Directory.systemTemp.createTempSync('film_youtube');
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
    const MethodChannel('plugins.flutter.io/path_provider'),
    (_) async => dir.path,
  );
  SharedPreferences.setMockInitialValues({'autoTailscale': false, 'testMode': testMode});
  MediaKit.ensureInitialized(libmpv: _mpv);
  final room = RoomController(await Settings.load(), await Library.load());
  final native = room.player.platform! as NativePlayer;
  await native.setProperty('vo', 'null');
  await native.setProperty('ao', 'null');
  return (room, dir);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null; // le salon est un vrai serveur

  test('film → YouTube → film', skip: _missing(), timeout: const Timeout(Duration(minutes: 2)), () async {
    final (room, dir) = await start(testMode: true);
    final library = room.library;
    final loaded = <String>[];
    room.mediaLoaded.listen((m) {
      loaded.add(m.title);
      if (m.youtubeId == null) room.setWatching(true); // l'écran du lecteur s'ouvre
    });
    await room.autoConnect();
    await until(() => room.inRoom, 'salon');
    final player = room.player;
    bool filmPlays(int n) =>
        room.current?.title == 'Film $n' &&
        player.state.playing &&
        player.state.position > const Duration(milliseconds: 500);

    await room.launch(film(dir, 1), startAt: 40);
    await until(() => filmPlays(1) && player.state.position.inSeconds >= 38, 'film 1');

    // YouTube prend la place du film.
    final page = _Page();
    room.youtube.attach(page);
    room.youtube.launch();
    await until(() => room.youtube.together && page.playing && room.remote.playing, 'YouTube');
    room.setWatching(false); // l'écran du lecteur se referme
    await Future<void>.delayed(const Duration(milliseconds: 1500));
    expect((room.current, player.state.playing, player.state.duration), (null, false, Duration.zero));
    expect((room.remote.playing, page.playing), (true, true), reason: 'fermer le film ne met pas YouTube en pause');
    expect(library.entryFor('tt1')!.position, greaterThanOrEqualTo(38), reason: '« Reprendre » gardé');

    // À la fin de la vidéo : ni jeu, ni épisode suivant, ni « Reprendre ».
    await page.seek(590);
    room.youtube.gesture(YoutubeGesture.seek, 590);
    await Future<void>.delayed(const Duration(milliseconds: 2500));
    expect((room.nearEnd, room.nextCountdownDue, library.continueWatching.length), (false, false, 1));

    // Coupure : rien n'est rouvert.
    final count = loaded.length;
    await room.reconnect();
    await until(() => room.inRoom && room.youtube.together, 'reconnexion');
    expect(loaded, hasLength(count));

    // Le même film revient : il se rouvre, et YouTube ne commande plus rien.
    await room.launch(film(dir, 1), startAt: 20);
    await until(() => filmPlays(1), 'film 1 de nouveau');
    expect(room.youtube.together, isFalse);
    await room.togglePlay();
    await until(() => !player.state.playing && !room.remote.playing, 'pause du film');
    room.youtube.gesture(YoutubeGesture.play, 3);
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(room.remote.playing, isFalse);

    // YouTube lancé pendant qu'un film s'ouvre, puis de nouveau ce film.
    await room.launch(film(dir, 2));
    await until(() => room.current?.title == 'Film 2', 'film 2 en route');
    room.youtube.launch();
    await until(() => room.youtube.together, 'YouTube par-dessus');
    await Future<void>.delayed(const Duration(seconds: 1));
    expect((room.current, player.state.playing, player.state.duration), (null, false, Duration.zero));
    await room.launch(film(dir, 2));
    await until(() => filmPlays(2), 'film 2');
    await room.leave();
    expect(room.youtube.together, isFalse);
  });

  test(
    'de retour dans le salon : sa vidéo YouTube remplace le film lancé seul·e',
    skip: _missing(),
    timeout: const Timeout(Duration(minutes: 1)),
    () async {
      final (room, dir) = await start(testMode: false);
      final server = SyncServer();
      await server.start(port: 0);
      final other = SyncClient(host: '127.0.0.1', port: server.port!, code: server.code);
      await other.connect(name: 'Boub', isHost: true);
      final loaded = <String>[];
      room.mediaLoaded.listen((m) => loaded.add(m.title));
      Future<void> join() => room.join('127.0.0.1:${server.port}', server.code);

      await join();
      other.send({'type': 'load', 'media': MediaInfo.youtube('aqz-KE-bpKQ', title: 'Lapin').toJson()});
      await until(() => loaded.length == 1, 'YouTube');
      await room.leave();
      await room.launch(film(dir, 1));
      await until(() => room.player.state.playing, 'film seul·e');
      await join();
      await until(() => room.current == null, 'film refermé');
      expect(loaded, ['Lapin', 'Lapin'], reason: 'l\'onglet se rouvre à la place du film');
      await room.leave();
      await other.close();
      await server.stop();
    },
  );
}
