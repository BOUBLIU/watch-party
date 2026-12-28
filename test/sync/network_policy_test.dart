import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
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
}
