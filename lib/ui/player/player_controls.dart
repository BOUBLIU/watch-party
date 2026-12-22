import 'package:material_ui/material_ui.dart';

/// Fin d'épisode : « Épisode suivant dans 7 s », avec « Maintenant » et « Annuler ».
class NextEpisodeCard extends StatelessWidget {
  const NextEpisodeCard({
    super.key,
    required this.secondsLeft,
    required this.progress,
    required this.onNow,
    required this.onCancel,
    this.label,
    this.launching = false,
    this.paused = false,
  });

  final int secondsLeft;

  /// De 0 (début du compte) à 1 (lancement).
  final double progress;
  final String? label;
  final bool launching;

  /// Compte arrêté (vidéo en pause, ou quelqu'un note l'épisode).
  final bool paused;
  final VoidCallback onNow;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.black.withValues(alpha: 0.85),
      borderRadius: BorderRadius.circular(14),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 360),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                launching
                    ? 'Lancement…'
                    : paused
                    ? 'Épisode suivant · en attente'
                    : 'Épisode suivant dans $secondsLeft s',
                style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w600),
              ),
              if (label != null)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(
                    label!,
                    style: const TextStyle(color: Colors.white70),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              const SizedBox(height: 10),
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(value: progress.clamp(0.0, 1.0), minHeight: 4),
              ),
              const SizedBox(height: 10),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  FilledButton.icon(
                    onPressed: launching ? null : onNow,
                    style: FilledButton.styleFrom(backgroundColor: Colors.white, foregroundColor: Colors.black),
                    icon: const Icon(Icons.skip_next_rounded),
                    label: const Text('Maintenant'),
                  ),
                  const SizedBox(width: 8),
                  TextButton(
                    onPressed: launching ? null : onCancel,
                    style: TextButton.styleFrom(foregroundColor: Colors.white),
                    child: const Text('Annuler'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Réglage d'un décalage en secondes : −0,5 / −0,1 / valeur (touchée : 0) / +0,1 / +0,5.
class DelayStepper extends StatelessWidget {
  const DelayStepper({
    super.key,
    required this.icon,
    required this.title,
    required this.help,
    required this.value,
    required this.onChanged,
  });

  final IconData icon;
  final String title;
  final String help;
  final double value;
  final void Function(double) onChanged;

  static String format(double v) =>
      v == 0 ? '0 s' : '${v > 0 ? '+' : '−'}${v.abs().toStringAsFixed(v.abs() < 10 ? 2 : 1).replaceAll('.', ',')} s';

  @override
  Widget build(BuildContext context) => ListTile(
    leading: Icon(icon),
    title: Text(title),
    subtitle: Text(help, style: const TextStyle(fontSize: 12)),
    trailing: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          tooltip: '−0,5 s',
          icon: const Icon(Icons.keyboard_double_arrow_left),
          onPressed: () => onChanged(value - 0.5),
        ),
        IconButton(tooltip: '−0,1 s', icon: const Icon(Icons.chevron_left), onPressed: () => onChanged(value - 0.1)),
        Tooltip(
          message: 'Remettre à 0',
          child: InkWell(
            onTap: () => onChanged(0),
            child: SizedBox(
              width: 64,
              child: Text(
                format(value),
                textAlign: TextAlign.center,
                style: const TextStyle(fontFeatures: [FontFeature.tabularFigures()]),
              ),
            ),
          ),
        ),
        IconButton(tooltip: '+0,1 s', icon: const Icon(Icons.chevron_right), onPressed: () => onChanged(value + 0.1)),
        IconButton(
          tooltip: '+0,5 s',
          icon: const Icon(Icons.keyboard_double_arrow_right),
          onPressed: () => onChanged(value + 0.5),
        ),
      ],
    ),
  );
}
