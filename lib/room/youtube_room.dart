import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models.dart';
import '../sync/playback_sync.dart';

/// La page de l'onglet YouTube, vue par le salon.
abstract class YoutubeScreen implements SyncPlayer {
  /// Vidéo affichée, `null` sur l'accueil ou quand la page charge.
  String? get videoId;
  String? get title;

  /// La vidéo (pas une pub) peut être lue.
  bool get ready;

  /// YouTube affiche une erreur à la place de la vidéo.
  bool get refused;

  void open(String id);
}

/// Ce que la personne fait elle-même dans la page YouTube.
enum YoutubeGesture { play, pause, seek }

/// Regarder YouTube à deux.
///
/// À part des films : pendant une vidéo YouTube, le salon n'a aucun film en
/// cours, et rien de ce qui les concerne (sources, relais, jeu, « Reprendre »)
/// ne s'applique. La synchro est la même ([PlaybackSync]), avec la page YouTube
/// comme lecteur.
class YoutubeRoom extends ChangeNotifier {
  YoutubeRoom({
    required this.remote,
    required this.serverNow,
    required this.inRoom,
    required this.isHost,
    required this.send,
    required this.reportLoading,
    required this.transport,
  });

  /// Le salon, tel que [RoomController] le connaît.
  final PlaybackState Function() remote;
  final int Function() serverNow;
  final bool Function() inRoom;
  final bool Function() isHost;
  final void Function(Map<String, dynamic> message) send;
  final void Function(bool loading) reportLoading;
  final void Function(String type, double position, {required bool playing}) transport;

  YoutubeScreen? _screen;
  PlaybackSync? _sync;

  /// Dernière vidéo YouTube lancée dans le salon, et sa version.
  MediaInfo? _media;
  int _version = -1;

  /// Version dont on a dit au salon qu'elle est ouverte ici (ou ne le sera pas).
  int? _declared;

  /// « Arrêter » : cet appareil regarde de son côté jusqu'au prochain lancement.
  bool _aside = false;

  /// Vidéo demandée à la page, pas encore affichée.
  String? _opening;

  /// Vidéos ouvertes par le salon (et quand) : la page les annoncera comme les
  /// autres, mais personne ne les a choisies ici.
  final _ordered = <String, int>{};
  static const _orderedMs = 15000;

  /// La page montrait la vidéo du salon au dernier passage.
  bool _wasOn = false;

  /// La page est calée sur le salon. Avant, sa position ne veut rien dire : en
  /// ouvrant une vidéo, YouTube la lance et la replace souvent tout seul.
  bool _settled = false;

  int _loadingSince = 0;
  Object? _shown;

  static int _clock() => DateTime.now().millisecondsSinceEpoch;

  /// Cet appareil suit la vidéo YouTube du salon.
  bool get together => inRoom() && !_aside && _media != null && remote().media?.youtubeId == _media!.youtubeId;

  /// La vidéo du salon que cet appareil suit.
  String? get videoId => together ? _media!.youtubeId : null;

  /// Une vidéo est affichée, et on peut la lancer pour tout le salon.
  bool get canLaunch => inRoom() && !together && _screen?.videoId != null;

  /// L'onglet est ouvert sur la vidéo du salon, même en pause.
  bool get watching => _onVideo;

  /// Qui on attend (pub, chargement), et qui a mis en pause.
  String? get waitingFor => together ? remote().waitingFor : null;
  String? get pausedBy => together && !remote().playing ? remote().pausedBy : null;

  bool get _onVideo => together && _screen?.videoId == _media!.youtubeId;

  // ------------------------------------------------------------- Salon

  /// Le salon est sur une vidéo YouTube. Renvoie vrai si elle vient d'être
  /// lancée (l'onglet doit s'ouvrir), faux si seul son état a changé.
  bool apply() {
    final r = remote();
    final media = r.media!;
    var launched = false;
    if (r.version != _version) {
      // Simple reconnexion : la page est déjà dessus, ou on l'a quittée exprès.
      launched = !(_version == -1 && _media?.url == media.url);
      _version = r.version;
      _media = media;
      _settled = false;
      if (launched) {
        _aside = false;
        _open();
        if (_away) unavailable();
      } else if (!_onVideo && _opening == null) {
        unavailable(); // onglet fermé, ou de son côté : inutile de nous attendre
      }
    }
    if (_onVideo && _declared == _version && !_away) unawaited(_sync?.apply());
    _refresh();
    return launched;
  }

  /// Nouvelle connexion au salon : tout est à redire.
  void reconnected() {
    _version = -1;
    _declared = null;
  }

  /// Le salon est passé à autre chose (un film).
  void clear() {
    if (_media == null) return;
    _media = null;
    _aside = false;
    _opening = null;
    _wasOn = false;
    _loadingSince = 0;
    reportLoading(false);
    _refresh();
  }

  /// YouTube ne peut pas s'ouvrir ici : inutile de nous attendre.
  void unavailable() {
    if (_declared == _version) return;
    _declared = _version;
    send({'type': 'ready', 'version': _version});
  }

  bool _away = false;

  /// Téléphone : l'app n'est plus à l'écran, rien n'y joue. Comme quitter
  /// l'onglet : tout le salon se met en pause, et l'autre peut continuer sans
  /// nous attendre. De retour, on rejoint la vidéo là où elle en est.
  set away(bool value) {
    if (value == _away) return;
    _away = value;
    if (!value || !together || _screen == null) return;
    if (_declared != _version) unavailable();
    if (_onVideo || _opening != null) _pauseRoom();
    unawaited(_screen!.pause());
    _loadingSince = 0;
    reportLoading(false);
  }

  // ------------------------------------------------------------- Onglet

  void attach(YoutubeScreen screen) {
    _screen = screen;
    _sync = PlaybackSync(
      player: screen,
      remote: remote,
      serverNow: serverNow,
      ready: () => identical(_screen, screen) && _onVideo && remote().version == _version,
    );
    if (together) _open();
    _refresh();
  }

  /// L'onglet se ferme : comme quitter le lecteur, ça met tout le salon en pause.
  void detach(YoutubeScreen screen) {
    if (!identical(_screen, screen)) return;
    // Au dernier passage : la page elle-même est déjà fermée.
    final on = _wasOn || _opening != null;
    _screen = null;
    _sync?.dispose();
    _sync = null;
    _opening = null;
    _wasOn = false;
    _loadingSince = 0;
    // Après la fermeture de l'écran (pas pendant), pour ne pas gêner l'interface.
    scheduleMicrotask(() {
      if (_screen != null || !together) return;
      if (_declared != _version) unavailable();
      if (on) _pauseRoom();
      reportLoading(false);
    });
  }

  /// Ouvre la vidéo du salon, sauf si la page est déjà dessus.
  void _open() {
    final screen = _screen, id = _media?.youtubeId;
    if (screen == null || id == null || (screen.videoId == id && _opening == null)) return;
    _opening = id;
    _ordered[id] = _clock();
    screen.open(id);
  }

  /// « Regarder ensemble » : la vidéo affichée, où elle en est.
  void launch() {
    final screen = _screen, id = screen?.videoId;
    if (screen != null && id != null) _launch(id, screen.title, screen.position);
  }

  void _launch(String id, String? title, double position) {
    if (!inRoom()) return;
    send({'type': 'load', 'media': MediaInfo.youtube(id, title: title).toJson(), 'position': position});
  }

  /// « Arrêter » : la page reste, mais ne suit plus le salon.
  void leave() {
    if (!together) return;
    _pauseRoom();
    unavailable();
    _aside = true;
    _opening = null;
    _wasOn = false;
    reportLoading(false);
    _refresh();
  }

  void _pauseRoom() {
    if (together && remote().playing) transport('pause', remote().positionAt(serverNow()), playing: false);
  }

  /// La personne a agi dans la page : le salon suit.
  void gesture(YoutubeGesture gesture, double position) {
    if (!together) return;
    if (!_onVideo) {
      // Une autre vidéo, proposée par YouTube, qu'elle relance elle-même.
      final id = _screen?.videoId;
      if (gesture == YoutubeGesture.play && id != null && _opening == null) _launch(id, _screen?.title, position);
      return;
    }
    final playing = remote().playing;
    if (!_settled) {
      if (gesture == YoutubeGesture.seek) return;
      position = remote().positionAt(serverNow());
    }
    switch (gesture) {
      case YoutubeGesture.play:
        if (playing) return;
        transport('play', position, playing: true);
        // La lecture démarre au moment programmé, en même temps que l'autre.
        unawaited(_sync?.apply());
      case YoutubeGesture.pause:
        if (playing) transport('pause', position, playing: false);
      case YoutubeGesture.seek:
        transport('seek', position, playing: playing);
    }
    _refresh();
  }

  /// La page a ouvert la vidéo [id]. [automatic] : YouTube a enchaîné tout seul.
  void chosen(String id, {required bool automatic, required String title}) {
    final ordered = _ordered.remove(id);
    if (!together || id == _media!.youtubeId) return;
    if (ordered != null && _clock() - ordered < _orderedMs) return;
    // Chacun enchaînerait sur sa propre suggestion : l'hôte décide pour les deux.
    if (automatic && !isHost()) return;
    _launch(id, title, 0);
  }

  /// La page a changé (lecture, chargement, autre vidéo).
  void changed() {
    final id = _screen?.videoId;
    if (_opening != null && id == _opening) _opening = null;
    final on = _onVideo;
    // Partie sur l'accueil de YouTube : comme quitter le lecteur.
    if (_wasOn && together && id == null && _opening == null) _pauseRoom();
    _wasOn = on;
    if (!on) _settled = false;
    _reportLoading();
    _refresh();
  }

  /// Dit au salon qu'on charge (ou qu'une pub passe), après 0,7 s pour ignorer
  /// les micro-coupures : tout le monde attend.
  void _reportLoading() {
    final s = _screen;
    if (s == null || !together || _away) {
      _loadingSince = 0;
      return;
    }
    final loading = _opening != null || (_onVideo && !s.refused && (s.buffering || !s.ready));
    if (!loading) {
      _loadingSince = 0;
      reportLoading(false);
    } else if (_loadingSince == 0) {
      _loadingSince = _clock();
    } else if (_clock() - _loadingSince >= 700) {
      reportLoading(true);
    }
  }

  /// Toutes les 0,5 s : vidéo ouverte à annoncer, écart à corriger.
  Future<void> tick() async {
    changed();
    final s = _screen, sync = _sync;
    if (s == null || sync == null || !together) return;
    if (_away) {
      if (s.playing) await s.pause();
      return;
    }
    if (!_onVideo) {
      // Une autre vidéo que celle du salon (enchaînement automatique) : elle attend.
      if (s.videoId != null && _opening == null && s.playing) await s.pause();
      return;
    }
    if (_declared != _version && (s.ready || s.refused)) {
      unavailable();
      await sync.apply();
    }
    final version = _version;
    await sync.correct();
    if (version == _version && _onVideo && s.ready && !s.buffering) _settled = true;
  }

  /// Prévient l'écran, seulement si ce qu'il affiche a changé.
  void _refresh() {
    final now = (together, canLaunch, waitingFor, pausedBy);
    if (now == _shown) return;
    _shown = now;
    notifyListeners();
  }

  @override
  void dispose() {
    _sync?.dispose();
    _screen = null;
    super.dispose();
  }
}
