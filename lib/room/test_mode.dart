part of '../room_controller.dart';

/// Mode test : un salon d'essai sur cet appareil, avec ses propres données.
extension RoomTestMode on RoomController {
  Future<void> setTestMode(bool on) async {
    if (on == testMode) return;
    await leave();
    settings.testMode = on;
    gameView.value = null;
    identityChoices = null;
    library.useTestProfile(on);
    _notify();
    on ? await _startTest() : await autoConnect();
  }

  /// En mode test : jouer « moi » ou le partenaire simulé (pour accepter un
  /// pacte, miser contre soi-même, voir les notes de l'autre…).
  Future<void> setTestPartner(bool partner) async {
    if (settings.testAsPartner == partner) return;
    settings.testAsPartner = partner;
    gameView.value = null;
    _notify();
    if (testMode && _server != null) await reconnect();
  }

  /// Repart de zéro : points, notes, paris, pactes de test effacés.
  Future<void> resetTestData() async {
    final wasOn = testMode && _server != null;
    if (wasOn) await leave();
    if (_testStore == null) {
      final dir = await getApplicationSupportDirectory();
      _testStore = GameStore(File('${dir.path}/choupiflix-jeu-test.json'), keepCopies: false);
    }
    _testStore!.delete();
    _testEngine = null;
    library.clearTestProfile();
    gameView.value = null;
    if (testMode) await _startTest();
  }

  Future<void> _startTest() async {
    await leave();
    final gen = _joinGen;
    _setStatus(RoomStatus.connecting);
    SyncServer? started;
    try {
      if (_testEngine == null) {
        final dir = await getApplicationSupportDirectory();
        final store = _testStore ?? GameStore(File('${dir.path}/choupiflix-jeu-test.json'), keepCopies: false);
        store.onLog = Diag.log;
        _testStore = store;
        _testEngine = GameEngine(data: store.load());
      }
      final engine = _testEngine!;
      // Le jeu se joue à deux : les deux joueurs de test existent toujours.
      engine.ensurePlayer(RoomController.testMeId, _testMeName);
      engine.ensurePlayer(RoomController.testPartnerId, RoomController.testPartnerName);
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
      started = server;
      if (gen != _joinGen) throw const _StaleAttempt();
      _server = server;
      await _connect('127.0.0.1', server.port!, server.code, isHost: true, gen: gen);
    } on _StaleAttempt {
      if (_server != started) await started?.stop();
    } catch (e) {
      if (gen != _joinGen) return;
      await leave();
      error = 'Impossible de lancer le mode test : $e';
      _notify();
    }
  }
}
