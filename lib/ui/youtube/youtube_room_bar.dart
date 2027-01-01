import 'package:material_ui/material_ui.dart';

import '../../room/youtube_room.dart';
import '../common/theme.dart';

/// La partie « à deux » de la barre de l'onglet YouTube.
class YoutubeRoomBar extends StatelessWidget {
  const YoutubeRoomBar({super.key, required this.youtube});
  final YoutubeRoom youtube;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: youtube,
    builder: (context, _) {
      if (youtube.canLaunch) {
        return Tooltip(
          message: 'Lance cette vidéo pour tout le salon',
          child: FilledButton(
            onPressed: youtube.launch,
            child: const Text('Regarder ensemble', overflow: TextOverflow.ellipsis),
          ),
        );
      }
      if (!youtube.together) return const SizedBox.shrink();
      final waiting = youtube.waitingFor, paused = youtube.pausedBy;
      final (icon, color, text) = waiting != null
          ? (Icons.hourglass_top, AppColors.warning, 'Attente de $waiting…')
          : paused != null
          ? (Icons.pause, AppColors.textDim, 'En pause ($paused)')
          : (Icons.people, AppColors.green, 'Ensemble');
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 18, color: color),
          const SizedBox(width: Space.xs),
          Flexible(child: Text(text, overflow: TextOverflow.ellipsis)),
          Tooltip(
            message: 'Regarder de ton côté, jusqu\'à la prochaine vidéo lancée dans le salon',
            child: TextButton(onPressed: youtube.leave, child: const Text('Arrêter')),
          ),
        ],
      );
    },
  );
}
