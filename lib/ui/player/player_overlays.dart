import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

import '../../room_controller.dart';
import '../common/theme.dart';
import 'player_buttons.dart';

/// « Léa — a mis pause » en grand, au-dessus du bouton lecture.
/// [withButton] : ajoute un grand bouton lecture dessous (PC, où le bouton
/// habituel est petit, en bas à gauche).
class PausedBy extends StatelessWidget {
  const PausedBy({super.key, required this.room, this.withButton = false});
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
              if (withButton) ...[const SizedBox(height: Space.md), PlayPauseButton(room: room, size: 72)],
            ],
          ),
        ),
      );
    },
  );
}

/// Indique si on est bien calé avec le salon.
class SyncBadge extends StatelessWidget {
  const SyncBadge({super.key, required this.room});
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

/// Petite fenêtre : barre de progression fine et temps.
class PipProgress extends StatelessWidget {
  const PipProgress({super.key, required this.player});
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

class FloatingReaction {
  FloatingReaction(this.emoji, this.from, this.key);
  final String emoji;
  final String from;
  final Key key;
}

class ReactionBubble extends StatelessWidget {
  const ReactionBubble({super.key, required this.reaction, required this.index});
  final FloatingReaction reaction;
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
