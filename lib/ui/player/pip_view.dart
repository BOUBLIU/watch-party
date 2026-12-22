import 'package:material_ui/material_ui.dart';

import '../../room_controller.dart';
import '../../services/pip.dart';
import 'player_buttons.dart';
import 'player_overlays.dart';

/// Petite fenêtre sur PC, comme dans Firefox : la vidéo seule, sans barre de
/// titre ; au survol : reculer de 10 s, lecture/pause, avancer de 10 s,
/// « Agrandir » et la progression.
class PipWindow extends StatelessWidget {
  const PipWindow({super.key, required this.room, required this.video, required this.focusNode, required this.onKey});

  final RoomController room;
  final Widget video;
  final FocusNode focusNode;
  final FocusOnKeyEventCallback onKey;

  @override
  Widget build(BuildContext context) => Focus(
    focusNode: focusNode,
    autofocus: true,
    onKeyEvent: onKey,
    child: PipFrame(
      video: video,
      onExpand: Pip.exit,
      onDragMove: Pip.dragMove,
      onDragResize: Pip.dragResize,
      controls: Stack(
        fit: StackFit.expand,
        children: [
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
          Positioned(left: 10, right: 10, bottom: 8, child: PipProgress(player: room.player)),
        ],
      ),
    ),
  );
}

/// Le cadre de la petite fenêtre : glisser pour la déplacer, tirer un bord ou
/// un coin pour l'agrandir, double-clic pour revenir ; [controls] seulement au
/// survol.
///
/// Le survol est gardé ici, et non dans la page du lecteur : ce cadre disparaît
/// quand on quitte la petite fenêtre, donc il repart toujours de « pas survolé ».
/// (Flutter ne prévient pas de la sortie de la souris quand la zone disparaît
/// sous elle, par exemple après « Agrandir ».)
class PipFrame extends StatefulWidget {
  const PipFrame({
    super.key,
    required this.video,
    required this.controls,
    required this.onExpand,
    required this.onDragMove,
    required this.onDragResize,
  });

  final Widget video;
  final Widget controls;
  final VoidCallback onExpand;
  final VoidCallback onDragMove;
  final void Function(int h, int v) onDragResize;

  @override
  State<PipFrame> createState() => _PipFrameState();
}

class _PipFrameState extends State<PipFrame> {
  bool _hover = false;

  void _setHover(bool value) {
    if (_hover != value) setState(() => _hover = value);
  }

  @override
  Widget build(BuildContext context) => MouseRegion(
    onEnter: (_) => _setHover(true),
    onHover: (_) => _setHover(true),
    onExit: (_) => _setHover(false),
    child: Stack(
      fit: StackFit.expand,
      children: [
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onPanStart: (_) => widget.onDragMove(),
          onDoubleTap: widget.onExpand,
          child: MouseRegion(cursor: SystemMouseCursors.move, child: widget.video),
        ),
        if (_hover) ...[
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
          widget.controls,
          Positioned(
            top: 4,
            right: 4,
            child: IconButton(
              tooltip: 'Agrandir (double-clic)',
              icon: const Icon(Icons.open_in_full, color: Colors.white, size: 20),
              onPressed: widget.onExpand,
            ),
          ),
        ],
        // Bords et coins : on tire pour agrandir ou rétrécir.
        for (final (h, v) in const [(-1, 0), (1, 0), (0, -1), (0, 1), (-1, -1), (1, -1), (-1, 1), (1, 1)])
          _resizeHandle(h, v),
      ],
    ),
  );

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
        child: GestureDetector(behavior: HitTestBehavior.opaque, onPanStart: (_) => widget.onDragResize(h, v)),
      ),
    );
  }
}
