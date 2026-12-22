import 'package:material_ui/material_ui.dart';

import '../../room_controller.dart';
import 'player_controls.dart';

/// Décalage des sous-titres et du son, taille des sous-titres.
class PlaybackTuning extends StatelessWidget {
  const PlaybackTuning({super.key, required this.room});
  final RoomController room;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: room,
    builder: (context, _) => Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const ListTile(title: Text('Réglages'), leading: Icon(Icons.tune)),
        DelayStepper(
          icon: Icons.subtitles_outlined,
          title: 'Décalage des sous-titres',
          help: 'En avance sur la voix : « + ». En retard : « − ». Touche le chiffre pour remettre à 0.',
          value: room.subDelay,
          onChanged: room.setSubDelay,
        ),
        DelayStepper(
          icon: Icons.graphic_eq,
          title: 'Décalage du son',
          help: 'Son en avance sur l\'image : « + ». En retard : « − ».',
          value: room.audioDelay,
          onChanged: room.setAudioDelay,
        ),
        ValueListenableBuilder<double>(
          valueListenable: room.subtitleScale,
          builder: (context, scale, _) => ListTile(
            leading: const Icon(Icons.format_size),
            title: const Text('Taille des sous-titres'),
            subtitle: Slider(
              value: scale,
              min: 0.5,
              max: 2.5,
              divisions: 20,
              label: '${(scale * 100).round()} %',
              onChanged: room.setSubtitleScale,
            ),
            trailing: Text('${(scale * 100).round()} %'),
          ),
        ),
      ],
    ),
  );
}
