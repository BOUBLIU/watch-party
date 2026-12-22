import 'package:material_ui/material_ui.dart';

import '../../game/config.dart';
import '../../game/engine.dart';
import '../../room_controller.dart';
import 'bets_widgets.dart';
import '../common/components.dart';
import '../common/theme.dart';

/// Écran de fin d'épisode ou de film (ouvert avec le bouton « Noter ») :
/// (résultats des paris), note sur 5 à l'aveugle, puis vos paris sur
/// l'épisode suivant.
class EpisodeEndPage extends StatelessWidget {
  const EpisodeEndPage({super.key, required this.room, required this.episodeKey});

  final RoomController room;
  final String episodeKey;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: ValueListenableBuilder<Map<String, dynamic>?>(
          valueListenable: room.gameView,
          builder: (context, view, _) =>
              Text(gameEpisode(view, episodeKey)?['isSeries'] == false ? 'Fin du film' : 'Fin de l\'épisode'),
        ),
      ),
      body: ValueListenableBuilder<Map<String, dynamic>?>(
        valueListenable: room.gameView,
        builder: (context, view, _) {
          final ep = gameEpisode(view, episodeKey);
          // Paris qui portaient sur cet épisode : résultats d'abord.
          final results = (view?['bets'] as List? ?? const [])
              .cast<Map<String, dynamic>>()
              .where(
                (b) =>
                    b['targetKey'] == episodeKey &&
                    (b['awaitingResults'] == true || (b['status'] == 'settled' && b['decidedBy'] != 'sans mise')),
              )
              .toList();
          if (ep == null && results.isEmpty) return const Center(child: CircularProgressIndicator());
          return Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 640),
              child: ListView(
                padding: const EdgeInsets.all(20),
                children: [
                  if (results.isNotEmpty) ...[
                    const Text('Résultats des paris', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
                    const SizedBox(height: 10),
                    for (final b in results) BetCard(key: ValueKey(b['id']), room: room, bet: b, view: view!),
                    const SizedBox(height: 24),
                  ],
                  if (ep != null) ...[
                    Text(
                      ep['title'] as String? ?? '',
                      style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800),
                    ),
                    const SizedBox(height: 20),
                    RatingCard(room: room, episode: ep, view: view!),
                    const SizedBox(height: 28),
                    NextBetsSection(room: room, view: view, episode: ep),
                  ],
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

Map<String, dynamic>? gameEpisode(Map<String, dynamic>? view, String key) {
  final list = view?['episodes'];
  if (list is! List) return null;
  for (final e in list) {
    if (e is Map<String, dynamic> && e['key'] == key) return e;
  }
  return null;
}

String playerName(Map<String, dynamic> view, String id) {
  for (final p in (view['players'] as List? ?? const [])) {
    if (p is Map && p['id'] == id) return (p['name'] as String?) ?? '?';
  }
  return '?';
}

/// Note sur 5 à l'aveugle.
class RatingCard extends StatefulWidget {
  const RatingCard({super.key, required this.room, required this.episode, required this.view});

  final RoomController room;
  final Map<String, dynamic> episode;
  final Map<String, dynamic> view;

  @override
  State<RatingCard> createState() => _RatingCardState();
}

class _RatingCardState extends State<RatingCard> {
  int _stars = 0;
  final _comment = TextEditingController();
  bool _sending = false;

  @override
  void dispose() {
    _comment.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    setState(() => _sending = true);
    try {
      await widget.room.game('rate', {
        'key': widget.episode['key'],
        'stars': _stars,
        if (_comment.text.trim().isNotEmpty) 'comment': _comment.text.trim(),
      });
    } on GameError catch (e) {
      notify(e.message);
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ep = widget.episode;
    final mine = ep['mine'] as Map?;
    final revealed = ep['revealed'] == true;
    final others = (ep['others'] as Map?) ?? const {};
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(color: AppColors.surface, borderRadius: BorderRadius.circular(12)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Text('Ta note', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
              const Spacer(),
              if (ep['bigDisagreement'] == true)
                const StatusChip(icon: Icons.bolt, label: 'Gros désaccord', color: AppColors.warning),
            ],
          ),
          const SizedBox(height: 12),
          if (mine == null) ...[
            Stars(value: _stars, onChanged: (v) => setState(() => _stars = v)),
            const SizedBox(height: 12),
            TextField(
              controller: _comment,
              maxLength: GameConfig.commentMaxLength,
              maxLines: 2,
              decoration: const InputDecoration(hintText: 'Un commentaire ? (facultatif)'),
            ),
            const SizedBox(height: 8),
            const Text(
              'Sa note reste cachée jusqu\'à ce que vous ayez voté tous les deux.',
              style: TextStyle(color: AppColors.textDim, fontSize: 13),
            ),
            const SizedBox(height: 12),
            FilledButton(
              onPressed: _stars == 0 || _sending ? null : _send,
              child: Text(_sending ? 'Envoi…' : 'Valider ma note (+${GameConfig.ratingReward} points)'),
            ),
          ] else ...[
            _RatingLine(name: 'Toi', stars: (mine['stars'] as num).toInt(), comment: mine['comment'] as String?),
            const Divider(height: 24),
            for (final e in others.entries)
              revealed
                  ? _RatingLine(
                      name: playerName(widget.view, e.key as String),
                      stars: ((e.value as Map)['stars'] as num).toInt(),
                      comment: (e.value as Map)['comment'] as String?,
                    )
                  : Row(
                      children: [
                        const Icon(Icons.lock, size: 18, color: AppColors.textDim),
                        const SizedBox(width: 8),
                        Text(
                          '${playerName(widget.view, e.key as String)} a voté — révélation quand vous aurez tous les deux voté',
                        ),
                      ],
                    ),
            if (others.isEmpty)
              Row(
                children: [
                  const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
                  const SizedBox(width: 12),
                  Text(
                    'En attente de la note de ${widget.room.otherPlayerName ?? 'l\'autre'}…',
                    style: const TextStyle(color: AppColors.textDim),
                  ),
                ],
              ),
          ],
        ],
      ),
    );
  }
}

class _RatingLine extends StatelessWidget {
  const _RatingLine({required this.name, required this.stars, this.comment});
  final String name;
  final int stars;
  final String? comment;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Row(
        children: [
          SizedBox(
            width: 80,
            child: Text(name, style: const TextStyle(fontWeight: FontWeight.w700)),
          ),
          Stars(value: stars, size: 22),
        ],
      ),
      if (comment != null)
        Padding(
          padding: const EdgeInsets.only(left: 80, top: 4),
          child: Text(
            '« $comment »',
            style: const TextStyle(color: AppColors.textDim, fontStyle: FontStyle.italic),
          ),
        ),
    ],
  );
}

/// Note en étoiles. Modifiable : chaque étoile est un bouton (souris, doigt
/// ou clavier), avec aperçu au survol. Lecture seule : « 4 sur 5 » pour les
/// lecteurs d'écran.
class Stars extends StatefulWidget {
  const Stars({super.key, required this.value, this.onChanged, this.size = 40});
  final int value;
  final ValueChanged<int>? onChanged;
  final double size;

  @override
  State<Stars> createState() => _StarsState();
}

class _StarsState extends State<Stars> {
  int? _hover;

  @override
  Widget build(BuildContext context) {
    const max = GameConfig.ratingMax;
    final shown = _hover ?? widget.value;
    Widget star(int i) => AnimatedScale(
      scale: _hover != null && i <= _hover! ? 1.12 : 1,
      duration: Motion.fast,
      child: Icon(
        i <= shown ? Icons.star_rounded : Icons.star_outline_rounded,
        size: widget.size,
        color: AppColors.amber,
      ),
    );
    if (widget.onChanged == null) {
      return Semantics(
        label: 'Note : ${widget.value} sur $max',
        child: ExcludeSemantics(
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var i = 1; i <= max; i++) Padding(padding: const EdgeInsets.only(right: 2), child: star(i)),
            ],
          ),
        ),
      );
    }
    return MouseRegion(
      onExit: (_) => setState(() => _hover = null),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 1; i <= max; i++)
            MouseRegion(
              onEnter: (_) => setState(() => _hover = i),
              child: IconButton(
                tooltip: '$i étoile${i > 1 ? 's' : ''} sur $max',
                isSelected: i <= widget.value,
                padding: const EdgeInsets.all(2),
                onPressed: () => widget.onChanged!(i),
                icon: star(i),
              ),
            ),
          const SizedBox(width: Space.sm),
          // La note choisie est aussi écrite (pas seulement le nombre d'étoiles colorées).
          Text(
            widget.value == 0 ? 'Pas de note' : '${widget.value}/$max',
            style: Theme.of(context).textTheme.titleSmall?.copyWith(color: AppColors.textDim),
          ),
        ],
      ),
    );
  }
}
