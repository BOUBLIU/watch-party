import 'package:material_ui/material_ui.dart';

import '../game/config.dart';
import '../game/engine.dart';
import '../room_controller.dart';
import 'episode_end_page.dart' show playerName;
import 'theme.dart';

String _odds(Object? v) => '×${((v as num?) ?? 1).toStringAsFixed(1).replaceAll('.', ',')}';

Future<void> _act(BuildContext context, Future<Object?> Function() action) async {
  try {
    await action();
  } on GameError catch (e) {
    if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
  }
}

/// Un pari : mise (ouvert), choix révélés (fermé), résultat et arbitrage.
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
  final _argument = TextEditingController();

  @override
  void dispose() {
    _argument.dispose();
    super.dispose();
  }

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
                  (bet['category'] as String? ?? '').toUpperCase(),
                  style: const TextStyle(fontSize: 11, letterSpacing: 1, color: AppColors.textDim),
                ),
              ),
              const SizedBox(width: 8),
              if (bet['targetLabel'] != null)
                Text('Sur ${bet['targetLabel']}', style: const TextStyle(fontSize: 12, color: AppColors.textDim)),
              const Spacer(),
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

  List<Widget> _open(Map? mine) {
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
          if ((bet['spoilerLeft'] as num? ?? 0) > 0)
            TextButton.icon(
              onPressed: () => _confirmSpoiler(context),
              icon: const Icon(Icons.visibility_off, size: 16),
              label: const Text('Spoiler ?'),
            ),
        ],
      ),
    ];
  }

  Future<void> _confirmSpoiler(BuildContext context) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Ce pari risque de spoiler ?'),
        content: Text(
          'Il sera retiré chez vous deux, les mises seront rendues et Claude en proposera un autre. '
          'Encore ${bet['spoilerLeft']} remplacement(s) possible(s) pour cet épisode.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Annuler')),
          FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Retirer')),
        ],
      ),
    );
    if (ok == true && context.mounted) await _act(context, () => room.game('spoiler', {'betId': bet['id']}));
  }

  String _wagerText(Map? w) => w == null ? 'pas de pari' : '${w['yes'] == true ? 'OUI' : 'NON'} · ${w['stake']} pts';

  List<Widget> _closed(Map? mine) {
    final others = (bet['others'] as Map);
    final verdict = bet['verdict'] as String?;
    final otherClaims = bet['otherClaims'] as Map;
    final otherArgs = bet['otherArguments'] as Map;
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
        if (bet['myClaim'] == null)
          Row(
            children: [
              FilledButton.icon(
                style: FilledButton.styleFrom(backgroundColor: AppColors.green, foregroundColor: Colors.black),
                onPressed: () => _act(context, () => room.game('claim', {'betId': bet['id'], 'realized': true})),
                icon: const Icon(Icons.check),
                label: const Text('Réalisé'),
              ),
              const SizedBox(width: 10),
              FilledButton.icon(
                style: FilledButton.styleFrom(backgroundColor: AppColors.surfaceHigh, foregroundColor: Colors.white),
                onPressed: () => _act(context, () => room.game('claim', {'betId': bet['id'], 'realized': false})),
                icon: const Icon(Icons.close),
                label: const Text('Pas réalisé'),
              ),
            ],
          )
        else
          Text('Ta réponse : ${bet['myClaim'] == true ? 'Réalisé' : 'Pas réalisé'}'),
        for (final e in otherClaims.entries)
          Text(
            e.value == 'answered'
                ? '${playerName(widget.view, e.key as String)} a répondu'
                : '${playerName(widget.view, e.key as String)} : ${e.value == true ? 'Réalisé' : 'Pas réalisé'}',
            style: const TextStyle(color: AppColors.textDim),
          ),
        if (bet['disputed'] == true) ...[
          const SizedBox(height: 12),
          const Text('Vous n\'êtes pas d\'accord ! Défends ta version en une phrase, Claude tranchera.'),
          const SizedBox(height: 8),
          if (bet['myArgument'] == null)
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _argument,
                    maxLength: GameConfig.commentMaxLength,
                    decoration: const InputDecoration(hintText: 'Ton argument…'),
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.send),
                  onPressed: () =>
                      _act(context, () => room.game('argue', {'betId': bet['id'], 'text': _argument.text})),
                ),
              ],
            )
          else
            Text('Ton argument : « ${bet['myArgument']} »', style: const TextStyle(fontStyle: FontStyle.italic)),
          for (final e in otherArgs.entries)
            Text(
              e.value == 'given'
                  ? '${playerName(widget.view, e.key as String)} a donné son argument'
                  : '${playerName(widget.view, e.key as String)} : « ${e.value} »',
              style: const TextStyle(color: AppColors.textDim, fontStyle: FontStyle.italic),
            ),
          if (bet['arbitrating'] == true)
            const Padding(
              padding: EdgeInsets.only(top: 10),
              child: Row(
                children: [
                  SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
                  SizedBox(width: 10),
                  Text('⚖️ Claude délibère…'),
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
      'pas_realise' => ('Pas réalisé', Colors.redAccent),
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
          child: Text('⚖️ ${bet['explanation']}', style: const TextStyle(fontStyle: FontStyle.italic)),
        ),
    ];
  }
}

/// Paris proposés après un épisode, ou message (en préparation, pas de paris…).
class NextBetsSection extends StatelessWidget {
  const NextBetsSection({super.key, required this.room, required this.view, required this.episode});

  final RoomController room;
  final Map<String, dynamic> view;
  final Map<String, dynamic> episode;

  @override
  Widget build(BuildContext context) {
    final key = episode['key'];
    // La vue liste les paris du plus récent au plus ancien : on remet l'ordre proposé.
    final bets = (view['bets'] as List)
        .cast<Map<String, dynamic>>()
        .where((b) => b['sourceKey'] == key)
        .toList()
        .reversed
        .toList();
    final state = episode['betsState'] as String?;
    final target = bets.isNotEmpty ? bets.first['targetLabel'] : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          target == null ? 'Paris sur l\'épisode suivant' : 'Paris sur $target',
          style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 10),
        if (state == 'generating' || (state == 'none' && episode['mine'] != null))
          const Row(
            children: [
              SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
              SizedBox(width: 12),
              Expanded(child: Text('Claude prépare vos paris dès que vous avez noté tous les deux…')),
            ],
          ),
        if (state == 'none' && episode['mine'] == null)
          const Text('Note l\'épisode pour débloquer les paris.', style: TextStyle(color: AppColors.textDim)),
        if (state == 'failed' || state == 'skipped')
          Text(
            episode['betsMessage'] as String? ??
                (state == 'skipped' ? 'Dernier épisode de la série : pas de paris.' : 'Pas de paris pour cet épisode.'),
            style: const TextStyle(color: AppColors.textDim),
          ),
        for (final b in bets) BetCard(key: ValueKey(b['id']), room: room, bet: b, view: view),
      ],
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
                padding: const EdgeInsets.only(top: 12, bottom: 8),
                child: Text(title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
              ),
              for (final b in list) BetCard(key: ValueKey(b['id']), room: room, bet: b, view: view),
            ],
          );
    if (bets.isEmpty) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(32),
          child: Text(
            'Après chaque épisode vu ensemble, notez-le : Claude vous proposera des paris sur le suivant.',
            textAlign: TextAlign.center,
            style: TextStyle(color: AppColors.textDim, fontSize: 16),
          ),
        ),
      );
    }
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [section('À trancher', toSettle), section('En cours', running), section('Terminés', done)],
    );
  }
}
