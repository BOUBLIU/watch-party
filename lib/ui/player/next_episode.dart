import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../room_controller.dart';
import '../../game/config.dart';
import '../game/pact_ui.dart' show pactAllowsSolo;
import 'player_controls.dart';

/// Fin d'épisode : « Épisode suivant dans 10 s », lancé tout seul pour vous
/// deux (par le PC de l'hôte), avec « Maintenant » et « Annuler ».
class NextCountdown extends StatefulWidget {
  const NextCountdown({super.key, required this.room});
  final RoomController room;

  @override
  State<NextCountdown> createState() => _NextCountdownState();
}

class _NextCountdownState extends State<NextCountdown> {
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
class NextEpisodeButton extends StatefulWidget {
  const NextEpisodeButton({super.key, required this.room});
  final RoomController room;

  @override
  State<NextEpisodeButton> createState() => _NextEpisodeButtonState();
}

class _NextEpisodeButtonState extends State<NextEpisodeButton> {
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
