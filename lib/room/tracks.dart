part of '../room_controller.dart';

/// Pistes audio et sous-titres illisibles ici : on en choisit d'autres.
extension RoomTracks on RoomController {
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

  // ---------------------------------------------------- Sous-titres

  Future<List<SubtitleSource>> onlineSubtitles() async {
    final m = current;
    if (m == null || m.metaType == null || (m.videoId ?? m.metaId) == null) return const [];
    return addons.subtitles(settings.addons, m.metaType!, m.videoId ?? m.metaId!);
  }

  Future<void> useSubtitle(SubtitleSource s) =>
      player.setSubtitleTrack(SubtitleTrack.uri(s.url, title: s.lang, language: s.lang));

  // ------------------------------------------------- Réglages de lecture

  Future<void> _setMpv(String name, String value) async {
    final native = player.platform;
    if (native is! NativePlayer) return;
    try {
      await native.setProperty(name, value);
    } catch (e) {
      Diag.log('Lecteur : réglage $name impossible ($e)');
    }
  }

  static double _step(double v) => (v * 20).round() / 20; // pas de 50 ms

  /// Décale les sous-titres : positif = plus tard, négatif = plus tôt.
  Future<void> setSubDelay(double seconds) async {
    subDelay = _step(seconds.clamp(-60, 60).toDouble());
    await _setMpv('sub-delay', subDelay.toStringAsFixed(2));
    _notify();
  }

  /// Décale le son (vidéo mal calée, enceinte Bluetooth…).
  Future<void> setAudioDelay(double seconds) async {
    audioDelay = _step(seconds.clamp(-10, 10).toDouble());
    await _setMpv('audio-delay', audioDelay.toStringAsFixed(2));
    _notify();
  }

  /// Nouvelle vidéo : les décalages repartent de zéro.
  void _resetDelays() {
    if (subDelay != 0) unawaited(setSubDelay(0));
    if (audioDelay != 0) unawaited(setAudioDelay(0));
  }

  void setSubtitleScale(double scale) {
    settings.subtitleScale = scale;
    subtitleScale.value = settings.subtitleScale;
  }

  /// Volume gardé pour le prochain lancement (pas le silence : couper le son
  /// reste une action du moment).
  void _rememberVolume(double v) {
    if (v <= 0) return;
    _volumeSave?.cancel();
    _volumeSave = Timer(const Duration(milliseconds: 600), () => settings.volume = v);
  }

  /// Rétablit le son après l'avoir coupé.
  Future<void> unmute() => player.setVolume(settings.volume > 0 ? settings.volume : 100);

  // --------------------------- Écran verrouillé et image dans l'image

  /// Met à jour les commandes du système (Android) et l'image dans l'image
  /// automatique : seulement quand le lecteur est ouvert sur une vidéo.
  void _updateSystemControls() {
    final m = current;
    final show = m != null && watching;
    final playing = player.state.playing;
    if (!show) {
      if (_systemControlsKey != null) {
        _systemControlsKey = null;
        unawaited(MediaControls.clear());
        unawaited(Pip.setAutoEnter(false));
      }
      return;
    }
    final d = player.state.duration;
    // Envoyé quand quelque chose change (le système fait avancer la position
    // tout seul pendant la lecture), et toutes les 30 s pour rester calé.
    final key = '${m.url}|$playing|${d.inSeconds}|${m.nextVideoId}';
    final now = DateTime.now().millisecondsSinceEpoch;
    if (key == _systemControlsKey && now - _systemControlsAt < 30000) return;
    if (_systemControlsKey == null && MediaControls.supported && settings.raw('askedNotifications') == null) {
      settings.setRaw('askedNotifications', '1');
      unawaited(MediaControls.askPermission());
    }
    _systemControlsKey = key;
    _systemControlsAt = now;
    unawaited(
      MediaControls.update(
        title: m.name ?? m.title,
        subtitle: m.episodeLabel ?? (inRoom ? 'Choupiflix · en salon' : 'Choupiflix'),
        playing: playing,
        position: player.state.position,
        duration: d,
        hasNext: m.nextVideoId != null,
      ),
    );
    final w = player.state.width, h = player.state.height;
    unawaited(Pip.setAutoEnter(playing, width: w ?? 16, height: h ?? 9));
  }

  /// Bouton de l'écran verrouillé, de la notification ou de l'image dans l'image.
  void _onSystemAction(String action, int? positionMs) {
    switch (action) {
      case 'play':
        if (!player.state.playing) unawaited(togglePlay());
      case 'pause':
        if (player.state.playing) unawaited(togglePlay());
      case 'rewind':
        unawaited(seekBy(-10));
      case 'forward':
        unawaited(seekBy(10));
      case 'seek':
        if (positionMs != null) unawaited(seekTo(Duration(milliseconds: positionMs)));
      case 'next':
        unawaited(playNext());
    }
    _systemControlsKey = null; // renvoie l'état tout de suite
    Timer(const Duration(milliseconds: 300), _updateSystemControls);
  }
}
