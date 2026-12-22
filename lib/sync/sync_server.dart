import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import '../game/api.dart';
import '../game/config.dart';
import '../game/engine.dart';
import '../models.dart';
import '../services/addons.dart';
import '../services/meta_cache.dart';
import '../services/swipe_sources.dart';
import '../services/tmdb.dart';
import 'host_services.dart';
import 'protocol.dart';

/// Serveur de salon, lancé directement par l'app sur le PC de l'hôte.
///
/// - `GET /ws?code=XXXX` : WebSocket de synchronisation (JSON).
/// - `GET /stream?code=XXXX` : relais du média en cours (option de secours
///   quand le lien TorBox ne peut pas être lu depuis une autre IP).
/// - `GET /` : page de test (« le serveur répond »).
class SyncServer {
  SyncServer({
    String? code,
    this.tmdbKey,
    this.tmdbApi = Tmdb.api,
    this.game,
    this.simulatePartner = false,
    this.metaCache,
    this.hostServices,
  }) : code = code ?? generateCode() {
    final g = game;
    if (g != null) {
      _api = GameApi(
        g,
        swipeSources: StremioTmdbSources(
          addons: AddonService(),
          tmdb: Tmdb(key: tmdbKey ?? () => '', relay: () => null, apiBase: tmdbApi),
          cache: metaCache,
        ),
      );
      g.onChange = _scheduleGameViews;
      g.onEvent = (userId, event) {
        for (final c in _clients.where((c) => c.userId == userId)) {
          c.send({'type': 'gameEvent', 'event': event});
        }
      };
    }
  }

  /// Un appareil d'une autre version a été refusé : (son prénom, son protocole).
  void Function(String name, int protocol)? onVersionMismatch;

  /// Fiches TMDB du swipe gardées sur disque (`choupiflix-meta.json`).
  final MetaCache? metaCache;

  /// Sources, sauvegardes et journaux pour l'autre appareil.
  final HostServices? hostServices;

  /// Jeu (notes, points, paris…). Les données vivent ici, sur le PC de l'hôte.
  final GameEngine? game;
  GameApi? _api;
  bool _viewsScheduled = false;
  Timer? _gameTimer;

  /// Mode test : le partenaire est considéré comme présent (on peut tester
  /// « vu ensemble », les notes et les paris seul·e sur un appareil).
  final bool simulatePartner;

  /// Joueurs distincts connectés (pour « vu ensemble »).
  int get connectedPlayers {
    final n = _clients.where((c) => c.name != null && c.userId != null).map((c) => c.userId).toSet().length;
    return simulatePartner && n > 0 ? 2 : n;
  }

  void _scheduleGameViews() {
    if (_viewsScheduled) return;
    _viewsScheduled = true;
    scheduleMicrotask(() {
      _viewsScheduled = false;
      _sendGameViews();
    });
  }

  void _sendGameViews() {
    final g = game;
    if (g == null) return;
    for (final c in _clients) {
      final u = c.userId;
      if (c.name == null || u == null) continue;
      if (!g.data.players.containsKey(u)) {
        // Profil fusionné dans un autre : l'appareil doit dire à qui il est.
        c.userId = null;
        _askIdentity(c, g);
        continue;
      }
      c.send({'type': 'gameView', 'view': g.view(u)});
    }
  }

  void _askIdentity(_Client c, GameEngine g) => c.send({
    'type': 'gameIdentity',
    'players': [
      for (final p in g.data.players.values) {'id': p.id, 'name': p.name},
    ],
  });

  Future<void> _onGame(_Client c, Map msg) async {
    final req = msg['req'];
    final api = _api;
    final u = c.userId;
    try {
      final data = msg['data'] is Map ? msg['data'] as Map : const {};
      final action = (msg['action'] as String?) ?? '';
      final host = hostServices;
      final Object? result;
      if (HostServices.handles(action)) {
        if (host == null || u == null) throw GameError('Service indisponible sur ce salon.');
        result = await host.handle(u, c.name ?? '?', action, data);
      } else {
        if (api == null || u == null) throw GameError('Jeu indisponible sur ce salon.');
        result = await api.handle(u, action, data, together: connectedPlayers >= 2);
      }
      c.send({'type': 'gameReply', 'req': req, 'ok': true, 'result': ?result});
    } on GameError catch (e) {
      c.send({'type': 'gameReply', 'req': req, 'ok': false, 'error': e.message});
    } catch (e) {
      c.send({'type': 'gameReply', 'req': req, 'ok': false, 'error': 'Erreur : $e'});
    }
  }

  final String code;

  /// Clé TMDB de l'hôte : le serveur relaie les demandes X-Ray de l'invité·e
  /// (qui n'a pas besoin de clé). La clé n'est jamais envoyée à l'invité·e.
  final String Function()? tmdbKey;
  final String tmdbApi;
  static final _tmdbPath = RegExp(r'^(find|movie|tv|person)/[A-Za-z0-9/_-]+$');
  HttpServer? _http;
  final _clients = <_Client>[];
  final _chat = <ChatMessage>[];
  PlaybackState _state = PlaybackState();
  int _nextId = 1;
  HttpClient? _relayClient;

  /// Vrai quand le serveur a mis la lecture en pause parce que quelqu'un charge.
  bool _autoPaused = false;
  Timer? _waitTimer;

  /// Durée maximale d'attente d'une personne qui charge, avant de reprendre sans elle.
  static const maxWait = Duration(seconds: 20);

  /// Petit délai avant la reprise, pour que l'ordre arrive partout avant de démarrer.
  static const resumeLeadMs = 400;

  int? get port => _http?.port;
  bool get running => _http != null;
  PlaybackState get state => _state;
  int get memberCount => _clients.where((c) => c.name != null).length;

  static String generateCode() {
    const chars = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
    final r = Random.secure();
    return List.generate(6, (_) => chars[r.nextInt(chars.length)]).join();
  }

  static int now() => DateTime.now().millisecondsSinceEpoch;

  /// [loopbackOnly] : joignable seulement depuis cet appareil (mode test).
  Future<void> start({int port = 8642, bool loopbackOnly = false}) async {
    if (_http != null) return;
    _http = await HttpServer.bind(
      loopbackOnly ? InternetAddress.loopbackIPv4 : InternetAddress.anyIPv4,
      port,
      shared: !loopbackOnly,
    );
    _http!.listen(_handle, onError: (_) {});
    _gameTimer = Timer.periodic(GameConfig.togetherTick, (_) {
      final g = game;
      if (g == null) return;
      // Heures ensemble : lecture en cours avec les deux connectés.
      final m = _state.media;
      if (m != null && _state.playing && !_autoPaused && connectedPlayers >= 2) {
        g.recordTogether(
          GameConfig.togetherTick.inSeconds,
          metaId: m.metaId ?? m.videoId ?? m.url,
          videoId: m.videoId ?? m.url,
          title: m.title,
        );
      }
    });
  }

  Future<void> stop() async {
    _waitTimer?.cancel();
    _gameTimer?.cancel();
    // Tous en même temps, et sans attendre un appareil qui ne répond plus :
    // fermer le salon (avant une mise à jour…) ne doit jamais rester bloqué.
    final closing = [for (final c in _clients) c.socket.close(WebSocketStatus.goingAway, 'Salon fermé')];
    _clients.clear();
    try {
      await Future.wait(closing).timeout(const Duration(seconds: 2));
    } catch (_) {}
    _relayClient?.close(force: true);
    _relayClient = null;
    await _http?.close(force: true);
    _http = null;
  }

  Future<void> _handle(HttpRequest req) async {
    final path = req.uri.path;
    final codeOk = req.uri.queryParameters['code']?.toUpperCase() == code;
    try {
      if (path == '/ws') {
        if (!codeOk) return await _deny(req);
        if (!WebSocketTransformer.isUpgradeRequest(req)) {
          req.response.statusCode = HttpStatus.badRequest;
          return await req.response.close();
        }
        final socket = await WebSocketTransformer.upgrade(req);
        socket.pingInterval = const Duration(seconds: 10);
        _attach(socket);
      } else if (path == '/stream') {
        if (!codeOk) return await _deny(req);
        await _relay(req);
      } else if (path.startsWith('/tmdb/')) {
        if (!codeOk) return await _deny(req);
        await _tmdb(req, path.substring('/tmdb/'.length));
      } else {
        req.response
          ..headers.contentType = ContentType.text
          ..write('Choupiflix : le serveur fonctionne.');
        await req.response.close();
      }
    } catch (_) {
      try {
        await req.response.close();
      } catch (_) {}
    }
  }

  Future<void> _deny(HttpRequest req) async {
    req.response.statusCode = HttpStatus.forbidden;
    req.response.write('Code de salon invalide');
    await req.response.close();
  }

  // ------------------------------------------------------------- WebSocket

  void _attach(WebSocket socket) {
    final client = _Client(id: '${_nextId++}', socket: socket);
    _clients.add(client);
    socket.listen(
      (data) {
        if (data is! String) return;
        try {
          final msg = jsonDecode(data);
          if (msg is Map) _onMessage(client, msg);
        } catch (_) {}
      },
      onDone: () => _detach(client),
      onError: (_) => _detach(client),
      cancelOnError: true,
    );
  }

  void _detach(_Client client) {
    if (!_clients.remove(client)) return;
    if (client.name != null) {
      _system('${client.name} est parti·e');
      _broadcastMembers();
      _maybeResume();
    }
  }

  // ------------------------------------------------- Attente automatique

  /// Quelqu'un charge pendant la lecture : tout le monde se met en pause
  /// au même endroit, pour ne pas creuser l'écart.
  void _waitFor(_Client c) {
    if (!_state.playing || _state.media == null) return;
    final t = now();
    _autoPaused = true;
    _state = PlaybackState(
      media: _state.media,
      playing: false,
      position: _state.positionAt(t),
      updatedAt: t,
      version: _state.version,
      by: _state.by,
      waitingFor: c.name,
    );
    _waitTimer?.cancel();
    _waitTimer = Timer(maxWait, () => _resume());
    _broadcastState();
  }

  void _maybeResume() {
    if (!_autoPaused) return;
    final stillLoading = _clients.where((c) => c.name != null && c.buffering).toList();
    if (stillLoading.isEmpty) {
      _resume();
    } else if (_state.waitingFor != stillLoading.first.name) {
      _state = PlaybackState(
        media: _state.media,
        playing: false,
        position: _state.position,
        updatedAt: _state.updatedAt,
        version: _state.version,
        by: _state.by,
        waitingFor: stillLoading.first.name,
      );
      _broadcastState();
    }
  }

  void _resume() {
    _waitTimer?.cancel();
    if (!_autoPaused) return;
    _autoPaused = false;
    _state = PlaybackState(
      media: _state.media,
      playing: true,
      position: _state.position,
      updatedAt: now() + resumeLeadMs,
      version: _state.version,
      by: _state.by,
    );
    _broadcastState();
  }

  void _cancelWait() {
    _autoPaused = false;
    _waitTimer?.cancel();
  }

  void _onMessage(_Client c, Map msg) {
    final type = msg['type'];
    if (type == 'ping') {
      c.send({'type': 'pong', 't0': msg['t0'], 'server': now()});
      return;
    }
    if (type == 'hello') {
      final name = (msg['name'] as String?)?.trim();
      // Les versions sans ce champ parlent le protocole 1.
      final protocol = (msg['protocol'] as num?)?.toInt() ?? 1;
      if (protocol != protocolVersion) {
        c.send({'type': 'updateRequired', 'protocol': protocolVersion});
        onVersionMismatch?.call(name == null || name.isEmpty ? 'L\'autre appareil' : name, protocol);
        unawaited(c.socket.close());
        return;
      }
      c.name = (name == null || name.isEmpty) ? 'Invité ${c.id}' : name;
      c.host = msg['host'] == true;
      final userId = (msg['userId'] as String?)?.trim();
      if (userId != null && userId.isNotEmpty) {
        final g = game;
        if (g == null || g.ensurePlayer(userId, c.name!) != null) {
          c.userId = userId;
        } else {
          // Vous êtes déjà deux : cet appareil (tablette…) doit dire à qui il est.
          _askIdentity(c, g);
        }
      }
      c.send({
        'type': 'welcome',
        'protocol': protocolVersion,
        'you': c.id,
        'server': now(),
        'state': _state.toJson(),
        'chat': _chat.map((m) => m.toJson()).toList(),
      });
      _system('${c.name} a rejoint le salon');
      _broadcastMembers();
      _scheduleGameViews();
      return;
    }
    if (type == 'game' && c.name != null) {
      unawaited(_onGame(c, msg));
      return;
    }
    if (c.name == null) return; // doit dire bonjour d'abord

    switch (type) {
      case 'load':
        final media = MediaInfo.fromJson(msg['media']);
        if (media == null) return;
        _cancelWait();
        _state = PlaybackState(
          media: media,
          playing: false,
          position: (msg['position'] as num?)?.toDouble() ?? 0,
          updatedAt: now(),
          version: _state.version + 1,
          by: c.name,
        );
        _system('${c.name} a lancé « ${media.title} »');
        // Lancer l'épisode suivant ferme les paris qui le concernent.
        if (media.videoId != null) game?.episodeLaunched(media.videoId!);
        _broadcastState();
      case 'play':
      case 'pause':
      case 'seek':
        if (_state.media == null) return;
        final pos = (msg['position'] as num?)?.toDouble() ?? _state.positionAt(now());
        // Une action manuelle (lecture/pause) remplace l'attente automatique ;
        // une avance rapide pendant l'attente la conserve.
        if (type != 'seek') _cancelWait();
        _state = PlaybackState(
          media: _state.media,
          playing: type == 'play' ? true : (type == 'pause' ? false : _state.playing),
          position: pos < 0 ? 0 : pos,
          // Démarrage programmé un peu plus tard, pour que tout le monde parte ensemble.
          updatedAt: now() + (type == 'play' ? resumeLeadMs : 0),
          version: _state.version,
          by: c.name,
          waitingFor: _autoPaused ? _state.waitingFor : null,
          // Avancer pendant une pause garde « mis en pause par … ».
          pausedBy: type == 'pause' ? c.name : (type == 'seek' && !_state.playing ? _state.pausedBy : null),
        );
        _broadcastState();
      case 'status':
        final buffering = msg['buffering'] == true;
        if (buffering != c.buffering) {
          c.buffering = buffering;
          _broadcastMembers();
          buffering ? _waitFor(c) : _maybeResume();
        }
      case 'chat':
        final text = (msg['text'] as String?)?.trim() ?? '';
        if (text.isEmpty) return;
        _addChat(ChatMessage(from: c.name!, text: text.length > 500 ? text.substring(0, 500) : text, at: now()));
      case 'reaction':
        final emoji = (msg['emoji'] as String?) ?? '';
        if (emoji.isEmpty || emoji.length > 8) return;
        _broadcast({'type': 'reaction', 'from': c.name, 'emoji': emoji});
    }
  }

  void _system(String text) => _addChat(ChatMessage(from: '', text: text, at: now(), system: true));

  void _addChat(ChatMessage m) {
    _chat.add(m);
    if (_chat.length > 100) _chat.removeAt(0);
    _broadcast({'type': 'chat', 'message': m.toJson()});
  }

  void _broadcastState() => _broadcast({'type': 'state', 'server': now(), 'state': _state.toJson()});

  void _broadcastMembers() => _broadcast({
    'type': 'members',
    'members': _clients
        .where((c) => c.name != null)
        .map((c) => Member(id: c.id, name: c.name!, buffering: c.buffering, host: c.host).toJson())
        .toList(),
  });

  void _broadcast(Map<String, dynamic> msg) {
    final data = jsonEncode(msg);
    for (final c in _clients) {
      if (c.name != null) c.sendRaw(data);
    }
  }

  // ------------------------------------------------------------ X-Ray

  Future<void> _tmdb(HttpRequest req, String sub) async {
    final key = tmdbKey?.call().trim() ?? '';
    // Seules les lectures utiles au X-Ray sont relayées.
    if (key.isEmpty || req.method != 'GET' || !_tmdbPath.hasMatch(sub)) {
      req.response.statusCode = HttpStatus.notFound;
      return req.response.close();
    }
    final query = {...req.uri.queryParameters}..remove('code');
    final (uri, headers) = Tmdb.authorize(Uri.parse('$tmdbApi/$sub').replace(queryParameters: query), key);
    final client = _relayClient ??= HttpClient()
      ..connectionTimeout = const Duration(seconds: 20)
      ..autoUncompress = false;
    final upstreamReq = await client.getUrl(uri);
    headers.forEach(upstreamReq.headers.set);
    final upstream = await upstreamReq.close();
    req.response.statusCode = upstream.statusCode;
    req.response.headers.contentType = ContentType.json;
    final enc = upstream.headers.value(HttpHeaders.contentEncodingHeader);
    if (enc != null) req.response.headers.set(HttpHeaders.contentEncodingHeader, enc);
    await req.response.addStream(upstream);
    await req.response.close();
  }

  // ----------------------------------------------------------------- Relay

  Future<void> _relay(HttpRequest req) async {
    final media = _state.media;
    if (media == null) {
      req.response.statusCode = HttpStatus.notFound;
      return req.response.close();
    }
    final client = _relayClient ??= HttpClient()
      ..connectionTimeout = const Duration(seconds: 20)
      ..autoUncompress = false;
    final upstreamReq = req.method == 'HEAD'
        ? await client.headUrl(Uri.parse(media.url))
        : await client.getUrl(Uri.parse(media.url));
    upstreamReq.followRedirects = true;
    media.httpHeaders?.forEach(upstreamReq.headers.set);
    final range = req.headers.value(HttpHeaders.rangeHeader);
    if (range != null) upstreamReq.headers.set(HttpHeaders.rangeHeader, range);
    final upstream = await upstreamReq.close();

    final res = req.response;
    res.statusCode = upstream.statusCode;
    for (final h in const [
      HttpHeaders.contentTypeHeader,
      HttpHeaders.contentLengthHeader,
      HttpHeaders.contentRangeHeader,
      HttpHeaders.acceptRangesHeader,
    ]) {
      final v = upstream.headers.value(h);
      if (v != null) res.headers.set(h, v);
    }
    res.contentLength = upstream.contentLength;
    res.bufferOutput = false;
    try {
      await res.addStream(upstream);
    } catch (_) {
      // Le lecteur a coupé la connexion (avance rapide, fermeture) : normal.
    }
    await res.close();
  }
}

class _Client {
  _Client({required this.id, required this.socket});
  final String id;
  final WebSocket socket;

  /// Identifiant stable de l'appareil (pour le jeu : points, notes…).
  String? userId;
  String? name;
  bool host = false;
  bool buffering = false;

  void send(Map<String, dynamic> msg) => sendRaw(jsonEncode(msg));

  void sendRaw(String data) {
    if (socket.readyState == WebSocket.open) socket.add(data);
  }
}
