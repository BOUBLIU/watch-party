import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../models.dart';
import '../room_controller.dart';
import 'chat_view.dart';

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
  double? _dragValue;
  final _focus = FocusNode();
  final _floating = <_FloatingReaction>[];
  StreamSubscription? _reactionSub;

  @override
  void initState() {
    super.initState();
    room.setWatching(true);
    _reactionSub = room.reactions.listen((r) => _showReaction(r.$1, r.$2));
    if (Platform.isAndroid) _setFullscreen(true);
    _bump();
  }

  @override
  void dispose() {
    _hide?.cancel();
    _reactionSub?.cancel();
    _focus.dispose();
    room.setWatching(false);
    if (_fullscreen) defaultExitNativeFullscreen();
    super.dispose();
  }

  void _bump() {
    _hide?.cancel();
    if (!_controls) setState(() => _controls = true);
    _hide = Timer(const Duration(seconds: 3), () {
      if (mounted && player.state.playing && _dragValue == null) setState(() => _controls = false);
    });
  }

  Future<void> _setFullscreen(bool value) async {
    _fullscreen = value;
    value ? await defaultEnterNativeFullscreen() : await defaultExitNativeFullscreen();
    if (mounted) setState(() {});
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
  Widget build(BuildContext context) {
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
          child: Stack(fit: StackFit.expand, children: [
            Video(
              controller: room.video,
              controls: NoVideoControls,
              pauseUponEnteringBackgroundMode: false,
              subtitleViewConfiguration: const SubtitleViewConfiguration(
                style: TextStyle(
                  fontSize: 44,
                  color: Colors.white,
                  shadows: [Shadow(blurRadius: 6, color: Colors.black)],
                ),
              ),
            ),
            StreamBuilder<bool>(
              stream: player.stream.buffering,
              builder: (_, s) => (s.data ?? false)
                  ? const Center(child: CircularProgressIndicator())
                  : const SizedBox.shrink(),
            ),
            for (var i = 0; i < _floating.length; i++)
              _ReactionBubble(key: _floating[i].key, reaction: _floating[i], index: i),
            AnimatedOpacity(
              opacity: _controls ? 1 : 0,
              duration: const Duration(milliseconds: 200),
              child: IgnorePointer(ignoring: !_controls, child: _overlay(context)),
            ),
          ]),
        ),
      ),
    );

    return Scaffold(
      backgroundColor: Colors.black,
      body: ListenableBuilder(
        listenable: room,
        builder: (context, _) {
          if (_chat && wide) {
            return Row(children: [
              Expanded(child: video),
              SizedBox(width: 340, child: Material(child: ChatView(room: room))),
            ]);
          }
          if (_chat) {
            return Stack(children: [
              video,
              Positioned(
                right: 0,
                top: 0,
                bottom: 0,
                width: 300,
                child: Material(color: Colors.black87, child: SafeArea(child: ChatView(room: room, compact: true))),
              ),
            ]);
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
          colors: [Colors.black54, Colors.transparent, Colors.transparent, Colors.black87],
          stops: [0, 0.2, 0.7, 1],
        ),
      ),
      child: SafeArea(
        child: Column(children: [
          Row(children: [
            IconButton(
              icon: const Icon(Icons.arrow_back, color: Colors.white),
              onPressed: () => Navigator.of(context).maybePop(),
            ),
            Expanded(
              child: Text(room.current?.title ?? '',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleMedium?.copyWith(color: Colors.white)),
            ),
            _SyncBadge(room: room),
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
          ]),
          const Spacer(),
          if (Platform.isAndroid)
            Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              IconButton(
                iconSize: 40,
                icon: const Icon(Icons.replay_10, color: Colors.white),
                onPressed: () => room.seekBy(-10),
              ),
              const SizedBox(width: 32),
              _PlayButton(room: room, size: 64),
              const SizedBox(width: 32),
              IconButton(
                iconSize: 40,
                icon: const Icon(Icons.forward_10, color: Colors.white),
                onPressed: () => room.seekBy(10),
              ),
            ]),
          const Spacer(),
          _seekBar(),
          Row(children: [
            if (!Platform.isAndroid) ...[
              _PlayButton(room: room, size: 32),
              IconButton(icon: const Icon(Icons.replay_10, color: Colors.white), onPressed: () => room.seekBy(-10)),
              IconButton(icon: const Icon(Icons.forward_10, color: Colors.white), onPressed: () => room.seekBy(10)),
              _VolumeButton(player: player),
            ],
            const SizedBox(width: 8),
            StreamBuilder<Duration>(
              stream: player.stream.position,
              builder: (_, _) => Text(
                '${_fmt(player.state.position)} / ${_fmt(player.state.duration)}',
                style: const TextStyle(color: Colors.white),
              ),
            ),
            const Spacer(),
            if (room.inRoom)
              for (final e in const ['❤️', '😂', '😮'])
                IconButton(onPressed: () => room.sendReaction(e), icon: Text(e, style: const TextStyle(fontSize: 18))),
            IconButton(
              icon: Icon(_fullscreen ? Icons.fullscreen_exit : Icons.fullscreen, color: Colors.white),
              onPressed: () => _setFullscreen(!_fullscreen),
            ),
          ]),
        ]),
      ),
    );
  }

  Widget _seekBar() {
    return StreamBuilder<Duration>(
      stream: player.stream.position,
      builder: (context, _) {
        final total = player.state.duration.inMilliseconds.toDouble();
        final pos = player.state.position.inMilliseconds.toDouble();
        final buffer = player.state.buffer.inMilliseconds.toDouble();
        final max = total > 0 ? total : 1.0;
        return SliderTheme(
          data: SliderTheme.of(context).copyWith(
            trackHeight: 3,
            thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
            secondaryActiveTrackColor: Colors.white38,
          ),
          child: Slider(
            value: (_dragValue ?? pos).clamp(0, max),
            secondaryTrackValue: buffer.clamp(0, max),
            max: max,
            onChanged: total > 0
                ? (v) {
                    setState(() => _dragValue = v);
                    _bump();
                  }
                : null,
            onChangeEnd: (v) {
              setState(() => _dragValue = null);
              room.seekTo(Duration(milliseconds: v.round()));
            },
          ),
        );
      },
    );
  }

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
        builder: (context, scroll) => ListView(controller: scroll, children: [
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
              title: Text(_trackName(t.title, t.language, t.id)),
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
        ]),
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

class _PlayButton extends StatelessWidget {
  const _PlayButton({required this.room, required this.size});
  final RoomController room;
  final double size;

  @override
  Widget build(BuildContext context) => StreamBuilder<bool>(
        stream: room.player.stream.playing,
        builder: (_, _) => IconButton(
          iconSize: size,
          icon: Icon(room.player.state.playing ? Icons.pause : Icons.play_arrow, color: Colors.white),
          onPressed: room.togglePlay,
        ),
      );
}

class _VolumeButton extends StatelessWidget {
  const _VolumeButton({required this.player});
  final Player player;

  @override
  Widget build(BuildContext context) => StreamBuilder<double>(
        stream: player.stream.volume,
        builder: (_, _) {
          final v = player.state.volume;
          return Row(mainAxisSize: MainAxisSize.min, children: [
            IconButton(
              icon: Icon(v == 0 ? Icons.volume_off : Icons.volume_up, color: Colors.white),
              onPressed: () => player.setVolume(v == 0 ? 100 : 0),
            ),
            SizedBox(
              width: 100,
              child: Slider(value: v.clamp(0, 100), max: 100, onChanged: player.setVolume),
            ),
          ]);
        },
      );
}

/// Indique si on est bien calé avec le salon.
class _SyncBadge extends StatelessWidget {
  const _SyncBadge({required this.room});
  final RoomController room;

  @override
  Widget build(BuildContext context) {
    if (!room.inRoom) {
      return const Chip(label: Text('Solo'), visualDensity: VisualDensity.compact);
    }
    final d = room.drift.abs();
    final (color, text) = d < 0.4
        ? (Colors.green, 'Synchro')
        : d < 2
            ? (Colors.orange, 'Rattrapage…')
            : (Colors.red, 'Décalé');
    return Tooltip(
      message: 'Écart avec le salon : ${room.drift.toStringAsFixed(2)} s'
          '${room.usingRelay ? '\nLecture via le PC de l\'hôte' : ''}',
      child: Chip(
        avatar: Icon(Icons.circle, size: 12, color: color),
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
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(reaction.emoji, style: const TextStyle(fontSize: 40)),
          Text(reaction.from, style: const TextStyle(color: Colors.white, fontSize: 12)),
        ]),
      ),
    );
  }
}
