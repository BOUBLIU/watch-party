import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

import '../common/theme.dart';

/// Barre de progression : affiche le temps sous la souris au survol
/// (et sous le doigt pendant qu'on fait glisser), plus la partie déjà chargée.
class SeekBar extends StatefulWidget {
  const SeekBar({
    super.key,
    required this.player,
    required this.onSeek,
    required this.onActivity,
    required this.onDragging,
  });

  final Player player;
  final ValueChanged<Duration> onSeek;
  final VoidCallback onActivity;
  final ValueChanged<bool> onDragging;

  @override
  State<SeekBar> createState() => _SeekBarState();
}

class _SeekBarState extends State<SeekBar> {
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
                              formatDuration(timeAt(pointer)),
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
