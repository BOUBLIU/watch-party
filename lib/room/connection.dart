part of '../room_controller.dart';

/// Une tentative de connexion a été dépassée par une plus récente (nouvel
/// essai, « Arrêter », départ du salon) : elle a fermé sa propre connexion et
/// ne touche plus à rien.
class _StaleAttempt implements Exception {
  const _StaleAttempt();
}

/// Salon : créer, rejoindre, se reconnecter, et les messages reçus.
extension RoomConnection on RoomController {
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
    _notify();
  }

  Future<HostServices> _hostServices() async => hostServices ??= HostServices(
    dir: await getApplicationSupportDirectory(),
    addonUrls: () => settings.addons,
    // Même cache de sources que cet appareil : une recherche de l'invitée
    // et celle de l'hôte sur le même titre n'en font qu'une.
    addons: addons,
  );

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
    final gen = _joinGen;
    _setStatus(RoomStatus.connecting);
    SyncServer? started;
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
        allowLocalNetwork: () => settings.allowLocalNetwork,
      )..onVersionMismatch = (name, protocol) => _versionMismatch(protocol, peer: name);
      // Le serveur branche ses envois ; on ajoute la sauvegarde sur disque.
      _wireSaves(engine, store);
      await server.start(port: settings.port);
      started = server;
      if (gen != _joinGen) throw const _StaleAttempt();
      _server = server;
      await _connect('127.0.0.1', server.port!, server.code, isHost: true, gen: gen);
    } on _StaleAttempt {
      // Le salon ouvert par cette tentative n'est plus le bon : on le ferme.
      if (_server != started) await started?.stop();
    } on SocketException catch (e) {
      if (gen != _joinGen) return;
      await leave();
      error =
          'Impossible d\'ouvrir le port ${settings.port} (${e.osError?.message ?? e.message}). '
          'Change de port dans les réglages.';
      _notify();
    } catch (e) {
      if (gen != _joinGen) return;
      await leave();
      error = 'Impossible de créer le salon : $e';
      _notify();
    }
  }

  /// Rejoint le salon d'un autre appareil. [address] accepte `100.x.y.z`,
  /// `mon-pc.tailnet.ts.net`, ou `adresse:port`.
  Future<void> join(String address, String code, {bool retry = false}) async {
    if (testMode) return _startTest();
    _retryTimer?.cancel();
    await leave();
    final gen = ++_joinGen;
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
      _notify();
      return;
    }
    settings.lastHost = address;
    settings.lastCode = code;
    _setStatus(retry ? RoomStatus.searching : RoomStatus.connecting);
    try {
      await _connect(host, port, code.trim().toUpperCase(), isHost: false, gen: gen);
      _autoRetry = false;
      badCode = false;
      return;
    } on _StaleAttempt {
      return;
    } on WebSocketException catch (e) {
      if (gen != _joinGen) return;
      if (JoinDiagnosis.badCode(e)) {
        // Mauvais code : inutile de réessayer en boucle.
        _autoRetry = false;
        badCode = true;
        _fail(
          'Le code du salon a changé. Demande une nouvelle invitation à l\'hôte '
          '(Regarder ensemble → Copier l\'invitation), puis appuie sur « Coller l\'invitation ».',
        );
        return;
      }
      // Autre réponse, ou échange coupé : on réessaie comme si l'hôte ne répondait pas.
      if (!await _joinFailed(e, host, port, gen)) return;
    } on TimeoutException catch (e) {
      if (!await _joinFailed(e, host, port, gen)) return;
    } on SocketException catch (e) {
      if (!await _joinFailed(e, host, port, gen)) return;
    } catch (e) {
      if (gen != _joinGen) return;
      // Le type seulement : le texte de certaines erreurs contient l'adresse avec le code.
      _fail('Connexion impossible (${e.runtimeType}).');
    }
    if (_autoRetry) _scheduleRetry();
  }

  /// Le PC de l'hôte ne répond pas : on cherche pourquoi (Tailscale de cet
  /// appareil, PC de l'hôte hors ligne, salon fermé ou sur un autre port) pour
  /// le dire, et on relance Tailscale s'il est tombé. Faux si une autre
  /// tentative a pris la main entre-temps.
  Future<bool> _joinFailed(Object e, String host, int port, int gen) async {
    final report = JoinDiagnosis.hostAnswered(e) ? null : await Tailscale.report();
    if (gen != _joinGen) return false;
    final d = JoinDiagnosis.of(e, report, host);
    final auto = settings.autoTailscale;
    if (d.problem == JoinProblem.myTailscale && auto) unawaited(Tailscale.recover());
    _fail(d.message(port, autoTailscale: auto), detail: d.detail(host, port));
    return true;
  }

  /// Réessaie de rejoindre le salon toutes les 8 s, sans rien demander.
  void _scheduleRetry() {
    _retryTimer?.cancel();
    status = RoomStatus.searching;
    _notify();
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
    _joinGen++;
    _retryTimer?.cancel();
    _autoRetry = false;
    error = null;
    _setStatus(RoomStatus.idle);
  }

  Future<void> reconnect() async {
    if (_lastHost == null || _lastCode == null) return;
    if (_server != null) {
      // Deux reconnexions en même temps : seule la dernière garde sa connexion.
      final gen = ++_joinGen;
      await _disconnectClient();
      final server = _server;
      if (server == null) return; // salon fermé entre-temps
      _setStatus(RoomStatus.connecting);
      try {
        await _connect('127.0.0.1', server.port!, server.code, isHost: true, gen: gen);
      } on _StaleAttempt {
        return;
      } catch (e) {
        if (gen != _joinGen) return;
        _fail('$e');
      }
    } else {
      await join('$_lastHost:$_lastPort', _lastCode!);
    }
  }

  /// [detail] : écrit au journal seulement (adresse, port, état de Tailscale).
  void _fail(String message, {String? detail}) {
    Diag.log('Salon : $message${detail == null ? '' : ' ($detail)'}');
    _client = null;
    error = message;
    _setStatus(RoomStatus.idle);
  }

  /// [gen] : la tentative ([_joinGen]) qui se connecte. Si une autre l'a
  /// dépassée pendant l'attente, elle ferme sa connexion et lève [_StaleAttempt].
  Future<void> _connect(String host, int port, String code, {required bool isHost, required int gen}) async {
    final client = SyncClient(host: host, port: port, code: code);
    try {
      await client.connect(name: myName, isHost: isHost, userId: userId);
    } catch (_) {
      if (gen != _joinGen) throw const _StaleAttempt();
      rethrow;
    }
    if (gen != _joinGen) {
      await client.close();
      throw const _StaleAttempt();
    }
    _client = client;
    _lastHost = host;
    _lastPort = port;
    _lastCode = code;
    error = null;
    _loadedVersion = -1;
    youtube.reconnected();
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
    _joinGen++;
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
    _notify();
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
      case 'nextCancel':
        final v = msg['videoId'];
        if (v is String) _nextCancelledFor = v;
      case 'nextHold':
        final v = msg['videoId'], by = msg['by'];
        if (v is! String || by is! String) return;
        if (_nextHoldsFor != v) {
          _nextHoldsFor = v;
          _nextHolds.clear();
        }
        msg['hold'] == true ? _nextHolds.add(by) : _nextHolds.remove(by);
      case 'reaction':
        _reactions.add(((msg['from'] as String?) ?? '', (msg['emoji'] as String?) ?? ''));
    }
    _notify();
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
    _notify();
  }

  /// Texte d'invitation à envoyer (une seule fois) : adresse et code du salon.
  /// L'adresse donnée suit la règle du salon : Tailscale, ou le réseau local
  /// seulement s'il est autorisé (une adresse refusée ne servirait à rien).
  Future<String> invitation() async {
    final addresses = [
      for (final a in await RoomController.localAddresses())
        if (settings.allowLocalNetwork || a.$2.startsWith('Tailscale')) a,
    ];
    final code = roomCode ?? settings.roomCode;
    if (addresses.isEmpty) {
      return 'Rejoins mon salon Choupiflix 🍿\nAdresse : ? (Tailscale n\'est pas connecté sur ce PC)\nCode : $code';
    }
    return 'Rejoins mon salon Choupiflix 🍿\nAdresse : ${addresses.first.$1}:$port\nCode : $code';
  }
}
