part of '../room_controller.dart';

/// Tout garder chez l'hôte : sauvegardes, journal, sources, swipe hors ligne.
extension RoomHostLink on RoomController {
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
    } catch (_) {
      // Hôte injoignable : diagSentLast ne bouge pas, ces lignes repartent au prochain envoi.
    }
  }

  /// Sources pour un titre : cherchées par le PC de l'hôte quand le salon est
  /// ouvert (son addon, sa connexion), sinon avec l'addon de cet appareil.
  /// null : aucun moyen d'en chercher (pas de salon ni d'addon). [fresh] :
  /// sans les sources gardées quelques minutes (une source vient de lâcher).
  Future<StreamResults?> findStreams(String type, String videoId, {bool fresh = false}) async {
    if (inRoom && !isHost) {
      try {
        final r = await game('host.streams', {'type': type, 'id': videoId, if (fresh) 'fresh': true}) as Map;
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
    return addons.streams(settings.addons, type, videoId, fresh: fresh);
  }

  /// Cherche les sources en avance (fiche ouverte) : « Lecture » les trouvera
  /// prêtes. Rien n'est affiché, et un échec sera simplement refait au clic.
  void prefetchStreams(String type, String videoId) {
    unawaited(findStreams(type, videoId).then<void>((_) {}, onError: (Object e) => Diag.log('Sources en avance : $e')));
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

  /// Avant de quitter pour installer une mise à jour : tout est enregistré,
  /// puis le salon est fermé proprement (l'invitée se reconnectera toute seule).
  Future<void> prepareForUpdate() async {
    _saveProgress();
    library.flush();
    if (_engine != null) _store?.saveNow(_engine!.data);
    if (_testEngine != null) _testStore?.saveNow(_testEngine!.data);
    await leave();
  }
}
