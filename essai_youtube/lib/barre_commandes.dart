import 'package:material_ui/material_ui.dart';
import 'package:youtube/youtube.dart';

/// Commande la vidéo depuis l'app, sans toucher à la page : c'est ce que fera le salon.
class BarreCommandes extends StatefulWidget {
  const BarreCommandes({super.key, required this.lecteur});
  final LecteurYoutube lecteur;

  @override
  State<BarreCommandes> createState() => _BarreCommandesState();
}

class _BarreCommandesState extends State<BarreCommandes> {
  /// Position choisie pendant qu'on fait glisser le curseur.
  double? _glisse;

  static String _temps(double secondes) {
    final s = secondes.floor(), h = s ~/ 3600, m = s ~/ 60 % 60;
    final reste = (s % 60).toString().padLeft(2, '0');
    return h > 0 ? '$h:${m.toString().padLeft(2, '0')}:$reste' : '$m:$reste';
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.lecteur,
    builder: (context, _) {
      final l = widget.lecteur;
      final pret = l.videoId != null && l.duration > 0;
      final position = (_glisse ?? l.position).clamp(0.0, l.duration);
      final etat = l.horsVideo
          ? 'pub (chargement)'
          : l.buffering
          ? 'chargement'
          : l.playing
          ? 'lecture'
          : 'pause';
      final details = switch (l.videoId) {
        null => null,
        final id => Text(
          '$etat · $id · écart ${switch (l.ecartEstimation) {
            final e? => '${(e * 1000).round()} ms',
            null => '—',
          }}',
          textAlign: TextAlign.end,
          overflow: TextOverflow.ellipsis,
        ),
      };
      final boutons = [
        IconButton(
          tooltip: 'Reculer de 10 s',
          onPressed: pret ? () => l.seek(l.position - 10) : null,
          icon: const Icon(Icons.replay_10),
        ),
        IconButton(
          tooltip: l.playing ? 'Pause' : 'Lecture',
          // Une pub avant la vidéo n'a pas encore de durée, mais peut être lancée.
          onPressed: l.videoId == null ? null : () => l.playing ? l.pause() : l.play(),
          icon: Icon(l.playing ? Icons.pause : Icons.play_arrow),
        ),
        IconButton(
          tooltip: 'Avancer de 10 s',
          onPressed: pret ? () => l.seek(l.position + 10) : null,
          icon: const Icon(Icons.forward_10),
        ),
        for (final v in [0.95, 1.0, 1.05])
          TextButton(
            onPressed: pret ? () => l.setRate(v) : null,
            child: Text('×$v', style: TextStyle(fontWeight: l.rate == v ? FontWeight.bold : null)),
          ),
      ];
      // Sur un téléphone, les boutons prennent toute la ligne.
      final etroit = MediaQuery.sizeOf(context).width < 600;
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Text('${_temps(position)} / ${_temps(l.duration)}'),
                Expanded(
                  child: Slider(
                    max: pret ? l.duration : 1,
                    value: pret ? position : 0,
                    onChanged: pret ? (v) => setState(() => _glisse = v) : null,
                    onChangeEnd: (v) {
                      _glisse = null;
                      l.seek(v);
                    },
                  ),
                ),
              ],
            ),
            if (etroit) ...[
              Wrap(alignment: WrapAlignment.center, children: boutons),
              ?details,
            ] else
              Row(
                children: [
                  ...boutons,
                  const SizedBox(width: 8),
                  if (details != null) Expanded(child: details),
                ],
              ),
          ],
        ),
      );
    },
  );
}
