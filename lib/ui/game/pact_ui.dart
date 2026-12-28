import 'package:material_ui/material_ui.dart';

import '../../game/config.dart';
import '../../game/engine.dart';
import '../../room_controller.dart';
import '../common/components.dart';
import '../common/theme.dart';
import '../common/widgets.dart';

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
                style: TextStyle(color: AppColors.warning),
              ),
            ],
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text('⚠ ${_error!}', style: const TextStyle(color: AppColors.danger)),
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

/// Réponse donnée dans la fenêtre de proposition de pacte.
enum PactAnswer { accept, refuse, later }

/// Ouvre la fenêtre Accepter / Refuser / Plus tard. Seuls ses boutons la
/// ferment : un clic à côté (sur la vidéo…) ou Échap ne la fait plus
/// disparaître sans réponse.
Future<PactAnswer?> showPactInvite(
  BuildContext context, {
  required Map<String, dynamic> pact,
  required String from,
  required Future<void> Function(bool accept) answer,
}) => showDialog<PactAnswer>(
  context: context,
  barrierDismissible: false,
  builder: (_) => PopScope(
    canPop: false,
    child: PactInviteDialog(pact: pact, from: from, answer: answer),
  ),
);

/// Pop-up chez l'autre quand un pacte est proposé : affiche de la série,
/// règles du mode choisi, Accepter / Refuser.
class PactInviteDialog extends StatefulWidget {
  const PactInviteDialog({super.key, required this.pact, required this.from, required this.answer});
  final Map<String, dynamic> pact;

  /// Prénom de qui propose.
  final String from;

  /// Envoie la réponse au PC de l'hôte ; lève [GameError] si elle est refusée.
  final Future<void> Function(bool accept) answer;

  @override
  State<PactInviteDialog> createState() => _PactInviteDialogState();
}

class _PactInviteDialogState extends State<PactInviteDialog> {
  bool _busy = false;
  String? _error;

  Future<void> _answer(bool accept) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.answer(accept);
      if (mounted) Navigator.pop(context, accept ? PactAnswer.accept : PactAnswer.refuse);
    } on GameError catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.pact;
    final soft = p['mode'] == 'soft';
    final from = widget.from;
    return AlertDialog(
      contentPadding: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      content: SizedBox(
        width: 380,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                height: 260,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    NetImage(
                      p['poster'] as String?,
                      width: 380,
                      placeholder: const ColoredBox(
                        color: AppColors.surfaceHigh,
                        child: Center(child: Icon(Icons.tv, size: 64, color: AppColors.textDim)),
                      ),
                    ),
                    const DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [Colors.transparent, Colors.transparent, Colors.black87],
                        ),
                      ),
                    ),
                    Positioned(
                      left: 20,
                      right: 20,
                      bottom: 14,
                      child: Text(
                        p['seriesName'] as String? ?? '',
                        style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w900),
                      ),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 4),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '🤝 $from te propose un pacte « ensemble »',
                      style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Vous promettez de regarder les nouveaux épisodes à deux. '
                      '${soft ? 'Mode souple : regarder seul·e reste possible, mais l\'autre est prévenu·e et ça coûte '
                                '${GameConfig.betrayalPenalty} points.' : 'Mode strict : impossible de regarder seul·e sans joker.'}',
                      style: const TextStyle(color: AppColors.textDim),
                    ),
                    if (_error != null) ...[
                      const SizedBox(height: 10),
                      Text('⚠ ${_error!}', style: const TextStyle(color: AppColors.danger)),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.pop(context, PactAnswer.later),
          child: const Text('Plus tard'),
        ),
        TextButton(onPressed: _busy ? null : () => _answer(false), child: const Text('Refuser')),
        FilledButton(onPressed: _busy ? null : () => _answer(true), child: const Text('Accepter')),
      ],
    );
  }
}

String? playerNameIn(Map<String, dynamic> view, String? id) {
  for (final p in (view['players'] as List? ?? const [])) {
    if (p is Map && p['id'] == id) return p['name'] as String?;
  }
  return null;
}

/// Feuille « Pacte ensemble » sur la fiche d'une série.
Future<void> showPactSheet(
  BuildContext context,
  RoomController room, {
  required String metaId,
  required String seriesName,
  String? poster,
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
            notify(e.message);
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
                  onTap: () => act('pactPropose', {'seriesName': seriesName, 'mode': 'strict', 'poster': ?poster}),
                ),
                const SizedBox(height: 8),
                _ModeTile(
                  title: 'Souple',
                  text:
                      'Possible, mais $other est prévenu·e et la trahison coûte ${GameConfig.betrayalPenalty} points.',
                  onTap: () => act('pactPropose', {'seriesName': seriesName, 'mode': 'soft', 'poster': ?poster}),
                ),
              ] else if (pact['status'] == 'proposed' && pact['proposedBy'] == me) ...[
                Text(
                  'Tu as proposé un pacte ${mode(pact['mode'])}. $other le verra s\'afficher '
                  'à l\'écran pour accepter ou refuser.',
                ),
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
