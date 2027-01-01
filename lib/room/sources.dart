part of '../room_controller.dart';

/// Changements de source au-delà desquels on laisse la main (évite d'essayer
/// toute la liste quand c'est TorBox entier qui ne répond plus).
const _maxSourceSwitches = 3;

/// Chargement sans fin au-delà duquel la source est considérée comme bloquée.
const _stallLimitMs = 90 * 1000;

/// Préparation de l'épisode suivant à partir de cette part de l'épisode.
const _prepareNextFrom = 0.85;

/// Sources : passer tout seul à une autre quand celle-ci ne répond plus, et
/// préparer l'épisode suivant à l'avance.
extension RoomSources on RoomController {
  /// En salon, c'est le PC de l'hôte qui change de source pour tout le monde ;
  /// seul·e, c'est cet appareil.
  bool get _canSwitchSource => current != null && (!inRoom || isHost);

  static int _now() => DateTime.now().millisecondsSinceEpoch;

  /// Toutes les 2 s : note la dernière position qui lisait bien, repère une
  /// source bloquée (chargement sans fin), et prépare l'épisode suivant.
  void _watchSource() {
    final m = current;
    if (m == null || _opening) {
      _stalledSince = 0;
      return;
    }
    final d = player.state.duration.inMilliseconds / 1000.0;
    final pos = _localPosition;
    if (d > 0 && !player.state.buffering && pos > 1) _lastGood = (video: m.videoId ?? m.url, position: pos);

    // Pas encore ouverte (lien mort, seul·e) : abandon au bout de 25 s ;
    // ouverte mais bloquée en chargement : au bout de 90 s.
    final notOpen = player.state.duration == Duration.zero;
    final stuck = (player.state.buffering || notOpen) && (watching || player.state.playing);
    final limit = notOpen ? RoomController.openLimit.inMilliseconds : _stallLimitMs;
    if (!stuck) {
      _stalledSince = 0;
    } else if (_stalledSince == 0) {
      _stalledSince = _now();
    } else if (_now() - _stalledSince > limit && _canSwitchSource) {
      _stalledSince = 0;
      unawaited(_switchSource(notOpen ? 'pas ouverte après 25 s' : 'bloquée depuis 90 s'));
    }

    final next = m.nextVideoId;
    if (next != null &&
        d > 0 &&
        pos / d >= _prepareNextFrom &&
        _nextFailedFor != next &&
        preparedNext == null &&
        _preparingNext == null) {
      unawaited(prepareNext());
    }
  }

  /// La vidéo s'est arrêtée bien avant la fin juste après une coupure réseau :
  /// la source a lâché en route.
  void _checkEarlyEnd() {
    final m = current;
    final g = _lastGood;
    final d = player.state.duration.inMilliseconds / 1000.0;
    if (m == null || g == null || d <= 0 || g.video != (m.videoId ?? m.url)) return;
    final recentError = _now() - _lastNetworkError < 3 * 60 * 1000;
    if (g.position < d - 120 && recentError && _canSwitchSource) {
      unawaited(_switchSource('coupée en pleine vidéo'));
    }
  }

  /// Où reprendre avec la nouvelle source : la position du salon, ou seul·e
  /// la dernière position qui lisait bien.
  double _switchPosition(MediaInfo m) {
    if (inRoom) return remote.positionAt(_client?.serverNow() ?? 0);
    final g = _lastGood;
    return g != null && g.video == (m.videoId ?? m.url) ? g.position : _localPosition;
  }

  /// Passe à la source suivante du classement, de la même version si
  /// possible, au même endroit (pour tout le salon). Renvoie vrai si une
  /// nouvelle source a été lancée.
  Future<bool> _switchSource(String why) async {
    final m = current;
    if (m == null || _switchingSource || !_canSwitchSource) return false;
    final type = m.metaType, id = m.videoId ?? m.metaId;
    if (type == null || id == null) {
      onNotice?.call('La source ne répond pas. Choisis-en une autre sur la fiche (bouton « Sources »).');
      return false;
    }
    final tried = _triedSources.putIfAbsent(id, () => <String>{})..add(m.sourceKey);
    if (tried.length > _maxSourceSwitches) {
      Diag.log('Source : $why, ${tried.length - 1} sources essayées, on s\'arrête');
      onNotice?.call(
        'Aucune source ne répond pour l\'instant. Réessaie dans un moment, ou choisis-en une sur la fiche.',
      );
      return false;
    }
    _switchingSource = true;
    final at = _switchPosition(m);
    // Seul·e : on regardait. En salon : on reprend sauf si quelqu'un avait mis pause.
    final resume = !inRoom || remote.playing || remote.waitingFor != null;
    Diag.log('Source : $why, recherche d\'une autre source (${tried.length}/$_maxSourceSwitches)');
    onNotice?.call('La source ne répond pas : passage à une autre…');
    try {
      final res = await findStreams(type, id, fresh: true);
      // Quelqu'un a lancé autre chose pendant la recherche : on ne touche à rien.
      if (current?.url != m.url) return false;
      final next = res == null
          ? null
          : replacementSource(
              res.streams,
              failedUrl: m.sourceKey,
              tried: tried,
              pref: settings.quality,
              frenchFirst: settings.frenchFirst,
              // Même version : celle choisie pour la série, sinon celle du lien lu
              // (le lien final garde le nom du fichier).
              preferGroup:
                  (m.metaId == null || type != 'series' ? null : settings.sourceGroup(m.metaId!)) ??
                  SourcePicker.groupFromUrl(m.url),
            );
      if (next == null) {
        Diag.log('Source : aucune autre source');
        onNotice?.call('Aucune autre source pour l\'instant. Réessaie dans un moment, ou choisis-en une sur la fiche.');
        return false;
      }
      Diag.log('Source : passage à ${SourcePicker.release(next)} (à ${at.round()} s)');
      final media = m.withSource(next.url!, next.httpHeaders, origin: next.url);
      if (inRoom) {
        // Le serveur relance la vidéo chez tout le monde, au même endroit, et
        // reprend dès que tout le monde l'a ouverte (sauf si on était en pause).
        _client!.send({'type': 'load', 'media': media.toJson(), 'position': at, 'autoplay': resume});
      } else {
        current = media;
        _openRetries = 0;
        await player.open(
          Media(media.url, httpHeaders: media.httpHeaders, start: at > 1 ? RoomController._dur(at) : null),
        );
        _notify();
      }
      return true;
    } catch (e) {
      Diag.log('Source : recherche impossible ($e)');
      onNotice?.call('La source ne répond pas. Choisis-en une autre sur la fiche (bouton « Sources »).');
      return false;
    } finally {
      _switchingSource = false;
    }
  }

  // ---------------------------------------------------- Épisode suivant

  /// Épisode suivant de la série en cours, déjà prêt (source trouvée).
  MediaInfo? get preparedNext {
    final m = current, p = _preparedNext;
    return m != null && p != null && p.videoId == m.nextVideoId ? p.media : null;
  }

  /// La source de l'épisode suivant est en cours de recherche.
  bool get preparingNext => _preparingNext != null;

  /// Cherche à l'avance la source de l'épisode suivant (même version que
  /// l'épisode en cours si possible). null si impossible.
  Future<MediaInfo?> prepareNext() {
    final m = current;
    final nextId = m?.nextVideoId;
    if (m == null || nextId == null || m.metaId == null) return Future.value(null);
    final ready = preparedNext;
    if (ready != null) return Future.value(ready);
    return _preparingNext ??= _prepareNext(m, nextId).whenComplete(() => _preparingNext = null);
  }

  Future<MediaInfo?> _prepareNext(MediaInfo m, String nextId) async {
    try {
      final meta = await addons.meta('series', m.metaId!);
      final ep = meta?.videos.where((v) => v.id == nextId).firstOrNull;
      if (meta == null || ep == null) throw StateError('épisode introuvable');
      final res = await findStreams('series', nextId);
      final ranked = res == null
          ? const <StreamSource>[]
          : SourcePicker.rank(
              res.streams,
              pref: settings.quality,
              frenchFirst: settings.frenchFirst,
              // La version qui lit bien en ce moment d'abord (elle a pu changer
              // automatiquement), sinon celle choisie sur la fiche.
              preferGroup:
                  SourcePicker.groupFromUrl(m.url) ??
                  SourcePicker.groupFromUrl(m.sourceKey) ??
                  settings.sourceGroup(meta.id),
            );
      if (ranked.isEmpty) throw StateError('aucune source');
      final media = mediaFor(meta, ranked.first, nextId, ep);
      _preparedNext = (videoId: nextId, media: media);
      Diag.log('Épisode suivant prêt : ${media.episodeLabel} (${SourcePicker.release(ranked.first)})');
      _notify();
      return media;
    } catch (e) {
      _nextFailedFor = nextId;
      Diag.log('Épisode suivant : préparation impossible ($e)');
      return null;
    }
  }

  /// Lance l'épisode suivant (pour tout le salon si on est connectés), là où
  /// on s'était arrêté s'il a déjà été commencé.
  Future<bool> playNext() async {
    final m = current;
    final nextId = m?.nextVideoId;
    if (m == null || nextId == null) return false;
    if (_nextFailedFor == nextId) _nextFailedFor = null;
    final media = await prepareNext();
    if (media == null) {
      onNotice?.call('Épisode suivant introuvable pour l\'instant. Choisis-le sur la fiche.');
      return false;
    }
    final entry = media.metaId == null ? null : library.entryFor(media.metaId!);
    final startAt = entry != null && entry.videoId == nextId && !entry.finished ? entry.position : 0.0;
    await launch(media, startAt: startAt);
    return true;
  }

  // ------------------------------------------- Compte à rebours de fin

  /// Durée du compte à rebours avant l'épisode suivant.
  static const nextCountdown = Duration(seconds: 10);

  /// Le compte à rebours de fin d'épisode doit-il s'afficher ? (dernières
  /// secondes ou vidéo terminée, s'il y a un épisode suivant et qu'il n'a pas
  /// été refusé).
  bool get nextCountdownDue {
    final m = current;
    final next = m?.nextVideoId;
    final d = player.state.duration;
    if (m == null || next == null || d == Duration.zero || _opening) return false;
    if (_nextCancelledFor == (m.videoId ?? m.url)) return false;
    final left = d - player.state.position;
    return player.state.completed || left <= nextCountdown;
  }

  /// Compte à rebours arrêté pour l'instant : vidéo en pause, ou écran
  /// « Noter » ouvert ici ou chez l'autre (il reprend ensuite où il en était).
  bool get nextCountdownHeld {
    final m = current;
    if (m == null) return false;
    if (!player.state.playing && !player.state.completed) return true;
    if (_localNextHold) return true;
    return inRoom && _nextHoldsFor == (m.videoId ?? m.url) && _nextHolds.isNotEmpty;
  }

  /// Retient (ou relâche) le compte à rebours pendant qu'on note, pour tout le salon.
  void holdNextCountdown(bool hold) {
    final m = current;
    _localNextHold = hold;
    if (m != null && inRoom) _client?.send({'type': 'nextHold', 'videoId': m.videoId ?? m.url, 'hold': hold});
    _notify();
  }

  /// « Pas maintenant » : arrête le compte à rebours, pour tout le salon.
  void cancelNextCountdown() {
    final m = current;
    if (m == null) return;
    final id = m.videoId ?? m.url;
    _nextCancelledFor = id;
    if (inRoom) _client?.send({'type': 'nextCancel', 'videoId': id});
    _notify();
  }

  /// Qui lance l'épisode suivant à la fin du compte : le PC de l'hôte (ou cet
  /// appareil seul·e), pour ne pas le lancer deux fois. L'invité·e le lance
  /// quand même si l'hôte ne l'a pas fait quelques secondes après.
  bool get launchesNext => !inRoom || isHost;
}
