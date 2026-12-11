import 'package:material_ui/material_ui.dart';

/// Couleurs façon plateforme de streaming : fond noir, rouge vif.
abstract final class AppColors {
  static const background = Color(0xFF0B0B0B);
  static const surface = Color(0xFF181818);
  static const surfaceHigh = Color(0xFF262626);
  static const red = Color(0xFFE50914);
  static const textDim = Color(0xFFB3B3B3);
  static const green = Color(0xFF46D369);

  /// Mode test : bandeau et pastille (texte noir dessus).
  static const amber = Color(0xFFFFC94D);
}

ThemeData buildTheme() {
  final scheme = ColorScheme.fromSeed(seedColor: AppColors.red, brightness: Brightness.dark).copyWith(
    primary: AppColors.red,
    onPrimary: Colors.white,
    surface: AppColors.background,
    surfaceContainerHighest: AppColors.surfaceHigh,
    surfaceContainerHigh: AppColors.surface,
    surfaceContainer: AppColors.surface,
    onSurfaceVariant: AppColors.textDim,
  );
  return ThemeData(
    colorScheme: scheme,
    useMaterial3: true,
    scaffoldBackgroundColor: AppColors.background,
    canvasColor: AppColors.background,
    appBarTheme: const AppBarTheme(
      backgroundColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      foregroundColor: Colors.white,
    ),
    cardTheme: const CardThemeData(color: AppColors.surface, elevation: 0, margin: EdgeInsets.zero),
    bottomSheetTheme: const BottomSheetThemeData(backgroundColor: AppColors.surface),
    dialogTheme: const DialogThemeData(backgroundColor: AppColors.surface),
    navigationBarTheme: const NavigationBarThemeData(
      backgroundColor: Color(0xFF121212),
      indicatorColor: Colors.transparent,
      height: 64,
      labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: AppColors.surfaceHigh,
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(6), borderSide: BorderSide.none),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(6),
        borderSide: const BorderSide(color: Colors.white70),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
        padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 16),
        textStyle: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16),
      ),
    ),
    snackBarTheme: const SnackBarThemeData(behavior: SnackBarBehavior.floating),
  );
}

/// Bouton blanc « ▶ Lecture » (action principale).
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
    style: FilledButton.styleFrom(backgroundColor: Colors.white, foregroundColor: Colors.black),
    onPressed: loading ? null : onPressed,
    icon: loading
        ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5))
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
    style: FilledButton.styleFrom(backgroundColor: Colors.white.withValues(alpha: 0.22), foregroundColor: Colors.white),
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
