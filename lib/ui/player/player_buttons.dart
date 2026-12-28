import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

import '../../room_controller.dart';
import '../../game/engine.dart' show GameError;
import '../game/episode_end_page.dart' show EpisodeEndPage, gameEpisode;

class PlayPauseButton extends StatelessWidget {
  const PlayPauseButton({super.key, required this.room, required this.size});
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

class VolumeButton extends StatelessWidget {
  const VolumeButton({super.key, required this.room});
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

/// « Noter » : seulement en pause, vers la fin de l'épisode ou du film.
class RateButton extends StatefulWidget {
  const RateButton({super.key, required this.room});
  final RoomController room;

  @override
  State<RateButton> createState() => _RateButtonState();
}

class _RateButtonState extends State<RateButton> {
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
          MaterialPageRoute<void>(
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
