import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:watch_party/services/settings.dart';
import 'package:watch_party/services/update.dart';
import 'package:watch_party/sync/protocol.dart';
import 'package:watch_party/sync/sync_server.dart';

Map<String, dynamic> versionJson({int build = 12}) => {
  'build': build,
  'sha': 'abc',
  'time': 300,
  'android': {
    'url': 'https://x/choupiflix.apk',
    'size': 3,
    'sha256': sha256.convert([1, 2, 3]).toString(),
    'signed': true,
  },
  'windows': {
    'url': 'https://x/choupiflix-windows.zip',
    'size': 3,
    'sha256': sha256.convert([1, 2, 3]).toString(),
  },
  'commits': [
    {'sha': 'c3', 'time': 300, 'subject': 'Mode swipe'},
    {'sha': 'c2', 'time': 200, 'subject': 'Stats plus claires'},
    {'sha': 'c1', 'time': 100, 'subject': 'Ancienne nouveauté'},
  ],
};

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('version.json', () {
    test('lecture et « Quoi de neuf » depuis la version installée', () {
      final info = ReleaseInfo.fromJson(versionJson())!;
      expect(info.build, 12);
      expect(info.android!.signed, isTrue);
      expect(info.windows!.size, 3);
      // Version installée compilée à t=150 : on montre les 2 commits plus récents.
      expect(info.changesSince(150), ['Mode swipe', 'Stats plus claires']);
      expect(info.changesSince(300), isEmpty);
    });

    test('fichier illisible : ignoré', () {
      expect(ReleaseInfo.fromJson({'nope': 1}), isNull);
      expect(ReleaseInfo.fromJson('texte'), isNull);
      final partial = ReleaseInfo.fromJson({
        'build': 3,
        'android': {'url': 'x'},
      })!;
      expect(partial.android, isNull, reason: 'sans taille ni empreinte, on ne télécharge pas');
    });

    test('empreinte : taille et SHA-256 doivent correspondre', () {
      final asset = UpdateAsset.fromJson(versionJson()['android'])!;
      final good = sha256.convert([1, 2, 3]).bytes;
      expect(isIntact(good, 3, asset), isTrue);
      expect(isIntact(good, 2, asset), isFalse, reason: 'fichier tronqué');
      expect(isIntact(sha256.convert([9]).bytes, 3, asset), isFalse, reason: 'fichier abîmé');
    });
  });

  group('service', () {
    Future<UpdateService> service(int installed, {int build = 12, int status = 200}) async {
      final settings = await Settings.load();
      final client = MockClient((r) async {
        expect(r.url.path, endsWith('/version.json'));
        return http.Response(jsonEncode(versionJson(build: build)), status);
      });
      return UpdateService(settings, client: client, installedBuild: installed, installedTime: 150);
    }

    // Les tests tournent sous Linux : on vérifie la logique commune, pas l'installation.
    final supported = UpdateService.platformSupported;

    test('version de développement : jamais de mise à jour', () async {
      final u = await service(0);
      await u.check();
      expect(u.enabled, isFalse);
      expect(u.latest, isNull);
      expect(u.available, isFalse);
    });

    test('« Plus tard » écarte cette version seulement', () async {
      final settings = await Settings.load();
      settings.skippedUpdate = 12;
      expect(settings.skippedUpdate, 12);
      final u = await service(10);
      expect(u.shouldPrompt, isFalse);
    });

    test('bilan au redémarrage', () async {
      final settings = await Settings.load();
      settings.pendingUpdate = 12;
      final ok = UpdateService(settings, installedBuild: 12);
      expect(ok.takeOutcome(), supported ? contains('à jour') : isNull);
      settings.pendingUpdate = 12;
      final failed = UpdateService(settings, installedBuild: 11);
      expect(failed.takeOutcome(), supported ? contains('pas pu') : isNull);
    });

    test('serveur en panne : pas d\'erreur visible, rien de proposé', () async {
      final u = await service(10, status: 404);
      await u.check();
      expect(u.latest, isNull);
      expect(u.available, isFalse);
    });
  });

  test('le script Windows attend l\'app, garde une copie et la relance', () {
    expect(windowsUpdateScript, contains('Wait-Process -Id \$AppPid'));
    expect(windowsUpdateScript, contains('choupiflix-previous-version'));
    expect(windowsUpdateScript, contains('Start-Process'));
    // Windows PowerShell lit les scripts sans BOM en ANSI : pas d'accents.
    expect(windowsUpdateScript.runes.every((r) => r < 128), isTrue);
  });

  group('versions du salon', () {
    late SyncServer server;
    setUp(() async {
      server = SyncServer(code: 'ABCDEF');
      await server.start(port: 0);
    });
    tearDown(() => server.stop());

    Future<(List<Map>, WebSocket)> hello(int? protocol) async {
      final ws = await WebSocket.connect('ws://127.0.0.1:${server.port}/ws?code=ABCDEF');
      final got = <Map>[];
      final done = Completer<void>();
      ws.listen((d) => got.add(jsonDecode(d as String) as Map), onDone: done.complete);
      ws.add(jsonEncode({'type': 'hello', 'name': 'Léa', 'protocol': ?protocol}));
      await Future.any([done.future, Future.delayed(const Duration(milliseconds: 500))]);
      return (got, ws);
    }

    test('même version : bienvenue', () async {
      final (got, ws) = await hello(protocolVersion);
      expect(got.first['type'], 'welcome');
      expect(got.first['protocol'], protocolVersion);
      await ws.close();
    });

    test('ancienne app sans numéro de version : comprise comme la version 1', () async {
      final (got, ws) = await hello(null);
      expect(got.first['type'], protocolVersion == 1 ? 'welcome' : 'updateRequired');
      await ws.close();
    });

    test('autre version : refusée, mise à jour demandée, l\'hôte est prévenu', () async {
      (String, int)? seen;
      server.onVersionMismatch = (name, p) => seen = (name, p);
      final (got, ws) = await hello(protocolVersion + 1);
      expect(got.single, {'type': 'updateRequired', 'protocol': protocolVersion});
      expect(ws.closeCode, isNotNull, reason: 'connexion fermée par l\'hôte');
      expect(seen, ('Léa', protocolVersion + 1));
    });
  });
}
