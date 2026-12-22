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
import 'package:watch_party/services/windows_installer.dart';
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

  group('installeur Windows intégré', () {
    late Directory root;
    late Directory source, target, backup;
    final logs = <String>[];
    void log(String m) => logs.add(m);
    File f(Directory d, String rel) => File('${d.path}/$rel');

    setUp(() {
      logs.clear();
      root = Directory.systemTemp.createTempSync('install');
      source = Directory('${root.path}/nouvelle')..createSync();
      target = Directory('${root.path}/app')..createSync();
      backup = Directory('${root.path}/copie');
      f(source, 'Choupiflix.exe').writeAsStringSync('v2');
      f(source, 'data/app.so')
        ..createSync(recursive: true)
        ..writeAsStringSync('v2');
      f(source, 'data/nouveau.dat').writeAsStringSync('v2');
      f(target, 'Choupiflix.exe').writeAsStringSync('v1');
      f(target, 'data/app.so')
        ..createSync(recursive: true)
        ..writeAsStringSync('v1');
      f(target, 'mes-notes.txt').writeAsStringSync('à moi');
    });
    tearDown(() => root.deleteSync(recursive: true));

    test('arguments transmis d\'une version à l\'autre (contrat fixe)', () {
      final a = InstallArgs(pid: 42, target: r'C:\Users\Léa\Choupiflix', build: 28);
      expect(a.toArgs().first, '--choupiflix-install');
      final back = InstallArgs.parse(a.toArgs())!;
      expect((back.pid, back.target, back.build), (42, r'C:\Users\Léa\Choupiflix', 28));
      expect(InstallArgs.parse(const []), isNull);
      expect(InstallArgs.parse(const ['--autre']), isNull);
      expect(InstallArgs.parse(const ['--choupiflix-install', '--pid', 'x', '--target', 'C:']), isNull);
    });

    test('remplace les fichiers, ne touche à rien d\'autre, garde une copie', () async {
      final ok = await replaceFiles(source: source, target: target, backup: backup, log: log);
      expect(ok, isTrue);
      expect(f(target, 'Choupiflix.exe').readAsStringSync(), 'v2');
      expect(f(target, 'data/app.so').readAsStringSync(), 'v2');
      expect(f(target, 'data/nouveau.dat').readAsStringSync(), 'v2');
      expect(f(target, 'mes-notes.txt').readAsStringSync(), 'à moi');
      // Copie : seulement les fichiers remplacés.
      expect(f(backup, 'Choupiflix.exe').readAsStringSync(), 'v1');
      expect(f(backup, 'mes-notes.txt').existsSync(), isFalse);
      expect(logs, contains(startsWith('Copied 3 files')));
    });

    test('échec de la copie : l\'ancienne version est remise en place', () async {
      // Un dossier à la place d'un fichier : impossible à écraser ou renommer à temps.
      f(source, 'zz-bloque').writeAsStringSync('v2');
      Directory('${target.path}/zz-bloque/dedans').createSync(recursive: true);
      final ok = await replaceFiles(
        source: source,
        target: target,
        backup: backup,
        log: log,
        attempts: 1,
        pause: Duration.zero,
      );
      expect(ok, isFalse);
      expect(f(target, 'Choupiflix.exe').readAsStringSync(), 'v1');
      expect(f(target, 'data/app.so').readAsStringSync(), 'v1');
      expect(logs, contains('Restoring previous version'));
    });

    test('ménage : fichiers mis de côté et téléchargements déjà installés', () async {
      f(target, 'Choupiflix.exe.1$leftoverSuffix').writeAsStringSync('x');
      f(target, 'data/app.so.2$leftoverSuffix').writeAsStringSync('x');
      final ailleurs = f(target, 'autre/fichier.3$leftoverSuffix')..createSync(recursive: true);
      await UpdateService.removeLeftovers(target);
      expect(f(target, 'Choupiflix.exe.1$leftoverSuffix').existsSync(), isFalse);
      expect(f(target, 'data/app.so.2$leftoverSuffix').existsSync(), isFalse);
      // Hors de l'exe et de data : jamais parcouru.
      expect(ailleurs.existsSync(), isTrue);

      final dl = Directory('${root.path}/updates')..createSync();
      for (final n in ['choupiflix-27.apk', 'choupiflix-28.zip', 'choupiflix-29.apk', 'autre.apk']) {
        f(dl, n).writeAsStringSync('x');
      }
      await UpdateService.removeDownloads(dl, 28);
      expect(dl.listSync().map((e) => e.uri.pathSegments.last).toSet(), {'choupiflix-29.apk', 'autre.apk'});
    });
  });

  group('journal de l\'installation Windows', () {
    test('garde la dernière tentative et les erreurs de PowerShell', () {
      const log =
          '=== Choupiflix 20 -> 23, 2026-12-16T16:54:55, app pid 1, C:\\App\n'
          '2026-12-16 16:54:56Z Script started\n'
          '=== Choupiflix 24 -> 26, 2026-12-19T14:38:52, app pid 2, C:\\App\n'
          '2026-12-19 14:38:53Z Script started\n'
          '2026-12-19 14:38:58Z Attempt 1 for C:\\App\\data\\app.so: [IOException 0x80070020] used by another process\n';
      const transcript = 'PS> début\nCopy-Item : Access to the path is denied.\nAu caractère Ligne:12\nrien\n';
      final r = UpdateService.installerReport(log, transcript);
      expect(r.first, startsWith('=== Choupiflix 24 -> 26'));
      expect(r.where((l) => l.contains('20 -> 23')), isEmpty);
      expect(r, contains(contains('0x80070020')));
      expect(r, contains('PowerShell : Copy-Item : Access to the path is denied.'));
      expect(r, contains('PowerShell : Au caractère Ligne:12'));
      expect(r.where((l) => l.contains('rien')), isEmpty);
    });

    test('dit quand l\'installation ne s\'est jamais lancée', () {
      expect(UpdateService.installerReport(null, null).single, contains('introuvable'));
      final r = UpdateService.installerReport('=== Choupiflix 24 -> 26, x\n', null);
      expect(r.last, contains('jamais lancée'));
    });

    test('lit l\'UTF-8, l\'UTF-16 et l\'ANSI', () {
      expect(UpdateService.decodeText([0xEF, 0xBB, 0xBF, ...utf8.encode('Thé')]), 'Thé');
      expect(UpdateService.decodeText([0xFF, 0xFE, 0x54, 0, 0xE9, 0]), 'Té');
      // ANSI (é = 0xE9) : illisible en UTF-8, mais pas d'exception.
      expect(UpdateService.decodeText([0x54, 0xE9]), startsWith('T'));
    });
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
