import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../../services/diag.dart';
import '../../services/settings.dart';

/// Fond de l'animation (le bleu nuit de la vidéo, bords compris) : le même
/// sur l'écran de lancement Android, pour un passage sans saut.
const launchBackground = Color(0xFF191F3A);

/// Animation de lancement : les deux choupis se blottissent sous le plaid
/// (3,4 s). L'app se prépare dessous pendant ce temps, puis l'animation
/// s'efface en fondu. Un clic ou une touche la passe.
class LaunchAnimation extends StatefulWidget {
  const LaunchAnimation({super.key, required this.settings, required this.child});
  final Settings settings;
  final Widget child;

  @override
  State<LaunchAnimation> createState() => _LaunchAnimationState();
}

class _LaunchAnimationState extends State<LaunchAnimation> with SingleTickerProviderStateMixin {
  static const asset = 'asset:///assets/launch/intro.mp4';

  /// Une seule fois par lancement de l'app.
  static bool _played = false;

  Player? _player;
  VideoController? _video;
  final _subs = <StreamSubscription>[];
  Timer? _safety;
  bool _visible = false;
  bool _firstFrame = false;
  bool _closing = false;
  late final _fade = AnimationController(vsync: this, duration: const Duration(milliseconds: 450), value: 1);

  @override
  void initState() {
    super.initState();
    if (_played || !widget.settings.launchAnimation) return;
    _played = true;
    _visible = true;
    unawaited(_start());
  }

  Future<void> _start() async {
    try {
      final player = Player();
      _player = player;
      _video = VideoController(player);
      _subs
        ..add(player.stream.completed.listen((done) => done ? _close() : null))
        // Les erreurs de libmpv ne sont pas toutes bloquantes (pas de carte
        // son, décodage matériel indisponible…) : on les note seulement.
        ..add(player.stream.error.listen((e) => Diag.log('Animation de lancement : $e')));
      await player.setVolume(widget.settings.launchSound ? 70 : 0);
      if (mounted) setState(() {});
      unawaited(
        _video!.waitUntilFirstFrameRendered.then((_) {
          if (mounted) setState(() => _firstFrame = true);
        }),
      );
      await player.open(Media(asset));
      // Vidéo illisible (rien au bout de 2,5 s) ou qui ne signale jamais sa
      // fin : on n'attend pas plus.
      _safety = Timer(const Duration(milliseconds: 2500), () {
        if (player.state.duration == Duration.zero) {
          _close();
        } else {
          _safety = Timer(const Duration(seconds: 5), _close);
        }
      });
    } catch (e) {
      Diag.log('Animation de lancement impossible : $e');
      _close();
    }
  }

  void _close() {
    if (_closing || !mounted) return;
    _closing = true;
    _safety?.cancel();
    _fade.reverse().whenComplete(() {
      if (!mounted) return;
      setState(() => _visible = false);
      _dispose();
    });
  }

  void _dispose() {
    for (final s in _subs) {
      s.cancel();
    }
    _subs.clear();
    final p = _player;
    _player = null;
    unawaited(p?.dispose());
  }

  @override
  void dispose() {
    _safety?.cancel();
    _fade.dispose();
    _dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      widget.child,
      if (_visible)
        FadeTransition(
          opacity: _fade,
          child: Focus(
            autofocus: true,
            onKeyEvent: (_, e) {
              _close();
              return KeyEventResult.handled;
            },
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: _close,
              child: Semantics(
                label: 'Choupiflix',
                button: true,
                hint: 'Toucher pour passer',
                child: ColoredBox(
                  color: launchBackground,
                  child: _video == null
                      ? const SizedBox.expand()
                      : Center(
                          child: AspectRatio(
                            aspectRatio: 16 / 9,
                            // Bords fondus dans le fond, et apparition en
                            // fondu : aucun cadre visible même si l'écran
                            // rend le bleu un poil différemment.
                            child: AnimatedOpacity(
                              opacity: _firstFrame ? 1 : 0,
                              duration: const Duration(milliseconds: 250),
                              child: ShaderMask(
                                blendMode: BlendMode.dstIn,
                                shaderCallback: (r) => const RadialGradient(
                                  radius: 0.75,
                                  colors: [Colors.white, Colors.white, Colors.transparent],
                                  stops: [0, 0.72, 1],
                                ).createShader(r),
                                child: Video(
                                  controller: _video!,
                                  controls: NoVideoControls,
                                  fill: launchBackground,
                                  wakelock: false,
                                ),
                              ),
                            ),
                          ),
                        ),
                ),
              ),
            ),
          ),
        ),
    ],
  );
}
