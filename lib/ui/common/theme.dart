import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// Couleurs façon plateforme de streaming : fond noir, rouge vif.
///
/// Contrastes vérifiés (WCAG AA, texte normal ≥ 4,5:1) sur le fond :
/// blanc sur [red] 4,8:1 · [redText] 6,5:1 · [textDim] 9,4:1 · [green] 10:1.
abstract final class AppColors {
  // Couleurs du logo : bleu nuit, couverture terracotta, mascottes crème.
  static const background = Color(0xFF191F3A);
  static const surface = Color(0xFF222949);
  static const surfaceHigh = Color(0xFF2D3560);

  /// Fond des boutons principaux (texte blanc dessus, contraste 4,7:1).
  static const accent = Color(0xFFC05128);

  /// Terracotta clair, lisible pour du texte ou une icône sur fond sombre.
  static const accentText = Color(0xFFF59A70);

  /// Crème des mascottes : bouton « Lecture », pastilles choisies.
  static const cream = Color(0xFFFFF2E2);

  /// Texte sur fond crème (bleu nuit du logo).
  static const ink = Color(0xFF191F3A);

  /// Erreurs, refus, montants négatifs.
  static const danger = Color(0xFFFF7A7A);
  static const textDim = Color(0xFFB4B9D4);
  static const green = Color(0xFF46D369);

  /// Attention (en attente, à vérifier) : toujours accompagné d'une icône ou d'un mot.
  static const warning = Color(0xFFFFB547);

  /// Mode test : bandeau et pastille (texte noir dessus).
  static const amber = Color(0xFFFFC94D);

  /// Bordures discrètes et séparateurs.
  static const outline = Color(0x52FFFFFF);

  /// Barre de navigation (un cran plus sombre que le fond).
  static const navBar = Color(0xFF141933);
}

/// Espacements : toujours des multiples de 4 (grille régulière).
abstract final class Space {
  static const xs = 4.0;
  static const sm = 8.0;
  static const md = 12.0;
  static const lg = 16.0;
  static const xl = 24.0;
  static const xxl = 32.0;
  static const xxxl = 48.0;
}

/// Largeur maximale d'un bloc de texte : 60 à 75 caractères par ligne.
const readableWidth = 680.0;

/// Durées des animations : courtes, pour accompagner sans ralentir.
abstract final class Motion {
  static const fast = Duration(milliseconds: 150);
  static const normal = Duration(milliseconds: 250);
  static const curve = Curves.easeOutCubic;
}

/// Navigation au clavier en cours (comme `:focus-visible` sur le web) :
/// Tab ou les flèches l'activent, un clic ou un toucher l'arrête. L'anneau de
/// focus n'apparaît que dans ce mode, jamais après un simple clic.
abstract final class InputMode {
  static final keyboard = ValueNotifier(false);
  static final _navKeys = {
    LogicalKeyboardKey.tab,
    LogicalKeyboardKey.arrowUp,
    LogicalKeyboardKey.arrowDown,
    LogicalKeyboardKey.arrowLeft,
    LogicalKeyboardKey.arrowRight,
  };

  static void init() {
    HardwareKeyboard.instance.addHandler((e) {
      if (e is KeyDownEvent && _navKeys.contains(e.logicalKey)) keyboard.value = true;
      return false;
    });
    GestureBinding.instance.pointerRouter.addGlobalRoute((e) {
      if (e is! PointerDownEvent || !keyboard.value) return;
      keyboard.value = false;
      // Le bouton qui avait le focus clavier le perd (sauf un champ de texte).
      final focus = FocusManager.instance.primaryFocus;
      final ctx = focus?.context;
      if (ctx != null && ctx.widget is! EditableText && ctx.findAncestorWidgetOfExactType<EditableText>() == null) {
        focus!.unfocus();
      }
    });
  }
}

bool get keyboardNavigation => InputMode.keyboard.value;

WidgetStateProperty<BorderSide?> _focusRing([BorderSide? normal]) => WidgetStateProperty.resolveWith(
  (states) => states.contains(WidgetState.focused) && keyboardNavigation
      ? const BorderSide(color: Colors.white, width: 2)
      : normal,
);

ThemeData buildTheme() {
  final scheme = ColorScheme.fromSeed(seedColor: AppColors.accent, brightness: Brightness.dark).copyWith(
    primary: AppColors.accent,
    onPrimary: Colors.white,
    secondary: AppColors.accentText,
    error: AppColors.danger,
    surface: AppColors.background,
    onSurface: Colors.white,
    surfaceContainerHighest: AppColors.surfaceHigh,
    surfaceContainerHigh: AppColors.surface,
    surfaceContainer: AppColors.surface,
    onSurfaceVariant: AppColors.textDim,
    outline: AppColors.outline,
    outlineVariant: const Color(0x29FFFFFF),
    inverseSurface: AppColors.surfaceHigh,
    onInverseSurface: Colors.white,
    inversePrimary: AppColors.accentText,
  );
  // Échelle typographique : interlignage aéré pour le texte courant (1,5).
  const text = TextTheme(
    displaySmall: TextStyle(fontSize: 36, fontWeight: FontWeight.w900, height: 1.1),
    headlineMedium: TextStyle(fontSize: 30, fontWeight: FontWeight.w800, height: 1.15),
    headlineSmall: TextStyle(fontSize: 24, fontWeight: FontWeight.w800, height: 1.2),
    titleLarge: TextStyle(fontSize: 20, fontWeight: FontWeight.w700, height: 1.25),
    titleMedium: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, height: 1.3),
    titleSmall: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, height: 1.3),
    bodyLarge: TextStyle(fontSize: 16, height: 1.5),
    bodyMedium: TextStyle(fontSize: 14, height: 1.45),
    bodySmall: TextStyle(fontSize: 12.5, height: 1.4, color: AppColors.textDim),
    labelLarge: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
    labelMedium: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
    labelSmall: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, letterSpacing: 0.4),
  );
  const minTarget = Size(48, 48);
  final roundedButton = RoundedRectangleBorder(borderRadius: BorderRadius.circular(8));
  return ThemeData(
    colorScheme: scheme,
    useMaterial3: true,
    textTheme: text,
    scaffoldBackgroundColor: AppColors.background,
    canvasColor: AppColors.background,
    focusColor: Colors.white24,
    hoverColor: Colors.white10,
    materialTapTargetSize: MaterialTapTargetSize.padded,
    pageTransitionsTheme: const PageTransitionsTheme(
      builders: {
        TargetPlatform.android: FadeForwardsPageTransitionsBuilder(),
        TargetPlatform.windows: FadeForwardsPageTransitionsBuilder(),
        TargetPlatform.linux: FadeForwardsPageTransitionsBuilder(),
        TargetPlatform.macOS: FadeForwardsPageTransitionsBuilder(),
      },
    ),
    appBarTheme: const AppBarTheme(
      backgroundColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      foregroundColor: Colors.white,
      titleTextStyle: TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: Colors.white),
    ),
    cardTheme: CardThemeData(
      color: AppColors.surface,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: AppColors.surface,
      showDragHandle: true,
      constraints: BoxConstraints(maxWidth: 720),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: AppColors.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      titleTextStyle: text.titleLarge,
      contentTextStyle: text.bodyMedium?.copyWith(color: AppColors.textDim),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: AppColors.navBar,
      indicatorColor: Colors.white.withValues(alpha: 0.14),
      height: 64,
      labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
      labelTextStyle: WidgetStateProperty.resolveWith(
        (s) => TextStyle(
          fontSize: 12,
          fontWeight: s.contains(WidgetState.selected) ? FontWeight.w700 : FontWeight.w500,
          color: s.contains(WidgetState.selected) ? Colors.white : AppColors.textDim,
        ),
      ),
    ),
    tabBarTheme: TabBarThemeData(
      indicatorColor: AppColors.accentText,
      indicatorSize: TabBarIndicatorSize.label,
      labelColor: Colors.white,
      unselectedLabelColor: AppColors.textDim,
      labelStyle: text.titleSmall?.copyWith(fontWeight: FontWeight.w800),
      unselectedLabelStyle: text.titleSmall,
      dividerColor: const Color(0x1FFFFFFF),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: AppColors.surfaceHigh,
      helperMaxLines: 3,
      errorMaxLines: 3,
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: BorderSide.none),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: const BorderSide(color: Colors.white, width: 2),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: const BorderSide(color: AppColors.danger),
      ),
      focusedErrorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: const BorderSide(color: AppColors.danger, width: 2),
      ),
    ),
    // Hiérarchie des boutons : principal (plein, rouge), secondaire (contour),
    // tertiaire (texte). Tous font au moins 48 px de haut (loi de Fitts).
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        shape: roundedButton,
        minimumSize: minTarget,
        padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 14),
        textStyle: text.labelLarge,
      ).copyWith(side: _focusRing()),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: Colors.white,
        shape: roundedButton,
        minimumSize: minTarget,
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
        textStyle: text.labelLarge?.copyWith(fontWeight: FontWeight.w600),
      ).copyWith(side: _focusRing(const BorderSide(color: AppColors.outline))),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: Colors.white,
        shape: roundedButton,
        minimumSize: minTarget,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        textStyle: text.labelLarge?.copyWith(fontWeight: FontWeight.w600),
      ).copyWith(side: _focusRing()),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(minimumSize: minTarget).copyWith(side: _focusRing()),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: SegmentedButton.styleFrom(
        minimumSize: const Size(0, 44),
        selectedBackgroundColor: AppColors.cream,
        selectedForegroundColor: AppColors.ink,
        foregroundColor: Colors.white,
        side: const BorderSide(color: AppColors.outline),
      ),
    ),
    // L'interrupteur montre aussi son état par une icône (pas seulement la couleur).
    switchTheme: SwitchThemeData(
      thumbIcon: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected)
            ? const Icon(Icons.check, size: 16, color: AppColors.accent)
            : const Icon(Icons.close, size: 16, color: AppColors.background),
      ),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: AppColors.surfaceHigh,
      side: BorderSide.none,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      labelStyle: text.labelMedium,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
    ),
    listTileTheme: const ListTileThemeData(minVerticalPadding: 10, iconColor: Colors.white),
    tooltipTheme: const TooltipThemeData(waitDuration: Duration(milliseconds: 400)),
    progressIndicatorTheme: const ProgressIndicatorThemeData(color: Colors.white, linearTrackColor: Colors.white24),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: AppColors.surfaceHigh,
      contentTextStyle: text.bodyMedium?.copyWith(color: Colors.white),
      actionTextColor: AppColors.accentText,
      insetPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
    ),
  );
}

/// Bouton crème « ▶ Lecture » (action principale).
class PlayButton extends StatelessWidget {
  const PlayButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon = Icons.play_arrow,
    this.loading = false,
  });

  final String label;
  final IconData icon;
  final VoidCallback? onPressed;
  final bool loading;

  @override
  Widget build(BuildContext context) => FilledButton.icon(
    style: FilledButton.styleFrom(
      backgroundColor: AppColors.cream,
      foregroundColor: AppColors.ink,
      disabledBackgroundColor: AppColors.cream.withValues(alpha: 0.7),
      disabledForegroundColor: AppColors.ink,
      minimumSize: const Size(120, 52),
    ),
    onPressed: loading ? null : onPressed,
    icon: loading
        ? const SizedBox(
            width: 22,
            height: 22,
            child: CircularProgressIndicator(strokeWidth: 2.5, color: AppColors.ink),
          )
        : Icon(icon, size: 28),
    label: Text(label),
  );
}

/// Bouton gris translucide (action secondaire).
class GreyButton extends StatelessWidget {
  const GreyButton({super.key, required this.label, required this.icon, required this.onPressed});

  final String label;
  final IconData icon;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => FilledButton.icon(
    style: FilledButton.styleFrom(
      backgroundColor: Colors.white.withValues(alpha: 0.22),
      foregroundColor: Colors.white,
      minimumSize: const Size(120, 52),
    ),
    onPressed: onPressed,
    icon: Icon(icon, size: 24),
    label: Text(label),
  );
}

String formatDuration(Duration d) {
  final h = d.inHours;
  final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
  final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
  return h > 0 ? '$h:$m:$s' : '$m:$s';
}

/// « 1 h 12 min » / « 25 min ».
String formatRemaining(Duration d) {
  final h = d.inHours, m = d.inMinutes.remainder(60);
  if (h > 0) return '$h h ${m.toString().padLeft(2, '0')} min';
  return '${m < 1 ? 1 : m} min';
}
