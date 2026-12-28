import 'package:material_ui/material_ui.dart';

import '../../game/config.dart';
import '../../game/engine.dart';
import '../../room_controller.dart';
import 'episode_end_page.dart' show playerName;
import '../common/components.dart';
import '../common/theme.dart';

String _odds(Object? v) => '×${((v as num?) ?? 1).toStringAsFixed(1).replaceAll('.', ',')}';

/// « Probable », « Peu probable »… d'après la probabilité choisie par l'auteur.
String likelihoodLabel(Object? p) {
  final v = (p as num?)?.toDouble() ?? 0.5;
  var best = GameConfig.betLikelihoods.first;
  for (final l in GameConfig.betLikelihoods) {
    if ((l.$1 - v).abs() < (best.$1 - v).abs()) best = l;
  }
  return best.$2;
}

Future<void> _act(BuildContext context, Future<Object?> Function() action) async {
  try {
    await action();
  } on GameError catch (e) {
    notify(e.message);
  }
}

/// Un pari : mise (ouvert), choix révélés (fermé), résultat.
class BetCard extends StatefulWidget {
  const BetCard({super.key, required this.room, required this.bet, required this.view});

  final RoomController room;
  final Map<String, dynamic> bet;
  final Map<String, dynamic> view;

  @override
  State<BetCard> createState() => _BetCardState();
}

class _BetCardState extends State<BetCard> {
  bool? _yes;
  double _stake = 10;
  bool _editing = false;

  Map<String, dynamic> get bet => widget.bet;
  RoomController get room => widget.room;

  @override
  Widget build(BuildContext context) {
    final status = bet['status'] as String;
    final mine = bet['mine'] as Map?;
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: AppColors.surface, borderRadius: BorderRadius.circular(12)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(color: AppColors.surfaceHigh, borderRadius: BorderRadius.circular(6)),
                child: Text(
                  bet['byMe'] == true
                      ? 'TON PARI'
                      : bet['authorName'] == null
                      ? 'PARI'
                      : 'PARI DE ${(bet['authorName'] as String).toUpperCase()}',
                  style: const TextStyle(fontSize: 12, letterSpacing: 0.8, color: AppColors.textDim),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  [
                    if (bet['targetLabel'] != null) 'Sur ${bet['targetLabel']}',
                    if (bet['probability'] != null) likelihoodLabel(bet['probability']),
                  ].join(' · '),
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12, color: AppColors.textDim),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                'OUI ${_odds(bet['oddsYes'])} · NON ${_odds(bet['oddsNo'])}',
                style: const TextStyle(fontWeight: FontWeight.w700, color: Colors.amber),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(bet['text'] as String? ?? '', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
          const SizedBox(height: 12),
          if (status == 'open') ..._open(mine) else ..._closed(mine),
        ],
      ),
    );
  }

  String _otherName() {
    for (final p in (widget.view['players'] as List)) {
      if (p['id'] != widget.view['me']) return p['name'] as String;
    }
    return 'l\'autre';
  }

  List<Widget> _open(Map<dynamic, dynamic>? mine) {
    final balance = (widget.view['balance'] as num).toInt() + ((mine?['stake'] as num?)?.toInt() ?? 0);
    final maxStake = balance.clamp(0, GameConfig.maxStake);
    final otherPlaced = (bet['others'] as Map).isNotEmpty;
    final showForm = mine == null || _editing;
    final odds = (_yes ?? true) ? bet['oddsYes'] : bet['oddsNo'];
    final stake = _stake.round().clamp(
      GameConfig.minStake,
      maxStake < GameConfig.minStake ? GameConfig.minStake : maxStake,
    );
    return [
      if (mine != null && !_editing)
        Row(
          children: [
            Expanded(
              child: Text(
                'Ton pari : ${mine['yes'] == true ? 'OUI' : 'NON'} · ${mine['stake']} pts → '
                '${GameEngine.payout((mine['stake'] as num).toInt(), (((mine['yes'] == true ? bet['oddsYes'] : bet['oddsNo']) as num) * 10).round())} pts si tu gagnes',
                style: const TextStyle(color: AppColors.green, fontWeight: FontWeight.w600),
              ),
            ),
            TextButton(onPressed: () => setState(() => _editing = true), child: const Text('Changer')),
          ],
        ),
      if (showForm) ...[
        if (maxStake < GameConfig.minStake)
          Text(
            'Il faut au moins ${GameConfig.minStake} points pour parier.',
            style: const TextStyle(color: AppColors.textDim),
          )
        else ...[
          Row(
            children: [
              for (final yes in [true, false])
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(
                    label: Text('${yes ? 'OUI' : 'NON'} ${_odds(yes ? bet['oddsYes'] : bet['oddsNo'])}'),
                    selected: _yes == yes,
                    onSelected: (_) => setState(() => _yes = yes),
                  ),
                ),
            ],
          ),
          if (_yes != null) ...[
            Row(
              children: [
                Expanded(
                  child: Slider(
                    value: stake.toDouble(),
                    min: GameConfig.minStake.toDouble(),
                    max: maxStake.toDouble(),
                    divisions: (maxStake - GameConfig.minStake) ~/ 5 > 0 ? (maxStake - GameConfig.minStake) ~/ 5 : null,
                    label: '$stake',
                    onChanged: (v) => setState(() => _stake = v),
                  ),
                ),
                FilledButton(
                  onPressed: () => _act(context, () async {
                    await room.game('wager', {'betId': bet['id'], 'yes': _yes, 'stake': stake});
                    if (mounted) setState(() => _editing = false);
                    return null;
                  }),
                  child: Text('Parier $stake pts'),
                ),
              ],
            ),
            Text(
              'Gain possible : ${GameEngine.payout(stake, ((odds as num) * 10).round())} points',
              style: const TextStyle(color: AppColors.textDim, fontSize: 13),
            ),
          ],
        ],
      ],
      const SizedBox(height: 6),
      Row(
        children: [
          Icon(otherPlaced ? Icons.lock : Icons.hourglass_empty, size: 16, color: AppColors.textDim),
          const SizedBox(width: 6),
          Text(
            otherPlaced
                ? '${_otherName()} a parié 🤫 (révélé au lancement de l\'épisode)'
                : '${_otherName()} n\'a pas encore parié',
            style: const TextStyle(color: AppColors.textDim, fontSize: 13),
          ),
          const Spacer(),
          if (bet['byMe'] == true)
            TextButton.icon(
              onPressed: () => _confirmDelete(context),
              icon: const Icon(Icons.delete_outline, size: 16),
              label: const Text('Retirer'),
            ),
        ],
      ),
    ];
  }

  Future<void> _confirmDelete(BuildContext context) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Retirer ce pari ?'),
        content: const Text('Il disparaît chez vous deux et les mises sont rendues.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Garder')),
          FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Retirer')),
        ],
      ),
    );
    if (ok == true && context.mounted) await _act(context, () => room.game('deleteBet', {'betId': bet['id']}));
  }

  String _wagerText(Map<dynamic, dynamic>? w) =>
      w == null ? 'pas de pari' : '${w['yes'] == true ? 'OUI' : 'NON'} · ${w['stake']} pts';

  List<Widget> _closed(Map<dynamic, dynamic>? mine) {
    final others = (bet['others'] as Map);
    final verdict = bet['verdict'] as String?;
    final otherClaims = bet['otherClaims'] as Map;
    final myClaim = bet['myClaim'] as bool?;
    Future<void> claim(bool realized) =>
        _act(context, () => room.game('claim', {'betId': bet['id'], 'realized': realized}));
    return [
      Text('Toi : ${_wagerText(mine)}'),
      for (final e in others.entries)
        Text('${playerName(widget.view, e.key as String)} : ${_wagerText(e.value as Map)}'),
      if (others.isEmpty) Text('${_otherName()} : pas de pari', style: const TextStyle(color: AppColors.textDim)),
      const SizedBox(height: 10),
      if (verdict != null) ..._verdict(verdict),
      if (verdict == null && bet['awaitingResults'] == true) ...[
        const Text('Alors, c\'est arrivé ?', style: TextStyle(fontWeight: FontWeight.w700)),
        const SizedBox(height: 8),
        if (myClaim == null)
          Row(
            children: [
              FilledButton.icon(
                style: FilledButton.styleFrom(backgroundColor: AppColors.green, foregroundColor: Colors.black),
                onPressed: () => claim(true),
                icon: const Icon(Icons.check),
                label: const Text('Réalisé'),
              ),
              const SizedBox(width: 10),
              FilledButton.icon(
                style: FilledButton.styleFrom(backgroundColor: AppColors.surfaceHigh, foregroundColor: Colors.white),
                onPressed: () => claim(false),
                icon: const Icon(Icons.close),
                label: const Text('Pas réalisé'),
              ),
            ],
          )
        else
          Row(
            children: [
              Text('Ta réponse : ${myClaim ? 'Réalisé' : 'Pas réalisé'}'),
              TextButton(onPressed: () => claim(!myClaim), child: const Text('Changer')),
            ],
          ),
        for (final e in otherClaims.entries)
          Text(
            e.value == 'answered'
                ? '${playerName(widget.view, e.key as String)} a répondu'
                : '${playerName(widget.view, e.key as String)} : ${e.value == true ? 'Réalisé' : 'Pas réalisé'}',
            style: const TextStyle(color: AppColors.textDim),
          ),
        if (bet['disputed'] == true) ...[
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: const Color(0xFF3A2A0A), borderRadius: BorderRadius.circular(10)),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Vous n\'êtes pas d\'accord ! Discutez-en : si l\'un de vous s\'est trompé, il change sa réponse. '
                  'Sinon, annulez le pari (mises rendues).',
                ),
                const SizedBox(height: 8),
                Align(
                  alignment: Alignment.centerRight,
                  child: OutlinedButton.icon(
                    onPressed: () => _act(context, () => room.game('annulBet', {'betId': bet['id']})),
                    icon: const Icon(Icons.block, size: 16),
                    label: const Text('Annuler le pari'),
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
      if (verdict == null && bet['awaitingResults'] != true)
        const Text('Paris fermés : réponse à la fin de l\'épisode.', style: TextStyle(color: AppColors.textDim)),
    ];
  }

  List<Widget> _verdict(String verdict) {
    final (label, color) = switch (verdict) {
      'realise' => ('Réalisé', AppColors.green),
      'pas_realise' => ('Pas réalisé', AppColors.danger),
      _ => ('Annulé : mises rendues', AppColors.textDim),
    };
    final gain = (bet['gain'] as num?)?.toInt() ?? 0;
    return [
      Row(
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(color: color.withValues(alpha: 0.2), borderRadius: BorderRadius.circular(20)),
            child: Text(
              label,
              style: TextStyle(color: color, fontWeight: FontWeight.w800),
            ),
          ),
          const SizedBox(width: 10),
          if (gain > 0)
            Text(
              '+$gain points 🎉',
              style: const TextStyle(color: AppColors.green, fontWeight: FontWeight.w800),
            ),
        ],
      ),
      if (bet['explanation'] != null)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(bet['explanation'] as String, style: const TextStyle(fontStyle: FontStyle.italic)),
        ),
    ];
  }
}

/// Fin d'épisode : les paris écrits sur l'épisode suivant, et le formulaire
/// pour en proposer.
class NextBetsSection extends StatelessWidget {
  const NextBetsSection({
    super.key,
    required this.room,
    required this.view,
    required this.episode,
    this.showTitle = true,
  });

  final RoomController room;
  final Map<String, dynamic> view;
  final Map<String, dynamic> episode;
  final bool showTitle;

  @override
  Widget build(BuildContext context) {
    final key = episode['key'];
    if (episode['isSeries'] == false) return const SizedBox.shrink();
    // La vue liste les paris du plus récent au plus ancien : on remet l'ordre d'écriture.
    final bets = (view['bets'] as List)
        .cast<Map<String, dynamic>>()
        .where((b) => b['sourceKey'] == key)
        .toList()
        .reversed
        .toList();
    final target = episode['nextLabel'] as String?;
    final canPropose = episode['canPropose'] == true;
    final left = (episode['proposalsLeft'] as num?)?.toInt() ?? 0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (showTitle)
          Text(
            target == null ? 'Paris sur l\'épisode suivant' : 'Paris sur $target',
            style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
          ),
        const SizedBox(height: 10),
        if (!canPropose && bets.isEmpty)
          Text(
            episode['betsBlocked'] as String? ?? 'Pas de paris pour cet épisode.',
            style: const TextStyle(color: AppColors.textDim),
          ),
        for (final b in bets) BetCard(key: ValueKey(b['id']), room: room, bet: b, view: view),
        if (canPropose && left > 0) ProposeBetForm(room: room, episodeKey: key as String, left: left),
      ],
    );
  }
}

/// « Proposer un pari » : ce qui va se passer + à quel point c'est probable.
class ProposeBetForm extends StatefulWidget {
  const ProposeBetForm({super.key, required this.room, required this.episodeKey, required this.left});
  final RoomController room;
  final String episodeKey;
  final int left;

  @override
  State<ProposeBetForm> createState() => _ProposeBetFormState();
}

class _ProposeBetFormState extends State<ProposeBetForm> {
  final _text = TextEditingController();
  double? _p;
  bool _sending = false;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    setState(() => _sending = true);
    try {
      await widget.room.game('proposeBet', {'key': widget.episodeKey, 'text': _text.text, 'probability': _p});
      _text.clear();
      _p = null;
      notify('Pari proposé : ton/ta partenaire peut miser dessus.');
    } on GameError catch (e) {
      notify(e.message);
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final length = _text.text.trim().length;
    final ready = length >= GameConfig.betMinLength && _p != null && !_sending;
    // Ce qui manque, dit clairement (plutôt qu'un bouton grisé sans explication).
    final missing = length < GameConfig.betMinLength
        ? (length == 0 ? 'Écris ton pari' : 'Encore ${GameConfig.betMinLength - length} caractère(s) au moins')
        : _p == null
        ? 'Choisis à quel point c\'est probable'
        : null;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.surfaceHigh),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('✍️ Proposer un pari', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
          const SizedBox(height: Space.xs),
          Text(
            'Ce qui va se passer dans l\'épisode suivant. Vous pourrez miser dessus tous les deux. '
            '(${widget.left} pari${widget.left > 1 ? 's' : ''} restant${widget.left > 1 ? 's' : ''})',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: Space.md),
          TextField(
            controller: _text,
            maxLength: GameConfig.betMaxLength,
            onChanged: (_) => setState(() {}),
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(labelText: 'Ton pari', hintText: 'Ex. : « Ils vont enfin s\'embrasser »'),
          ),
          const Text('À quel point c\'est probable ?', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
          const SizedBox(height: Space.sm),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final (p, label) in GameConfig.betLikelihoods)
                ChoiceChip(
                  label: Text('$label · OUI ${_odds(GameEngine.oddsYes(p))}'),
                  selected: _p == p,
                  onSelected: (_) => setState(() => _p = p),
                ),
            ],
          ),
          const SizedBox(height: Space.md),
          Row(
            children: [
              Expanded(
                child: AnimatedSwitcher(
                  duration: Motion.fast,
                  layoutBuilder: (current, previous) =>
                      Stack(alignment: Alignment.centerLeft, children: [...previous, ?current]),
                  child: Text(missing ?? '', key: ValueKey(missing), style: Theme.of(context).textTheme.bodySmall),
                ),
              ),
              FilledButton.icon(
                onPressed: ready ? _send : null,
                icon: _sending
                    ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2.5))
                    : const Icon(Icons.add),
                label: const Text('Proposer'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Onglet « Paris » : à trancher, en cours, terminés.
class BetsTab extends StatelessWidget {
  const BetsTab({super.key, required this.room, required this.view});
  final RoomController room;
  final Map<String, dynamic> view;

  @override
  Widget build(BuildContext context) {
    final bets = (view['bets'] as List).cast<Map<String, dynamic>>();
    final toSettle = bets.where((b) => b['awaitingResults'] == true && b['verdict'] == null).toList();
    final running = bets
        .where((b) => b['status'] == 'open' || (b['status'] == 'closed' && b['awaitingResults'] != true))
        .toList();
    final done = bets.where((b) => b['status'] == 'settled' && b['decidedBy'] != 'sans mise').take(20).toList();
    Widget section(String title, List<Map<String, dynamic>> list) => list.isEmpty
        ? const SizedBox.shrink()
        : Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: Space.lg),
                child: SectionTitle('$title (${list.length})'),
              ),
              for (final b in list) BetCard(key: ValueKey(b['id']), room: room, bet: b, view: view),
            ],
          );
    // Dernier épisode vu ensemble sur lequel on peut encore écrire des paris.
    final open = (view['episodes'] as List)
        .cast<Map<String, dynamic>>()
        .where((e) => e['canPropose'] == true && ((e['proposalsLeft'] as num?) ?? 0) > 0)
        .firstOrNull;
    if (bets.isEmpty && open == null) {
      return const EmptyState(
        icon: Icons.casino_outlined,
        title: 'Pas encore de pari',
        message:
            'À la fin d\'un épisode vu ensemble, écrivez vos paris sur le suivant '
            '(bouton « Noter » en pause, ou ici).',
      );
    }
    return ListView(
      padding: contentPadding(context, top: 0),
      children: [
        section('À trancher', toSettle),
        if (open != null) ...[
          Padding(
            padding: const EdgeInsets.only(top: Space.lg),
            child: SectionTitle('Écrire un pari · ${open['seriesName']} ${open['nextLabel'] ?? ''}'),
          ),
          ProposeBetForm(room: room, episodeKey: open['key'] as String, left: (open['proposalsLeft'] as num).toInt()),
        ],
        section('En cours', running),
        section('Terminés', done),
      ],
    );
  }
}
