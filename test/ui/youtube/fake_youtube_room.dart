import 'package:watch_party/models.dart';
import 'package:watch_party/room/youtube_room.dart';

/// Le vrai [YoutubeRoom], relié à un salon qui note ce qu'on lui envoie.
class FakeYoutubeRoom {
  PlaybackState remote = PlaybackState();
  bool inRoom = true;
  final sent = <Map<String, dynamic>>[];
  final transports = <(String, double)>[];

  late final youtube = YoutubeRoom(
    remote: () => remote,
    serverNow: () => DateTime.now().millisecondsSinceEpoch,
    inRoom: () => inRoom,
    isHost: () => true,
    send: sent.add,
    reportLoading: (_) {},
    transport: (type, position, {required playing}) {
      transports.add((type, position));
      remote = PlaybackState(
        media: remote.media,
        playing: playing,
        position: position,
        updatedAt: DateTime.now().millisecondsSinceEpoch,
        version: remote.version,
        pausedBy: playing ? null : 'Boub',
      );
    },
  );

  /// Le salon passe sur la vidéo [id]. Renvoie vrai si l'onglet doit s'ouvrir.
  bool launch(String id, {bool playing = false, String? waitingFor}) {
    remote = PlaybackState(
      media: MediaInfo.youtube(id),
      playing: playing,
      updatedAt: DateTime.now().millisecondsSinceEpoch,
      version: remote.version + 1,
      waitingFor: waitingFor,
    );
    return youtube.apply();
  }
}
