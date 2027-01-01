import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:watch_party/game/engine.dart';
import 'package:watch_party/models.dart';
import 'package:watch_party/services/addons.dart';
import 'package:watch_party/sync/sync_client.dart';
import 'package:watch_party/services/secret_links.dart';
import 'package:watch_party/sync/sync_server.dart';

Future<Map<String, dynamic>> nextOf(SyncClient c, String type) =>
    c.messages.firstWhere((m) => m['type'] == type).timeout(const Duration(seconds: 5));

Future<PlaybackState> stateWhere(SyncClient c, bool Function(PlaybackState) test) async {
  final m = await c.messages
      .firstWhere((m) => m['type'] == 'state' && test(PlaybackState.fromJson(m['state'])))
      .timeout(const Duration(seconds: 5));
  return PlaybackState.fromJson(m['state']);
}

bool _hostNext = true;

/// Jeu qui plante au lancement d'un épisode (pour vérifier le filet de [SyncServer]).
class _BrokenGame extends GameEngine {
  @override
  void episodeLaunched(String key) => throw StateError('jeu cassé');
}

void main() {
  late SyncServer server;

  setUp(() async {
    server = SyncServer();
    await server.start(port: 0);
  });

  tearDown(() => server.stop());

  SyncClient client() => SyncClient(host: '127.0.0.1', port: server.port!, code: server.code);

  test('refuse un mauvais code', () async {
    final bad = SyncClient(host: '127.0.0.1', port: server.port!, code: 'NOPE00');
    expect(() => bad.connect(name: 'X'), throwsA(isA<WebSocketException>()));
  });

  test('quitter juste après être entré : aucune mesure d\'horloge sur la connexion fermée', () async {
    // Les mesures rapides du départ (pendant 600 ms) écrivaient sur la connexion
    // fermée : erreur « StreamSink is closed » non rattrapée.
    final c = client();
    await c.connect(name: 'Léa');
    await c.close();
    await Future<void>.delayed(const Duration(milliseconds: 800));
  });

  test('deux personnes : chargement, lecture, pause, avance et chat', () async {
    final host = client();
    final guest = client();
    final hostWelcome = nextOf(host, 'welcome');
    await host.connect(name: 'Boub', isHost: true);
    await hostWelcome;

    final guestWelcome = nextOf(guest, 'welcome');
    final hostSeesMembers = host.messages
        .firstWhere((m) => m['type'] == 'members' && (m['members'] as List).length == 2)
        .timeout(const Duration(seconds: 5));
    await guest.connect(name: 'Léa');
    await guestWelcome;
    final members = (await hostSeesMembers)['members'] as List;
    expect(members.map((m) => (m as Map)['name']), containsAll(['Boub', 'Léa']));

    // L'hôte lance un film : l'invitée reçoit le lien.
    final guestState = nextOf(guest, 'state');
    host.send({
      'type': 'load',
      'media': MediaInfo(title: 'Dune', url: 'https://example.com/dune.mkv').toJson(),
      'autoplay': false,
    });
    var st = PlaybackState.fromJson((await guestState)['state']);
    // Les deux ont ouvert la vidéo.
    for (final c in [host, guest]) {
      c.send({'type': 'ready', 'version': 1});
    }
    expect(st.media!.title, 'Dune');
    expect(st.media!.url, 'https://example.com/dune.mkv');
    expect(st.playing, isFalse);
    expect(st.version, 1);
    expect(st.by, 'Boub');

    // L'invitée lance la lecture à 12 s : l'hôte suit.
    final hostPlay = stateWhere(host, (s) => s.by == 'Léa');
    guest.send({'type': 'play', 'position': 12.0});
    st = await hostPlay;
    expect(st.playing, isTrue);
    expect(st.position, 12.0);
    expect(st.version, 1, reason: 'play ne doit pas recharger le média');
    // La position avance avec le temps.
    expect(st.positionAt(st.updatedAt + 3000), closeTo(15.0, 0.001));

    // Avance rapide : reste en lecture.
    final guestSeek = stateWhere(guest, (s) => s.position == 600.0);
    host.send({'type': 'seek', 'position': 600.0});
    st = await guestSeek;
    expect(st.playing, isTrue);
    expect(st.position, 600.0);

    // Pause.
    final hostPause = stateWhere(host, (s) => !s.playing && s.position == 601.5);
    guest.send({'type': 'pause', 'position': 601.5});
    st = await hostPause;
    expect(st.playing, isFalse);
    expect(st.positionAt(st.updatedAt + 10000), 601.5);
    expect(st.pausedBy, 'Léa', reason: 'affiché « Mis en pause par Léa »');

    // Avancer pendant la pause garde qui a mis en pause ; la lecture l'efface.
    final seekPaused = stateWhere(host, (s) => !s.playing && s.position == 650);
    host.send({'type': 'seek', 'position': 650});
    expect((await seekPaused).pausedBy, 'Léa');
    final replay = stateWhere(host, (s) => s.playing && s.position == 650);
    host.send({'type': 'play', 'position': 650});
    expect((await replay).pausedBy, isNull);
    final pauseAgain = stateWhere(guest, (s) => !s.playing && s.position == 651);
    host.send({'type': 'pause', 'position': 651});
    expect((await pauseAgain).pausedBy, 'Boub');

    // Chat.
    final chat = host.messages
        .firstWhere((m) => m['type'] == 'chat' && (m['message'] as Map)['system'] != true)
        .timeout(const Duration(seconds: 5));
    guest.send({'type': 'chat', 'text': 'Popcorn prêt 🍿'});
    final msg = ChatMessage.fromJson((await chat)['message'] as Map);
    expect(msg.from, 'Léa');
    expect(msg.text, 'Popcorn prêt 🍿');

    // Un nouvel arrivant récupère l'état courant.
    final late = client();
    final lateWelcome = nextOf(late, 'welcome');
    await late.connect(name: 'Ami');
    final w = await lateWelcome;
    expect(PlaybackState.fromJson(w['state']).media!.title, 'Dune');
    expect((w['chat'] as List), isNotEmpty);

    await Future.wait([host.close(), guest.close(), late.close()]);
  });

  test('pause automatique quand quelqu\'un charge, puis reprise ensemble', () async {
    final host = client();
    final guest = client();
    var w = nextOf(host, 'welcome');
    await host.connect(name: 'Boub', isHost: true);
    await w;
    w = nextOf(guest, 'welcome');
    await guest.connect(name: 'Léa');
    await w;

    final loaded = stateWhere(host, (s) => s.media != null);
    host.send({'type': 'load', 'media': MediaInfo(title: 'X', url: 'https://e.x/x.mkv').toJson(), 'autoplay': false});
    await loaded;
    for (final c in [host, guest]) {
      c.send({'type': 'ready', 'version': 1});
    }
    final playing = stateWhere(host, (s) => s.playing);
    host.send({'type': 'play', 'position': 100.0});
    final p = await playing;
    // Départ programmé un peu plus tard, pour que tout le monde parte ensemble.
    expect(p.updatedAt - SyncServer.now(), greaterThan(0));

    // L'invitée charge : tout le monde passe en pause en l'attendant.
    final paused = stateWhere(host, (s) => !s.playing && s.waitingFor == 'Léa');
    guest.send({'type': 'status', 'buffering': true});
    final ps = await paused;
    expect(ps.position, closeTo(100.0, 0.5));

    // Elle a fini de charger : la lecture reprend au même endroit.
    final resumed = stateWhere(host, (s) => s.playing && s.waitingFor == null);
    guest.send({'type': 'status', 'buffering': false});
    final rs = await resumed;
    expect(rs.position, ps.position);

    // Une pause manuelle pendant l'attente annule la reprise automatique.
    final paused2 = stateWhere(host, (s) => s.waitingFor == 'Léa');
    guest.send({'type': 'status', 'buffering': true});
    await paused2;
    final manual = stateWhere(host, (s) => !s.playing && s.waitingFor == null);
    host.send({'type': 'pause', 'position': rs.position});
    await manual;
    guest.send({'type': 'status', 'buffering': false});
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(server.state.playing, isFalse);

    await Future.wait([host.close(), guest.close()]);
  });

  test('lancement : démarre tout seul quand les deux ont ouvert la vidéo', () async {
    final host = client();
    final guest = client();
    var w = nextOf(host, 'welcome');
    await host.connect(name: 'Boub', isHost: true);
    await w;
    w = nextOf(guest, 'welcome');
    await guest.connect(name: 'Léa');
    await w;

    final waiting = stateWhere(host, (s) => s.media != null && !s.playing && s.waitingFor != null);
    host.send({'type': 'load', 'media': MediaInfo(title: 'X', url: 'https://e.x/x.mkv').toJson(), 'position': 30.0});
    final ws = await waiting;
    expect(ws.waitingFor, 'Léa', reason: 'on affiche l\'autre appareil');

    // L'hôte est prêt, pas encore elle : rien ne démarre.
    host.send({'type': 'ready', 'version': ws.version});
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(server.state.playing, isFalse);

    // Elle aussi : départ programmé, pour tout le monde, à 30 s.
    final started = stateWhere(guest, (s) => s.playing);
    guest.send({'type': 'ready', 'version': ws.version});
    final st = await started;
    expect(st.position, 30.0);
    expect(st.waitingFor, isNull);
    expect(st.updatedAt - SyncServer.now(), greaterThan(0));
    await Future.wait([host.close(), guest.close()]);
  });

  test('« Lecture » pendant que l\'autre ouvre encore la vidéo : on l\'attend', () async {
    final host = client();
    final guest = client();
    var w = nextOf(host, 'welcome');
    await host.connect(name: 'Boub', isHost: true);
    await w;
    w = nextOf(guest, 'welcome');
    await guest.connect(name: 'Léa');
    await w;

    final loaded = stateWhere(host, (s) => s.media != null);
    host.send({'type': 'load', 'media': MediaInfo(title: 'X', url: 'https://e.x/x.mkv').toJson(), 'autoplay': false});
    final v = (await loaded).version;
    host.send({'type': 'ready', 'version': v});

    final waits = stateWhere(host, (s) => !s.playing && s.waitingFor == 'Léa');
    host.send({'type': 'play', 'position': 5.0});
    await waits;
    final go = stateWhere(host, (s) => s.playing);
    guest.send({'type': 'ready', 'version': v});
    expect((await go).position, 5.0);
    await Future.wait([host.close(), guest.close()]);
  });

  test('clé TorBox : l\'invitée ne reçoit jamais le lien qui la contient', () async {
    await server.stop();
    const key = '0f1e2d3c-4b5a-6978-8796-a5b4c3d2e1f0';
    const resolve =
        'https://torrentio.strem.fun/resolve/torbox/$key/aabbccddeeff00112233445566778899aabbccdd/null/0/Film.mkv';
    var finalUrl = 'https://cdn.torbox.example/dl/abc/Film.mkv?token=dl123';
    server = SyncServer(
      // Seul « Boub » est l'hôte : l'invitée se connecte aussi en local ici.
      isHostAddress: (_) => _hostNext,
      resolveLink: (url, headers) async {
        expect(url, resolve);
        return finalUrl;
      },
    );
    await server.start(port: 0);
    final host = client();
    final guest = client();
    _hostNext = true;
    var w = nextOf(host, 'welcome');
    await host.connect(name: 'Boub', isHost: true);
    await w;
    _hostNext = false;
    w = nextOf(guest, 'welcome');
    await guest.connect(name: 'Léa');
    await w;
    final seen = <String>[];
    guest.messages.listen((m) => seen.add(m.toString()));

    // L'hôte lance la source : l'invitée reçoit le lien final, sans la clé.
    var gs = stateWhere(guest, (s) => s.media != null);
    var hs = stateWhere(host, (s) => s.media != null);
    host.send({'type': 'load', 'media': MediaInfo(title: 'Film', url: resolve).toJson(), 'autoplay': false});
    final gm = (await gs).media!;
    expect(gm.url, finalUrl);
    // Chacun reconnaît la source d'origine dans SA liste des sources (pour ne
    // pas la reprendre si elle lâche) : le lien de l'addon chez l'hôte, la
    // référence chez l'invitée.
    expect((await hs).media!.sourceKey, resolve);
    expect(gm.sourceKey, server.links.hide(resolve, null));

    // Lien final impossible à obtenir sans clé : l'invitée passe par le relais.
    finalUrl = resolve;
    gs = stateWhere(guest, (s) => s.version == 2);
    hs = stateWhere(host, (s) => s.version == 2);
    host.send({'type': 'load', 'media': MediaInfo(title: 'Film', url: resolve).toJson(), 'autoplay': false});
    expect((await gs).media!.url, LinkSecrets.relayOnly);
    expect((await hs).media!.url, resolve, reason: 'l\'hôte garde le vrai lien');

    // Ses sources passent par l'hôte : références opaques à la place des liens.
    final ref = server.links.hide(resolve, null);
    expect(ref, isNot(contains(key)));
    finalUrl = 'https://cdn.torbox.example/dl/xyz/Film.mkv';
    gs = stateWhere(guest, (s) => s.version == 3);
    guest.send({'type': 'load', 'media': MediaInfo(title: 'Film', url: ref).toJson(), 'autoplay': false});
    expect((await gs).media!.url, finalUrl);

    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(seen.where((m) => m.contains(key)), isEmpty);
    await Future.wait([host.close(), guest.close()]);
  });

  test('nom de fichier avec un « % » et des accents : la vidéo se lance chez les deux', () async {
    await server.stop();
    const key = '0f1e2d3c-4b5a-6978-8796-a5b4c3d2e1f0';
    const resolve =
        'https://torrentio.strem.fun/resolve/torbox/$key/aabbccddeeff00112233445566778899aabbccdd/null/0/'
        'Am%C3%A9lie%20100%25.mkv';
    server = SyncServer(resolveLink: (url, headers) async => 'https://cdn.example/dl/Am%C3%A9lie%20100%.mkv');
    await server.start(port: 0);
    final host = client();
    final guest = client();
    var w = nextOf(host, 'welcome');
    await host.connect(name: 'Boub', isHost: true);
    await w;
    w = nextOf(guest, 'welcome');
    await guest.connect(name: 'Léa');
    await w;
    final gs = stateWhere(guest, (s) => s.media != null);
    host.send({'type': 'load', 'media': MediaInfo(title: 'Amélie', url: resolve).toJson(), 'autoplay': false});
    expect((await gs).media!.url, 'https://cdn.example/dl/Am%C3%A9lie%20100%.mkv');
    await Future.wait([host.close(), guest.close()]);
  });

  test('erreur pendant le lancement : l\'appareil qui l\'a demandé est prévenu', () async {
    await server.stop();
    server = SyncServer(game: _BrokenGame());
    await server.start(port: 0);
    final host = client();
    final w = nextOf(host, 'welcome');
    await host.connect(name: 'Boub', isHost: true);
    await w;
    final told = host.messages.firstWhere(
      (m) => m['type'] == 'chat' && '${(m['message'] as Map)['text']}'.startsWith('Impossible de lancer cette vidéo'),
    );
    host.send({
      'type': 'load',
      'media': MediaInfo(title: 'Film', url: 'https://cdn.example/Film.mkv', videoId: 'tt1:1:1').toJson(),
      'autoplay': false,
    });
    await told.timeout(const Duration(seconds: 5));
    await host.close();
  });

  test('épisode suivant retenu pendant qu\'on note, relâché si elle part', () async {
    final host = client();
    final guest = client();
    var w = nextOf(host, 'welcome');
    await host.connect(name: 'Boub', isHost: true);
    await w;
    w = nextOf(guest, 'welcome');
    await guest.connect(name: 'Léa');
    await w;
    var held = nextOf(host, 'nextHold');
    guest.send({'type': 'nextHold', 'videoId': 'tt1:1:1', 'hold': true});
    var m = await held;
    expect((m['by'], m['hold'], m['videoId']), ('Léa', true, 'tt1:1:1'));
    held = nextOf(host, 'nextHold');
    await guest.close();
    m = await held;
    expect((m['by'], m['hold']), ('Léa', false));
    await host.close();
  });

  test('fin de l\'attente : le film ne repart jamais si tout le monde charge encore', () async {
    await server.stop();
    server = SyncServer(
      waitLimit: const Duration(milliseconds: 200),
      startWaitLimit: const Duration(milliseconds: 200),
      recheck: const Duration(milliseconds: 100),
    );
    await server.start(port: 0);
    final host = client();
    final guest = client();
    var w = nextOf(host, 'welcome');
    await host.connect(name: 'Boub', isHost: true);
    await w;
    w = nextOf(guest, 'welcome');
    await guest.connect(name: 'Léa');
    await w;

    final waiting = stateWhere(host, (s) => s.waitingFor != null);
    host.send({'type': 'load', 'media': MediaInfo(title: 'X', url: 'https://e.x/x.mkv').toJson()});
    final v = (await waiting).version;
    // Les deux ouvrent encore la vidéo, bien après la fin de l'attente : rien ne part.
    await Future<void>.delayed(const Duration(milliseconds: 600));
    expect(server.state.playing, isFalse);
    expect(server.state.position, 0);

    // L'hôte est prêt : à la fin de l'attente suivante, on repart sans celle qui charge.
    final go = stateWhere(host, (s) => s.playing);
    host.send({'type': 'ready', 'version': v});
    await go;
    await Future.wait([host.close(), guest.close()]);
  });

  test('coupure pendant le départ : on démarre sans celle qui est partie', () async {
    final host = client();
    final guest = client();
    var w = nextOf(host, 'welcome');
    await host.connect(name: 'Boub', isHost: true);
    await w;
    w = nextOf(guest, 'welcome');
    await guest.connect(name: 'Léa');
    await w;

    final waiting = stateWhere(host, (s) => s.waitingFor == 'Léa');
    host.send({'type': 'load', 'media': MediaInfo(title: 'X', url: 'https://e.x/x.mkv').toJson()});
    final v = (await waiting).version;
    host.send({'type': 'ready', 'version': v});
    final started = stateWhere(host, (s) => s.playing);
    await guest.close();
    expect((await started).waitingFor, isNull);
    await host.close();
  });

  test('reconnexion : elle retrouve la vidéo en cours, au bon endroit, et le salon l\'attend', () async {
    final host = client();
    var guest = client();
    var w = nextOf(host, 'welcome');
    await host.connect(name: 'Boub', isHost: true);
    await w;
    w = nextOf(guest, 'welcome');
    await guest.connect(name: 'Léa');
    await w;

    final loaded = stateWhere(host, (s) => s.media != null);
    host.send({'type': 'load', 'media': MediaInfo(title: 'X', url: 'https://e.x/x.mkv').toJson(), 'autoplay': false});
    final v = (await loaded).version;
    for (final c in [host, guest]) {
      c.send({'type': 'ready', 'version': v});
    }
    final playing = stateWhere(host, (s) => s.playing);
    host.send({'type': 'play', 'position': 50.0});
    await playing;

    // Wi-Fi qui saute chez elle : la lecture continue chez l'hôte.
    await guest.close();
    await Future<void>.delayed(const Duration(milliseconds: 800));
    expect(server.state.playing, isTrue);

    // Elle revient : même vidéo (même version, rien à recharger), position qui a avancé.
    guest = client();
    w = nextOf(guest, 'welcome');
    await guest.connect(name: 'Léa');
    final back = PlaybackState.fromJson((await w)['state']);
    expect(back.version, v);
    expect(back.playing, isTrue);
    expect(back.positionAt(SyncServer.now()), greaterThan(50.0));

    // Le temps de rouvrir la vidéo, elle charge : le salon l'attend, puis repart.
    final paused = stateWhere(host, (s) => !s.playing && s.waitingFor == 'Léa');
    guest.send({'type': 'status', 'buffering': true});
    await paused;
    final resumed = stateWhere(host, (s) => s.playing);
    guest.send({'type': 'ready', 'version': v});
    guest.send({'type': 'status', 'buffering': false});
    await resumed;
    await Future.wait([host.close(), guest.close()]);
  });

  test('estimation du décalage d\'horloge', () async {
    final c = client();
    await c.connect(name: 'A');
    await Future<void>.delayed(const Duration(milliseconds: 900));
    // Même machine : le décalage doit être quasi nul.
    expect(c.clockOffsetMs.abs(), lessThan(50));
    await c.close();
  });

  test('relais du flux avec Range (option de secours)', () async {
    final bytes = List<int>.generate(1000, (i) => i % 256);
    final upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    upstream.listen((req) async {
      final range = req.headers.value(HttpHeaders.rangeHeader);
      req.response.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
      req.response.headers.contentType = ContentType('video', 'x-matroska');
      if (range != null) {
        final m = RegExp(r'bytes=(\d+)-(\d+)').firstMatch(range)!;
        final a = int.parse(m.group(1)!), b = int.parse(m.group(2)!);
        req.response.statusCode = HttpStatus.partialContent;
        req.response.headers.set(HttpHeaders.contentRangeHeader, 'bytes $a-$b/${bytes.length}');
        req.response.add(bytes.sublist(a, b + 1));
      } else {
        req.response.add(bytes);
      }
      await req.response.close();
    });

    final c = client();
    final w = nextOf(c, 'welcome');
    await c.connect(name: 'Boub', isHost: true);
    await w;
    final s = nextOf(c, 'state');
    c.send({'type': 'load', 'media': MediaInfo(title: 'X', url: 'http://127.0.0.1:${upstream.port}/x.mkv').toJson()});
    await s;

    final http = HttpClient();
    // Sans code : refusé.
    var req = await http.getUrl(Uri.parse('http://127.0.0.1:${server.port}/stream'));
    var res = await req.close();
    expect(res.statusCode, HttpStatus.forbidden);
    await res.drain<void>();

    req = await http.getUrl(c.relayUri);
    req.headers.set(HttpHeaders.rangeHeader, 'bytes=100-199');
    res = await req.close();
    expect(res.statusCode, HttpStatus.partialContent);
    expect(res.headers.value(HttpHeaders.contentRangeHeader), 'bytes 100-199/1000');
    final body = await res.fold<List<int>>([], (a, b) => a..addAll(b));
    expect(body, bytes.sublist(100, 200));

    http.close(force: true);
    await c.close();
    await upstream.close(force: true);
  });

  test('relais : source injoignable = erreur 502, pas une vidéo vide « réussie »', () async {
    final dead = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final deadPort = dead.port;
    await dead.close(force: true);

    final c = client();
    final w = nextOf(c, 'welcome');
    await c.connect(name: 'Boub', isHost: true);
    await w;
    final s = nextOf(c, 'state');
    c.send({'type': 'load', 'media': MediaInfo(title: 'X', url: 'http://127.0.0.1:$deadPort/x.mkv').toJson()});
    await s;

    final http = HttpClient();
    final res = await (await http.getUrl(c.relayUri)).close();
    expect(res.statusCode, HttpStatus.badGateway);
    await res.drain<void>();
    http.close(force: true);
    await c.close();
  });

  test('normalisation des URLs d\'addon', () {
    expect(AddonService.normalize('stremio://stremio.torbox.app/abc/manifest.json'), 'https://stremio.torbox.app/abc');
    expect(AddonService.normalize(' https://x.y/conf/manifest.json '), 'https://x.y/conf');
    expect(AddonService.normalize('https://x.y/conf/'), 'https://x.y/conf');
    // Lien d'installation Stremio Web (URL encodée dans le fragment).
    expect(
      AddonService.normalize(
        'https://web.stremio.com/#/addons?addon='
        'https%3A%2F%2Ftorrentio.strem.fun%2Flanguage%3Dfrench%7Ctorbox%3Dabc%2Fmanifest.json',
      ),
      'https://torrentio.strem.fun/language=french|torbox=abc',
    );
    expect(
      AddonService.normalize('https%3A%2F%2Ftorrentio.strem.fun%2Fx%2Fmanifest.json'),
      'https://torrentio.strem.fun/x',
    );
    expect(AddonService.normalize('torrentio.strem.fun/x/manifest.json'), 'https://torrentio.strem.fun/x');
  });

  test('lecture des sources Stremio', () {
    final s = StreamSource.fromJson('TorBox', {
      'name': 'TorBox\n1080p',
      'description': 'Dune.2021.MULTi.1080p',
      'url': 'https://tb.example/dl/1',
      'behaviorHints': {
        'proxyHeaders': {
          'request': {'User-Agent': 'x'},
        },
      },
    })!;
    expect(s.playable, isTrue);
    expect(s.httpHeaders, {'User-Agent': 'x'});
    final t = StreamSource.fromJson('Torrentio', {'name': 'T', 'infoHash': 'abc'})!;
    expect(t.playable, isFalse);
  });
}
