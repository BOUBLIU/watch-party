import 'dart:async';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:watch_party/models.dart';
import 'package:watch_party/room/youtube_room.dart';
import 'package:watch_party/sync/sync_client.dart';
import 'package:watch_party/sync/sync_server.dart';

const a = 'aqz-KE-bpKQ', b = 'dQw4w9WgXcQ', c = 'abcdefghijk';

/// Une page YouTube simulée, avec l'horloge réelle.
class FakePage implements YoutubeScreen {
  /// Ce que le salon a demandé d'ouvrir.
  final opened = <String>[];

  /// La page demandée s'affiche toute seule (sinon, [show]).
  bool autoShow = true;
  late DeviceUnderTest device;

  @override
  String? videoId;
  @override
  String? title;
  @override
  bool ready = false, refused = false, buffering = false, playing = false;
  @override
  double duration = 0, rate = 1;
  bool ad = false;
  double _pos = 0;
  int _since = 0;
  int get _now => DateTime.now().millisecondsSinceEpoch;

  @override
  double get position => _pos + (playing && !buffering ? (_now - _since) / 1000 * rate : 0);
  set position(double v) {
    _pos = v;
    _since = _now;
  }

  void _freeze(void Function() change) {
    final p = position;
    change();
    position = p;
  }

  @override
  void open(String id) {
    opened.add(id);
    if (autoShow) Timer(const Duration(milliseconds: 20), () => show(id));
  }

  /// La page affiche [id], et YouTube la lance toute seule.
  void show(String id, {bool auto = false, bool loaded = true}) {
    videoId = id;
    title = 'Titre $id';
    refused = false;
    position = 0;
    playing = loaded;
    ready = loaded;
    duration = loaded ? 600 : 0;
    device.youtube.chosen(id, automatic: auto, title: title!);
    device.youtube.changed();
  }

  void home() {
    videoId = null;
    ready = playing = false;
    duration = 0;
    device.youtube.changed();
  }

  void load(bool loading) {
    _freeze(() => buffering = loading);
    device.youtube.changed();
  }

  /// La personne clique dans la page : elle change d'abord, puis le dit.
  void clickPause() {
    _freeze(() => playing = false);
    device.youtube.gesture(YoutubeGesture.pause, position);
  }

  void clickPlay() {
    _freeze(() => playing = true);
    device.youtube.gesture(YoutubeGesture.play, position);
  }

  void clickSeek(double s) {
    position = s;
    device.youtube.gesture(YoutubeGesture.seek, s);
  }

  @override
  Future<void> play() async => _freeze(() => playing = true);
  @override
  Future<void> pause() async {
    if (!ad) _freeze(() => playing = false);
  }

  @override
  Future<void> seek(double seconds) async {
    if (!ad) position = seconds;
  }

  @override
  Future<void> setRate(double rate) async => _freeze(() => this.rate = rate);
}

/// Un appareil : ce que fait [RoomController] autour de [YoutubeRoom].
class DeviceUnderTest {
  DeviceUnderTest(this.server, this.name, {this.host = false}) {
    page.device = this;
  }
  final SyncServer server;
  final String name;
  final bool host;
  final page = FakePage();
  SyncClient? client;
  PlaybackState remote = PlaybackState();

  /// Nombre de fois où l'onglet a dû s'ouvrir.
  int launched = 0;
  bool loading = false;
  late final Timer _timer;
  StreamSubscription<void>? _sub;

  late final youtube = YoutubeRoom(
    remote: () => remote,
    serverNow: () => client?.serverNow() ?? 0,
    inRoom: () => client != null,
    isHost: () => host,
    send: (m) => client?.send(m),
    reportLoading: (v) {
      if (v == loading) return;
      loading = v;
      client?.send({'type': 'status', 'buffering': v});
    },
    transport: (type, position, {required playing}) {
      client!.send({'type': type, 'position': position});
      remote = PlaybackState(
        media: remote.media,
        playing: playing,
        position: position,
        updatedAt: client!.serverNow() + (type == 'play' ? SyncServer.resumeLeadMs : 0),
        version: remote.version,
        by: name,
      );
    },
  );

  Future<void> connect() async {
    final cl = SyncClient(host: '127.0.0.1', port: server.port!, code: server.code);
    _sub = cl.messages.listen((m) {
      if (m['type'] != 'state' && m['type'] != 'welcome') return;
      remote = PlaybackState.fromJson(m['state']);
      if (remote.media?.youtubeId == null) return youtube.clear();
      if (youtube.apply()) launched++;
    });
    loading = false;
    youtube.reconnected();
    await cl.connect(name: name, isHost: host);
    client = cl;
  }

  Future<void> disconnect() async {
    final cl = client;
    client = null;
    await _sub?.cancel();
    await cl?.close();
  }

  void start() => _timer = Timer.periodic(const Duration(milliseconds: 100), (_) => youtube.tick());
  Future<void> stop() async {
    _timer.cancel();
    await disconnect();
    youtube.dispose();
  }
}

Future<void> wait(int ms) => Future<void>.delayed(Duration(milliseconds: ms));

Future<void> until(bool Function() done, String what) async {
  final limit = DateTime.now().add(const Duration(seconds: 6));
  while (!done()) {
    if (DateTime.now().isAfter(limit)) fail('Toujours pas : $what');
    await wait(20);
  }
}

void main() {
  late SyncServer server;
  late DeviceUnderTest boub, lea;

  setUp(() async {
    server = SyncServer();
    await server.start(port: 0);
    boub = DeviceUnderTest(server, 'Boub', host: true)..start();
    lea = DeviceUnderTest(server, 'Léa')..start();
    await boub.connect();
    await lea.connect();
  });
  tearDown(() async {
    await boub.stop();
    await lea.stop();
    await server.stop();
  });

  bool bothPlay() => boub.page.playing && lea.page.playing && boub.remote.playing;
  double gap() => (boub.page.position - lea.page.position).abs();

  /// Les deux onglets sont ouverts et regardent [a] ensemble.
  Future<void> together({double at = 0}) async {
    boub.youtube.attach(boub.page);
    lea.youtube.attach(lea.page);
    boub.page.show(a);
    boub.page.position = at;
    expect(boub.youtube.canLaunch, isTrue);
    boub.youtube.launch();
    await until(bothPlay, 'lecture chez les deux');
  }

  test('« Regarder ensemble » : la même vidéo, au même endroit, chez les deux', () async {
    await together(at: 100);
    expect((boub.launched, lea.launched), (1, 1));
    expect(lea.page.opened, [a]);
    expect(boub.page.opened, isEmpty, reason: 'déjà affichée : jamais rechargée');
    expect(boub.remote.media!.title, 'Titre $a');
    await wait(600);
    expect(gap(), lessThan(0.3));
    expect(boub.page.position, greaterThan(100));
  });

  test('seul·e, ou sur l\'accueil de YouTube : rien à lancer', () async {
    boub.youtube.attach(boub.page);
    expect(boub.youtube.canLaunch, isFalse);
    await boub.disconnect();
    boub.page.show(a);
    expect((boub.youtube.canLaunch, boub.youtube.together), (false, false));
    boub.page.clickPause();
    await wait(200);
    expect(boub.page.playing, isFalse);
  });

  test('pause, avance et lecture faites dans la page suivent chez l\'autre', () async {
    await together();
    lea.page.clickPause();
    await until(() => !boub.page.playing, 'pause chez Boub');
    expect(boub.remote.pausedBy, 'Léa');
    boub.page.clickSeek(300);
    await until(() => (lea.page.position - 300).abs() < 0.3, 'avance chez Léa');
    expect(lea.page.playing, isFalse);
    boub.page.clickPlay();
    await until(bothPlay, 'reprise');
    await wait(500);
    expect(gap(), lessThan(0.3));
    expect(boub.page.position, greaterThan(299));
  });

  test('YouTube s\'arrête tout seul : le salon le relance, sans rien imposer à l\'autre', () async {
    await together();
    await boub.page.pause();
    await until(() => boub.page.playing, 'relance');
    expect(lea.page.playing, isTrue);
    expect(boub.remote.playing, isTrue);
  });

  test('une pub chez l\'un : l\'autre attend, puis tout repart ensemble', () async {
    await together();
    lea.page
      ..ad = true
      ..load(true);
    await until(() => !boub.page.playing, 'Boub attend');
    expect(boub.remote.waitingFor, 'Léa');
    expect(lea.page.playing, isTrue, reason: 'la pub doit pouvoir se finir');
    lea.page
      ..ad = false
      ..load(false);
    await until(bothPlay, 'reprise');
    await wait(500);
    expect(gap(), lessThan(0.3));
  });

  test('une page lente à s\'ouvrir : l\'autre attend la vidéo', () async {
    lea.page.autoShow = false;
    boub.youtube.attach(boub.page);
    lea.youtube.attach(lea.page);
    boub.page.show(a);
    boub.youtube.launch();
    await until(() => lea.page.opened.isNotEmpty, 'demande chez Léa');
    await wait(300);
    expect((boub.page.playing, boub.remote.waitingFor), (false, 'Léa'));
    lea.page.show(a, loaded: false);
    await wait(300);
    expect(boub.page.playing, isFalse, reason: 'affichée, mais pas encore lisible');
    lea.page.show(a);
    await until(bothPlay, 'départ');
  });

  test('vidéo refusée par YouTube chez l\'une : l\'autre n\'attend pas', () async {
    lea.page.autoShow = false;
    boub.youtube.attach(boub.page);
    lea.youtube.attach(lea.page);
    boub.page.show(a);
    boub.youtube.launch();
    await until(() => lea.page.opened.isNotEmpty, 'demande chez Léa');
    lea.page
      ..show(a, loaded: false)
      ..refused = true;
    await until(() => boub.page.playing && boub.remote.playing, 'lecture chez Boub');
  });

  test('onglet éteint ou téléphone : l\'autre n\'attend pas', () async {
    boub.youtube.attach(boub.page);
    boub.page.show(a);
    boub.youtube.launch();
    await until(() => lea.launched == 1, 'annonce chez Léa');
    lea.youtube.unavailable();
    await until(() => boub.page.playing && boub.remote.playing, 'lecture chez Boub');
  });

  test('choisir une autre vidéo la lance pour les deux', () async {
    await together();
    lea.page.show(b);
    await until(() => boub.page.videoId == b && bothPlay(), 'la suivante chez les deux');
    expect(lea.page.opened, [a], reason: 'déjà sur la bonne page');
    expect(boub.remote.media!.title, 'Titre $b');
  });

  test('chacun choisit en même temps : une seule gagne, sans se renvoyer la balle', () async {
    await together();
    lea.page.show(b);
    boub.page.show(c);
    await until(() => boub.page.videoId == lea.page.videoId && bothPlay(), 'la même chez les deux');
    await wait(600);
    expect(boub.page.videoId, lea.page.videoId);
    expect(boub.remote.version, 3);
  });

  test('enchaînement automatique : seul l\'hôte décide de la suite', () async {
    await together();
    lea.page.show(b, auto: true);
    await wait(400);
    expect(boub.page.videoId, a);
    expect(lea.page.playing, isFalse, reason: 'attend la suite choisie chez l\'hôte');
    boub.page.show(c, auto: true);
    await until(() => lea.page.videoId == c && bothPlay(), 'la suite de l\'hôte');
  });

  test('l\'invitée relance la vidéo proposée par YouTube : elle part pour les deux', () async {
    await together();
    lea.page.show(b, auto: true);
    await wait(300);
    lea.page.clickPlay();
    await until(() => boub.page.videoId == b && bothPlay(), 'sa vidéo chez les deux');
  });

  test('quitter la vidéo ou l\'onglet met le salon en pause ; y revenir la retrouve', () async {
    await together(at: 50);
    lea.page.home();
    await until(() => !boub.page.playing, 'pause : Léa est sur l\'accueil');
    expect(boub.remote.pausedBy, 'Léa');
    await wait(300);
    expect(lea.page.opened, [a], reason: 'on la laisse chercher');
    lea.page.show(a);
    lea.page.clickPlay();
    await until(bothPlay, 'reprise');

    lea.youtube.detach(lea.page);
    await until(() => !boub.page.playing, 'pause : Léa a fermé l\'onglet');
    final at = boub.page.position;
    expect(at, greaterThan(49));
    lea.page
      ..opened.clear()
      ..home();
    lea.youtube.attach(lea.page);
    await until(() => lea.page.videoId == a && !lea.page.playing, 'rouverte, en pause');
    await until(() => (lea.page.position - at).abs() < 0.3, 'au même endroit');
  });

  test('vidéo à peine ouverte : YouTube qui se replace tout seul ne déplace pas le salon', () async {
    await together(at: 50);
    lea.page.home();
    await until(() => !boub.page.playing, 'pause');
    final at = boub.page.position;
    lea.page
      ..show(a)
      ..clickSeek(400) // « reprendre où tu en étais », juste après le clic
      ..clickPlay();
    await until(bothPlay, 'reprise');
    await wait(500);
    expect(boub.page.position, inInclusiveRange(at, at + 3));
    expect(gap(), lessThan(0.3));
  });

  test('« Arrêter » : chacun regarde de son côté, jusqu\'au prochain lancement', () async {
    await together();
    lea.youtube.leave();
    await until(() => !boub.page.playing, 'pause chez Boub');
    expect((lea.youtube.together, lea.youtube.canLaunch), (false, true));
    lea.page.show(b);
    await wait(300);
    expect(boub.page.videoId, a, reason: 'ce que Léa regarde seule reste chez elle');
    lea.youtube
      ..detach(lea.page)
      ..attach(lea.page);
    expect(lea.page.opened, [a], reason: 'rouvrir l\'onglet ne la ramène pas');
    boub.page.show(c);
    await until(() => lea.page.videoId == c && bothPlay(), 'de nouveau ensemble');
    expect(lea.youtube.together, isTrue);
  });

  test('coupure puis reconnexion : on se recale, sans recharger la page', () async {
    await together();
    await lea.disconnect();
    await wait(200);
    boub.page.clickSeek(200);
    await lea.connect();
    await until(() => (lea.page.position - boub.page.position).abs() < 0.3, 'recalée');
    await until(bothPlay, 'lecture');
    expect(lea.launched, 1);
    expect(lea.page.opened, [a]);
  });

  for (final (name, leave) in <(String, void Function(DeviceUnderTest d))>[
    ('onglet fermé', (d) => d.youtube.detach(d.page)),
    ('« Arrêter »', (d) => d.youtube.leave()),
    ('sur l\'accueil', (d) => d.page.home()),
  ]) {
    test('reconnexion, $name : l\'autre n\'attend pas', () async {
      await together();
      leave(lea);
      await until(() => !boub.remote.playing, 'pause');
      await lea.disconnect();
      await lea.connect();
      await wait(200);
      boub.page.clickPlay();
      await until(() => boub.remote.playing && boub.page.playing, 'lecture chez Boub');
      expect(boub.remote.waitingFor, isNull);
      expect(lea.launched, 1, reason: 'son onglet ne se rouvre pas tout seul');
    });
  }

  test('onglet refermé avant que la vidéo s\'ouvre : l\'autre n\'attend pas', () async {
    lea.page.autoShow = false;
    boub.youtube.attach(boub.page);
    lea.youtube.attach(lea.page);
    boub.page.show(a);
    boub.youtube.launch();
    await until(() => lea.page.opened.isNotEmpty, 'demande chez Léa');
    lea.youtube.detach(lea.page);
    await until(() => boub.remote.playing, 'lecture chez Boub');
  });

  test('app plus à l\'écran : pause pour tous, puis l\'autre peut continuer sans nous', () async {
    await together();
    lea.youtube.away = true;
    await until(() => !boub.remote.playing, 'pause');
    lea.page
      ..ad = true
      ..load(true);
    await wait(1200);
    expect(lea.loading, isFalse, reason: 'une pub en pause ne finirait jamais');
    boub.page.clickPlay();
    await until(() => boub.remote.playing && boub.page.playing, 'lecture chez Boub');
    await wait(1200);
    expect(lea.page.playing, isFalse, reason: 'rien ne joue en arrière-plan');
    lea.page
      ..ad = false
      ..load(false);
    lea.youtube.away = false;
    await until(() => lea.page.playing, 'de retour, Léa rejoint');
  });

  test('vidéo lancée quand l\'app n\'est plus à l\'écran : l\'autre n\'attend pas', () async {
    boub.youtube.attach(boub.page);
    lea.youtube
      ..attach(lea.page)
      ..away = true;
    boub.page.show(a);
    boub.youtube.launch();
    await until(() => boub.remote.playing && boub.page.playing, 'lecture chez Boub');
    expect(lea.page.playing, isFalse);
    lea.youtube.away = false;
    await until(() => lea.page.playing, 'de retour, Léa rejoint');
  });

  test('un film lancé pendant une pub : le salon n\'attend plus YouTube', () async {
    await together();
    lea.page
      ..ad = true
      ..load(true);
    await until(() => lea.loading, 'Léa charge');
    boub.client!.send({
      'type': 'load',
      'autoplay': false,
      'media': MediaInfo(title: 'Dune', url: 'https://example.com/dune.mkv').toJson(),
    });
    await until(() => lea.remote.media?.title == 'Dune', 'le film');
    expect(lea.loading, isFalse);
    // Le film charge à son tour : fermer l'onglet n'y touche pas.
    lea
      ..loading = true
      ..youtube.detach(lea.page);
    await wait(100);
    expect(lea.loading, isTrue);
  });

  test('un film lancé dans le salon libère YouTube', () async {
    await together();
    boub.client!.send({
      'type': 'load',
      'autoplay': false,
      'media': MediaInfo(title: 'Dune', url: 'https://example.com/dune.mkv').toJson(),
    });
    await until(() => lea.remote.media?.title == 'Dune', 'le film');
    expect((lea.youtube.together, boub.youtube.together), (false, false));
    await wait(300);
    final before = max(lea.page.position, 1.0);
    lea.page.clickSeek(before + 50);
    await wait(200);
    expect(boub.remote.position, 0, reason: 'YouTube ne pilote plus le salon');
  });
}
