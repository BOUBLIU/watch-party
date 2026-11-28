import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import 'models.dart';
import 'services/addons.dart';
import 'services/settings.dart';
import 'sync/sync_client.dart';
import 'sync/sync_server.dart';

enum RoomStatus { idle, connecting, connected, lost }

/// Cœur de l'app : le lecteur, le salon (hôte ou invité) et la synchronisation.
class RoomController extends ChangeNotifier {
  RoomController(this.settings) {
    _subs.addAll([
      player.stream.buffering.listen((b) => _client?.send({'type': 'status', 'buffering': b})),
      player.stream.error.listen(_onPlayerError),
      player.stream.playing.listen((_) => notifyListeners()),
    ]);
    _syncTimer = Timer.periodic(const Duration(seconds: 1), (_) => _correctDrift());
  }

  final Settings settings;
  final addons = AddonService();
  late final Player player = Player(
    configuration: const PlayerConfiguration(
      title: 'Watch Party',
      bufferSize: 128 * 1024 * 1024,
    ),
  );
  late final VideoController video = VideoController(player);

  final _subs = <StreamSubscription>[];
  Timer? _syncTimer;

  SyncServer? _server;
  SyncClient? _client;
  StreamSubscription? _msgSub;

  RoomStatus status = RoomStatus.idle;
  String? error;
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
  String get myName => settings.name.isEmpty ? (Platform.isAndroid ? 'Mobile' : 'PC') : settings.name;

  // ------------------------------------------------------------- Salon

  /// Crée un salon sur cet appareil (le serveur tourne dans l'app).
  Future<void> host() async {
    await leave();
    _setStatus(RoomStatus.connecting);
    try {
      final server = SyncServer();
      await server.start(port: settings.port);
      _server = server;
      await _connect('127.0.0.1', server.port!, server.code, isHost: true);
    } on SocketException catch (e) {
      await leave();
      error = 'Impossible d\'ouvrir le port ${settings.port} (${e.osError?.message ?? e.message}). '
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
  Future<void> join(String address, String code) async {
    await leave();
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
    _setStatus(RoomStatus.connecting);
    try {
      await _connect(host, port, code.trim().toUpperCase(), isHost: false);
    } on WebSocketException catch (_) {
      _fail('Code incorrect, ou ce n\'est pas un salon Watch Party.');
    } on TimeoutException catch (_) {
      _fail('Le PC de l\'hôte ne répond pas. Vérifie l\'adresse, Tailscale et le pare-feu Windows.');
    } catch (e) {
      _fail('Connexion impossible : $e');
    }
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
    _client = null;
    error = message;
    _setStatus(RoomStatus.idle);
  }

  Future<void> _connect(String host, int port, String code, {required bool isHost}) async {
    final client = SyncClient(host: host, port: port, code: code);
    await client.connect(name: myName, isHost: isHost);
    _client = client;
    _lastHost = host;
    _lastPort = port;
    _lastCode = code;
    error = null;
    _loadedVersion = -1;
    _msgSub = client.messages.listen(_onMessage);
    unawaited(client.done.then((_) {
      if (_client == client) {
        _client = null;
        error = 'Connexion au salon perdue.';
        _setStatus(RoomStatus.lost);
      }
    }));
    _setStatus(RoomStatus.connected);
  }

  Future<void> _disconnectClient() async {
    final c = _client;
    _client = null;
    await _msgSub?.cancel();
    _msgSub = null;
    await c?.close();
  }

  Future<void> leave() async {
    await _disconnectClient();
    await _server?.stop();
    _server = null;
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
      case 'welcome':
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
      case 'chat':
        final m = msg['message'];
        if (m is Map) {
          chat = [...chat, ChatMessage.fromJson(m)];
          if (!chatVisible) unread++;
        }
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
  Future<void> launch(MediaInfo media) async {
    if (inRoom) {
      _client!.send({'type': 'load', 'media': media.toJson()});
    } else {
      _loadedVersion = -1;
      current = media;
      usingRelay = false;
      remote = PlaybackState();
      await player.open(Media(media.url, httpHeaders: media.httpHeaders));
      notifyListeners();
    }
  }

  String _urlFor(MediaInfo media) => usingRelay && _client != null ? _client!.relayUri.toString() : media.url;

  double get _localPosition => player.state.position.inMilliseconds / 1000.0;
  double _expected() => remote.positionAt(_client?.serverNow() ?? 0);

  Future<void> _applyRemote() async {
    final media = remote.media;
    if (media == null || _client == null) return;
    if (remote.version != _loadedVersion) {
      await _openRemote(media);
      return;
    }
    if (_opening || !watching) return;
    final expected = _expected();
    if ((_localPosition - expected).abs() > 1.0) {
      await player.seek(_dur(expected));
    }
    if (remote.playing && !player.state.playing) await player.play();
    if (!remote.playing && player.state.playing) await player.pause();
  }

  Future<void> _openRemote(MediaInfo media, {bool keepSource = false}) async {
    _opening = true;
    _loadedVersion = remote.version;
    final isNew = current?.url != media.url;
    current = media;
    if (!keepSource) usingRelay = !isHost && settings.preferRelay;
    notifyListeners();
    if (isNew) _mediaLoaded.add(media);
    try {
      final start = _expected();
      await player.open(
        Media(_urlFor(media),
            httpHeaders: usingRelay ? null : media.httpHeaders, start: start > 1 ? _dur(start) : null),
        play: false,
      );
      await player.stream.duration
          .firstWhere((d) => d > Duration.zero)
          .timeout(const Duration(seconds: 60));
    } catch (_) {
      // Délai dépassé : on continue, la correction de dérive prendra le relais.
    } finally {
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

  void _onPlayerError(String message) {
    debugPrint('Lecteur : $message');
    // Le lien direct ne passe pas chez l'invité (ex. TorBox refuse une 2e IP) :
    // on bascule automatiquement sur le relais du PC de l'hôte.
    if (inRoom && !isHost && !usingRelay && current != null && player.state.duration == Duration.zero) {
      usingRelay = true;
      _loadedVersion = -1;
      unawaited(_openRemote(current!, keepSource: true));
    }
  }

  void setWatching(bool value) {
    watching = value;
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
      playing ? await player.play() : await player.pause();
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
      updatedAt: _client!.serverNow(),
      version: remote.version,
      by: myName,
    );
    notifyListeners();
  }

  /// Toutes les secondes : rattrape doucement (vitesse ±5 %) les petits écarts,
  /// et saute directement à la bonne position pour les gros.
  Future<void> _correctDrift() async {
    if (!inRoom || !watching || _opening || current == null || remote.media == null) return;
    if (remote.version != _loadedVersion) return;
    if (player.state.buffering || player.state.duration == Duration.zero) {
      if (player.state.rate != 1.0) await player.setRate(1.0);
      return;
    }
    final expected = _expected();
    final d = player.state.duration.inMilliseconds / 1000.0;
    if (d > 0 && expected >= d - 1) return; // fin du film
    drift = _localPosition - expected;
    if (remote.playing != player.state.playing) {
      remote.playing ? await player.play() : await player.pause();
    }
    if (!remote.playing) {
      if (drift.abs() > 0.5) await player.seek(_dur(expected));
      if (player.state.rate != 1.0) await player.setRate(1.0);
    } else if (drift.abs() > 2.5) {
      await player.setRate(1.0);
      await player.seek(_dur(expected + 0.2));
    } else if (drift.abs() > 0.3) {
      final rate = drift > 0 ? 0.95 : 1.05;
      if (player.state.rate != rate) await player.setRate(rate);
    } else if (player.state.rate != 1.0) {
      await player.setRate(1.0);
    }
    notifyListeners();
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

  @override
  void dispose() {
    _syncTimer?.cancel();
    for (final s in _subs) {
      s.cancel();
    }
    unawaited(leave());
    unawaited(player.dispose());
    super.dispose();
  }
}
