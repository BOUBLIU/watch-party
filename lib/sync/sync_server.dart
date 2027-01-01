import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import '../game/api.dart';
import '../game/config.dart';
import '../game/engine.dart';
import '../models.dart';
import '../services/addons.dart';
import '../services/diag.dart';
import '../services/meta_cache.dart';
import '../services/swipe_sources.dart';
import '../services/tmdb.dart';
import 'host_services.dart';
import 'network_policy.dart';
import 'protocol.dart';
import '../services/room_code.dart';
import '../services/secret_links.dart';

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
    bool Function(InternetAddress address)? isHostAddress,
    bool Function()? allowLocalNetwork,
    bool Function(InternetAddress address)? isAllowedAddress,
    Future<List<InternetAddress>> Function(String host)? lookup,
    Future<String> Function(String url, Map<String, String>? headers)? resolveLink,
    this.waitLimit = maxWait,
    this.startWaitLimit = maxStartWait,
    this.recheck = recheckWait,
  }) : code = code ?? generateCode(),
       _isHostAddress = isHostAddress ?? ((a) => a.isLoopback),
       _lookup = lookup ?? InternetAddress.lookup,
       _isAllowedAddress =
           isAllowedAddress ?? ((a) => NetworkPolicy.allowed(a, localNetwork: allowLocalNetwork?.call() ?? false)),
       _resolveLink = resolveLink ?? ((url, headers) => LinkSecrets.follow(url, headers: headers)) {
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

  /// Appareil qui tourne sur ce PC (l'hôte lui-même) : le seul à recevoir
  /// les liens qui contiennent la clé TorBox.
  final bool Function(InternetAddress address) _isHostAddress;

  /// Réseau d'où l'on accepte les appareils (voir [NetworkPolicy]).
  final bool Function(InternetAddress address) _isAllowedAddress;

  final Future<List<InternetAddress>> Function(String host) _lookup;

  /// La vidéo en cours vient de l'hôte (ou de ses addons) : le relais peut la
  /// lire où qu'elle soit. Sinon, il ne suit que des adresses publiques.
  bool _relayTrusted = true;

  /// Adresses déjà refusées (notées une fois au journal, pas à chaque essai).
  final _refusedLogged = <String>{};

  /// Suit la redirection d'un lien de lecture (lien final, sans la clé).
  final Future<String> Function(String url, Map<String, String>? headers) _resolveLink;

  /// Liens des sources envoyées à l'autre appareil, cachés derrière une référence.
  final links = HiddenLinks();

  /// Lien réel du média en cours quand il ne peut pas être partagé (l'autre
  /// appareil passe alors par le relais). Jamais envoyé hors de ce PC.
  ({String url, Map<String, String>? headers})? _private;

  /// Source de la vidéo en cours telle que choisie dans la liste (lien de
  /// l'addon), avant d'être suivie jusqu'au lien final.
  ({String url, Map<String, String>? headers})? _origin;
  int _loadSeq = 0;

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
    final targets = <_Client>[];
    for (final c in _clients) {
      final u = c.userId;
      if (c.name == null || u == null) continue;
      if (!g.data.players.containsKey(u)) {
        // Profil fusionné dans un autre : l'appareil doit dire à qui il est.
        c.userId = null;
        _askIdentity(c, g);
        continue;
      }
      targets.add(c);
    }
    if (targets.isEmpty) return;
    // Une vue par joueur (partie commune calculée une fois), mise en texte une
    // fois même si le joueur a plusieurs appareils.
    final views = g.views(targets.map((c) => c.userId!));
    final encoded = <String, String>{};
    for (final c in targets) {
      c.sendRaw(encoded[c.userId!] ??= jsonEncode({'type': 'gameView', 'view': views[c.userId!]}));
    }
  }

  void _askIdentity(_Client c, GameEngine g) => c.send({
    'type': 'gameIdentity',
    'players': [
      for (final p in g.data.players.values) {'id': p.id, 'name': p.name},
    ],
  });

  Future<void> _onGame(_Client c, Map<dynamic, dynamic> msg) async {
    final req = msg['req'];
    final api = _api;
    final u = c.userId;
    try {
      final data = msg['data'] is Map ? msg['data'] as Map : const <dynamic, dynamic>{};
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
      c.send({
        'type': 'gameReply',
        'req': req,
        'ok': true,
        // Les liens des sources (avec la clé TorBox) restent sur ce PC.
        'result': ?(action == 'host.streams' && !c.local ? _hideStreams(result) : result),
      });
    } on GameError catch (e) {
      c.send({'type': 'gameReply', 'req': req, 'ok': false, 'error': e.message});
    } catch (e) {
      c.send({'type': 'gameReply', 'req': req, 'ok': false, 'error': 'Erreur : $e'});
    }
  }

  Object? _hideStreams(Object? result) {
    if (result is! Map || result['streams'] is! List) return result;
    return {
      ...result,
      'streams': [
        for (final s in result['streams'] as List)
          if (s is Map)
            if (s['url'] is String)
              {...Map.of(s)..remove('behaviorHints'), 'url': links.hide(s['url'] as String, _headersOf(s))}
            else
              s,
      ],
    };
  }

  static Map<String, String>? _headersOf(Map<dynamic, dynamic> s) {
    final hints = s['behaviorHints'];
    if (hints is! Map) return null;
    final proxy = hints['proxyHeaders'];
    if (proxy is! Map || proxy['request'] is! Map) return null;
    return (proxy['request'] as Map).map((k, v) => MapEntry(k.toString(), v.toString()));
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

  /// Au lancement d'une vidéo : attente maximale que tout le monde l'ait ouverte.
  static const maxStartWait = Duration(seconds: 45);

  /// Personne n'est prêt à la fin de l'attente : on revérifie à ce rythme.
  static const recheckWait = Duration(seconds: 5);

  /// Attentes de ce salon ([maxWait], [maxStartWait], [recheckWait] ; plus
  /// courtes dans les tests).
  final Duration waitLimit, startWaitLimit, recheck;

  /// Petit délai avant la reprise, pour que l'ordre arrive partout avant de démarrer.
  static const resumeLeadMs = 400;

  int? get port => _http?.port;
  bool get running => _http != null;
  PlaybackState get state => _state;
  int get memberCount => _clients.where((c) => c.name != null).length;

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
    } catch (_) {
      // Un appareil ne répond plus : le salon se ferme sans l'attendre.
    }
    _relayClient?.close(force: true);
    _relayClient = null;
    await _http?.close(force: true);
    _http = null;
  }

  Future<void> _handle(HttpRequest req) async {
    final path = req.uri.path;
    final remote = req.connectionInfo?.remoteAddress;
    if (remote != null && !_isAllowedAddress(remote)) return _denyNetwork(req, remote);
    final codeOk = req.uri.queryParameters['code']?.toUpperCase() == code;
    try {
      if (path == '/ws') {
        if (!codeOk) return await _deny(req);
        if (!WebSocketTransformer.isUpgradeRequest(req)) {
          req.response.statusCode = HttpStatus.badRequest;
          return await req.response.close();
        }
        final from = req.connectionInfo?.remoteAddress;
        final socket = await WebSocketTransformer.upgrade(req);
        socket.pingInterval = const Duration(seconds: 10);
        _attach(socket, local: from != null && _isHostAddress(from));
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
    } catch (e) {
      Diag.log('Salon : requête $path en erreur (${e.runtimeType})');
      try {
        req.response.statusCode = HttpStatus.internalServerError;
      } on StateError {
        // En-têtes déjà partis (vidéo en cours d'envoi) : on ne peut plus que fermer.
      }
      try {
        await req.response.close();
      } catch (_) {
        // Connexion déjà coupée par l'appareil : rien de plus à faire.
      }
    }
  }

  /// Appareil hors de Tailscale (et du réseau local s'il n'est pas autorisé) :
  /// refusé avant même de regarder le code.
  Future<void> _denyNetwork(HttpRequest req, InternetAddress from) async {
    if (_refusedLogged.add(from.address) && _refusedLogged.length <= 50) {
      Diag.log(
        'Salon : appareil refusé (${from.address}), il ne passe pas par Tailscale. '
        '${NetworkPolicy.isLocalNetwork(from) ? 'Réseau local : à autoriser dans Réglages → Avancé.' : ''}',
      );
    }
    req.response.statusCode = NetworkPolicy.refusedStatus;
    req.response.write('Connexion refusée : passe par Tailscale');
    try {
      await req.response.close();
    } catch (_) {
      // L'appareil a déjà coupé : rien à faire.
    }
  }

  Future<void> _deny(HttpRequest req) async {
    req.response.statusCode = HttpStatus.forbidden;
    req.response.write('Code de salon invalide');
    await req.response.close();
  }

  // ------------------------------------------------------------- WebSocket

  void _attach(WebSocket socket, {required bool local}) {
    final client = _Client(id: '${_nextId++}', socket: socket, local: local);
    _clients.add(client);
    socket.listen(
      (data) {
        if (data is! String) return;
        try {
          final msg = jsonDecode(data);
          if (msg is Map) _onMessage(client, msg);
        } catch (e, st) {
          // Message illisible ou erreur en le traitant : le salon continue. Seul le type est noté (jamais le contenu).
          Diag.log('Salon : message ignoré (${e.runtimeType}) ${st.toString().split("\n").first}');
        }
      },
      onDone: () => _detach(client),
      onError: (_) => _detach(client),
      cancelOnError: true,
    );
  }

  void _detach(_Client client) {
    if (!_clients.remove(client)) return;
    if (client.name != null) {
      final held = client.nextHold;
      if (held != null) _broadcast({'type': 'nextHold', 'videoId': held, 'hold': false, 'by': client.name});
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
    _armWait(waitLimit);
    _broadcastState();
  }

  void _maybeResume() {
    if (!_autoPaused) return;
    final stillLoading = _loading();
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

  /// Appareils qui chargent encore (vidéo pas encore ouverte, ou en chargement).
  /// L'autre appareil d'abord : c'est son nom qu'on affiche.
  List<_Client> _loading() => [
    for (final c in [..._clients.where((c) => !c.host), ..._clients.where((c) => c.host)])
      if (c.name != null && (c.buffering || (_state.media != null && c.readyVersion != _state.version))) c,
  ];

  /// La lecture démarre quand tout le monde est prêt (ou au bout de [wait]).
  void _startWhenReady(double position, String? by, Duration wait) {
    final waiting = _loading();
    if (waiting.isEmpty) {
      _autoPaused = true;
      _state = PlaybackState(
        media: _state.media,
        playing: false,
        position: position,
        updatedAt: now(),
        version: _state.version,
        by: by,
      );
      _resume();
      return;
    }
    _autoPaused = true;
    _state = PlaybackState(
      media: _state.media,
      playing: false,
      position: position,
      updatedAt: now(),
      version: _state.version,
      by: by,
      waitingFor: waiting.first.name,
    );
    _armWait(wait);
    _broadcastState();
  }

  void _armWait(Duration wait) {
    _waitTimer?.cancel();
    _waitTimer = Timer(wait, _waitExpired);
  }

  /// Fin de l'attente : on repart sans ceux qui chargent encore… sauf si
  /// personne n'est prêt (le film n'avance jamais sans personne devant) : on
  /// revérifie alors toutes les [recheckWait], et on repart dès que quelqu'un est prêt.
  void _waitExpired() {
    if (!_autoPaused) return;
    final named = _clients.where((c) => c.name != null).length;
    if (named > 0 && _loading().length >= named) {
      _waitTimer = Timer(recheck, _waitExpired);
      return;
    }
    _resume();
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

  void _onMessage(_Client c, Map<dynamic, dynamic> msg) {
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
        'state': _stateFor(c),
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
        unawaited(_safeLoad(c, msg));
      case 'play':
      case 'pause':
      case 'seek':
        if (_state.media == null) return;
        final pos = (msg['position'] as num?)?.toDouble() ?? _state.positionAt(now());
        // Une action manuelle (lecture/pause) remplace l'attente automatique ;
        // une avance rapide pendant l'attente la conserve.
        if (type != 'seek') _cancelWait();
        // Lecture demandée alors que quelqu'un ouvre encore la vidéo : on
        // l'attend, puis tout le monde démarre ensemble.
        if (type == 'play' && _loading().isNotEmpty) {
          _startWhenReady(pos < 0 ? 0 : pos, c.name, waitLimit);
          return;
        }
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
      case 'ready':
        // La vidéo de cette version est ouverte chez cet appareil.
        final v = (msg['version'] as num?)?.toInt();
        if (v == null || v == c.readyVersion) return;
        c.readyVersion = v;
        _maybeResume();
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
      case 'nextCancel':
        // « Pas d'épisode suivant » : le compte à rebours s'arrête chez tout le monde.
        _broadcast({'type': 'nextCancel', 'videoId': msg['videoId'], 'by': c.name});
      case 'nextHold':
        // Quelqu'un note l'épisode : le compte à rebours attend chez tout le monde.
        final v = msg['videoId'];
        if (v is! String) return;
        final hold = msg['hold'] == true;
        c.nextHold = hold ? v : null;
        _broadcast({'type': 'nextHold', 'videoId': v, 'hold': hold, 'by': c.name});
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

  /// L'état tel que [c] le reçoit : le lien réel seulement pour ce PC.
  Map<String, dynamic> _stateFor(_Client c) {
    final json = _state.toJson();
    final p = _private, m = _state.media, o = _origin;
    if (m == null) return json;
    // La source d'origine, sous la forme de la liste des sources de cet
    // appareil : lien de l'addon pour ce PC, référence pour les autres.
    final origin = o == null ? null : (c.local ? o.url : links.hide(o.url, o.headers));
    if (p != null && c.local) {
      json['media'] = m.withSource(p.url, p.headers, origin: origin).toJson();
    } else if (origin != null) {
      json['media'] = m.withSource(m.url, m.httpHeaders, origin: origin).toJson();
    }
    return json;
  }

  void _broadcastState() {
    final t = now();
    for (final c in _clients) {
      if (c.name != null) c.send({'type': 'state', 'server': t, 'state': _stateFor(c)});
    }
  }

  /// Lance [msg]['media'] pour tout le monde. Le lien est d'abord rendu
  /// partageable (sans clé TorBox), puis la lecture démarre dès que tout le
  /// monde a ouvert la vidéo (sauf `autoplay: false`).
  /// [_load] tourne sans être attendu : sans ce filet, une erreur y
  /// disparaissait et la vidéo ne se lançait simplement pas.
  Future<void> _safeLoad(_Client c, Map<dynamic, dynamic> msg) async {
    try {
      await _load(c, msg);
    } catch (e, st) {
      // Le lien n'est pas écrit : Diag masque les clés, mais le titre suffit.
      final title = msg['media'] is Map ? (msg['media'] as Map)['title'] : null;
      Diag.log('Salon : lancement de « $title » impossible (${e.runtimeType}) ${st.toString().split('\n').first}');
      if (_clients.contains(c)) {
        c.send({
          'type': 'chat',
          'message': ChatMessage(
            from: '',
            text: 'Impossible de lancer cette vidéo sur le PC de l\'hôte : choisis une autre source.',
            at: now(),
            system: true,
          ).toJson(),
        });
      }
    }
  }

  Future<void> _load(_Client c, Map<dynamic, dynamic> msg) async {
    final media = MediaInfo.fromJson(msg['media']);
    if (media == null) return;
    final seq = ++_loadSeq;
    final position = max(0.0, (msg['position'] as num?)?.toDouble() ?? 0);
    final autoplay = msg['autoplay'] != false;

    if (media.url.startsWith(MediaInfo.youtubeScheme)) {
      final id = media.youtubeId;
      if (id == null) {
        c.send({
          'type': 'chat',
          'message': ChatMessage(
            from: '',
            text: 'Cette vidéo YouTube n\'est pas valable : choisis-en une autre.',
            at: now(),
            system: true,
          ).toJson(),
        });
        return;
      }
      // Rien d'autre que l'identifiant et le titre n'est repris du message.
      return _share(c, MediaInfo.youtube(id, title: media.title), position, autoplay);
    }

    var url = media.url;
    var headers = media.httpHeaders;
    ({String url, Map<String, String>? headers})? private;
    // Lien donné par un autre appareil (pas une source des addons de l'hôte) :
    // le PC de l'hôte ne doit pas aller lire son propre réseau ou ses fichiers.
    final trusted = HiddenLinks.isRef(url) || (url == LinkSecrets.relayOnly ? _relayTrusted : c.local);
    if (!trusted) {
      if (!await NetworkPolicy.publicUrl(url, _lookup)) {
        Diag.log('Salon : lien refusé de ${c.name} (${Uri.tryParse(url)?.host ?? '?'}) : pas une adresse Internet');
        c.send({
          'type': 'chat',
          'message': ChatMessage(
            from: '',
            text:
                'Ce lien ne peut pas être lancé depuis cet appareil : il vise le réseau ou les fichiers du PC '
                'de l\'hôte. Choisis une source sur la fiche.',
            at: now(),
            system: true,
          ).toJson(),
        });
        return;
      }
      if (seq != _loadSeq) return; // relancé autre chose entre-temps
    }
    if (HiddenLinks.isRef(url)) {
      final real = links.reveal(url);
      if (real == null) {
        c.send({
          'type': 'chat',
          'message': ChatMessage(
            from: '',
            text: 'Cette source n\'est plus valable (salon redémarré) : choisis-la à nouveau sur la fiche.',
            at: now(),
            system: true,
          ).toJson(),
        });
        return;
      }
      url = real.url;
      headers = real.headers;
    } else if (url == LinkSecrets.relayOnly) {
      // Même vidéo relancée par l'autre appareil : on garde le lien réel.
      final p = _private;
      if (p == null || _state.media?.videoId != media.videoId) return;
      url = p.url;
      headers = p.headers;
    }
    final origin = (url: url, headers: headers);
    if (LinkSecrets.hasSecret(url, headers)) {
      String? finalUrl;
      try {
        finalUrl = await _resolveLink(url, headers);
      } catch (_) {
        // Lien final introuvable (addon lent, hors ligne…) : l'invitée passe
        // par le relais, qui garde le lien d'origine chez l'hôte.
      }
      if (seq != _loadSeq) return; // relancé autre chose entre-temps
      if (finalUrl != null && LinkSecrets.shareable(finalUrl, url, headers)) {
        url = finalUrl;
        headers = null;
      } else {
        private = (url: url, headers: headers);
        url = LinkSecrets.relayOnly;
        headers = null;
      }
    }
    _share(c, media.withSource(url, headers), position, autoplay, private: private, origin: origin, trusted: trusted);
  }

  /// [shared] devient la vidéo du salon, lancée par [c].
  void _share(
    _Client c,
    MediaInfo shared,
    double position,
    bool autoplay, {
    ({String url, Map<String, String>? headers})? private,
    ({String url, Map<String, String>? headers})? origin,
    bool trusted = false,
  }) {
    if (c.name == null || !_clients.contains(c)) return;
    _cancelWait();
    _private = private;
    _origin = origin;
    _relayTrusted = trusted;
    _state = PlaybackState(
      media: shared,
      playing: false,
      position: position,
      updatedAt: now(),
      version: _state.version + 1,
      by: c.name,
    );
    _system('${c.name} a lancé « ${shared.title} »');
    // Lancer l'épisode suivant ferme les paris qui le concernent.
    if (shared.videoId != null) game?.episodeLaunched(shared.videoId!);
    if (autoplay) {
      _startWhenReady(position, c.name, startWaitLimit);
    } else {
      _broadcastState();
    }
  }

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
    final p = _private;
    final url = p?.url ?? media.url;
    if (!url.startsWith('http')) {
      req.response.statusCode = HttpStatus.notFound;
      return req.response.close();
    }
    final trusted = _relayTrusted;
    HttpClientResponse upstream;
    try {
      var target = Uri.parse(url);
      // Lien d'un autre appareil : chaque redirection est vérifiée (une
      // adresse publique pourrait renvoyer vers la box).
      for (var hop = 0; ; hop++) {
        final upstreamReq = req.method == 'HEAD' ? await client.headUrl(target) : await client.getUrl(target);
        upstreamReq.followRedirects = trusted;
        (p != null ? p.headers : media.httpHeaders)?.forEach(upstreamReq.headers.set);
        final range = req.headers.value(HttpHeaders.rangeHeader);
        if (range != null) upstreamReq.headers.set(HttpHeaders.rangeHeader, range);
        upstream = await upstreamReq.close();
        final location = upstream.headers.value(HttpHeaders.locationHeader);
        if (trusted || !upstream.isRedirect || location == null) break;
        await upstream.drain<void>();
        target = target.resolve(location);
        if (hop >= 5 || !await NetworkPolicy.publicUrl(target.toString(), _lookup)) {
          Diag.log('Relais : redirection refusée (${target.host})');
          req.response.statusCode = HttpStatus.badGateway;
          return await req.response.close();
        }
      }
    } catch (e) {
      // Source injoignable : le lecteur doit le savoir (502), pas recevoir une
      // vidéo vide qui a l'air réussie. Seul le nom du site est noté.
      Diag.log('Relais : source injoignable (${Uri.tryParse(url)?.host ?? '?'}, ${e.runtimeType})');
      req.response.statusCode = HttpStatus.badGateway;
      return req.response.close();
    }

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
  _Client({required this.id, required this.socket, required this.local});
  final String id;
  final WebSocket socket;

  /// Connecté depuis ce PC (l'hôte) : reçoit les liens réels.
  final bool local;

  /// Version du média ouverte chez cet appareil (message `ready`).
  int? readyVersion;

  /// Identifiant stable de l'appareil (pour le jeu : points, notes…).
  String? userId;
  String? name;
  bool host = false;
  bool buffering = false;

  /// Vidéo dont cet appareil retient le compte à rebours de l'épisode suivant.
  String? nextHold;

  void send(Map<String, dynamic> msg) => sendRaw(jsonEncode(msg));

  void sendRaw(String data) {
    if (socket.readyState == WebSocket.open) socket.add(data);
  }
}
