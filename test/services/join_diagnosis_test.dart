import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:watch_party/services/join_diagnosis.dart';
import 'package:watch_party/services/tailscale.dart';
import 'package:watch_party/sync/sync_client.dart';
import 'package:watch_party/sync/sync_server.dart';

/// Sortie de `tailscale status --json` (raccourcie), avec le PC de l'hôte.
String status({String backend = 'Running', bool selfOnline = true, bool hostOnline = true}) =>
    '''
{
  "BackendState": "$backend",
  "Self": {"HostName": "portable", "Online": $selfOnline, "TailscaleIPs": ["100.71.142.36"]},
  "Peer": {
    "nodekey:abc": {
      "HostName": "PC-Salon",
      "DNSName": "pc-salon.tail1234.ts.net.",
      "TailscaleIPs": ["100.108.90.52", "fd7a:115c:a1e0::1"],
      "Online": $hostOnline
    }
  }
}''';

SocketException socket(int code) => SocketException('échec', osError: OSError('message du système', code));

const host = '100.108.90.52';

void main() {
  group('tailscale status', () {
    test('état, contact et appareils en ligne', () {
      final r = TailscaleReport.parse(status());
      expect(r.state, TailscaleState.connected);
      expect(r.selfOnline, isTrue);
      expect(r.online('100.108.90.52'), isTrue);
      expect(r.online('pc-salon.tail1234.ts.net'), isTrue);
      expect(r.online('PC-Salon'), isTrue);
      expect(r.online('100.1.2.3'), isNull);
    });

    test('autres états et sorties illisibles', () {
      expect(TailscaleReport.parse(status(backend: 'NeedsLogin')).state, TailscaleState.needsLogin);
      expect(TailscaleReport.parse(status(backend: 'Stopped')).state, TailscaleState.stopped);
      expect(TailscaleReport.parse(status(backend: 'Starting')).state, TailscaleState.starting);
      expect(TailscaleReport.parse('').state, TailscaleState.starting);
      expect(TailscaleReport.parse('{ pas du json').state, TailscaleState.starting);
      // Texte avant le JSON (avertissement de la ligne de commande).
      expect(
        TailscaleReport.parse('Warning: client version != tailscaled\n${status()}').state,
        TailscaleState.connected,
      );
      expect(TailscaleReport.parse('{"BackendState": "Running"}').selfOnline, isNull);
    });
  });

  group('pourquoi le salon ne répond pas', () {
    JoinProblem problem(Object e, [String? out]) =>
        JoinDiagnosis.of(e, out == null ? null : TailscaleReport.parse(out), host).problem;

    test('le Tailscale de cet appareil ne marche pas (27/12)', () {
      final timeout = TimeoutException('connexion');
      expect(problem(timeout, status(backend: 'Starting')), JoinProblem.myTailscale);
      expect(problem(timeout, status(backend: 'Stopped')), JoinProblem.myTailscale);
      expect(problem(timeout, status(backend: 'NeedsLogin')), JoinProblem.myTailscale);
      // « Connecté » mais plus en contact avec Tailscale (après une mise en veille…).
      expect(problem(timeout, status(selfOnline: false)), JoinProblem.myTailscale);
    });

    test('le PC de l\'hôte est hors ligne sur Tailscale', () {
      expect(problem(TimeoutException('connexion'), status(hostOnline: false)), JoinProblem.hostOffline);
    });

    test('le PC de l\'hôte est en ligne : c\'est le salon (fermé ou autre port)', () {
      expect(problem(TimeoutException('connexion'), status()), JoinProblem.noRoom);
      expect(problem(socket(10061)), JoinProblem.noRoom); // Windows
      expect(problem(socket(111)), JoinProblem.noRoom); // Android, Linux
    });

    test('aucun chemin (Tailscale fermé sur la tablette)', () {
      expect(problem(socket(101)), JoinProblem.noRoute);
      expect(problem(socket(10065)), JoinProblem.noRoute);
    });

    test('sans rien de sûr : le message d\'avant', () {
      final d = JoinDiagnosis.of(TimeoutException('connexion'), null, host);
      expect(d.problem, JoinProblem.unknown);
      expect(
        d.message(8642, autoTailscale: true),
        'Le PC de l\'hôte ne répond pas. Vérifie qu\'il est allumé, avec Choupiflix et Tailscale ouverts.',
      );
      // Adresse inconnue de Tailscale : on ne conclut rien non plus.
      expect(
        JoinDiagnosis.of(TimeoutException('x'), TailscaleReport.parse(status()), '192.168.1.5').problem,
        JoinProblem.unknown,
      );
    });

    test('vraie tentative vers un port où rien n\'écoute (port changé chez l\'hôte)', () async {
      final free = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final port = free.port;
      await free.close();
      Object? error;
      try {
        await SyncClient(host: '127.0.0.1', port: port, code: 'ABCDEF').connect(name: 'Test');
      } catch (e) {
        error = e;
      }
      expect(error, isA<SocketException>());
      final d = JoinDiagnosis.of(error!, null, '127.0.0.1');
      expect(d.problem, JoinProblem.noRoom);
      expect(d.message(port, autoTailscale: true), contains('pas le salon sur le port $port'));
      expect(d.message(port, autoTailscale: true), contains('demande une nouvelle invitation'));
    });
  });

  group('mauvais code ou autre chose', () {
    Future<Object> attempt(int port, String code) async {
      try {
        await SyncClient(host: '127.0.0.1', port: port, code: code).connect(name: 'Test');
      } catch (e) {
        return e;
      }
      fail('connexion inattendue');
    }

    test('vrai salon, mauvais code : seul cas « nouvelle invitation »', () async {
      final server = SyncServer(code: 'ABCDEF');
      await server.start(port: 0, loopbackOnly: true);
      addTearDown(server.stop);
      final e = await attempt(server.port!, 'ZZZZZZ');
      expect(JoinDiagnosis.badCode(e), isTrue);
    });

    test('autre chose répond sur le port (autre app, erreur) : on réessaie, sans montrer le code', () async {
      for (final status in [404, 500, 502]) {
        final other = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        other.listen(
          (r) => r.response
            ..statusCode = status
            ..close(),
        );
        final port = other.port;
        final e = await attempt(port, 'SECRET');
        await other.close(force: true);
        expect(JoinDiagnosis.badCode(e), isFalse, reason: 'HTTP $status');
        expect(JoinDiagnosis.hostAnswered(e), isTrue);
        final d = JoinDiagnosis.of(e, null, '127.0.0.1');
        expect(d.problem, JoinProblem.noRoom);
        expect(d.cause, 'réponse HTTP $status');
        expect(d.detail('127.0.0.1', port), isNot(contains('SECRET')));
      }
    });

    test('échange coupé sans réponse HTTP : pas un mauvais code', () {
      const e = WebSocketException('Connection to ws://x/ws?code=SECRET was closed');
      expect(JoinDiagnosis.badCode(e), isFalse);
      expect(JoinDiagnosis.hostAnswered(e), isFalse);
      expect(JoinDiagnosis.of(e, null, host).cause, 'échange coupé');
    });
  });

  group('messages et journal', () {
    test('Tailscale : relancé tout seul, ou à ouvrir, ou compte à reconnecter', () {
      final starting = JoinDiagnosis.of(
        TimeoutException('x'),
        TailscaleReport.parse(status(backend: 'Starting')),
        host,
      );
      expect(starting.message(8642, autoTailscale: true), contains('Choupiflix le relance'));
      expect(starting.message(8642, autoTailscale: false), contains('ouvre Tailscale'));
      final login = JoinDiagnosis.of(TimeoutException('x'), TailscaleReport.parse(status(backend: 'NeedsLogin')), host);
      expect(login.message(8642, autoTailscale: true), contains('reconnecter à ton compte'));
    });

    test('le journal dit où l\'on a essayé et ce que disait Tailscale', () {
      final d = JoinDiagnosis.of(TimeoutException('x'), TailscaleReport.parse(status(hostOnline: false)), host);
      expect(
        d.detail(host, 8643),
        '100.108.90.52:8643, pas de réponse, Tailscale connecté, PC de l\'hôte hors ligne sur Tailscale',
      );
      expect(JoinDiagnosis.of(socket(10061), null, host).detail(host, 8642), '100.108.90.52:8642, connexion refusée');
    });
  });
}
