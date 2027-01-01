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
import 'game/views.dart';
import 'services/addons.dart';
import 'services/diag.dart';
import 'services/join_diagnosis.dart';
import 'services/tailscale.dart';
import 'services/episodes.dart';
import 'services/library.dart';
import 'services/media_controls.dart';
import 'services/pip.dart';
import 'services/track_fallback.dart';
import 'services/meta_cache.dart';
import 'services/settings.dart';
import 'services/source_picker.dart';
import 'services/swipe_offline.dart';
import 'services/tmdb.dart';
import 'services/update.dart';
import 'sync/playback_sync.dart';
import 'sync/protocol.dart';
import 'room/youtube_room.dart';
import 'services/secret_links.dart';
import 'sync/sync_client.dart';
import 'sync/host_services.dart';
import 'sync/sync_server.dart';

part 'room/test_mode.dart';
part 'room/game_link.dart';
part 'room/connection.dart';
part 'room/playback.dart';
part 'room/tracks.dart';
part 'room/sources.dart';
part 'room/host_link.dart';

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
        _updateSystemControls();
        if (!playing) {
          _saveProgress();
          library.flush();
        }
        notifyListeners();
      }),
      player.stream.volume.listen(_rememberVolume),
      player.stream.completed.listen((done) {
        if (!done) return;
        _saveProgress();
        _checkEarlyEnd();
      }),
    ]);
    unawaited(_tunePlayer());
    // Manifestes des addons lus dès le démarrage : la première recherche de
    // sources gagne un aller-retour réseau.
    if (settings.addons.isNotEmpty) unawaited(addons.warmUp(settings.addons));
    unawaited(player.setVolume(settings.volume));
    _syncTimer = Timer.periodic(const Duration(milliseconds: 500), (_) {
      _reportReady();
      _correctDrift();
      _followYoutube();
    });
    _progressTimer = Timer.periodic(const Duration(seconds: 10), (_) => _saveProgress());
    _endTimer = Timer.periodic(const Duration(seconds: 2), (_) {
      _checkEpisodeEnd();
      _watchSource();
      _updateSystemControls();
    });
    MediaControls.onAction = _onSystemAction;
    if (settings.testMode) library.useTestProfile(true);
  }

  final Settings settings;

  /// Pour les parties du contrôleur rangées dans `room/` (extensions).
  void _notify() => notifyListeners();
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

  /// Le fichier du jeu n'a pas pu être lu au démarrage : ce qui s'est passé.
  final storeWarning = ValueNotifier<String?>(null);

  /// Dernière vue du jeu envoyée par le serveur (points, notes, paris…).
  final gameView = ValueNotifier<Map<String, dynamic>?>(null);
  final _gameEvents = StreamController<Map<String, dynamic>>.broadcast();

  /// Événements du jeu : fin d'épisode (noter, paris), notifications.
  Stream<Map<String, dynamic>> get gameEvents => _gameEvents.stream;
  final _replies = <int, Completer<Object?>>{};
  int _reqSeq = 0;
  Timer? _endTimer;
  String? _endReported;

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

  String get userId => testMode ? (settings.testAsPartner ? testPartnerId : testMeId) : settings.userId;

  /// Rempli quand le salon compte déjà deux joueurs et que cet appareil
  /// (une tablette…) n'en fait pas partie : il faut choisir qui l'utilise.
  List<({String id, String name})>? identityChoices;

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

  Timer? _bufferingDebounce;
  bool _reportedBuffering = false;

  final _subs = <StreamSubscription<Object?>>[];
  Timer? _syncTimer;

  SyncServer? _server;
  SyncClient? _client;
  // Annulé dans room/connection.dart (leave), que l'analyseur ne voit pas d'ici.
  // ignore: cancel_subscriptions
  StreamSubscription<Map<String, dynamic>>? _msgSub;

  RoomStatus status = RoomStatus.idle;
  String? error;

  /// Mises à jour de l'app (vérification, téléchargement, installation).
  late final UpdateService updates;

  /// Versions incompatibles entre cet appareil et l'autre (bandeau « mise à jour »).
  VersionGap? versionGap;

  /// Prénom de l'autre appareil concerné (côté hôte).
  String? versionPeer;

  String? _lastHost;
  int? _lastPort;
  String? _lastCode;

  /// État partagé du salon (dernière version reçue, ou mise à jour localement
  /// en attendant la confirmation du serveur).
  PlaybackState remote = PlaybackState();
  int _loadedVersion = -1;
  bool _opening = false;

  /// Une ouverture qui n'a rien donné au bout de ce temps est abandonnée
  /// (lien mort) : autre source, ou relais pour l'invité·e.
  static const openLimit = Duration(seconds: 25);

  /// Média chargé dans le lecteur local.
  MediaInfo? current;
  bool usingRelay = false;

  // ------------------------- Sources de secours et épisode suivant (room/sources.dart)

  /// Sources déjà essayées pour chaque vidéo (changement automatique).
  final _triedSources = <String, Set<String>>{};
  bool _switchingSource = false;

  /// Le lien n'a pas pu s'ouvrir pendant l'ouverture en cours.
  bool _openFailed = false;

  /// Dernier « vidéo ouverte » envoyé au salon (voir _reportReady).
  String? _readySent;
  int _stalledSince = 0;
  int _lastNetworkError = 0;

  /// Dernière position qui lisait bien, pour la vidéo en cours.
  ({String video, double position})? _lastGood;
  ({String videoId, MediaInfo media})? _preparedNext;
  Future<MediaInfo?>? _preparingNext;
  String? _nextFailedFor;

  /// Compte à rebours de l'épisode suivant annulé pour cette vidéo.
  String? _nextCancelledFor;

  /// Compte à rebours de l'épisode suivant retenu : par cet appareil (écran
  /// « Noter » ouvert) et, en salon, par qui (noms) pour la vidéo [_nextHoldsFor].
  bool _localNextHold = false;
  final _nextHolds = <String>{};
  String? _nextHoldsFor;

  // ------------------------------------------------- Réglages de lecture

  /// Décalage des sous-titres et du son, en secondes (pour la vidéo en cours).
  double subDelay = 0;
  double audioDelay = 0;

  /// Taille des sous-titres (gardée d'un lancement à l'autre).
  late final subtitleScale = ValueNotifier<double>(settings.subtitleScale);
  Timer? _volumeSave;

  /// Dernier état envoyé aux commandes du système (écran verrouillé…).
  String? _systemControlsKey;
  int _systemControlsAt = 0;

  /// Vrai tant que l'écran du lecteur est ouvert : on ne suit la
  /// synchronisation que lorsqu'on regarde.
  bool watching = false;

  List<Member> members = [];
  List<ChatMessage> chat = [];
  int unread = 0;
  int _chatViews = 0;
  bool get chatVisible => _chatViews > 0;
  set chatVisible(bool v) => _chatViews += v ? 1 : -1;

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

  Timer? _retryTimer;

  /// Change à chaque tentative de connexion (rejoindre, ouvrir le salon, mode
  /// test) et à chaque départ : après chaque attente, une tentative dépassée
  /// ferme sa propre connexion et ne touche plus à rien.
  int _joinGen = 0;
  bool _autoRetry = false;

  /// Le salon a refusé notre code (ancien code, ou code changé par l'hôte).
  bool badCode = false;

  bool _openRunning = false;
  bool _openAgain = false;

  /// Message bref à montrer (« notify » de l'interface, branché au lancement).
  void Function(String message)? onNotice;

  /// Codecs audio que ce lecteur n'a pas su décoder (ex. TrueHD).
  final _badAudioCodecs = <String>{};
  Timer? _trackFix;
  Timer? _aoReload;

  /// Nouvelles tentatives après un lien qui ne répond pas (CDN TorBox lent…).
  int _openRetries = 0;

  /// Synchronisation du lecteur avec le salon (voir [PlaybackSync]).
  late final sync = PlaybackSync(
    player: _MediaKitSyncPlayer(player),
    remote: () => remote,
    serverNow: () => _client?.serverNow() ?? 0,
    ready: () =>
        inRoom && watching && !_opening && current != null && remote.media != null && remote.version == _loadedVersion,
  );

  /// YouTube à deux. Pendant une vidéo YouTube, il n'y a pas de film en cours
  /// ([current] est vide) : tout ce qui concerne les films est au repos.
  late final youtube = YoutubeRoom(
    remote: () => remote,
    serverNow: () => _client?.serverNow() ?? 0,
    inRoom: () => inRoom,
    isHost: () => isHost,
    send: (message) => _client?.send(message),
    reportLoading: (loading) => _reportBuffering(loading),
    transport: (type, position, {required playing}) {
      if (inRoom) _sendTransport(type, position, playing: playing);
    },
  );

  /// Écart mesuré avec le salon, en secondes (positif = en avance).
  double get drift => sync.drift;

  static Duration _dur(double seconds) => Duration(milliseconds: (seconds * 1000).round());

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
    } catch (_) {
      // Interfaces réseau illisibles : pas d'adresse à montrer, le salon marche quand même.
    }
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

  /// Après chaque changement de la bibliothèque : sauvegarde sur l'hôte
  /// (regroupée, au plus une par minute).
  void _scheduleBackup() {
    if (!_guestOfHost || (_backupTimer?.isActive ?? false)) return;
    _backupTimer = Timer(const Duration(minutes: 1), () => unawaited(_backupLibrary().catchError((_) {})));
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
  bool get busyWatching =>
      watching || youtube.watching || (remote.media != null && remote.playing) || player.state.playing;

  @override
  void dispose() {
    library.removeListener(_syncMyList);
    library.removeListener(_scheduleBackup);
    updates.dispose();
    _saveProgress();
    library.flush();
    _syncTimer?.cancel();
    _volumeSave?.cancel();
    _progressTimer?.cancel();
    _endTimer?.cancel();
    if (_engine != null) _store?.saveNow(_engine!.data);
    if (_testEngine != null) _testStore?.saveNow(_testEngine!.data);
    _retryTimer?.cancel();
    sync.dispose();
    youtube.dispose();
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

/// Le vrai lecteur, vu par la synchronisation.
class _MediaKitSyncPlayer implements SyncPlayer {
  _MediaKitSyncPlayer(this._p);
  final Player _p;

  @override
  double get position => _p.state.position.inMilliseconds / 1000.0;
  @override
  double get duration => _p.state.duration.inMilliseconds / 1000.0;
  @override
  bool get playing => _p.state.playing;
  @override
  bool get buffering => _p.state.buffering;
  @override
  double get rate => _p.state.rate;
  @override
  Future<void> play() => _p.play();
  @override
  Future<void> pause() => _p.pause();
  @override
  Future<void> seek(double seconds) => _p.seek(Duration(milliseconds: (seconds * 1000).round()));
  @override
  Future<void> setRate(double rate) => _p.setRate(rate);
}
