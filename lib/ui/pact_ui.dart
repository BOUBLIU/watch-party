import 'package:material_ui/material_ui.dart';

import '../game/config.dart';
import '../game/engine.dart';
import '../room_controller.dart';
import 'theme.dart';

Map<String, dynamic>? pactFor(RoomController room, String metaId) {
  for (final p in (room.gameView.value?['pacts'] as List? ?? const [])) {
    if (p is Map<String, dynamic> && p['metaId'] == metaId) return p;
  }
  return null;
}

/// Vérifie le pacte avant de lancer un épisode SEUL. Renvoie true si on peut
/// lancer (pas de pacte, épisode déjà vu à deux, joker utilisé, trahison
/// assumée en mode souple…).
Future<bool> pactAllowsSolo(
  BuildContext context,
  RoomController room, {
  required String metaId,
  required String videoId,
  required String episodeLabel,
}) async {
  // À deux dans le salon : ce n'est pas du solo.
  if (room.inRoom && room.members.length >= 2) return true;
  final pact = pactFor(room, metaId);
  if (pact == null || pact['status'] != 'active') return true;
  if ((pact['allowed'] as List? ?? const []).contains(videoId)) return true;
  if (!context.mounted) return false;
  final ok = await showDialog<bool>(
    context: context,
    builder: (_) => _PactGate(room: room, pact: pact, videoId: videoId, episodeLabel: episodeLabel),
  );
  return ok == true;
}

/// Écran « Pacte actif » : joker, en acheter un, ou (souple) regarder quand même.
class _PactGate extends StatefulWidget {
  const _PactGate({required this.room, required this.pact, required this.videoId, required this.episodeLabel});
  final RoomController room;
  final Map<String, dynamic> pact;
  final String videoId;
  final String episodeLabel;

  @override
  State<_PactGate> createState() => _PactGateState();
}

class _PactGateState extends State<_PactGate> {
  bool _busy = false;
  String? _error;

  RoomController get room => widget.room;
  Map<String, dynamic> get data => {
    'metaId': widget.pact['metaId'],
    'key': widget.videoId,
    'label': widget.episodeLabel,
  };

  Future<void> _run(Future<void> Function() action) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
      if (mounted) Navigator.pop(context, true);
    } on GameError catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final view = room.gameView.value ?? const {};
    final jokers = ((view['shop'] as Map?)?['jokers'] as num?)?.toInt() ?? 0;
    final balance = (view['balance'] as num?)?.toInt() ?? 0;
    final soft = widget.pact['mode'] == 'soft';
    final other = room.otherPlayerName ?? 'l\'autre';
    final connected = room.inRoom;
    return AlertDialog(
      title: const Text('🤝 Pacte actif'),
      content: SizedBox(
        width: 440,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Vous avez promis de regarder « ${widget.pact['seriesName']} » ensemble, et ${widget.episodeLabel} '
              'n\'a pas encore été vu à deux.',
            ),
            const SizedBox(height: 8),
            Text(
              soft
                  ? 'Mode souple : tu peux regarder quand même, mais $other sera prévenu·e et ça coûte '
                        '${GameConfig.betrayalPenalty} points.'
                  : 'Mode strict : impossible de le regarder seul·e sans joker.',
              style: const TextStyle(color: AppColors.textDim),
            ),
            if (!connected) ...[
              const SizedBox(height: 12),
              const Text(
                'Connecte-toi au salon (le PC de l\'hôte doit être allumé) pour utiliser un joker ou regarder quand même.',
                style: TextStyle(color: Colors.orangeAccent),
              ),
            ],
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(_error!, style: const TextStyle(color: Colors.redAccent)),
            ],
            const SizedBox(height: 16),
            if (_busy) const Center(child: CircularProgressIndicator()),
            if (!_busy && connected) ...[
              if (jokers > 0)
                FilledButton.icon(
                  onPressed: () => _run(() async {
                    await room.game('useJoker', data);
                  }),
                  icon: const Text('🃏'),
                  label: Text('Utiliser un joker (il t\'en reste $jokers)'),
                )
              else
                FilledButton.icon(
                  onPressed: balance < GameConfig.jokerPrice
                      ? null
                      : () => _run(() async {
                          await room.game('buyJoker');
                          await room.game('useJoker', data);
                        }),
                  icon: const Text('🃏'),
                  label: Text('Acheter un joker et l\'utiliser (${GameConfig.jokerPrice} pts)'),
                ),
              if (soft) ...[
                const SizedBox(height: 8),
                OutlinedButton(
                  onPressed: () => _run(() async {
                    await room.game('betray', data);
                  }),
                  child: Text('Regarder quand même (−${GameConfig.betrayalPenalty} points, $other prévenu·e)'),
                ),
              ],
            ],
          ],
        ),
      ),
      actions: [TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('On attend'))],
    );
  }
}

/// Feuille « Pacte ensemble » sur la fiche d'une série.
Future<void> showPactSheet(
  BuildContext context,
  RoomController room, {
  required String metaId,
  required String seriesName,
}) {
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (sheet) => ValueListenableBuilder<Map<String, dynamic>?>(
      valueListenable: room.gameView,
      builder: (context, view, _) {
        final pact = pactFor(room, metaId);
        final me = room.userId;
        final other = room.otherPlayerName ?? 'l\'autre';
        Future<void> act(String action, [Map<String, dynamic> extra = const {}]) async {
          try {
            await room.game(action, {'metaId': metaId, ...extra});
          } on GameError catch (e) {
            if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
          }
        }

        String mode(Object? m) => m == 'soft' ? 'souple' : 'strict';
        return Padding(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '🤝 Pacte « ensemble » · $seriesName',
                style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 8),
              const Text(
                'Les épisodes pas encore vus à deux ne se regardent pas en solo sans conséquence. '
                'Revoir seul un épisode déjà vu ensemble reste libre.',
                style: TextStyle(color: AppColors.textDim),
              ),
              const SizedBox(height: 16),
              if (view == null)
                const Text('Connecte-toi au salon pour gérer les pactes.')
              else if (pact == null) ...[
                _ModeTile(
                  title: 'Strict',
                  text: 'Impossible de lancer seul un nouvel épisode, sauf avec un joker solo.',
                  onTap: () => act('pactPropose', {'seriesName': seriesName, 'mode': 'strict'}),
                ),
                const SizedBox(height: 8),
                _ModeTile(
                  title: 'Souple',
                  text:
                      'Possible, mais $other est prévenu·e et la trahison coûte ${GameConfig.betrayalPenalty} points.',
                  onTap: () => act('pactPropose', {'seriesName': seriesName, 'mode': 'soft'}),
                ),
              ] else if (pact['status'] == 'proposed' && pact['proposedBy'] == me) ...[
                Text('Tu as proposé un pacte ${mode(pact['mode'])}. En attente de l\'accord de $other.'),
                TextButton(onPressed: () => act('pactEnd'), child: const Text('Annuler la proposition')),
              ] else if (pact['status'] == 'proposed') ...[
                Text('$other te propose un pacte ${mode(pact['mode'])}.'),
                const SizedBox(height: 10),
                Row(
                  children: [
                    FilledButton(onPressed: () => act('pactAccept'), child: const Text('Accepter')),
                    const SizedBox(width: 10),
                    TextButton(onPressed: () => act('pactEnd'), child: const Text('Refuser')),
                  ],
                ),
              ] else ...[
                Text('Pacte ${mode(pact['mode'])} actif.', style: const TextStyle(fontWeight: FontWeight.w700)),
                const SizedBox(height: 10),
                if (pact['endRequestedBy'] == null)
                  TextButton(onPressed: () => act('pactEnd'), child: const Text('Proposer d\'y mettre fin'))
                else if (pact['endRequestedBy'] == me)
                  Text('Tu as proposé d\'y mettre fin : en attente de $other.')
                else
                  Row(
                    children: [
                      Expanded(child: Text('$other propose de mettre fin au pacte.')),
                      FilledButton(onPressed: () => act('pactEnd'), child: const Text('D\'accord')),
                    ],
                  ),
              ],
            ],
          ),
        );
      },
    ),
  );
}

class _ModeTile extends StatelessWidget {
  const _ModeTile({required this.title, required this.text, required this.onTap});
  final String title;
  final String text;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Material(
    color: AppColors.surfaceHigh,
    borderRadius: BorderRadius.circular(10),
    child: ListTile(
      title: Text('Proposer un pacte $title', style: const TextStyle(fontWeight: FontWeight.w700)),
      subtitle: Text(text),
      trailing: const Icon(Icons.send),
      onTap: onTap,
    ),
  );
}
