import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../../models.dart';
import '../../room_controller.dart';
import '../../game/config.dart';
import '../../game/engine.dart' show GameError;
import '../room/chat_view.dart';
import '../game/episode_end_page.dart' show EpisodeEndPage, gameEpisode;
import '../game/pact_ui.dart' show pactAllowsSolo;
import 'player_controls.dart';
import '../common/theme.dart';
import 'xray_panel.dart';
import '../../services/pip.dart';
import '../../services/track_fallback.dart' show isImageSubtitle;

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
  final _floating = <_FloatingReaction>[];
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
                    _PlayButton(room: room, size: 40),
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
              Positioned(left: 10, right: 10, bottom: 8, child: _PipProgress(player: player)),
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
    final r = _FloatingReaction(emoji, from, UniqueKey());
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
                _ReactionBubble(key: _floating[i].key, reaction: _floating[i], index: i),
              AnimatedOpacity(
                opacity: _controls ? 1 : 0,
                duration: const Duration(milliseconds: 200),
                child: IgnorePointer(ignoring: !_controls, child: _overlay(context)),
              ),
              // Fin d'épisode : « Épisode suivant dans 10 s ».
              Positioned(right: 24, bottom: 120, child: _NextCountdown(room: room)),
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
                _SyncBadge(room: room),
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
            _PausedBy(room: room, withButton: !Platform.isAndroid),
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
                  _PlayButton(room: room, size: 64),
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
                  _NextEpisodeButton(room: room),
                  const SizedBox(width: 8),
                  _RateButton(room: room),
                ],
              ),
            ),
            _seekBar(),
            Row(
              children: [
                if (!Platform.isAndroid) ...[
                  _PlayButton(room: room, size: 32),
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
                  _VolumeButton(room: room),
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
      _SeekBar(player: player, onSeek: room.seekTo, onActivity: _bump, onDragging: (v) => _dragging = v);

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
            _PlaybackTuning(room: room),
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

/// « Noter » : seulement en pause, vers la fin de l'épisode ou du film.
class _RateButton extends StatefulWidget {
  const _RateButton({required this.room});
  final RoomController room;

  @override
  State<_RateButton> createState() => _RateButtonState();
}

class _RateButtonState extends State<_RateButton> {
  bool _busy = false;

  Future<void> _open() async {
    final room = widget.room;
    setState(() => _busy = true);
    try {
      final key = await room.reportEnd();
      if (!mounted || key == null) return;
      if (gameEpisode(room.gameView.value, key) == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('On note ce qu\'on a regardé ensemble : il faut être connectés tous les deux.')),
        );
        return;
      }
      // Pendant qu'on note, l'épisode suivant attend (chez tout le monde) :
      // il ne doit pas se lancer derrière cet écran ni fermer les paris.
      room.holdNextCountdown(true);
      try {
        await Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => EpisodeEndPage(room: room, episodeKey: key),
          ),
        );
      } finally {
        room.holdNextCountdown(false);
      }
    } on GameError catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final room = widget.room;
    return StreamBuilder<bool>(
      stream: room.player.stream.playing,
      builder: (context, _) => StreamBuilder<Duration>(
        stream: room.player.stream.position,
        builder: (context, _) => ValueListenableBuilder<Map<String, dynamic>?>(
          valueListenable: room.gameView,
          builder: (context, view, _) {
            if (room.player.state.playing || view == null || !room.nearEnd) return const SizedBox.shrink();
            final m = room.current;
            final ep = gameEpisode(view, m?.videoId ?? m?.metaId ?? '');
            final rated = ep?['mine'] != null;
            return FilledButton.icon(
              onPressed: _busy ? null : _open,
              style: FilledButton.styleFrom(
                backgroundColor: rated ? Colors.white24 : Colors.amber,
                foregroundColor: rated ? Colors.white : Colors.black,
              ),
              icon: Icon(rated ? Icons.star_rounded : Icons.star_outline_rounded),
              label: Text(rated ? 'Nos notes' : 'Noter'),
            );
          },
        ),
      ),
    );
  }
}

/// Décalage des sous-titres et du son, taille des sous-titres.
class _PlaybackTuning extends StatelessWidget {
  const _PlaybackTuning({required this.room});
  final RoomController room;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: room,
    builder: (context, _) => Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const ListTile(title: Text('Réglages'), leading: Icon(Icons.tune)),
        DelayStepper(
          icon: Icons.subtitles_outlined,
          title: 'Décalage des sous-titres',
          help: 'En avance sur la voix : « + ». En retard : « − ». Touche le chiffre pour remettre à 0.',
          value: room.subDelay,
          onChanged: room.setSubDelay,
        ),
        DelayStepper(
          icon: Icons.graphic_eq,
          title: 'Décalage du son',
          help: 'Son en avance sur l\'image : « + ». En retard : « − ».',
          value: room.audioDelay,
          onChanged: room.setAudioDelay,
        ),
        ValueListenableBuilder<double>(
          valueListenable: room.subtitleScale,
          builder: (context, scale, _) => ListTile(
            leading: const Icon(Icons.format_size),
            title: const Text('Taille des sous-titres'),
            subtitle: Slider(
              value: scale,
              min: 0.5,
              max: 2.5,
              divisions: 20,
              label: '${(scale * 100).round()} %',
              onChanged: room.setSubtitleScale,
            ),
            trailing: Text('${(scale * 100).round()} %'),
          ),
        ),
      ],
    ),
  );
}

/// Fin d'épisode : « Épisode suivant dans 10 s », lancé tout seul pour vous
/// deux (par le PC de l'hôte), avec « Maintenant » et « Annuler ».
class _NextCountdown extends StatefulWidget {
  const _NextCountdown({required this.room});
  final RoomController room;

  @override
  State<_NextCountdown> createState() => _NextCountdownState();
}

class _NextCountdownState extends State<_NextCountdown> {
  Timer? _tick;

  /// Temps écoulé du compte (n'avance pas en pause ni pendant qu'on note).
  Duration? _elapsed;
  DateTime _lastTick = DateTime.now();
  bool _held = false;
  String? _for;
  bool _launching = false;

  RoomController get room => widget.room;

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(milliseconds: 250), (_) => _update());
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  void _update() {
    if (!mounted) return;
    final id = room.current?.videoId;
    final now = DateTime.now();
    final step = now.difference(_lastTick);
    _lastTick = now;
    if (id != _for) {
      _for = id;
      _elapsed = null;
      _launching = false;
    }
    if (!room.nextCountdownDue) {
      if (_elapsed != null) setState(() => _elapsed = null);
      return;
    }
    _held = room.nextCountdownHeld;
    final elapsed = _elapsed = _elapsed == null ? Duration.zero : (_held ? _elapsed! : _elapsed! + step);
    // L'hôte (ou seul·e) lance à 0 ; l'invité·e seulement si rien n'est venu 4 s après.
    final limit = RoomSources.nextCountdown + (room.launchesNext ? Duration.zero : const Duration(seconds: 4));
    if (elapsed >= limit && !_launching) {
      unawaited(_go());
      return;
    }
    setState(() {});
  }

  Future<void> _go() async {
    final m = room.current;
    if (m == null || m.nextVideoId == null || m.metaId == null || _launching) return;
    setState(() => _launching = true);
    final ok = await pactAllowsSolo(
      context,
      room,
      metaId: m.metaId!,
      videoId: m.nextVideoId!,
      episodeLabel: m.nextLabel ?? 'Épisode suivant',
    );
    if (!ok || !await room.playNext()) {
      room.cancelNextCountdown();
      if (mounted) setState(() => _launching = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final elapsed = _elapsed;
    if (elapsed == null) return const SizedBox.shrink();
    final total = RoomSources.nextCountdown.inMilliseconds;
    final left = (total - elapsed.inMilliseconds).clamp(0, total);
    return NextEpisodeCard(
      secondsLeft: (left / 1000).ceil(),
      progress: 1 - left / total,
      label: room.current?.nextLabel,
      paused: _held,
      launching: _launching,
      onNow: _go,
      onCancel: room.cancelNextCountdown,
    );
  }
}

/// « Épisode suivant » : vers la fin d'un épisode de série. La source est
/// cherchée à l'avance, le lancement est donc quasi immédiat (pour vous deux).
class _NextEpisodeButton extends StatefulWidget {
  const _NextEpisodeButton({required this.room});
  final RoomController room;

  @override
  State<_NextEpisodeButton> createState() => _NextEpisodeButtonState();
}

class _NextEpisodeButtonState extends State<_NextEpisodeButton> {
  bool _busy = false;

  bool get _visible {
    final room = widget.room;
    final m = room.current;
    final d = room.player.state.duration.inMilliseconds;
    // À la toute fin, le compte à rebours prend le relais.
    if (m?.nextVideoId == null || d <= 0 || room.nextCountdownDue) return false;
    return room.player.state.position.inMilliseconds / d >= GameConfig.episodeEndFraction;
  }

  Future<void> _go() async {
    final room = widget.room;
    final m = room.current;
    if (m == null || m.nextVideoId == null || m.metaId == null) return;
    setState(() => _busy = true);
    try {
      final ok = await pactAllowsSolo(
        context,
        room,
        metaId: m.metaId!,
        videoId: m.nextVideoId!,
        episodeLabel: m.nextLabel ?? 'Épisode suivant',
      );
      if (ok) await room.playNext();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final room = widget.room;
    return StreamBuilder<Duration>(
      stream: room.player.stream.position,
      builder: (context, _) {
        if (!_visible) return const SizedBox.shrink();
        final label = room.current?.nextLabel;
        return ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: FilledButton.icon(
            onPressed: _busy ? null : _go,
            style: FilledButton.styleFrom(backgroundColor: Colors.white, foregroundColor: Colors.black),
            icon: _busy || room.preparingNext
                ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.skip_next_rounded),
            label: Text(
              label == null ? 'Épisode suivant' : 'Épisode suivant · $label',
              overflow: TextOverflow.ellipsis,
            ),
          ),
        );
      },
    );
  }
}

/// « Léa — a mis pause » en grand, au-dessus du bouton lecture.
/// [withButton] : ajoute un grand bouton lecture dessous (PC, où le bouton
/// habituel est petit, en bas à gauche).
class _PausedBy extends StatelessWidget {
  const _PausedBy({required this.room, this.withButton = false});
  final RoomController room;
  final bool withButton;

  static const _shadow = [Shadow(color: Colors.black87, blurRadius: 16)];

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: room,
    builder: (context, _) {
      final s = room.remote;
      final who = s.pausedBy;
      if (!room.inRoom || s.playing || who == null || s.waitingFor != null) {
        return const SizedBox.shrink();
      }
      final me = who == room.myName;
      final big = MediaQuery.sizeOf(context).width >= 600;
      return Semantics(
        liveRegion: true,
        label: me ? 'Tu as mis pause' : '$who a mis pause',
        child: ExcludeSemantics(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                me ? 'Toi' : who,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: Colors.white,
                  fontSize: big ? 56 : 40,
                  fontWeight: FontWeight.w900,
                  height: 1.05,
                  shadows: _shadow,
                ),
              ),
              Text(
                me ? 'as mis pause' : 'a mis pause',
                style: TextStyle(color: Colors.white70, fontSize: big ? 20 : 16, shadows: _shadow),
              ),
              if (withButton) ...[const SizedBox(height: Space.md), _PlayButton(room: room, size: 72)],
            ],
          ),
        ),
      );
    },
  );
}

/// Petite fenêtre : barre de progression fine et temps.
class _PipProgress extends StatelessWidget {
  const _PipProgress({required this.player});
  final Player player;

  @override
  Widget build(BuildContext context) => StreamBuilder<Duration>(
    stream: player.stream.position,
    builder: (_, _) {
      final pos = player.state.position, total = player.state.duration;
      final value = total.inMilliseconds > 0 ? pos.inMilliseconds / total.inMilliseconds : 0.0;
      return IgnorePointer(
        child: Row(
          children: [
            Text(formatDuration(pos), style: const TextStyle(color: Colors.white, fontSize: 11)),
            const SizedBox(width: 8),
            Expanded(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(2),
                child: LinearProgressIndicator(
                  value: value.clamp(0.0, 1.0),
                  minHeight: 3,
                  backgroundColor: Colors.white24,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Text(formatDuration(total), style: const TextStyle(color: Colors.white, fontSize: 11)),
          ],
        ),
      );
    },
  );
}

class _PlayButton extends StatelessWidget {
  const _PlayButton({required this.room, required this.size});
  final RoomController room;
  final double size;

  @override
  Widget build(BuildContext context) => StreamBuilder<bool>(
    stream: room.player.stream.playing,
    builder: (_, _) => IconButton(
      tooltip: room.player.state.playing ? 'Pause (Espace)' : 'Lecture (Espace)',
      iconSize: size,
      icon: Icon(room.player.state.playing ? Icons.pause : Icons.play_arrow, color: Colors.white),
      onPressed: room.togglePlay,
    ),
  );
}

class _VolumeButton extends StatelessWidget {
  const _VolumeButton({required this.room});
  final RoomController room;
  Player get player => room.player;

  @override
  Widget build(BuildContext context) => StreamBuilder<double>(
    stream: player.stream.volume,
    builder: (_, _) {
      final v = player.state.volume;
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            tooltip: v == 0 ? 'Remettre le son' : 'Couper le son',
            icon: Icon(v == 0 ? Icons.volume_off : Icons.volume_up, color: Colors.white),
            onPressed: () => v == 0 ? room.unmute() : player.setVolume(0),
          ),
          SizedBox(
            width: 100,
            child: Slider(
              value: v.clamp(0, 100),
              max: 100,
              label: 'Volume',
              semanticFormatterCallback: (v) => 'Volume ${v.round()} %',
              onChanged: player.setVolume,
            ),
          ),
        ],
      );
    },
  );
}

/// Indique si on est bien calé avec le salon.
class _SyncBadge extends StatelessWidget {
  const _SyncBadge({required this.room});
  final RoomController room;

  @override
  Widget build(BuildContext context) =>
      ValueListenableBuilder<double>(valueListenable: room.driftNotifier, builder: (context, _, _) => _badge());

  Widget _badge() {
    if (!room.inRoom) {
      return const SizedBox.shrink();
    }
    final d = room.drift.abs();
    final waiting = room.remote.waitingFor;
    // Icône différente pour chaque état (pas seulement la couleur).
    final (icon, color, text) = waiting != null
        ? (Icons.hourglass_top, AppColors.warning, 'Attente de $waiting…')
        : d < 0.15
        ? (Icons.check_circle, AppColors.green, 'Synchro')
        : d < 1.5
        ? (Icons.sync, AppColors.warning, 'Rattrapage…')
        : (Icons.error_outline, AppColors.danger, 'Décalé');
    return Tooltip(
      message:
          'Écart avec le salon : ${(room.drift * 1000).round()} ms'
          '${room.usingRelay ? '\nLecture via le PC de l\'hôte' : ''}',
      child: Chip(
        avatar: Icon(icon, size: 16, color: color),
        label: Text('$text · ${room.members.length} 👤${room.usingRelay ? ' · relais' : ''}'),
        visualDensity: VisualDensity.compact,
      ),
    );
  }
}

class _FloatingReaction {
  _FloatingReaction(this.emoji, this.from, this.key);
  final String emoji;
  final String from;
  final Key key;
}

class _ReactionBubble extends StatelessWidget {
  const _ReactionBubble({super.key, required this.reaction, required this.index});
  final _FloatingReaction reaction;
  final int index;

  @override
  Widget build(BuildContext context) {
    return Positioned(
      right: 40.0 + (index % 4) * 36,
      bottom: 100,
      child: TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: 1),
        duration: const Duration(milliseconds: 2500),
        builder: (context, t, child) => Transform.translate(
          offset: Offset(0, -t * 260),
          child: Opacity(opacity: (1 - t).clamp(0, 1), child: child),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(reaction.emoji, style: const TextStyle(fontSize: 40)),
            Text(reaction.from, style: const TextStyle(color: Colors.white, fontSize: 12)),
          ],
        ),
      ),
    );
  }
}

/// Barre de progression : affiche le temps sous la souris au survol
/// (et sous le doigt pendant qu'on fait glisser), plus la partie déjà chargée.
class _SeekBar extends StatefulWidget {
  const _SeekBar({required this.player, required this.onSeek, required this.onActivity, required this.onDragging});

  final Player player;
  final ValueChanged<Duration> onSeek;
  final VoidCallback onActivity;
  final ValueChanged<bool> onDragging;

  @override
  State<_SeekBar> createState() => _SeekBarState();
}

class _SeekBarState extends State<_SeekBar> {
  static const _pad = 14.0;
  static const _bubbleWidth = 72.0;

  double? _hoverX;
  double? _dragFraction;

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    return StreamBuilder<Duration>(
      stream: widget.player.stream.position,
      builder: (context, _) {
        final state = widget.player.state;
        final total = state.duration.inMilliseconds;
        final enabled = total > 0;
        return LayoutBuilder(
          builder: (context, constraints) {
            final width = constraints.maxWidth;
            final trackWidth = math.max(1.0, width - 2 * _pad);
            double fractionAt(double x) => ((x - _pad) / trackWidth).clamp(0.0, 1.0);
            Duration timeAt(double f) => Duration(milliseconds: (total * f).round());

            final played = _dragFraction ?? (enabled ? state.position.inMilliseconds / total : 0.0);
            final buffered = enabled ? (state.buffer.inMilliseconds / total).clamp(0.0, 1.0) : 0.0;
            final pointer = _dragFraction ?? (_hoverX != null && enabled ? fractionAt(_hoverX!) : null);
            final active = pointer != null;
            final trackHeight = active ? 6.0 : 4.0;

            return MouseRegion(
              cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
              onHover: (e) {
                setState(() => _hoverX = e.localPosition.dx);
                widget.onActivity();
              },
              onExit: (_) => setState(() => _hoverX = null),
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapUp: enabled ? (d) => widget.onSeek(timeAt(fractionAt(d.localPosition.dx))) : null,
                onHorizontalDragStart: enabled
                    ? (d) {
                        widget.onDragging(true);
                        setState(() => _dragFraction = fractionAt(d.localPosition.dx));
                      }
                    : null,
                onHorizontalDragUpdate: enabled
                    ? (d) {
                        setState(() => _dragFraction = fractionAt(d.localPosition.dx));
                        widget.onActivity();
                      }
                    : null,
                onHorizontalDragEnd: enabled
                    ? (_) {
                        final f = _dragFraction;
                        setState(() => _dragFraction = null);
                        widget.onDragging(false);
                        if (f != null) widget.onSeek(timeAt(f));
                      }
                    : null,
                onHorizontalDragCancel: () {
                  setState(() => _dragFraction = null);
                  widget.onDragging(false);
                },
                child: SizedBox(
                  height: 48,
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      // Piste
                      Positioned(
                        left: _pad,
                        right: _pad,
                        bottom: 14,
                        height: trackHeight,
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(3),
                          child: Stack(
                            children: [
                              Container(color: Colors.white24),
                              FractionallySizedBox(
                                widthFactor: buffered,
                                child: Container(color: Colors.white38),
                              ),
                              FractionallySizedBox(
                                widthFactor: played.clamp(0.0, 1.0),
                                child: Container(color: accent),
                              ),
                            ],
                          ),
                        ),
                      ),
                      // Repère de survol
                      if (pointer != null && _dragFraction == null)
                        Positioned(
                          left: _pad + trackWidth * pointer - 1,
                          bottom: 12,
                          width: 2,
                          height: trackHeight + 4,
                          child: Container(color: Colors.white70),
                        ),
                      // Curseur
                      Positioned(
                        left: _pad + trackWidth * played.clamp(0.0, 1.0) - 7,
                        bottom: 14 + trackHeight / 2 - 7,
                        width: 14,
                        height: 14,
                        child: AnimatedScale(
                          scale: active ? 1.0 : 0.75,
                          duration: const Duration(milliseconds: 120),
                          child: DecoratedBox(
                            decoration: BoxDecoration(color: accent, shape: BoxShape.circle),
                          ),
                        ),
                      ),
                      // Bulle de temps
                      if (pointer != null)
                        Positioned(
                          left: (_pad + trackWidth * pointer - _bubbleWidth / 2).clamp(
                            0.0,
                            math.max(0.0, width - _bubbleWidth),
                          ),
                          bottom: 26,
                          width: _bubbleWidth,
                          child: Container(
                            padding: const EdgeInsets.symmetric(vertical: 4),
                            decoration: BoxDecoration(
                              color: Colors.black.withValues(alpha: 0.85),
                              borderRadius: BorderRadius.circular(6),
                              border: Border.all(color: Colors.white24),
                            ),
                            child: Text(
                              _PlayerPageState._fmt(timeAt(pointer)),
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.w600,
                                fontFeatures: [FontFeature.tabularFigures()],
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }
}
