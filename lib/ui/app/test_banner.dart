import 'package:material_ui/material_ui.dart';

import '../../room_controller.dart';
import '../common/theme.dart';

/// Bandeau visible sur tous les écrans tant que le mode test est actif :
/// on ne peut pas oublier qu'on n'est pas dans le vrai salon.
class TestModeFrame extends StatelessWidget {
  const TestModeFrame({super.key, required this.room, required this.child});

  final RoomController room;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: room,
      builder: (context, _) {
        if (!room.testMode) return child;
        return Column(
          children: [
            _Banner(room: room),
            Expanded(
              child: MediaQuery.removePadding(context: context, removeTop: true, child: child),
            ),
          ],
        );
      },
    );
  }
}

class _Banner extends StatelessWidget {
  const _Banner({required this.room});
  final RoomController room;

  @override
  Widget build(BuildContext context) {
    final partner = room.settings.testAsPartner;
    const ink = Color(0xFF1A1400);
    final buttonStyle = TextButton.styleFrom(
      foregroundColor: ink,
      minimumSize: const Size(48, 36),
      padding: const EdgeInsets.symmetric(horizontal: 10),
      textStyle: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
    );
    return Material(
      color: AppColors.amber,
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: SizedBox(
            height: 36,
            child: Row(
              children: [
                const Icon(Icons.science_outlined, size: 18, color: ink),
                const SizedBox(width: 8),
                Expanded(
                  child: Text.rich(
                    TextSpan(
                      children: [
                        const TextSpan(
                          text: 'Mode test',
                          style: TextStyle(fontWeight: FontWeight.w800),
                        ),
                        TextSpan(text: ' · tu joues : ${room.myName}'),
                      ],
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: ink, fontSize: 13),
                  ),
                ),
                TextButton(
                  style: buttonStyle,
                  onPressed: room.status == RoomStatus.connecting ? null : () => room.setTestPartner(!partner),
                  child: Text(
                    MediaQuery.sizeOf(context).width < 520
                        ? 'Changer'
                        : (partner ? 'Redevenir moi' : 'Jouer le partenaire'),
                  ),
                ),
                TextButton(style: buttonStyle, onPressed: () => room.setTestMode(false), child: const Text('Quitter')),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
