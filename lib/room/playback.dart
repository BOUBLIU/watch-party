part of '../room_controller.dart';

/// Lecture : ouvrir la vidéo du salon, actions (lecture, pause, avance), synchro.
extension RoomPlayback on RoomController {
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
      // Coupure en pleine vidéo (serveur TorBox qui ne répond plus) : on se
      // reconnecte pendant ~2 min avant d'abandonner, au lieu de ~10 s (réglage
      // de mpv par défaut). La mémoire tampon couvre une bonne partie de l'attente.
      'stream-lavf-o': 'reconnect=1,reconnect_streamed=1,reconnect_on_network_error=1,reconnect_delay_max=120',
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
      // Décodage « compatible » ou logiciel : pas besoin de brancher la carte
      // graphique en direct. Sans ça, mpv l'essaie à la première vidéo et échoue
      // (« dxva2-egl: Failed to create EGL surface »), ce qui retarde l'ouverture.
      if (settings.hwdec != HwDecode.direct) 'gpu-hwdec-interop': 'no',
    };
    for (final e in props.entries) {
      try {
        await native.setProperty(e.key, e.value);
      } catch (_) {
        // Réglage inconnu de cette version de libmpv : la lecture marche sans.
      }
    }
  }

  /// Signale au salon qu'on charge (après 0,7 s, pour ignorer les micro-coupures),
  /// afin qu'il mette tout le monde en pause le temps de rattraper.
  void _onBuffering(bool buffering) {
    _bufferingDebounce?.cancel();
    if (current == null) return; // pas de film : c'est YouTube qui dit s'il charge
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

  // ------------------------------------------------------ Lecture

  /// Lance un média : pour tout le salon si on est connecté, sinon en solo.
  /// [startAt] : position de départ en secondes (pour « Reprendre »).
  Future<void> launch(MediaInfo media, {double startAt = 0}) async {
    _saveProgress();
    // Choix fait à la main : les sources essayées automatiquement sont oubliées.
    _triedSources.remove(media.videoId ?? media.metaId ?? media.url);
    _openRetries = 0;
    if (inRoom) {
      // Le salon démarre tout seul dès que tout le monde a ouvert la vidéo.
      _client!.send({'type': 'load', 'media': media.toJson(), 'position': startAt});
    } else {
      _loadedVersion = -1;
      _resetDelays();
      current = media;
      usingRelay = false;
      remote = PlaybackState();
      await player.open(
        Media(media.url, httpHeaders: media.httpHeaders, start: startAt > 1 ? RoomController._dur(startAt) : null),
      );
      _notify();
    }
  }

  /// Mémorise où on en est (toutes les 10 s, à la pause, en quittant le lecteur).
  void _saveProgress() {
    final m = current;
    final d = player.state.duration;
    if (m == null || d == Duration.zero || _opening) return;
    library.record(m, _localPosition, d.inMilliseconds / 1000.0);
  }

  /// Lien à ouvrir : celui du salon, ou le relais du PC de l'hôte (choisi, ou
  /// imposé quand l'hôte ne peut pas partager le lien sans sa clé TorBox).
  String _urlFor(MediaInfo media) =>
      (usingRelay || media.url == LinkSecrets.relayOnly) && _client != null ? _client!.relayUri.toString() : media.url;

  /// Le salon impose le relais pour ce média.
  bool _relayOnly(MediaInfo media) => !isHost && media.url == LinkSecrets.relayOnly;

  /// Dit au salon que la vidéo de cette version est ouverte ici (le départ
  /// attend que tout le monde le soit). Vérifié toutes les 0,5 s.
  void _reportReady() {
    final c = _client;
    if (c == null || !inRoom || _opening || current == null) return;
    if (remote.media == null || remote.version != _loadedVersion) return;
    if (player.state.duration == Duration.zero) return;
    final mark = '${identityHashCode(c)}:$_loadedVersion';
    if (_readySent == mark) return;
    _readySent = mark;
    c.send({'type': 'ready', 'version': _loadedVersion});
  }

  double get _localPosition => player.state.position.inMilliseconds / 1000.0;

  double _expected() => remote.positionAt(_client?.serverNow() ?? 0);

  Future<void> _applyRemote() async {
    final media = remote.media;
    if (media?.youtubeId == null) youtube.clear();
    if (media == null || _client == null) return;
    if (media.youtubeId != null) {
      _loadedVersion = -1; // ce n'est pas un film : sa synchro ne suit plus
      // [current] : un film lancé seul·e, que la vidéo du salon remplace.
      if (youtube.apply() || current != null) {
        _closeFilm();
        _mediaLoaded.add(media);
      }
      return;
    }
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
    // Une action (avance, pause…) vient d'arriver : on se cale tout de suite.
    await sync.apply();
  }

  /// Une vidéo YouTube prend la place du film : il s'arrête, position gardée.
  void _closeFilm() {
    _saveProgress();
    library.flush();
    _bufferingDebounce?.cancel();
    current = null;
    usingRelay = false;
    // Encore en train de s'ouvrir : [_openRemote] l'arrête à la fin.
    if (!_openRunning) unawaited(player.stop());
    _notify();
  }

  /// Toutes les 0,5 s, comme [_correctDrift].
  Future<void> _followYoutube() async {
    try {
      await youtube.tick();
    } catch (e) {
      Diag.log('Synchro YouTube : correction impossible (${e.runtimeType})');
    }
  }

  /// Ouvre le média du salon. Les ouvertures sont faites UNE À LA FOIS : si on
  /// relance pendant qu'une vidéo charge encore, on attend la fin puis on ouvre
  /// seulement la dernière demandée (ouvrir en rafale faisait planter le lecteur).
  Future<void> _openRemote(MediaInfo media, {bool keepSource = false}) async {
    _saveProgress();
    _opening = true;
    _loadedVersion = remote.version;
    current = media;
    if (!keepSource) {
      _resetDelays();
      usingRelay = !isHost && (settings.preferRelay || media.url == LinkSecrets.relayOnly);
      _openRetries = 0;
    }
    _notify();
    // Nouveau lancement (même si c'est le même film / le même lien) : on ouvre
    // le lecteur. Seule une réouverture technique (bascule relais) ne le fait pas.
    if (!keepSource) _mediaLoaded.add(media);
    if (_openRunning) {
      _openAgain = true;
      return;
    }
    _openRunning = true;
    var timedOut = false;
    try {
      do {
        _openAgain = false;
        _openFailed = false;
        timedOut = false;
        final m = current;
        if (m == null) break; // YouTube lancé entre-temps
        Diag.log('Ouverture : ${m.title} (${usingRelay ? 'relais' : 'direct'}, ${isHost ? 'hôte' : 'invité'})');
        try {
          final start = _expected();
          final deadline = DateTime.now().add(RoomController.openLimit);
          await player
              .open(
                Media(
                  _urlFor(m),
                  httpHeaders: usingRelay || _relayOnly(m) ? null : m.httpHeaders,
                  start: start > 1 ? RoomController._dur(start) : null,
                ),
                play: false,
              )
              .timeout(RoomController.openLimit);
          // Attend que la vidéo soit prête (ou qu'une nouvelle ouverture soit
          // demandée), au plus [RoomController.openLimit] en tout.
          while (player.state.duration == Duration.zero &&
              !_openAgain &&
              !_openFailed &&
              current != null &&
              DateTime.now().isBefore(deadline)) {
            await Future<void>.delayed(const Duration(milliseconds: 100));
          }
          timedOut = player.state.duration == Duration.zero && !_openAgain && !_openFailed;
        } on TimeoutException {
          timedOut = !_openAgain;
        } catch (e) {
          Diag.log('Ouverture impossible : $e');
        }
      } while (_openAgain);
    } finally {
      _openRunning = false;
      _opening = false;
    }
    if (current == null) {
      unawaited(player.stop());
      return;
    }
    _notify();
    // Lien mort (rien au bout de 25 s) : on n'insiste pas.
    if (timedOut && current != null) {
      final m = current!;
      Diag.log('Ouverture : rien après ${RoomController.openLimit.inSeconds} s, on abandonne ce lien');
      if (inRoom && !isHost && !usingRelay) {
        // Le lien direct ne répond pas chez l'invité·e : on passe par le PC de l'hôte.
        usingRelay = true;
        _loadedVersion = -1;
        unawaited(_openRemote(m, keepSource: true));
        return;
      }
      // Pas de nouvel essai du même lien : directement une autre source.
      _openRetries = 2;
      _openFailed = false;
      _openFailure(m);
      return;
    }
    // Le lien n'a pas pu s'ouvrir pendant le chargement : nouvel essai, puis autre source.
    if (_openFailed && current != null) {
      _openFailed = false;
      _openFailure(current!);
      return;
    }
    await _applyRemote();
  }

  /// Invité : bascule entre le lien direct et le relais via le PC de l'hôte.
  Future<void> setRelay(bool relay) async {
    settings.preferRelay = relay;
    if (current == null || isHost || !inRoom || relay == usingRelay) return;
    // Lien que seul le PC de l'hôte peut ouvrir : on reste sur le relais.
    if (!relay && _relayOnly(current!)) return;
    usingRelay = relay;
    _loadedVersion = -1;
    await _openRemote(current!, keepSource: true);
  }

  void _onPlayerError(String message) {
    Diag.log('Erreur lecteur : $message');
    final network = RegExp(r'Failed to open|tcp:|tls:|https?:|HTTP|403|404|Connection', caseSensitive: false);
    if (network.hasMatch(message)) _lastNetworkError = DateTime.now().millisecondsSinceEpoch;
    // Le lien ne s'ouvre pas (serveur TorBox qui ne répond pas, -138 = délai
    // dépassé) : on réessaie tout seul, deux fois, au même endroit, puis on
    // passe à une autre source.
    final openFailed = message.startsWith('Failed to open');
    final m = current;
    if (openFailed && m != null && (!inRoom || isHost || usingRelay)) {
      // Pendant une ouverture : traité à la fin de celle-ci (voir _openRemote).
      if (_opening) {
        _openFailed = true;
      } else {
        _openFailure(m);
      }
      return;
    }
    // Le lien direct ne passe pas chez l'invité (ex. TorBox refuse une 2e IP) :
    // on bascule automatiquement sur le relais du PC de l'hôte.
    // Seulement pour une vraie erreur réseau / d'accès : une piste audio non
    // gérée (ex. TrueHD) ou un sous-titre ne se règlent pas en passant par l'hôte.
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

  /// [m] ne s'ouvre pas : deux nouveaux essais au même endroit, puis une
  /// autre source (hôte ou seul·e) ou un message (invité·e sur le relais).
  void _openFailure(MediaInfo m) {
    if (_openRetries < 2) {
      _openRetries++;
      Diag.log('Nouvelle tentative d\'ouverture ($_openRetries/2)');
      final at = inRoom ? 0.0 : _switchPosition(m);
      Timer(const Duration(seconds: 3), () {
        if (current?.url != m.url) return;
        if (inRoom) {
          _loadedVersion = -1;
          unawaited(_openRemote(m, keepSource: true));
        } else {
          unawaited(
            player.open(Media(m.url, httpHeaders: m.httpHeaders, start: at > 1 ? RoomController._dur(at) : null)),
          );
        }
      });
    } else if (_canSwitchSource) {
      _openRetries = 0;
      unawaited(_switchSource('ne s\'ouvre pas'));
    } else {
      onNotice?.call('La source ne répond pas. Choisis-en une autre sur la fiche (bouton « Sources »).');
    }
  }

  void setWatching(bool value) {
    scheduleMicrotask(_updateSystemControls);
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
    _notify();
  }

  /// Toutes les 0,5 s : corrige l'écart avec le salon.
  Future<void> _correctDrift() async {
    try {
      if (await sync.correct()) driftNotifier.value = sync.drift;
    } catch (e) {
      Diag.log('Synchro : correction impossible ($e)');
    }
  }
}
