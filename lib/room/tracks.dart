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
}
