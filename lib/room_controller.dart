import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:path_provider/path_provider.dart';

import 'models.dart';
import 'game/config.dart';
import 'game/engine.dart';
import 'game/model.dart' show EpisodeInfo;
import 'game/store.dart';
import 'services/addons.dart';
import 'services/diag.dart';
import 'services/library.dart';
import 'services/track_fallback.dart';
import 'services/meta_cache.dart';
import 'services/settings.dart';
import 'services/swipe_offline.dart';
import 'services/tmdb.dart';
import 'services/update.dart';
import 'sync/protocol.dart';
import 'sync/sync_client.dart';
import 'sync/host_services.dart';
import 'sync/sync_server.dart';

/// `searching` : invité qui attend que le PC de l'hôte soit en ligne (réessaie tout seul).
enum RoomStatus { idle, connecting, connected, lost, searching }

/// Les deux appareils n'ont pas la même version du salon : lequel doit se mettre à jour.
enum VersionGap { updateMine, updateOther }

/// Cœur de l'app : le lecteur, le salon (hôte ou invité) et la synchronisation.
class RoomController extends ChangeNotifier {
  RoomController(this.settings, this.library) {
    updates = UpdateService(settings)..beforeExit = prepareForUpdate;
    library.addListener(_syncMyList);
    library.addListener(_scheduleBackup);
    _subs.addAll([
      player.stream.buffering.listen(_onBuffering),
      player.stream.error.listen(_onPlayerError),
      player.stream.log.listen(_onMpvLog),
      player.stream.playing.listen((playing) {
        if (!playing) {
          _saveProgress();
          library.flush();
        }
        notifyListeners();
      }),
      player.stream.completed.listen((done) {
        if (done) _saveProgress();
      }),
    ]);
    unawaited(_tunePlayer());
    _syncTimer = Timer.periodic(const Duration(milliseconds: 500), (_) => _correctDrift());
    _progressTimer = Timer.periodic(const Duration(seconds: 10), (_) => _saveProgress());
    _endTimer = Timer.periodic(const Duration(seconds: 2), (_) => _checkEpisodeEnd());
    if (settings.testMode) library.useTestProfile(true);
  }

  final Settings settings;
  final Library library;

  /// Swipe possible sans être connecté·e : paquet gardé sur l'appareil et
  /// votes envoyés à la reconnexion.
  late final swipeOffline = SwipeOffline(read: settings.raw, write: settings.setRaw, user: () => userId);
  bool _swipeSynced = false;
  final addons = AddonService();
  Timer? _progressTimer;

  // ---------------------------------------------------------------- Jeu

  /// Moteur du jeu : n'existe que sur l'hôte (le serveur du salon).
  GameEngine? _engine;
  GameStore? _store;

  /// Dernière vue du jeu envoyée par le serveur (points, notes, paris…).
  final gameView = ValueNotifier<Map<String, dynamic>?>(null);
  final _gameEvents = StreamController<Map<String, dynamic>>.broadcast();

  /// Événements du jeu : fin d'épisode (noter, paris), notifications.
  Stream<Map<String, dynamic>> get gameEvents => _gameEvents.stream;
  final _replies = <int, Completer<Object?>>{};
  int _reqSeq = 0;
  Timer? _endTimer;
  String? _endReported;

  Future<GameEngine> _loadEngine() async {
    final dir = await getApplicationSupportDirectory();
    final store = GameStore(File('${dir.path}/choupiflix-jeu.json'));
    final engine = GameEngine(data: store.load());
    _store = store;
    return engine;
  }

  // ---------------------------------------------------------- Mode test

  /// Mode test : salon d'essai sur cet appareil, avec son propre fichier de
  /// jeu. Le vrai salon et les vraies données ne sont jamais utilisés.
  bool get testMode => settings.testMode;
  static const testMeId = 'test-moi';
  static const testPartnerId = 'test-partenaire';
  static const testPartnerName = 'Partenaire test';
  GameEngine? _testEngine;
  GameStore? _testStore;

  String get _baseName => settings.name.isEmpty ? (Platform.isAndroid ? 'Mobile' : 'PC') : settings.name;
  String get _testMeName => '$_baseName (test)';

  Future<void> setTestMode(bool on) async {
    if (on == testMode) return;
    await leave();
    settings.testMode = on;
    gameView.value = null;
    identityChoices = null;
    library.useTestProfile(on);
    notifyListeners();
    on ? await _startTest() : await autoConnect();
  }

  /// En mode test : jouer « moi » ou le partenaire simulé (pour accepter un
  /// pacte, miser contre soi-même, voir les notes de l'autre…).
  Future<void> setTestPartner(bool partner) async {
    if (settings.testAsPartner == partner) return;
    settings.testAsPartner = partner;
    gameView.value = null;
    notifyListeners();
    if (testMode && _server != null) await reconnect();
  }

  /// Repart de zéro : points, notes, paris, pactes de test effacés.
  Future<void> resetTestData() async {
    final wasOn = testMode && _server != null;
    if (wasOn) await leave();
    if (_testStore == null) {
      final dir = await getApplicationSupportDirectory();
      _testStore = GameStore(File('${dir.path}/choupiflix-jeu-test.json'));
    }
    _testStore!.delete();
    _testEngine = null;
    library.clearTestProfile();
    gameView.value = null;
    if (testMode) await _startTest();
  }

  Future<void> _startTest() async {
    await leave();
    _setStatus(RoomStatus.connecting);
    try {
      if (_testEngine == null) {
        final dir = await getApplicationSupportDirectory();
        final store = _testStore ?? GameStore(File('${dir.path}/choupiflix-jeu-test.json'));
        _testStore = store;
        _testEngine = GameEngine(data: store.load());
      }
      final engine = _testEngine!;
      // Le jeu se joue à deux : les deux joueurs de test existent toujours.
      engine.ensurePlayer(testMeId, _testMeName);
      engine.ensurePlayer(testPartnerId, testPartnerName);
      final server = SyncServer(
        code: 'TEST00',
        tmdbKey: () => settings.tmdbKey,
        game: engine,
        simulatePartner: true,
        metaCache: await _metaCacheFile(),
        hostServices: await _hostServices(),
      );
      _wireSaves(engine, _testStore!);
      await server.start(port: 0, loopbackOnly: true);
      _server = server;
      await _connect('127.0.0.1', server.port!, server.code, isHost: true);
    } catch (e) {
      await leave();
      error = 'Impossible de lancer le mode test : $e';
      notifyListeners();
    }
  }

  /// Après chaque changement : envoi aux apps (branché par le serveur) puis
  /// sauvegarde sur disque.
  void _wireSaves(GameEngine engine, GameStore store) {
    final send = engine.onChange;
    engine.onChange = () {
      send();
      store.scheduleSave(engine.data);
    };
    // Temps passé ensemble : sauvegardé au plus une fois par minute, sans
    // renvoyer toutes les données aux apps toutes les 15 s.
    engine.onQuietChange = () => store.scheduleSave(engine.data, delay: const Duration(minutes: 1));
  }

  /// Envoie une action au serveur du jeu, qui la vérifie et répond.
  /// Lève [GameError] avec le message du serveur si l'action est refusée.
  Future<Object?> game(String action, [Map<String, dynamic> data = const {}]) {
    final c = _client;
    if (c == null || !inRoom) return Future.error(GameError('Pas connecté au salon.'));
    final req = ++_reqSeq;
    final completer = Completer<Object?>();
    _replies[req] = completer;
    c.send({'type': 'game', 'action': action, 'data': data, 'req': req});
    return completer.future.timeout(
      const Duration(seconds: 20),
      onTimeout: () {
        _replies.remove(req);
        throw GameError('Le serveur ne répond pas.');
      },
    );
  }

  String get userId => testMode ? (settings.testAsPartner ? testPartnerId : testMeId) : settings.userId;

  /// Rempli quand le salon compte déjà deux joueurs et que cet appareil
  /// (une tablette…) n'en fait pas partie : il faut choisir qui l'utilise.
  List<({String id, String name})>? identityChoices;

  /// Cet appareil devient celui de [id] (mêmes points, notes, paris…).
  Future<void> chooseIdentity(String id) async {
    identityChoices = null;
    settings.userId = id;
    gameView.value = null;
    notifyListeners();
    await reconnect();
  }

  /// Ignore la question : cet appareil regarde sans participer au jeu.
  void skipIdentity() {
    identityChoices = null;
    notifyListeners();
  }

  /// Prénom de l'autre joueur (d'après la vue du jeu).
  String? get otherPlayerName {
    for (final p in (gameView.value?['players'] as List? ?? const [])) {
      if (p is Map && p['id'] != userId) return p['name'] as String?;
    }
    return null;
  }

  /// Vers la fin (90 %) d'un épisode ou d'un film : on l'enregistre comme vu
  /// (points, paris). Aucun écran ne s'ouvre : on note avec le bouton « Noter ».
  void _checkEpisodeEnd() {
    if (!nearEnd || _endReported == _endMark) return;
    unawaited(
      reportEnd().catchError((e) {
        Diag.log('Jeu : fin d\'épisode non enregistrée ($e)');
        return null;
      }),
    );
  }

  String? get _endMark {
    final m = current;
    final key = m?.videoId ?? m?.metaId;
    return key == null ? null : '$key#${remote.version}';
  }

  /// Épisode ou film en cours, au-delà de 90 % (bouton « Noter »).
  bool get nearEnd {
    final m = current;
    final d = player.state.duration;
    if (m == null || !inRoom || (m.videoId ?? m.metaId) == null || d == Duration.zero) return false;
    if (m.metaType != 'series' && m.metaType != 'movie') return false;
    return player.state.position.inMilliseconds / d.inMilliseconds >= GameConfig.episodeEndFraction;
  }

  /// Enregistre la fin de l'épisode / du film en cours et renvoie sa clé.
  Future<String?> reportEnd() async {
    final m = current;
    final key = m?.videoId ?? m?.metaId;
    if (m == null || key == null) return null;
    _endReported = _endMark;
    final series = m.metaType == 'series';
    await game('episodeEnd', {
      'episode': EpisodeInfo(
        key: key,
        metaId: m.metaId ?? key.split(':').first,
        seriesName: m.name ?? m.title,
        title: !series || m.episodeLabel == null ? (m.name ?? m.title) : '${m.name ?? ''} · ${m.episodeLabel}',
        season: series ? m.season : null,
        episode: series ? m.episode : null,
        nextKey: series ? m.nextVideoId : null,
        nextLabel: series ? m.nextLabel : null,
        isFinale: series && m.isFinale,
        isSeries: series,
        poster: m.poster,
      ).toJson(),
    });
    return key;
  }

  /// X-Ray : TMDB en direct avec notre clé, sinon via le PC de l'hôte.
  late final tmdb = Tmdb(key: () => settings.tmdbKey, relay: () => isHost ? null : _client?.tmdbRelay);

  /// Écart avec le salon : notifié à part, pour ne pas reconstruire tout
  /// l'écran deux fois par seconde.
  final driftNotifier = ValueNotifier<double>(0);
  late final Player player = Player(
    configuration: PlayerConfiguration(
      title: 'Choupiflix',
      // Grosse mémoire tampon sur PC (une 4K dépasse souvent 60 Mb/s).
      // Sur téléphone, raisonnable : trop de mémoire fait fermer l'app par Android.
      bufferSize: (Platform.isAndroid ? 96 : 256) * 1024 * 1024,
      logLevel: MPVLogLevel.warn,
    ),
  );

  /// Décodage vidéo : « auto-copy » (compatible) par défaut sur PC. Le mode
  /// direct (« auto ») plantait sur certaines cartes graphiques à l'ouverture
  /// d'une vidéo (« dxva2-egl: Failed to create EGL surface »).
  late final VideoController video = VideoController(
    player,
    configuration: VideoControllerConfiguration(
      hwdec: settings.hwdec.mpvValue,
      enableHardwareAcceleration: settings.hwdec != HwDecode.software,
    ),
  );

  /// Réglages libmpv pour une lecture fluide en streaming, surtout en 4K.
  Future<void> _tunePlayer() async {
    final native = player.platform;
    if (native is! NativePlayer) return;
    final props = <String, String>{
      // Lit loin à l'avance pour absorber les ralentissements réseau.
      'cache': 'yes',
      // Tout en mémoire : le cache sur disque échoue sous Windows (« Failed to create file cache »).
      'cache-on-disk': 'no',
      'demuxer-readahead-secs': Platform.isAndroid ? '60' : '180',
      'cache-secs': Platform.isAndroid ? '60' : '180',
      'demuxer-max-back-bytes': '${(Platform.isAndroid ? 16 : 64) * 1024 * 1024}',
      'network-timeout': '30',
      // Avances rapides précises à l'image près (nécessaire pour la synchro).
      'hr-seek': 'yes',
      // Profil « rapide » : mise à l'échelle simple, pas d'analyse HDR image par image.
      // Gain énorme en 4K (surtout HDR), différence de qualité imperceptible.
      'scale': 'bilinear',
      'dscale': 'bilinear',
      'cscale': 'bilinear',
      'dither': 'no',
      'correct-downscaling': 'no',
      'linear-downscaling': 'no',
      'sigmoid-upscaling': 'no',
      'deband': 'no',
      'hdr-compute-peak': 'no',
      'interpolation': 'no',
      'framedrop': 'vo',
    };
    for (final e in props.entries) {
      try {
        await native.setProperty(e.key, e.value);
      } catch (_) {}
    }
  }

  Timer? _bufferingDebounce;
  bool _reportedBuffering = false;

  /// Signale au salon qu'on charge (après 0,7 s, pour ignorer les micro-coupures),
  /// afin qu'il mette tout le monde en pause le temps de rattraper.
  void _onBuffering(bool buffering) {
    _bufferingDebounce?.cancel();
    if (buffering) {
      _bufferingDebounce = Timer(const Duration(milliseconds: 700), () {
        if (player.state.buffering && watching && current != null) _reportBuffering(true);
      });
    } else {
      _reportBuffering(false);
    }
  }

  void _reportBuffering(bool value) {
    if (_reportedBuffering == value) return;
    _reportedBuffering = value;
    _client?.send({'type': 'status', 'buffering': value});
  }

  final _subs = <StreamSubscription>[];
  Timer? _syncTimer;

  SyncServer? _server;
  SyncClient? _client;
  StreamSubscription? _msgSub;

  RoomStatus status = RoomStatus.idle;
  String? error;

  /// Mises à jour de l'app (vérification, téléchargement, installation).
  late final UpdateService updates;

  /// Versions incompatibles entre cet appareil et l'autre (bandeau « mise à jour »).
  VersionGap? versionGap;

  /// Prénom de l'autre appareil concerné (côté hôte).
  String? versionPeer;

  void _versionMismatch(int theirs, {String? peer}) {
    versionGap = theirs > protocolVersion ? VersionGap.updateMine : VersionGap.updateOther;
    versionPeer = peer;
    Diag.log('Salon : versions différentes (moi $protocolVersion, l\'autre $theirs)');
    if (_server == null) {
      // Inutile de réessayer en boucle : rien ne changera avant une mise à jour.
      _autoRetry = false;
      _retryTimer?.cancel();
      error = versionGap == VersionGap.updateMine
          ? 'Le PC de l\'hôte a une version plus récente : mets Choupiflix à jour pour rejoindre le salon.'
          : 'Le PC de l\'hôte a une version plus ancienne : il doit mettre Choupiflix à jour.';
    }
    notifyListeners();
  }

  String? _lastHost;
  int? _lastPort;
  String? _lastCode;

  /// État partagé du salon (dernière version reçue, ou mise à jour localement
  /// en attendant la confirmation du serveur).
  PlaybackState remote = PlaybackState();
  int _loadedVersion = -1;
  bool _opening = false;

  /// Média chargé dans le lecteur local.
  MediaInfo? current;
  bool usingRelay = false;

  /// Vrai tant que l'écran du lecteur est ouvert : on ne suit la
  /// synchronisation que lorsqu'on regarde.
  bool watching = false;

  List<Member> members = [];
  List<ChatMessage> chat = [];
  int unread = 0;
  int _chatViews = 0;
  bool get chatVisible => _chatViews > 0;
  set chatVisible(bool v) => _chatViews += v ? 1 : -1;

  /// Écart mesuré avec le salon, en secondes (positif = en avance).
  double drift = 0;

  final _reactions = StreamController<(String, String)>.broadcast();
  final _mediaLoaded = StreamController<MediaInfo>.broadcast();

  /// (nom, emoji) reçus des autres.
  Stream<(String, String)> get reactions => _reactions.stream;

  /// Émis quand un nouveau film est lancé dans le salon (pour ouvrir le lecteur).
  Stream<MediaInfo> get mediaLoaded => _mediaLoaded.stream;

  bool get isHost => _server != null;
  bool get inRoom => _client != null && status == RoomStatus.connected;
  String? get roomCode => _server?.code ?? _lastCode;
  int get port => _server?.port ?? _lastPort ?? settings.port;
  String get myName => testMode ? (settings.testAsPartner ? testPartnerName : _testMeName) : _baseName;

  // ------------------------------------------------------------- Salon

  /// Fiches TMDB du swipe (un seul cache, partagé avec le mode test : ce ne
  /// sont que des infos publiques sur les films).
  MetaCache? _metaCache;

  /// Services rendus à l'autre appareil (sources, sauvegardes, journaux).
  HostServices? hostServices;
  Future<HostServices> _hostServices() async =>
      hostServices ??= HostServices(dir: await getApplicationSupportDirectory(), addonUrls: () => settings.addons);

  /// Journaux de diagnostic reçus des autres appareils.
  Future<List<({String name, File file})>> receivedDiagnostics() async => (await _hostServices()).diagnostics();

  Future<MetaCache> _metaCacheFile() async {
    final dir = await getApplicationSupportDirectory();
    return _metaCache ??= MetaCache(File('${dir.path}/choupiflix-meta.json'));
  }

  /// Crée un salon sur cet appareil (le serveur tourne dans l'app).
  Future<void> host() async {
    if (testMode) return _startTest();
    await leave();
    _setStatus(RoomStatus.connecting);
    try {
      _engine ??= await _loadEngine();
      final engine = _engine!;
      final store = _store!;
      engine.onChange = () {};
      final server = SyncServer(
        code: settings.roomCode,
        tmdbKey: () => settings.tmdbKey,
        game: engine,
        metaCache: await _metaCacheFile(),
        hostServices: await _hostServices(),
      )..onVersionMismatch = (name, protocol) => _versionMismatch(protocol, peer: name);
      // Le serveur branche ses envois ; on ajoute la sauvegarde sur disque.
      _wireSaves(engine, store);
      await server.start(port: settings.port);
      _server = server;
      await _connect('127.0.0.1', server.port!, server.code, isHost: true);
    } on SocketException catch (e) {
      await leave();
      error =
          'Impossible d\'ouvrir le port ${settings.port} (${e.osError?.message ?? e.message}). '
          'Change de port dans les réglages.';
      notifyListeners();
    } catch (e) {
      await leave();
      error = 'Impossible de créer le salon : $e';
      notifyListeners();
    }
  }

  /// Rejoint le salon d'un autre appareil. [address] accepte `100.x.y.z`,
  /// `mon-pc.tailnet.ts.net`, ou `adresse:port`.
  Future<void> join(String address, String code, {bool retry = false}) async {
    if (testMode) return _startTest();
    _retryTimer?.cancel();
    await leave();
    _autoRetry = retry;
    var host = address.trim();
    var port = settings.port;
    host = host.replaceFirst(RegExp(r'^(https?|wss?)://'), '');
    host = host.split('/').first;
    final m = RegExp(r'^(.+):(\d+)$').firstMatch(host);
    if (m != null && !host.contains(']')) {
      host = m.group(1)!;
      port = int.parse(m.group(2)!);
    }
    if (host.isEmpty) {
      error = 'Indique l\'adresse du PC de l\'hôte.';
      notifyListeners();
      return;
    }
    settings.lastHost = address;
    settings.lastCode = code;
    _setStatus(retry ? RoomStatus.searching : RoomStatus.connecting);
    try {
      await _connect(host, port, code.trim().toUpperCase(), isHost: false);
      _autoRetry = false;
      badCode = false;
      return;
    } on WebSocketException catch (_) {
      // Mauvais code : inutile de réessayer en boucle.
      _autoRetry = false;
      badCode = true;
      _fail(
        'Le code du salon a changé. Demande une nouvelle invitation à l\'hôte '
        '(Regarder ensemble → Copier l\'invitation), puis appuie sur « Coller l\'invitation ».',
      );
      return;
    } on TimeoutException catch (_) {
      _fail('Le PC de l\'hôte ne répond pas. Vérifie qu\'il est allumé, avec Choupiflix et Tailscale ouverts.');
    } on SocketException catch (_) {
      _fail('Le PC de l\'hôte ne répond pas. Vérifie qu\'il est allumé, avec Choupiflix et Tailscale ouverts.');
    } catch (e) {
      _fail('Connexion impossible : $e');
    }
    if (_autoRetry) _scheduleRetry();
  }

  Timer? _retryTimer;
  bool _autoRetry = false;

  /// Le salon a refusé notre code (ancien code, ou code changé par l'hôte).
  bool badCode = false;

  /// Réessaie de rejoindre le salon toutes les 8 s, sans rien demander.
  void _scheduleRetry() {
    _retryTimer?.cancel();
    status = RoomStatus.searching;
    notifyListeners();
    _retryTimer = Timer(const Duration(seconds: 8), () {
      if (status == RoomStatus.searching) {
        unawaited(join(settings.lastHost, settings.lastCode, retry: true));
      }
    });
  }

  /// Au lancement de l'app : ouvre le salon (PC) ou le rejoint (invitée),
  /// selon le rôle choisi au premier lancement. Aucune manipulation.
  Future<void> autoConnect() async {
    if (testMode) return _startTest();
    if (settings.role == DeviceRole.host && settings.autoHost) {
      await host();
    } else if (settings.role == DeviceRole.guest && settings.autoJoin && settings.lastHost.isNotEmpty) {
      await join(settings.lastHost, settings.lastCode, retry: true);
    }
  }

  /// Arrête d'attendre l'hôte.
  void stopSearching() {
    _retryTimer?.cancel();
    _autoRetry = false;
    error = null;
    _setStatus(RoomStatus.idle);
  }

  Future<void> reconnect() async {
    if (_lastHost == null || _lastCode == null) return;
    if (_server != null) {
      await _disconnectClient();
      _setStatus(RoomStatus.connecting);
      try {
        await _connect('127.0.0.1', _server!.port!, _server!.code, isHost: true);
      } catch (e) {
        _fail('$e');
      }
    } else {
      await join('$_lastHost:$_lastPort', _lastCode!);
    }
  }

  void _fail(String message) {
    Diag.log('Salon : $message');
    _client = null;
    error = message;
    _setStatus(RoomStatus.idle);
  }

  Future<void> _connect(String host, int port, String code, {required bool isHost}) async {
    final client = SyncClient(host: host, port: port, code: code);
    await client.connect(name: myName, isHost: isHost, userId: userId);
    _client = client;
    _lastHost = host;
    _lastPort = port;
    _lastCode = code;
    error = null;
    _loadedVersion = -1;
    _reportedBuffering = false;
    _sentList = null;
    _swipeSynced = false;
    _msgSub = client.messages.listen(_onMessage);
    unawaited(
      client.done.then((_) {
        if (_client == client) {
          Diag.log('Salon : connexion perdue');
          _client = null;
          _failPending();
          if (_server == null && versionGap != null) {
            _setStatus(RoomStatus.idle);
          } else if (_server != null) {
            // Notre propre serveur : on se reconnecte tout de suite.
            unawaited(reconnect());
          } else if (settings.autoJoin) {
            error = 'Connexion perdue, reconnexion…';
            _autoRetry = true;
            _scheduleRetry();
          } else {
            error = 'Connexion au salon perdue.';
            _setStatus(RoomStatus.lost);
          }
        }
      }),
    );
    Diag.log('Salon : connecté à $host:$port (${isHost ? 'hôte' : 'invité'})');
    _setStatus(RoomStatus.connected);
  }

  /// Connexion coupée : les demandes en attente échouent tout de suite, au
  /// lieu d'attendre 20 s une réponse qui n'arrivera plus.
  void _failPending() {
    if (_replies.isEmpty) return;
    final pending = List.of(_replies.values);
    _replies.clear();
    for (final c in pending) {
      if (!c.isCompleted) c.completeError(GameError('Connexion au salon perdue.'));
    }
  }

  Future<void> _disconnectClient() async {
    final c = _client;
    _client = null;
    _failPending();
    await _msgSub?.cancel();
    _msgSub = null;
    await c?.close();
  }

  Future<void> leave() async {
    _retryTimer?.cancel();
    await _disconnectClient();
    await _server?.stop();
    _server = null;
    await _metaCache?.flush();
    members = [];
    chat = [];
    unread = 0;
    remote = PlaybackState();
    _loadedVersion = -1;
    error = null;
    _setStatus(RoomStatus.idle);
  }

  void _setStatus(RoomStatus s) {
    status = s;
    notifyListeners();
  }

  // ---------------------------------------------------------- Messages

  void _onMessage(Map<String, dynamic> msg) {
    switch (msg['type']) {
      case 'updateRequired':
        _versionMismatch((msg['protocol'] as num?)?.toInt() ?? 1);
        return;
      case 'welcome':
        final theirs = (msg['protocol'] as num?)?.toInt() ?? 1;
        if (theirs != protocolVersion) {
          // Hôte d'une version qui ne vérifie pas encore : on se retire nous-mêmes.
          _versionMismatch(theirs);
          unawaited(_disconnectClient().then((_) => _setStatus(RoomStatus.idle)));
          return;
        }
        if (_server == null) versionGap = null;
        chat = [
          for (final m in (msg['chat'] as List? ?? const []))
            if (m is Map) ChatMessage.fromJson(m),
        ];
        remote = PlaybackState.fromJson(msg['state']);
        unawaited(_applyRemote());
      case 'state':
        remote = PlaybackState.fromJson(msg['state']);
        unawaited(_applyRemote());
      case 'members':
        members = [
          for (final m in (msg['members'] as List? ?? const []))
            if (m is Map) Member.fromJson(m),
        ];
        // L'autre appareil a fini par se connecter : il est donc à jour.
        if (_server != null && members.length > 1) versionGap = null;
      case 'chat':
        final m = msg['message'];
        if (m is Map) {
          chat = [...chat, ChatMessage.fromJson(m)];
          if (!chatVisible) unread++;
        }
      case 'gameView':
        final v = msg['view'];
        if (v is Map<String, dynamic>) {
          // AVANT d'afficher la vue : les votes hors ligne partent en premier,
          // pour que le paquet demandé ensuite par l'écran Swipe en tienne compte.
          if (!_swipeSynced) {
            _swipeSynced = true;
            unawaited(_syncSwipe());
            unawaited(_syncWithHost());
          }
          gameView.value = v;
          _syncMyList();
        }
        return;
      case 'gameEvent':
        final ev = msg['event'];
        if (ev is Map<String, dynamic>) _gameEvents.add(ev);
        return;
      case 'gameIdentity':
        identityChoices = [
          for (final p in (msg['players'] as List? ?? const []))
            if (p is Map) (id: '${p['id']}', name: '${p['name']}'),
        ];
      case 'gameReply':
        final c = _replies.remove((msg['req'] as num?)?.toInt());
        if (c != null && !c.isCompleted) {
          msg['ok'] == true
              ? c.complete(msg['result'])
              : c.completeError(GameError((msg['error'] as String?) ?? 'Action refusée.'));
        }
        return;
      case 'reaction':
        _reactions.add(((msg['from'] as String?) ?? '', (msg['emoji'] as String?) ?? ''));
    }
    notifyListeners();
  }

  void sendChat(String text) {
    if (text.trim().isEmpty) return;
    _client?.send({'type': 'chat', 'text': text.trim()});
  }

  void sendReaction(String emoji) {
    _client?.send({'type': 'reaction', 'emoji': emoji});
  }

  void markChatRead() {
    if (unread == 0) return;
    unread = 0;
    notifyListeners();
  }

  // ------------------------------------------------------ Lecture

  /// Lance un média : pour tout le salon si on est connecté, sinon en solo.
  /// [startAt] : position de départ en secondes (pour « Reprendre »).
  Future<void> launch(MediaInfo media, {double startAt = 0}) async {
    _saveProgress();
    if (inRoom) {
      _client!.send({'type': 'load', 'media': media.toJson(), 'position': startAt});
    } else {
      _loadedVersion = -1;
      current = media;
      usingRelay = false;
      remote = PlaybackState();
      await player.open(Media(media.url, httpHeaders: media.httpHeaders, start: startAt > 1 ? _dur(startAt) : null));
      notifyListeners();
    }
  }

  /// Mémorise où on en est (toutes les 10 s, à la pause, en quittant le lecteur).
  void _saveProgress() {
    final m = current;
    final d = player.state.duration;
    if (m == null || d == Duration.zero || _opening) return;
    library.record(m, _localPosition, d.inMilliseconds / 1000.0);
  }

  String _urlFor(MediaInfo media) => usingRelay && _client != null ? _client!.relayUri.toString() : media.url;

  double get _localPosition => player.state.position.inMilliseconds / 1000.0;
  double _expected() => remote.positionAt(_client?.serverNow() ?? 0);

  Future<void> _applyRemote() async {
    final media = remote.media;
    if (media == null || _client == null) return;
    if (remote.version != _loadedVersion) {
      // Simple reconnexion (Wi-Fi qui saute, changement de joueur en mode
      // test…) alors que la même vidéo est déjà chargée : on ne la rouvre pas,
      // on se recale juste. Rouvrir coupait l'image à chaque reconnexion.
      final same =
          _loadedVersion == -1 && current?.url == media.url && !_opening && player.state.duration > Duration.zero;
      if (!same) {
        await _openRemote(media);
        return;
      }
      _loadedVersion = remote.version;
      current = media;
    }
    if (_opening || !watching) return;
    // Départ programmé (« tout le monde démarre dans 0,4 s ») : on se cale à
    // l'arrêt sur la bonne image, puis on lance pile au bon moment.
    final startIn = remote.updatedAt - _client!.serverNow();
    if (remote.playing && startIn > 0) {
      if (player.state.playing) await player.pause();
      if ((_localPosition - remote.position).abs() > 0.1) await _syncSeek(remote.position);
      _scheduledStart?.cancel();
      final version = remote.version, at = remote.updatedAt;
      _scheduledStart = Timer(Duration(milliseconds: startIn), () {
        if (remote.version == version && remote.updatedAt == at && remote.playing && watching) {
          _settleUntil = DateTime.now().add(const Duration(milliseconds: 800));
          unawaited(player.play());
        }
      });
      return;
    }
    final expected = _expected();
    if (remote.playing && !player.state.playing) await player.play();
    if (!remote.playing && player.state.playing) await player.pause();
    // Une action (avance, pause…) vient d'arriver : on se cale tout de suite.
    if ((_localPosition - expected).abs() > (remote.playing ? 0.5 : 0.15)) {
      await _syncSeek(remote.playing ? expected + 0.1 : expected);
    }
  }

  bool _openRunning = false;
  bool _openAgain = false;

  /// Ouvre le média du salon. Les ouvertures sont faites UNE À LA FOIS : si on
  /// relance pendant qu'une vidéo charge encore, on attend la fin puis on ouvre
  /// seulement la dernière demandée (ouvrir en rafale faisait planter le lecteur).
  Future<void> _openRemote(MediaInfo media, {bool keepSource = false}) async {
    _saveProgress();
    _opening = true;
    _loadedVersion = remote.version;
    current = media;
    if (!keepSource) {
      usingRelay = !isHost && settings.preferRelay;
      _openRetries = 0;
    }
    notifyListeners();
    // Nouveau lancement (même si c'est le même film / le même lien) : on ouvre
    // le lecteur. Seule une réouverture technique (bascule relais) ne le fait pas.
    if (!keepSource) _mediaLoaded.add(media);
    if (_openRunning) {
      _openAgain = true;
      return;
    }
    _openRunning = true;
    try {
      do {
        _openAgain = false;
        final m = current!;
        Diag.log('Ouverture : ${m.title} (${usingRelay ? 'relais' : 'direct'}, ${isHost ? 'hôte' : 'invité'})');
        try {
          final start = _expected();
          await player.open(
            Media(_urlFor(m), httpHeaders: usingRelay ? null : m.httpHeaders, start: start > 1 ? _dur(start) : null),
            play: false,
          );
          // Attend que la vidéo soit prête (ou qu'une nouvelle ouverture soit demandée).
          for (var i = 0; i < 600 && player.state.duration == Duration.zero && !_openAgain; i++) {
            await Future<void>.delayed(const Duration(milliseconds: 100));
          }
        } catch (e) {
          Diag.log('Ouverture impossible : $e');
        }
      } while (_openAgain);
    } finally {
      _openRunning = false;
      _opening = false;
    }
    notifyListeners();
    await _applyRemote();
  }

  /// Invité : bascule entre le lien direct et le relais via le PC de l'hôte.
  Future<void> setRelay(bool relay) async {
    settings.preferRelay = relay;
    if (current == null || isHost || !inRoom || relay == usingRelay) return;
    usingRelay = relay;
    _loadedVersion = -1;
    await _openRemote(current!, keepSource: true);
  }

  /// Message bref à montrer (« notify » de l'interface, branché au lancement).
  void Function(String message)? onNotice;

  /// Codecs audio que ce lecteur n'a pas su décoder (ex. TrueHD).
  final _badAudioCodecs = <String>{};
  Timer? _trackFix;
  Timer? _aoReload;

  void _onMpvLog(PlayerLog l) {
    final text = l.text.trim();
    Diag.log('mpv ${l.level} ${l.prefix}: $text');
    if (l.prefix == 'ad' && text.contains('Failed to initialize a decoder')) {
      final codec = RegExp(r"codec '([^']+)'").firstMatch(text)?.group(1);
      if (codec != null) _badAudioCodecs.add(codec.toLowerCase());
      _trackFix?.cancel();
      _trackFix = Timer(const Duration(milliseconds: 300), _fixAudioTrack);
    } else if (l.prefix == 'sub' && text.contains('Could not find subtitle decoder')) {
      _trackFix?.cancel();
      _trackFix = Timer(const Duration(milliseconds: 300), _fixSubtitleTrack);
    } else if (text.contains('AUDCLNT_E_DEVICE_INVALIDATED')) {
      // Casque / enceinte débranché ou changé (Windows) : sans ça, plus de son
      // jusqu'à la prochaine vidéo.
      _aoReload?.cancel();
      _aoReload = Timer(const Duration(seconds: 1), () {
        final native = player.platform;
        if (native is NativePlayer) {
          Diag.log('Sortie audio changée : rechargement du son');
          unawaited(native.command(['ao-reload']).catchError((_) {}));
        }
      });
    }
  }

  static TrackInfo _info(dynamic t) => TrackInfo(
    id: t.id as String,
    codec: t.codec as String?,
    language: t.language as String?,
    title: t.title as String?,
  );

  /// Le son choisi ne se décode pas (TrueHD…) : on passe sur une autre piste.
  void _fixAudioTrack() {
    final all = player.state.tracks.audio;
    final current = player.state.track.audio;
    final pick = replacementAudio([for (final t in all) _info(t)], _info(current), _badAudioCodecs);
    final codec = (current.codec ?? 'inconnu').toUpperCase();
    if (pick == null) {
      Diag.log('Son illisible ($codec), aucune autre piste');
      onNotice?.call('Le son de cette source ($codec) n\'est pas lisible ici. Choisis une autre source sur la fiche.');
      return;
    }
    Diag.log('Son illisible ($codec) : passage à la piste ${pick.id}');
    unawaited(player.setAudioTrack(all.firstWhere((t) => t.id == pick.id)));
    onNotice?.call('Son $codec illisible ici : passage à une autre piste audio.');
  }

  /// Sous-titres en image (PGS) non gérés : autres sous-titres, ou aucun.
  void _fixSubtitleTrack() {
    final all = player.state.tracks.subtitle;
    final current = player.state.track.subtitle;
    final pick = replacementSubtitle([for (final t in all) _info(t)], _info(current));
    if (pick == null) {
      Diag.log('Sous-titres en image non gérés : désactivés');
      unawaited(player.setSubtitleTrack(SubtitleTrack.no()));
      onNotice?.call('Ces sous-titres (en image) ne s\'affichent pas ici. Essaie « Sous-titres en ligne ».');
      return;
    }
    Diag.log('Sous-titres en image non gérés : passage à la piste ${pick.id}');
    unawaited(player.setSubtitleTrack(all.firstWhere((t) => t.id == pick.id)));
    onNotice?.call('Sous-titres en image non gérés : passage à d\'autres sous-titres.');
  }

  /// Nouvelles tentatives après un lien qui ne répond pas (CDN TorBox lent…).
  int _openRetries = 0;

  void _onPlayerError(String message) {
    Diag.log('Erreur lecteur : $message');
    // Le lien ne s'ouvre pas (serveur TorBox qui ne répond pas, -138 = délai
    // dépassé) : on réessaie tout seul, deux fois, au même endroit.
    final openFailed = message.startsWith('Failed to open');
    if (openFailed && inRoom && current != null && (isHost || usingRelay) && !_opening) {
      if (_openRetries < 2) {
        _openRetries++;
        Diag.log('Nouvelle tentative d\'ouverture ($_openRetries/2)');
        Timer(const Duration(seconds: 3), () {
          if (current == null || !inRoom) return;
          _loadedVersion = -1;
          unawaited(_openRemote(current!, keepSource: true));
        });
      } else {
        onNotice?.call('La source ne répond pas. Choisis-en une autre sur la fiche (bouton « Sources »).');
      }
      return;
    }
    // Le lien direct ne passe pas chez l'invité (ex. TorBox refuse une 2e IP) :
    // on bascule automatiquement sur le relais du PC de l'hôte.
    // Seulement pour une vraie erreur réseau / d'accès : une piste audio non
    // gérée (ex. TrueHD) ou un sous-titre ne se règlent pas en passant par l'hôte.
    final network = RegExp(r'Failed to open|tcp:|tls:|https?:|HTTP|403|404|Connection', caseSensitive: false);
    if (inRoom &&
        !isHost &&
        !usingRelay &&
        current != null &&
        player.state.duration == Duration.zero &&
        network.hasMatch(message)) {
      usingRelay = true;
      _loadedVersion = -1;
      unawaited(_openRemote(current!, keepSource: true));
    }
  }

  void setWatching(bool value) {
    if (!value) {
      _saveProgress();
      library.flush();
    }
    Diag.playing(value);
    // Quitter le lecteur pendant la lecture met tout le salon en pause :
    // on reste ensemble au même endroit.
    if (!value && watching && inRoom && remote.playing && current != null) {
      final pos = _localPosition;
      // Après la fermeture de l'écran (pas pendant), pour ne pas gêner l'interface.
      Future.microtask(() {
        if (inRoom) _sendTransport('pause', pos, playing: false);
      });
    }
    watching = value;
    if (!value) _reportBuffering(false);
    if (value) {
      unawaited(_applyRemote());
    } else {
      unawaited(player.pause());
    }
  }

  Future<void> togglePlay() async {
    if (inRoom && current != null) {
      final playing = !remote.playing;
      _sendTransport(playing ? 'play' : 'pause', _localPosition, playing: playing);
      // La lecture démarre au moment programmé, en même temps que les autres.
      playing ? await _applyRemote() : await player.pause();
    } else {
      await player.playOrPause();
    }
  }

  Future<void> seekTo(Duration position) async {
    final seconds = position.inMilliseconds / 1000.0;
    if (inRoom && current != null) _sendTransport('seek', seconds, playing: remote.playing);
    await player.seek(position);
  }

  Future<void> seekBy(int seconds) {
    final d = player.state.duration;
    var target = player.state.position + Duration(seconds: seconds);
    if (target < Duration.zero) target = Duration.zero;
    if (d > Duration.zero && target > d) target = d;
    return seekTo(target);
  }

  /// Envoie l'action au salon et met à jour l'état local tout de suite, pour
  /// que la correction de dérive n'annule pas l'action avant la réponse.
  void _sendTransport(String type, double position, {required bool playing}) {
    _client!.send({'type': type, 'position': position});
    remote = PlaybackState(
      media: remote.media,
      playing: playing,
      position: position,
      updatedAt: _client!.serverNow() + (type == 'play' ? SyncServer.resumeLeadMs : 0),
      version: remote.version,
      by: myName,
      pausedBy: type == 'pause' ? myName : (type == 'seek' && !playing ? remote.pausedBy : null),
    );
    notifyListeners();
  }

  Timer? _scheduledStart;

  /// Écart lissé (moyenne glissante) pour ne pas réagir au bruit de mesure.
  double? _driftEma;

  /// Après une avance rapide, on laisse le lecteur se stabiliser avant de mesurer.
  DateTime _settleUntil = DateTime.fromMillisecondsSinceEpoch(0);

  /// Toutes les 0,5 s : corrige l'écart avec le salon.
  /// - écart < 40 ms : rien ;
  /// - jusqu'à 1,5 s : ajuste la vitesse proportionnellement (au plus ±5 %),
  ///   ce qui rattrape sans coupure ni saut visible ;
  /// - au-delà : saut direct à la bonne position.
  bool _correcting = false;

  Future<void> _correctDrift() async {
    // Une correction (avance rapide…) peut durer plus de 0,5 s : jamais deux à la fois.
    if (_correcting) return;
    _correcting = true;
    try {
      await _correctDriftOnce();
    } catch (e) {
      Diag.log('Synchro : correction impossible ($e)');
    } finally {
      _correcting = false;
    }
  }

  Future<void> _correctDriftOnce() async {
    if (!inRoom || !watching || _opening || current == null || remote.media == null) return;
    if (remote.version != _loadedVersion) return;
    if (player.state.buffering || player.state.duration == Duration.zero) {
      _driftEma = null;
      if (player.state.rate != 1.0) await player.setRate(1.0);
      return;
    }
    final expected = _expected();
    final d = player.state.duration.inMilliseconds / 1000.0;
    if (d > 0 && expected >= d - 1) return; // fin du film
    if (remote.updatedAt > _client!.serverNow()) return; // départ programmé en cours

    if (remote.playing != player.state.playing) {
      remote.playing ? await player.play() : await player.pause();
    }
    if (DateTime.now().isBefore(_settleUntil)) return;

    final raw = _localPosition - expected;

    if (!remote.playing) {
      _driftEma = null;
      drift = raw;
      if (raw.abs() > 0.25) await _syncSeek(expected);
      if (player.state.rate != 1.0) await player.setRate(1.0);
      driftNotifier.value = drift;
      return;
    }

    if (raw.abs() > 1.5) {
      drift = raw;
      // Petite avance pour compenser le temps que prend le saut lui-même.
      await _syncSeek(expected + 0.15);
      driftNotifier.value = drift;
      return;
    }

    final ema = _driftEma == null ? raw : _driftEma! * 0.6 + raw * 0.4;
    _driftEma = ema;
    drift = ema;

    double rate;
    if (ema.abs() < 0.04) {
      rate = 1.0;
    } else {
      // Rattrape l'écart en ~4 s, vitesse bornée à ±5 %.
      rate = (1.0 - ema / 4.0).clamp(0.95, 1.05);
      rate = (rate * 200).round() / 200; // pas de 0,5 % : évite des changements incessants
    }
    if ((player.state.rate - rate).abs() > 0.001) await player.setRate(rate);
    driftNotifier.value = drift;
  }

  Future<void> _syncSeek(double seconds) async {
    // Pas d'avance rapide tant que la vidéo n'est pas chargée (le lecteur la refuse).
    if (_opening || player.state.duration == Duration.zero) return;
    _driftEma = null;
    if (player.state.rate != 1.0) await player.setRate(1.0);
    await player.seek(_dur(seconds < 0 ? 0 : seconds));
    _settleUntil = DateTime.now().add(const Duration(milliseconds: 1500));
  }

  static Duration _dur(double seconds) => Duration(milliseconds: (seconds * 1000).round());

  // ---------------------------------------------------- Sous-titres

  Future<List<SubtitleSource>> onlineSubtitles() async {
    final m = current;
    if (m == null || m.metaType == null || (m.videoId ?? m.metaId) == null) return const [];
    return addons.subtitles(settings.addons, m.metaType!, m.videoId ?? m.metaId!);
  }

  Future<void> useSubtitle(SubtitleSource s) =>
      player.setSubtitleTrack(SubtitleTrack.uri(s.url, title: s.lang, language: s.lang));

  /// Texte d'invitation à envoyer (une seule fois) : adresse et code du salon.
  Future<String> invitation() async {
    final addresses = await localAddresses();
    final best = addresses.isEmpty ? '?' : addresses.first.$1;
    return 'Rejoins mon salon Choupiflix 🍿\nAdresse : $best:$port\nCode : ${roomCode ?? settings.roomCode}';
  }

  /// Lit une invitation collée (« Adresse : 100.x.y.z:8642 / Code : ABC123 »).
  static (String, String)? parseInvitation(String text) {
    final addr = RegExp(
      r'\b((?:\d{1,3}\.){3}\d{1,3}(?::\d{2,5})?|[a-z0-9-]+(?:\.[a-z0-9-]+)*\.ts\.net(?::\d{2,5})?)\b',
      caseSensitive: false,
    ).firstMatch(text);
    final code =
        RegExp(r'code\s*:?\s*([A-Z0-9]{6})\b', caseSensitive: false).firstMatch(text) ??
        RegExp(r'[/#\s]([A-Z2-9]{6})\s*$').firstMatch(text.trim());
    if (addr == null || code == null) return null;
    return (addr.group(1)!, code.group(1)!.toUpperCase());
  }

  /// Adresses IPv4 de cet appareil, pour que l'invité sache où se connecter.
  static Future<List<(String, String)>> localAddresses() async {
    final out = <(String, String)>[];
    try {
      for (final i in await NetworkInterface.list(type: InternetAddressType.IPv4)) {
        for (final a in i.addresses) {
          if (a.isLoopback) continue;
          final ip = a.address;
          final parts = ip.split('.').map(int.tryParse).toList();
          final tailscale = parts[0] == 100 && (parts[1] ?? 0) >= 64 && (parts[1] ?? 0) < 128;
          final label = tailscale || i.name.toLowerCase().contains('tailscale')
              ? 'Tailscale (adresse à partager)'
              : 'Réseau local (${i.name})';
          out.add((ip, label));
        }
      }
    } catch (_) {}
    out.sort((a, b) => a.$2.startsWith('Tailscale') ? -1 : (b.$2.startsWith('Tailscale') ? 1 : 0));
    return out;
  }

  // ------------------------------------------- Tout garder chez l'hôte

  /// Invité·e : le PC de l'hôte garde une copie de « Reprendre » / « Ma
  /// liste » (restaurée si l'appareil a été réinitialisé) et le journal de
  /// diagnostic (lisible dans ses réglages). L'appareil garde juste de quoi
  /// marcher hors connexion.
  bool get _guestOfHost => inRoom && !isHost && !testMode;
  Timer? _backupTimer;
  Timer? _diagTimer;

  Future<void> _syncWithHost() async {
    if (!_guestOfHost) return;
    try {
      final r = await game('host.libraryRestore');
      if (r is Map && library.merge(r['library'])) Diag.log('Bibliothèque : complétée depuis le PC de l\'hôte');
      await _backupLibrary();
    } catch (e) {
      Diag.log('Bibliothèque : sauvegarde sur l\'hôte impossible ($e)');
    }
    await _sendDiag();
    _diagTimer?.cancel();
    _diagTimer = Timer.periodic(const Duration(minutes: 5), (_) {
      if (_guestOfHost) {
        unawaited(_sendDiag());
      } else {
        _diagTimer?.cancel();
      }
    });
  }

  Future<void> _backupLibrary() async {
    if (!_guestOfHost) return;
    await game('host.libraryBackup', {'library': library.exportJson()});
  }

  /// Après chaque changement de la bibliothèque : sauvegarde sur l'hôte
  /// (regroupée, au plus une par minute).
  void _scheduleBackup() {
    if (!_guestOfHost || (_backupTimer?.isActive ?? false)) return;
    _backupTimer = Timer(const Duration(minutes: 1), () => unawaited(_backupLibrary().catchError((_) {})));
  }

  /// Envoie les lignes du journal pas encore reçues par l'hôte.
  Future<void> _sendDiag() async {
    if (!_guestOfHost) return;
    final lines = Diag.read().split('\n').where((l) => l.trim().isNotEmpty).toList();
    final last = settings.raw('diagSentLast');
    final from = last == null ? 0 : lines.lastIndexOf(last) + 1;
    final fresh = lines.skip(from).toList();
    if (fresh.isEmpty) return;
    try {
      await game('host.diag', {'lines': fresh});
      settings.setRaw('diagSentLast', fresh.last);
    } catch (_) {}
  }

  /// Sources pour un titre : cherchées par le PC de l'hôte quand le salon est
  /// ouvert (son addon, sa connexion), sinon avec l'addon de cet appareil.
  /// null : aucun moyen d'en chercher (pas de salon ni d'addon).
  Future<StreamResults?> findStreams(String type, String videoId) async {
    if (inRoom && !isHost) {
      try {
        final r = await game('host.streams', {'type': type, 'id': videoId}) as Map;
        final list = [
          for (final s in (r['streams'] as List? ?? const []))
            if (s is Map) StreamSource.fromJson('${s['addon'] ?? 'Hôte'}', s),
        ].whereType<StreamSource>().toList();
        if (list.isNotEmpty || settings.addons.isEmpty) return StreamResults(list, const []);
      } catch (e) {
        Diag.log('Sources via l\'hôte impossibles ($e)');
      }
    }
    if (settings.addons.isEmpty) return null;
    return addons.streams(settings.addons, type, videoId);
  }

  /// À la connexion : envoie les votes faits hors ligne, puis garde un paquet
  /// et la liste « Mes likes » pour la prochaine fois sans connexion.
  Future<void> _syncSwipe() async {
    final queue = swipeOffline.queue;
    if (queue.isNotEmpty) {
      try {
        final r = await game('swipeVoteBatch', {'votes': queue}) as Map;
        swipeOffline.sent(queue);
        final n = (r['count'] as num?)?.toInt() ?? 0;
        Diag.log('Swipe : $n vote(s) hors ligne envoyé(s)');
        if (n > 0 && !isHost) onNotice?.call('Tes $n votes faits hors ligne ont été envoyés.');
      } catch (e) {
        Diag.log('Swipe : envoi des votes hors ligne impossible ($e)');
        return;
      }
    }
    try {
      final deck = await game('swipeDeck', {'limit': GameConfig.swipeOfflineDeck}) as Map;
      swipeOffline.saveDeck([
        for (final c in (deck['cards'] as List? ?? const []))
          if (c is Map) c.cast<String, dynamic>(),
      ]);
      final likes = await game('swipeLikes') as Map;
      swipeOffline.saveLikes([
        for (final l in (likes['likes'] as List? ?? const []))
          if (l is Map) l.cast<String, dynamic>(),
      ]);
    } catch (_) {
      // Hôte d'une ancienne version : pas de swipe hors ligne, rien de grave.
    }
  }

  String? _sentList;

  /// « Ma liste » de cet appareil, envoyée à l'hôte : elle alimente le swipe.
  void _syncMyList() {
    if (!inRoom || gameView.value == null) return;
    final items = [
      for (final m in library.myList) {'id': m.id, 'type': m.type, 'name': m.name, 'poster': ?m.poster},
    ];
    final signature = jsonEncode(items);
    if (signature == _sentList) return;
    _sentList = signature;
    unawaited(
      game('swipeList', {'items': items}).catchError((_) {
        _sentList = null;
        return null;
      }),
    );
  }

  /// Lecteur ouvert ou vidéo en cours (ici ou dans le salon) : jamais de mise à jour à ce moment-là.
  bool get busyWatching => watching || (remote.media != null && remote.playing) || player.state.playing;

  /// Avant de quitter pour installer une mise à jour : tout est enregistré,
  /// puis le salon est fermé proprement (l'invitée se reconnectera toute seule).
  Future<void> prepareForUpdate() async {
    _saveProgress();
    library.flush();
    if (_engine != null) _store?.saveNow(_engine!.data);
    if (_testEngine != null) _testStore?.saveNow(_testEngine!.data);
    await leave();
  }

  @override
  void dispose() {
    library.removeListener(_syncMyList);
    library.removeListener(_scheduleBackup);
    updates.dispose();
    _saveProgress();
    library.flush();
    _syncTimer?.cancel();
    _progressTimer?.cancel();
    _endTimer?.cancel();
    if (_engine != null) _store?.saveNow(_engine!.data);
    if (_testEngine != null) _testStore?.saveNow(_testEngine!.data);
    _retryTimer?.cancel();
    _scheduledStart?.cancel();
    _bufferingDebounce?.cancel();
    _backupTimer?.cancel();
    _diagTimer?.cancel();
    _trackFix?.cancel();
    _aoReload?.cancel();
    _failPending();
    for (final s in _subs) {
      s.cancel();
    }
    unawaited(leave());
    unawaited(player.dispose());
    super.dispose();
  }
}
