import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:watch_party/models.dart';
import 'package:watch_party/services/join_diagnosis.dart';
import 'package:watch_party/sync/network_policy.dart';
import 'package:watch_party/sync/sync_client.dart';
import 'package:watch_party/sync/sync_server.dart';

InternetAddress ip(String s) => InternetAddress(s);

void main() {
  test('par défaut : cet appareil et Tailscale seulement', () {
    for (final ok in ['127.0.0.1', '::1', '100.64.0.1', '100.108.90.52', '100.127.255.254', 'fd7a:115c:a1e0::1']) {
      expect(NetworkPolicy.allowed(ip(ok), localNetwork: false), isTrue, reason: ok);
    }
    for (final no in [
      '192.168.1.20',
      '10.0.0.5',
      '172.16.3.4',
      '169.254.10.1',
      'fe80::1',
      'fd12::1',
      '100.63.255.255',
      '100.128.0.1',
      '8.8.8.8',
      '2a01:e0a::1',
    ]) {
      expect(NetworkPolicy.allowed(ip(no), localNetwork: false), isFalse, reason: no);
    }
  });

  test('réseau local autorisé : la maison entre, Internet reste dehors', () {
    for (final ok in ['192.168.1.20', '10.0.0.5', '172.31.0.1', 'fe80::1', 'fd12::1', '::ffff:192.168.1.20']) {
      expect(NetworkPolicy.allowed(ip(ok), localNetwork: true), isTrue, reason: ok);
    }
    for (final no in ['172.32.0.1', '8.8.8.8', '2a01:e0a::1', '::ffff:8.8.8.8']) {
      expect(NetworkPolicy.allowed(ip(no), localNetwork: true), isFalse, reason: no);
    }
  });

  test('refusé pour le réseau : jamais pris pour un mauvais code, et dit à l\'invitée', () async {
    expect(JoinDiagnosis.refusedNetworkStatus, NetworkPolicy.refusedStatus);
    final server = SyncServer(isAllowedAddress: (_) => false);
    await server.start(port: 0, loopbackOnly: true);
    addTearDown(server.stop);
    Object? error;
    try {
      await SyncClient(host: '127.0.0.1', port: server.port!, code: server.code).connect(name: 'Léa');
    } catch (e) {
      error = e;
    }
    expect(error, isA<WebSocketException>());
    expect(JoinDiagnosis.badCode(error!), isFalse);
    final d = JoinDiagnosis.of(error, null, '192.168.1.10');
    expect(d.problem, JoinProblem.wrongNetwork);
    expect(d.message(8642, autoTailscale: true), contains('ne passe pas par Tailscale'));

    // Le relais et le X-Ray sont fermés aussi, même avec le bon code.
    final http = HttpClient();
    final res = await (await http.getUrl(Uri.parse('http://127.0.0.1:${server.port}/stream?code=${server.code}')))
        .close();
    expect(res.statusCode, NetworkPolicy.refusedStatus);
    await res.drain<void>();
    http.close(force: true);
  });

  group('liens qu\'un autre appareil fait lire au PC de l\'hôte', () {
    Future<List<InternetAddress>> publicDns(String host) async => [InternetAddress('93.184.216.34')];
    Future<List<InternetAddress>> boxDns(String host) async => [InternetAddress('192.168.1.1')];
    Future<List<InternetAddress>> noDns(String host) async => throw const SocketException('introuvable');

    test('Internet oui ; box, cet appareil, Tailscale, fichiers non', () async {
      expect(await NetworkPolicy.publicUrl('https://cdn.example/Film.mkv', publicDns), isTrue);
      expect(await NetworkPolicy.publicUrl('http://93.184.216.34/Film.mkv', noDns), isTrue);
      for (final url in [
        'http://192.168.1.1/',
        'http://127.0.0.1:8642/stream',
        'http://[::1]/x',
        'http://100.100.100.100/',
        'http://0.0.0.0/',
        'http://localhost/x',
        'http://imprimante.local/',
        'file:///C:/Users/x/secret.txt',
        'ftp://cdn.example/Film.mkv',
        'pas un lien',
      ]) {
        expect(await NetworkPolicy.publicUrl(url, publicDns), isFalse, reason: url);
      }
      expect(await NetworkPolicy.publicUrl('https://box.example/', boxDns), isFalse, reason: 'nom qui mène à la box');
      expect(await NetworkPolicy.publicUrl('https://inconnu.example/', noDns), isFalse);
    });

    test('vrai salon : le lien local d\'un autre appareil est refusé, un lien Internet passe', () async {
      final server = SyncServer(isHostAddress: (_) => false, lookup: publicDns);
      await server.start(port: 0, loopbackOnly: true);
      addTearDown(server.stop);
      final guest = SyncClient(host: '127.0.0.1', port: server.port!, code: server.code);
      final seen = <Map<String, dynamic>>[];
      guest.messages.listen(seen.add);
      await guest.connect(name: 'Léa');
      addTearDown(guest.close);

      guest.send({
        'type': 'load',
        'media': MediaInfo(title: 'Box', url: 'http://192.168.1.1/admin').toJson(),
        'autoplay': false,
      });
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(seen.where((m) => m['type'] == 'state' && (m['state'] as Map)['media'] != null), isEmpty);
      expect(
        seen.any((m) => m['type'] == 'chat' && '${(m['message'] as Map)['text']}'.startsWith('Ce lien ne peut pas')),
        isTrue,
      );

      guest.send({
        'type': 'load',
        'media': MediaInfo(title: 'Film', url: 'https://cdn.example/Film.mkv').toJson(),
        'autoplay': false,
      });
      await Future<void>.delayed(const Duration(milliseconds: 300));
      final states = seen.where((m) => m['type'] == 'state').map((m) => PlaybackState.fromJson(m['state']));
      expect(states.last.media?.url, 'https://cdn.example/Film.mkv');
    });

    test('l\'hôte garde le droit de lancer un addon local (sur son PC)', () async {
      final server = SyncServer(lookup: noDns); // 127.0.0.1 = cet appareil = l'hôte
      await server.start(port: 0, loopbackOnly: true);
      addTearDown(server.stop);
      final host = SyncClient(host: '127.0.0.1', port: server.port!, code: server.code);
      final state = host.messages.firstWhere((m) => m['type'] == 'state' && (m['state'] as Map)['media'] != null);
      await host.connect(name: 'Boub', isHost: true);
      addTearDown(host.close);
      host.send({
        'type': 'load',
        'media': MediaInfo(title: 'Local', url: 'http://127.0.0.1:11470/x.mkv').toJson(),
        'autoplay': false,
      });
      expect(PlaybackState.fromJson((await state)['state']).media?.url, 'http://127.0.0.1:11470/x.mkv');
    });
  });
}
