import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:watch_party/models.dart';
import 'package:watch_party/sync/protocol.dart';
import 'package:watch_party/sync/sync_client.dart';
import 'package:watch_party/sync/sync_server.dart';

/// Le type « YouTube » dans le salon : seulement un identifiant, vérifié par l'hôte.
void main() {
  const id = 'aqz-KE-bpKQ';

  test('un média YouTube ne transporte que l\'identifiant et le titre', () {
    final m = MediaInfo.youtube(id, title: '  Un\n lapin  ');
    expect(m.youtubeId, id);
    expect(m.toJson(), {'title': 'Un lapin', 'url': 'youtube:$id', 'metaType': 'youtube'});
    expect(MediaInfo.fromJson(m.toJson())!.youtubeId, id);
    expect(MediaInfo.youtube(id).title, 'Vidéo YouTube');
    expect(MediaInfo.youtube(id, title: 'a' * 500).title, hasLength(200));
  });

  test('tout autre lien reste un film', () {
    for (final url in [
      'https://youtube.com/watch?v=$id',
      'https://x/youtube:$id',
      'youtube:trop-court',
      'Youtube:$id',
    ]) {
      expect(
        MediaInfo(title: 'Film', url: url).youtubeId,
        isNull,
        reason: url,
      );
    }
  });

  test('un appareil d\'avant ne parle plus au salon : il ouvrirait YouTube dans le lecteur de films', () {
    expect(protocolVersion, 3);
  });

  group('serveur', () {
    late SyncServer server;
    late SyncClient host, guest;
    var resolved = 0;

    setUp(() async {
      resolved = 0;
      server = SyncServer(
        resolveLink: (url, headers) async {
          resolved++;
          return url;
        },
      );
      await server.start(port: 0);
      host = SyncClient(host: '127.0.0.1', port: server.port!, code: server.code);
      guest = SyncClient(host: '127.0.0.1', port: server.port!, code: server.code);
      await host.connect(name: 'Boub', isHost: true);
      await guest.connect(name: 'Léa');
    });
    tearDown(() async {
      await host.close();
      await guest.close();
      await server.stop();
    });

    Future<Map<String, dynamic>> next(SyncClient c, bool Function(Map<String, dynamic>) test) =>
        c.messages.firstWhere(test).timeout(const Duration(seconds: 5));
    bool withMedia(Map<String, dynamic> m) => m['type'] == 'state' && (m['state'] as Map)['media'] != null;

    test('l\'invitée lance une vidéo : l\'hôte reçoit un média propre, sans rien chercher', () async {
      final got = next(host, withMedia);
      guest.send({
        'type': 'load',
        'position': 12,
        'media': {
          ...MediaInfo.youtube(id, title: 'Lapin').toJson(),
          'httpHeaders': {'Cookie': 'secret'},
          'poster': 'http://192.168.1.1/',
          'videoId': 'tt1:1:1',
          'nextVideoId': 'tt1:1:2',
          'origin': 'https://ailleurs',
        },
      });
      final st = PlaybackState.fromJson((await got)['state']);
      expect(st.media!.toJson(), MediaInfo.youtube(id, title: 'Lapin').toJson());
      expect((st.position, st.playing, st.waitingFor, st.by), (12, false, 'Léa', 'Léa'));
      expect(resolved, 0);

      final playing = next(host, (m) => m['type'] == 'state' && (m['state'] as Map)['playing'] == true);
      for (final c in [host, guest]) {
        c.send({'type': 'ready', 'version': st.version});
      }
      expect(PlaybackState.fromJson((await playing)['state']).position, 12);
    });

    test('un identifiant qui n\'en est pas un est refusé, même de l\'hôte', () async {
      var launched = false;
      final sub = guest.messages.listen((m) => launched |= withMedia(m));
      final told = next(host, (m) => '${m['message']}'.contains('YouTube') || withMedia(m));
      host.send({
        'type': 'load',
        'media': {'title': 'x', 'url': 'youtube:../../etc/passwd'},
      });
      expect((await told)['type'], 'chat');
      expect(launched, isFalse);
      await sub.cancel();
    });

    test('le relais ne sert rien pour une vidéo YouTube', () async {
      final got = next(guest, withMedia);
      host.send({'type': 'load', 'media': MediaInfo.youtube(id).toJson()});
      await got;
      final http = HttpClient();
      final res = await (await http.getUrl(guest.relayUri)).close();
      expect(res.statusCode, HttpStatus.notFound);
      http.close(force: true);
    });
  });
}
