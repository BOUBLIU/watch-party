import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../../models.dart';
import '../../room_controller.dart';
import '../../game/engine.dart' show GameError;
import '../room/chat_view.dart';
import 'xray_panel.dart';
import '../../services/pip.dart';
import '../../services/track_fallback.dart' show isImageSubtitle;
import 'seek_bar.dart';
import 'next_episode.dart';
import 'playback_tuning.dart';
import 'player_buttons.dart';
import 'player_overlays.dart';

class PlayerPage extends StatefulWidget {
  const PlayerPage({super.key, required this.room});

  final RoomController room;

  @override
  State<PlayerPage> createState() => _PlayerPageState();
}

class _PlayerPageState extends State<PlayerPage> {
  RoomController get room => widget.room;
  Player get player => room.player;

  bool _controls = true;
  bool _chat = false;
  bool _fullscreen = false;
  Timer? _hide;
  bool _dragging = false;

  /// X-Ray : affiché peu après la mise en pause, masqué à la reprise.
  bool _xray = false;
  Timer? _xrayTimer;
  StreamSubscription? _playingSub;
  final _focus = FocusNode();
  final _floating = <FloatingReaction>[];
  StreamSubscription? _reactionSub;

  /// Image dans l'image possible sur cet appareil.
  bool _pipSupported = false;
  bool _pipHover = false;

  @override
  void initState() {
    super.initState();
    room.setWatching(true);
    Pip.supported().then((v) {
      if (mounted) setState(() => _pipSupported = v);
    });
    if (Platform.isAndroid) {
      // Libère la mémoire des affiches pour laisser la place à la vidéo.
      PaintingBinding.instance.imageCache.clear();
      PaintingBinding.instance.imageCache.clearLiveImages();
    }
    _reactionSub = room.reactions.listen((r) => _showReaction(r.$1, r.$2));
    _playingSub = player.stream.playing.listen(_onPlaying);
    if (Platform.isAndroid) _setFullscreen(true);
    _bump();
  }

  @override
  void dispose() {
    _hide?.cancel();
    _reactionSub?.cancel();
    _playingSub?.cancel();
    _xrayTimer?.cancel();
    _focus.dispose();
    room.setWatching(false);
    unawaited(Pip.exit());
    if (_fullscreen) defaultExitNativeFullscreen();
    super.dispose();
  }

  /// « Moment préféré » : enregistre la position, avec une note facultative.
  Future<void> _markMoment() async {
    final m = room.current;
    if (m == null) return;
    final position = player.state.position.inMilliseconds / 1000;
    final note = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('♡ Moment préféré'),
        content: TextField(
          controller: note,
          autofocus: true,
          maxLength: 200,
          decoration: const InputDecoration(hintText: 'Une note ? (facultatif)'),
          onSubmitted: (_) => Navigator.pop(d, true),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Annuler')),
          FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Enregistrer')),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await room.game('moment', {
        'videoId': m.videoId ?? m.metaId,
        'metaId': m.metaId,
        'metaType': m.metaType ?? 'movie',
        'title': m.name ?? m.title,
        'position': position,
        if (note.text.trim().isNotEmpty) 'note': note.text.trim(),
      });
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('Moment enregistré dans vos souvenirs ♡')));
      }
    } on GameError catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  void _onPlaying(bool playing) {
    _xrayTimer?.cancel();
    if (playing) {
      if (_xray && mounted) setState(() => _xray = false);
      return;
    }
    // En pause : les commandes restent visibles (qui a mis en pause, Noter…).
    if (mounted) _bump();
    if (!room.settings.xrayOnPause) return;
    // Petit délai : pas de X-Ray pour une pause d'une fraction de seconde
    // (synchronisation, chargement).
    _xrayTimer = Timer(const Duration(milliseconds: 600), () {
      if (mounted && !player.state.playing && player.state.duration > Duration.zero) {
        setState(() => _xray = true);
      }
    });
  }

  void _bump() {
    _hide?.cancel();
    if (!_controls) setState(() => _controls = true);
    _hide = Timer(const Duration(seconds: 3), () {
      if (mounted && player.state.playing && !_dragging) setState(() => _controls = false);
    });
  }

  Future<void> _setFullscreen(bool value) async {
    if (value && Platform.isWindows) await Pip.exit();
    _fullscreen = value;
    value ? await defaultEnterNativeFullscreen() : await defaultExitNativeFullscreen();
    if (mounted) setState(() {});
  }

  Future<void> _enterPip() async {
    // Sur PC, l'image dans l'image remplace le plein écran.
    if (_fullscreen && !Platform.isAndroid) await _setFullscreen(false);
    setState(() => _chat = false);
    await Pip.enter(width: player.state.width ?? 16, height: player.state.height ?? 9);
  }

  /// Image dans l'image : la vidéo seule.
  /// Sur PC, comme Firefox : pas de barre de titre ; on fait glisser la vidéo
  /// pour la déplacer, on tire un bord pour l'agrandir ; au survol : reculer
  /// de 10 s, lecture/pause, avancer de 10 s, « Agrandir » et la progression.
  /// Sur Android, les boutons sont ceux du système (mêmes actions).
  Widget _pipView() {
    final pc = Platform.isWindows;
    final video = ValueListenableBuilder<double>(
      valueListenable: room.subtitleScale,
      builder: (context, scale, _) => Video(
        controller: room.video,
        controls: NoVideoControls,
        pauseUponEnteringBackgroundMode: false,
        subtitleViewConfiguration: SubtitleViewConfiguration(
          style: TextStyle(
            fontSize: 30 * scale,
            color: Colors.white,
            shadows: const [Shadow(blurRadius: 4, color: Colors.black)],
          ),
        ),
      ),
    );
    if (!pc) return video;
    return Focus(
      focusNode: _focus,
      autofocus: true,
      onKeyEvent: _onKey,
      child: MouseRegion(
        onEnter: (_) => setState(() => _pipHover = true),
        onHover: (_) {
          if (!_pipHover) setState(() => _pipHover = true);
        },
        onExit: (_) => setState(() => _pipHover = false),
        child: Stack(
          fit: StackFit.expand,
          children: [
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onPanStart: (_) => Pip.dragMove(),
              onDoubleTap: Pip.exit,
              child: MouseRegion(cursor: SystemMouseCursors.move, child: video),
            ),
            if (_pipHover) ...[
              const IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [Colors.black54, Colors.black12, Colors.black54],
                    ),
                  ),
                ),
              ),
              Positioned(
                top: 4,
                right: 4,
                child: IconButton(
                  tooltip: 'Agrandir (double-clic)',
                  icon: const Icon(Icons.open_in_full, color: Colors.white, size: 20),
                  onPressed: Pip.exit,
                ),
              ),
              Center(
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      tooltip: 'Reculer de 10 s (←)',
                      iconSize: 30,
                      icon: const Icon(Icons.replay_10, color: Colors.white),
                      onPressed: () => room.seekBy(-10),
                    ),
                    const SizedBox(width: 6),
                    PlayPauseButton(room: room, size: 40),
                    const SizedBox(width: 6),
                    IconButton(
                      tooltip: 'Avancer de 10 s (→)',
                      iconSize: 30,
                      icon: const Icon(Icons.forward_10, color: Colors.white),
                      onPressed: () => room.seekBy(10),
                    ),
                  ],
                ),
              ),
              Positioned(left: 10, right: 10, bottom: 8, child: PipProgress(player: player)),
            ],
            // Bords et coins : on tire pour agrandir ou rétrécir.
            for (final (h, v) in const [(-1, 0), (1, 0), (0, -1), (0, 1), (-1, -1), (1, -1), (-1, 1), (1, 1)])
              _resizeHandle(h, v),
          ],
        ),
      ),
    );
  }

  Widget _resizeHandle(int h, int v) {
    const edge = 6.0, corner = 14.0;
    final cursor = switch ((h, v)) {
      (0, _) => SystemMouseCursors.resizeUpDown,
      (_, 0) => SystemMouseCursors.resizeLeftRight,
      (-1, -1) || (1, 1) => SystemMouseCursors.resizeUpLeftDownRight,
      _ => SystemMouseCursors.resizeUpRightDownLeft,
    };
    final isCorner = h != 0 && v != 0;
    return Positioned(
      left: h == 1 ? null : (h == -1 ? 0 : (isCorner ? null : corner)),
      right: h == -1 ? null : (h == 1 ? 0 : (isCorner ? null : corner)),
      top: v == 1 ? null : (v == -1 ? 0 : corner),
      bottom: v == -1 ? null : (v == 1 ? 0 : corner),
      width: h == 0 ? null : (isCorner ? corner : edge),
      height: v == 0 ? null : (isCorner ? corner : edge),
      child: MouseRegion(
        cursor: cursor,
        child: GestureDetector(behavior: HitTestBehavior.opaque, onPanStart: (_) => Pip.dragResize(h, v)),
      ),
    );
  }

  void _showReaction(String from, String emoji) {
    if (!mounted) return;
    final r = FloatingReaction(emoji, from, UniqueKey());
    setState(() => _floating.add(r));
    Future.delayed(const Duration(milliseconds: 2600), () {
      if (mounted) setState(() => _floating.remove(r));
    });
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent e) {
    if (e is! KeyDownEvent) return KeyEventResult.ignored;
    final k = e.logicalKey;
    if (k == LogicalKeyboardKey.space || k == LogicalKeyboardKey.keyK) {
      room.togglePlay();
    } else if (k == LogicalKeyboardKey.arrowLeft) {
      room.seekBy(-10);
    } else if (k == LogicalKeyboardKey.arrowRight) {
      room.seekBy(10);
    } else if (k == LogicalKeyboardKey.keyF) {
      _setFullscreen(!_fullscreen);
    } else if (k == LogicalKeyboardKey.escape && _fullscreen) {
      _setFullscreen(false);
    } else {
      return KeyEventResult.ignored;
    }
    _bump();
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<bool>(
    valueListenable: Pip.active,
    builder: (context, pip, _) => pip ? Scaffold(backgroundColor: Colors.black, body: _pipView()) : _fullView(context),
  );

  Widget _fullView(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 900;
    final video = Focus(
      focusNode: _focus,
      autofocus: true,
      onKeyEvent: _onKey,
      child: MouseRegion(
        onHover: (_) => _bump(),
        cursor: _controls ? SystemMouseCursors.basic : SystemMouseCursors.none,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () {
            if (_controls && !Platform.isAndroid) {
              room.togglePlay();
            }
            _bump();
          },
          onDoubleTap: Platform.isAndroid ? null : () => _setFullscreen(!_fullscreen),
          child: Stack(
            fit: StackFit.expand,
            children: [
              RepaintBoundary(
                child: ValueListenableBuilder<double>(
                  valueListenable: room.subtitleScale,
                  builder: (context, scale, _) => Video(
                    controller: room.video,
                    controls: NoVideoControls,
                    pauseUponEnteringBackgroundMode: false,
                    subtitleViewConfiguration: SubtitleViewConfiguration(
                      style: TextStyle(
                        fontSize: 44 * scale,
                        color: Colors.white,
                        shadows: const [Shadow(blurRadius: 6, color: Colors.black)],
                      ),
                    ),
                  ),
                ),
              ),
              StreamBuilder<bool>(
                stream: player.stream.buffering,
                builder: (_, s) =>
                    (s.data ?? false) ? const Center(child: CircularProgressIndicator()) : const SizedBox.shrink(),
              ),
              for (var i = 0; i < _floating.length; i++)
                ReactionBubble(key: _floating[i].key, reaction: _floating[i], index: i),
              AnimatedOpacity(
                opacity: _controls ? 1 : 0,
                duration: const Duration(milliseconds: 200),
                child: IgnorePointer(ignoring: !_controls, child: _overlay(context)),
              ),
              // Fin d'épisode : « Épisode suivant dans 10 s ».
              Positioned(right: 24, bottom: 120, child: NextCountdown(room: room)),
              // X-Ray : glisse depuis le haut à gauche à la pause.
              Positioned(
                left: 16,
                top: MediaQuery.paddingOf(context).top + 60,
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 280),
                  switchInCurve: Curves.easeOutCubic,
                  switchOutCurve: Curves.easeInCubic,
                  transitionBuilder: (child, anim) => FadeTransition(
                    opacity: anim,
                    child: SlideTransition(
                      position: Tween(begin: const Offset(-0.25, -0.15), end: Offset.zero).animate(anim),
                      child: child,
                    ),
                  ),
                  child: _xray && room.current != null
                      ? XRayPanel(
                          key: ValueKey(room.current!.videoId ?? room.current!.url),
                          room: room,
                          media: room.current!,
                          onClose: () => setState(() => _xray = false),
                        )
                      : const SizedBox.shrink(),
                ),
              ),
            ],
          ),
        ),
      ),
    );

    return Scaffold(
      backgroundColor: Colors.black,
      body: ListenableBuilder(
        listenable: room,
        builder: (context, _) {
          if (_chat && wide) {
            return Row(
              children: [
                Expanded(child: video),
                SizedBox(
                  width: 340,
                  child: Material(child: ChatView(room: room)),
                ),
              ],
            );
          }
          if (_chat) {
            return Stack(
              children: [
                video,
                Positioned(
                  right: 0,
                  top: 0,
                  bottom: 0,
                  width: 300,
                  child: Material(
                    color: Colors.black87,
                    child: SafeArea(child: ChatView(room: room, compact: true)),
                  ),
                ),
              ],
            );
          }
          return video;
        },
      ),
    );
  }

  Widget _overlay(BuildContext context) {
    final theme = Theme.of(context);
    return DecoratedBox(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          // Couleurs régulièrement espacées (pas de « stops » : rendu fiable partout).
          colors: [
            Colors.black54,
            Colors.transparent,
            Colors.transparent,
            Colors.transparent,
            Colors.black38,
            Colors.black87,
          ],
        ),
      ),
      child: SafeArea(
        child: Column(
          children: [
            Row(
              children: [
                IconButton(
                  tooltip: 'Quitter le lecteur',
                  icon: const Icon(Icons.arrow_back, color: Colors.white),
                  onPressed: () => Navigator.of(context).maybePop(),
                ),
                Expanded(
                  // Suit le salon : l'épisode change sans quitter le lecteur.
                  child: ListenableBuilder(
                    listenable: room,
                    builder: (context, _) => Text(
                      room.current?.title ?? '',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleMedium?.copyWith(color: Colors.white),
                    ),
                  ),
                ),
                SyncBadge(room: room),
                if (room.inRoom && room.current?.metaId != null)
                  IconButton(
                    tooltip: 'Moment préféré',
                    icon: const Icon(Icons.favorite_border, color: Colors.white),
                    onPressed: _markMoment,
                  ),
                if (_pipSupported)
                  IconButton(
                    tooltip: 'Image dans l\'image',
                    icon: const Icon(Icons.picture_in_picture_alt, color: Colors.white),
                    onPressed: _enterPip,
                  ),
                IconButton(
                  tooltip: 'Pistes audio et sous-titres',
                  icon: const Icon(Icons.subtitles, color: Colors.white),
                  onPressed: () => _tracksSheet(context),
                ),
                if (room.inRoom)
                  IconButton(
                    tooltip: 'Discussion',
                    icon: Badge(
                      isLabelVisible: room.unread > 0 && !_chat,
                      label: Text('${room.unread}'),
                      child: const Icon(Icons.chat, color: Colors.white),
                    ),
                    onPressed: () => setState(() => _chat = !_chat),
                  ),
              ],
            ),
            const Spacer(),
            // En salon et en pause : QUI a mis pause, en grand, au-dessus du
            // bouton lecture (au centre de l'écran, sur PC comme sur téléphone).
            PausedBy(room: room, withButton: !Platform.isAndroid),
            if (Platform.isAndroid) ...[
              const SizedBox(height: 8),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  IconButton(
                    tooltip: 'Reculer de 10 s',
                    iconSize: 40,
                    icon: const Icon(Icons.replay_10, color: Colors.white),
                    onPressed: () => room.seekBy(-10),
                  ),
                  const SizedBox(width: 32),
                  PlayPauseButton(room: room, size: 64),
                  const SizedBox(width: 32),
                  IconButton(
                    tooltip: 'Avancer de 10 s',
                    iconSize: 40,
                    icon: const Icon(Icons.forward_10, color: Colors.white),
                    onPressed: () => room.seekBy(10),
                  ),
                ],
              ),
            ],
            const Spacer(),
            // Juste au-dessus de la barre, à droite : le bouton pour noter.
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Row(
                children: [
                  const Spacer(),
                  NextEpisodeButton(room: room),
                  const SizedBox(width: 8),
                  RateButton(room: room),
                ],
              ),
            ),
            _seekBar(),
            Row(
              children: [
                if (!Platform.isAndroid) ...[
                  PlayPauseButton(room: room, size: 32),
                  IconButton(
                    tooltip: 'Reculer de 10 s (←)',
                    icon: const Icon(Icons.replay_10, color: Colors.white),
                    onPressed: () => room.seekBy(-10),
                  ),
                  IconButton(
                    tooltip: 'Avancer de 10 s (→)',
                    icon: const Icon(Icons.forward_10, color: Colors.white),
                    onPressed: () => room.seekBy(10),
                  ),
                  VolumeButton(room: room),
                ],
                const SizedBox(width: 8),
                // Se met à jour quand la position OU la durée change (la durée arrive
                // parfois après l'ouverture, film encore en pause).
                StreamBuilder<Duration>(
                  stream: player.stream.duration,
                  builder: (_, _) => StreamBuilder<Duration>(
                    stream: player.stream.position,
                    builder: (_, _) => Text(
                      '${_fmt(player.state.position)} / ${_fmt(player.state.duration)}',
                      style: const TextStyle(color: Colors.white),
                    ),
                  ),
                ),
                const Spacer(),
                if (room.inRoom)
                  for (final e in const ['❤️', '😂', '😮'])
                    IconButton(
                      tooltip: 'Envoyer $e',
                      onPressed: () => room.sendReaction(e),
                      icon: Text(e, style: const TextStyle(fontSize: 18)),
                    ),
                IconButton(
                  tooltip: _fullscreen ? 'Quitter le plein écran (Échap)' : 'Plein écran (F)',
                  icon: Icon(_fullscreen ? Icons.fullscreen_exit : Icons.fullscreen, color: Colors.white),
                  onPressed: () => _setFullscreen(!_fullscreen),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _seekBar() =>
      SeekBar(player: player, onSeek: room.seekTo, onActivity: _bump, onDragging: (v) => _dragging = v);

  Future<void> _tracksSheet(BuildContext context) async {
    final tracks = player.state.tracks;
    final current = player.state.track;
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (context) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.6,
        builder: (context, scroll) => ListView(
          controller: scroll,
          children: [
            const ListTile(title: Text('Audio'), leading: Icon(Icons.audiotrack)),
            for (final t in tracks.audio.where((t) => t.id != 'auto' && t.id != 'no'))
              ListTile(
                leading: Icon(t.id == current.audio.id ? Icons.radio_button_checked : Icons.radio_button_unchecked),
                title: Text(_trackName(t.title, t.language, t.id)),
                onTap: () {
                  player.setAudioTrack(t);
                  Navigator.pop(context);
                },
              ),
            const Divider(),
            const ListTile(title: Text('Sous-titres'), leading: Icon(Icons.subtitles)),
            ListTile(
              leading: Icon('no' == current.subtitle.id ? Icons.radio_button_checked : Icons.radio_button_unchecked),
              title: const Text('Désactivés'),
              onTap: () {
                player.setSubtitleTrack(SubtitleTrack.no());
                Navigator.pop(context);
              },
            ),
            for (final t in tracks.subtitle.where((t) => t.id != 'auto' && t.id != 'no'))
              ListTile(
                leading: Icon(t.id == current.subtitle.id ? Icons.radio_button_checked : Icons.radio_button_unchecked),
                title: Text(
                  '${_trackName(t.title, t.language, t.id)}${isImageSubtitle(t.codec) ? ' · en image (non affichés)' : ''}',
                ),
                onTap: () {
                  player.setSubtitleTrack(t);
                  Navigator.pop(context);
                },
              ),
            ListTile(
              leading: const Icon(Icons.cloud_download_outlined),
              title: const Text('Sous-titres en ligne (OpenSubtitles…)'),
              onTap: () {
                Navigator.pop(context);
                _onlineSubtitles(this.context);
              },
            ),
            const Divider(),
            PlaybackTuning(room: room),
            if (room.inRoom && !room.isHost) ...[
              const Divider(),
              SwitchListTile(
                secondary: const Icon(Icons.router),
                title: const Text('Lire via le PC de l\'hôte'),
                subtitle: const Text('Si le lien direct ne marche pas chez toi'),
                value: room.usingRelay,
                onChanged: (v) {
                  room.setRelay(v);
                  Navigator.pop(context);
                },
              ),
            ],
          ],
        ),
      ),
    );
  }

  Future<void> _onlineSubtitles(BuildContext context) async {
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (context) => FutureBuilder<List<SubtitleSource>>(
        future: room.onlineSubtitles(),
        builder: (context, snap) {
          if (snap.connectionState != ConnectionState.done) {
            return const SizedBox(height: 200, child: Center(child: CircularProgressIndicator()));
          }
          final list = snap.data ?? const [];
          if (list.isEmpty) {
            return const SizedBox(height: 120, child: Center(child: Text('Aucun sous-titre trouvé.')));
          }
          return ListView.builder(
            itemCount: list.length,
            itemBuilder: (context, i) => ListTile(
              leading: const Icon(Icons.closed_caption),
              title: Text(_langName(list[i].lang)),
              subtitle: Text('${list[i].addonName} · n°${i + 1}'),
              onTap: () {
                room.useSubtitle(list[i]);
                Navigator.pop(context);
              },
            ),
          );
        },
      ),
    );
  }

  static String _trackName(String? title, String? lang, String id) {
    final parts = [if (lang != null) _langName(lang), if (title != null && title.isNotEmpty) title];
    return parts.isEmpty ? 'Piste $id' : parts.join(' — ');
  }

  static String _langName(String code) => switch (code.toLowerCase()) {
    'fre' || 'fra' || 'fr' => 'Français',
    'eng' || 'en' => 'Anglais',
    'spa' || 'es' => 'Espagnol',
    'ger' || 'deu' || 'de' => 'Allemand',
    'ita' || 'it' => 'Italien',
    'por' || 'pt' || 'pob' => 'Portugais',
    'jpn' || 'ja' => 'Japonais',
    'ara' || 'ar' => 'Arabe',
    _ => code,
  };

  static String _fmt(Duration d) {
    final h = d.inHours;
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return h > 0 ? '$h:$m:$s' : '$m:$s';
  }
}
