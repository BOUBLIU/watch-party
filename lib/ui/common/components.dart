import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../main.dart' show messengerKey;
import 'theme.dart';

// ------------------------------------------------------------ Retours

/// Lance [action] juste après la prochaine image, et demande cette image :
/// sans ça, une fenêtre attendait que quelque chose d'autre bouge à l'écran
/// (mouvement de souris…) avant de s'ouvrir.
void afterNextFrame(VoidCallback action) {
  WidgetsBinding.instance
    ..addPostFrameCallback((_) => action())
    ..ensureVisualUpdate();
}

/// Message bref en bas de l'écran, avec « Annuler » quand l'action est
/// réversible (et Ctrl+Z, voir [UndoShortcut]).
void notify(String message, {VoidCallback? undo, Duration duration = const Duration(seconds: 5)}) {
  final messenger = messengerKey.currentState;
  Undo._last = undo;
  if (messenger == null) return;
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(message),
        duration: duration,
        action: undo == null ? null : SnackBarAction(label: 'Annuler', onPressed: Undo.run),
      ),
    );
}

/// Dernière action réversible (une seule, comme dans la plupart des apps).
abstract final class Undo {
  static VoidCallback? _last;

  static bool get canUndo => _last != null;

  /// Rend une action annulable par Ctrl+Z sans afficher de message.
  static void register(VoidCallback? undo) => _last = undo;

  static void run() {
    final undo = _last;
    _last = null;
    if (undo == null) return;
    undo();
    messengerKey.currentState
      ?..hideCurrentSnackBar()
      ..showSnackBar(const SnackBar(content: Text('Annulé.'), duration: Duration(seconds: 2)));
  }
}

class _UndoIntent extends Intent {
  const _UndoIntent();
}

class _UndoAction extends Action<_UndoIntent> {
  /// Dans un champ de texte, Ctrl+Z annule la saisie (comportement habituel).
  @override
  bool isEnabled(_UndoIntent intent) {
    final ctx = FocusManager.instance.primaryFocus?.context;
    final editing =
        ctx != null && (ctx.widget is EditableText || ctx.findAncestorWidgetOfExactType<EditableText>() != null);
    return Undo.canUndo && !editing;
  }

  @override
  Object? invoke(_UndoIntent intent) {
    Undo.run();
    return null;
  }
}

/// Ctrl+Z (⌘Z) annule la dernière action réversible, partout dans l'app.
class UndoShortcut extends StatelessWidget {
  const UndoShortcut({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => Shortcuts(
    shortcuts: const {
      SingleActivator(LogicalKeyboardKey.keyZ, control: true): _UndoIntent(),
      SingleActivator(LogicalKeyboardKey.keyZ, meta: true): _UndoIntent(),
    },
    child: Actions(actions: {_UndoIntent: _UndoAction()}, child: child),
  );
}

/// Demande de confirmation avant une action qu'on ne peut pas annuler.
Future<bool> confirm(
  BuildContext context, {
  required String title,
  required String message,
  required String confirmLabel,
  bool destructive = false,
}) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (dialog) => AlertDialog(
      title: Text(title),
      content: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 440), child: Text(message)),
      actions: [
        TextButton(onPressed: () => Navigator.pop(dialog, false), child: const Text('Annuler')),
        FilledButton(
          autofocus: !destructive,
          style: destructive ? FilledButton.styleFrom(backgroundColor: const Color(0xFFB3261E)) : null,
          onPressed: () => Navigator.pop(dialog, true),
          child: Text(confirmLabel),
        ),
      ],
    ),
  );
  return ok == true;
}

// ------------------------------------------------------------ États

/// État vide ou explication : icône, titre, texte et action éventuelle.
class EmptyState extends StatelessWidget {
  const EmptyState({super.key, this.icon, this.title, required this.message, this.action});

  final IconData? icon;
  final String? title;
  final String message;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(Space.xxl),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[Icon(icon, size: 44, color: AppColors.textDim), const SizedBox(height: Space.lg)],
              if (title != null) ...[
                Text(title!, textAlign: TextAlign.center, style: text.titleLarge),
                const SizedBox(height: Space.sm),
              ],
              Text(
                message,
                textAlign: TextAlign.center,
                style: text.bodyLarge?.copyWith(color: AppColors.textDim),
              ),
              if (action != null) ...[const SizedBox(height: Space.xl), action!],
            ],
          ),
        ),
      ),
    );
  }
}

/// Erreur de chargement, avec « Réessayer ».
class ErrorState extends StatelessWidget {
  const ErrorState({super.key, required this.message, required this.onRetry});
  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => EmptyState(
    icon: Icons.cloud_off_outlined,
    title: 'Oups',
    message: message,
    action: OutlinedButton.icon(onPressed: onRetry, icon: const Icon(Icons.refresh), label: const Text('Réessayer')),
  );
}

/// Titre de section, avec une explication facultative en dessous.
class SectionTitle extends StatelessWidget {
  const SectionTitle(this.title, {super.key, this.subtitle, this.trailing, this.large = false});

  final String title;
  final String? subtitle;
  final Widget? trailing;
  final bool large;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final heading = Semantics(header: true, child: Text(title, style: large ? text.headlineSmall : text.titleLarge));
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (trailing == null)
            heading
          else
            Row(
              children: [
                Expanded(child: heading),
                trailing!,
              ],
            ),
          if (subtitle != null) ...[
            const SizedBox(height: Space.xs),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: readableWidth),
              child: Text(subtitle!, style: text.bodySmall),
            ),
          ],
        ],
      ),
    );
  }
}

// ------------------------------------------------------------ Cartes

/// Zone cliquable accessible : souris (survol), doigt, et clavier (Tab puis
/// Entrée ou Espace). Grossit légèrement au survol et au focus, montre un
/// anneau blanc au clavier, et se fait défiler dans la vue quand elle reçoit
/// le focus.
class Pressable extends StatefulWidget {
  const Pressable({
    super.key,
    required this.child,
    required this.onTap,
    this.onLongPress,
    this.semanticLabel,
    this.radius = 8,
    this.zoom = true,
  });

  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final String? semanticLabel;
  final double radius;
  final bool zoom;

  @override
  State<Pressable> createState() => _PressableState();
}

class _PressableState extends State<Pressable> {
  bool _hover = false;
  bool _focus = false;

  @override
  Widget build(BuildContext context) =>
      ValueListenableBuilder<bool>(valueListenable: InputMode.keyboard, builder: (context, _, _) => _build(context));

  Widget _build(BuildContext context) {
    final ring = _focus && keyboardNavigation;
    final radius = BorderRadius.circular(widget.radius);
    return Semantics(
      button: true,
      label: widget.semanticLabel,
      child: AnimatedScale(
        scale: widget.zoom && (_hover || ring) ? 1.05 : 1,
        duration: Motion.fast,
        curve: Motion.curve,
        child: InkWell(
          borderRadius: radius,
          focusColor: Colors.transparent,
          hoverColor: Colors.transparent,
          onTap: widget.onTap,
          onLongPress: widget.onLongPress,
          onSecondaryTap: widget.onLongPress,
          onHover: (h) => setState(() => _hover = h),
          onFocusChange: (f) {
            setState(() => _focus = f);
            if (f && keyboardNavigation) {
              Scrollable.ensureVisible(context, alignment: 0.5, duration: Motion.normal, curve: Motion.curve);
            }
          },
          child: Stack(
            children: [
              widget.child,
              Positioned.fill(
                child: IgnorePointer(
                  child: AnimatedContainer(
                    duration: Motion.fast,
                    decoration: BoxDecoration(
                      borderRadius: radius,
                      border: Border.all(color: ring ? Colors.white : Colors.transparent, width: 3),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Pastille d'état : icône + texte (jamais la couleur seule).
class StatusChip extends StatelessWidget {
  const StatusChip({super.key, required this.icon, required this.label, required this.color});
  final IconData icon;
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.14),
      borderRadius: BorderRadius.circular(20),
      border: Border.all(color: color.withValues(alpha: 0.5)),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 14, color: color),
        const SizedBox(width: 6),
        Text(
          label,
          style: TextStyle(color: color, fontSize: 12.5, fontWeight: FontWeight.w700),
        ),
      ],
    ),
  );
}

/// Emplacement qui « respire » pendant le chargement (au lieu d'une roue) :
/// on voit déjà la forme de ce qui arrive.
class Skeleton extends StatefulWidget {
  const Skeleton({super.key, this.width, this.height, this.radius = 6});
  final double? width;
  final double? height;
  final double radius;

  @override
  State<Skeleton> createState() => _SkeletonState();
}

class _SkeletonState extends State<Skeleton> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1100))..repeat(reverse: true);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final box = Container(
      width: widget.width,
      height: widget.height,
      decoration: BoxDecoration(color: AppColors.surfaceHigh, borderRadius: BorderRadius.circular(widget.radius)),
    );
    // « Réduire les animations » du système : pas de pulsation.
    if (MediaQuery.disableAnimationsOf(context)) return box;
    return FadeTransition(
      opacity: Tween(begin: 0.45, end: 1.0).animate(CurvedAnimation(parent: _c, curve: Curves.easeInOut)),
      child: box,
    );
  }
}

/// Marges d'une page de contenu : le texte reste dans une colonne centrée
/// de [max] px sur grand écran (grille et espace blanc), plein écran sur téléphone.
EdgeInsets contentPadding(BuildContext context, {double max = 820, double top = Space.lg, double bottom = Space.xxl}) {
  final w = MediaQuery.sizeOf(context).width;
  final h = ((w - max) / 2).clamp(Space.lg, double.infinity);
  return EdgeInsets.fromLTRB(h, top, h, bottom);
}

// ------------------------------------------------------------ Logo

/// Les deux choupis sous leur plaid, suivis (ou non) du nom en toutes lettres.
class ChoupiflixLogo extends StatelessWidget {
  const ChoupiflixLogo({super.key, this.height = 38, this.wordmark = true});
  final double height;
  final bool wordmark;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Image.asset('assets/logo/mark.png', height: height, filterQuality: FilterQuality.medium),
      if (wordmark) ...[
        SizedBox(width: height * 0.22),
        Padding(
          padding: EdgeInsets.only(top: height * 0.12),
          child: Image.asset('assets/logo/wordmark.png', height: height * 0.62, filterQuality: FilterQuality.medium),
        ),
      ],
    ],
  );
}
