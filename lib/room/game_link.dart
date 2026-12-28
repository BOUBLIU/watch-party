part of '../room_controller.dart';

/// Jeu : demandes au serveur du jeu, identité de l'appareil, fin d'épisode.
extension RoomGame on RoomController {
  Future<GameEngine> _loadEngine() async {
    final dir = await getApplicationSupportDirectory();
    final store = GameStore(
      File('${dir.path}/choupiflix-jeu.json'),
      // Une copie contenant les joueurs du mode test n'est pas votre historique.
      isForeign: (d) =>
          d.players.containsKey(RoomController.testMeId) || d.players.containsKey(RoomController.testPartnerId),
    );
    final engine = GameEngine(data: store.load());
    store
      ..onLog = Diag.log
      ..onSaveFailing = (message) {
        Diag.log('Jeu : $message');
        storeWarning.value = null; // pour que le même message s'affiche à nouveau
        storeWarning.value = message;
      };
    _store = store;
    if (store.warning != null) {
      Diag.log('Jeu : ${store.warning}');
      storeWarning.value = store.warning;
    }
    return engine;
  }

  /// Dossier où l'export est écrit (Téléchargements sur PC).
  Future<Directory> _exportDir() async {
    if (!Platform.isAndroid) {
      final d = await getDownloadsDirectory();
      if (d != null) return d;
    }
    return getApplicationDocumentsDirectory();
  }

  /// Sauvegardes du jeu disponibles sur le PC de l'hôte : copies datées puis
  /// exports trouvés dans le dossier des téléchargements.
  Future<List<GameBackup>> gameBackups() async {
    final store = _store;
    if (store == null) return const [];
    final out = [...store.backups()];
    try {
      final dir = await _exportDir();
      for (final f in dir.listSync().whereType<File>()) {
        final name = f.uri.pathSegments.last;
        if (name.startsWith('choupiflix-jeu') && name.endsWith('.json')) out.add(GameBackup(f, f.lastModifiedSync()));
      }
    } catch (_) {
      // Dossier des exports absent ou illisible : aucune sauvegarde exportée à proposer.
    }
    return out;
  }

  /// Exporte l'historique du jeu dans un fichier (sur le PC de l'hôte).
  Future<File> exportGame() async {
    final store = _store, engine = _engine;
    if (store == null || engine == null || !isHost || testMode) throw GameError('Seul le PC de l\'hôte garde le jeu.');
    final dir = await _exportDir();
    return store.export(engine.data, File('${dir.path}/${store.exportName()}'));
  }

  /// Remplace l'historique du jeu par [source] (le fichier actuel est gardé à côté).
  Future<void> importGame(File source) async {
    final store = _store, engine = _engine;
    if (store == null || engine == null || !isHost || testMode) throw GameError('Seul le PC de l\'hôte garde le jeu.');
    try {
      engine.restore(store.import(source));
    } on FormatException catch (e) {
      throw GameError('Fichier illisible : ${e.message}');
    }
    Diag.log('Jeu : sauvegarde importée (${source.uri.pathSegments.last})');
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

  /// Cet appareil devient celui de [id] (mêmes points, notes, paris…).
  Future<void> chooseIdentity(String id) async {
    identityChoices = null;
    settings.userId = id;
    gameView.value = null;
    _notify();
    await reconnect();
  }

  /// Ignore la question : cet appareil regarde sans participer au jeu.
  void skipIdentity() {
    identityChoices = null;
    _notify();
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
      reportEnd().catchError((Object e) {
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
}
