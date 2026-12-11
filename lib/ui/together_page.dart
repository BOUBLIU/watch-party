import 'package:material_ui/material_ui.dart';

import '../game/engine.dart' show GameError;
import '../room_controller.dart';
import 'bets_widgets.dart';
import 'frise_tab.dart';
import 'shop_tab.dart';
import 'stats_tabs.dart';
import 'theme.dart';

/// Espace « Nous » : frise de ce qu'on a vu (notes et commentaires), paris,
/// boutique, stats, souvenirs et points.
class TogetherPage extends StatelessWidget {
  const TogetherPage({super.key, required this.room, this.initialTab = 0, this.embedded = false});

  final RoomController room;
  final int initialTab;

  /// Affiché dans un onglet de l'accueil (pas de bouton retour).
  final bool embedded;

  static const tabs = ['Frise', 'Paris', 'Boutique', 'Stats', 'Souvenirs', 'Points'];

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: tabs.length,
      initialIndex: initialTab.clamp(0, tabs.length - 1),
      child: Scaffold(
        appBar: AppBar(
          automaticallyImplyLeading: !embedded,
          toolbarHeight: embedded ? MediaQuery.paddingOf(context).top + 84 : null,
          title: embedded ? null : const Text('Nous'),
          bottom: TabBar(
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            indicatorColor: AppColors.red,
            tabs: [for (final t in tabs) Tab(text: t)],
          ),
        ),
        body: ValueListenableBuilder<Map<String, dynamic>?>(
          valueListenable: room.gameView,
          builder: (context, view, _) {
            if (view == null) {
              return const _Empty(
                'Connecte-toi au salon pour voir vos points, notes et paris.\n'
                'Tout est gardé sur le PC de l\'hôte.',
              );
            }
            final tabs = TabBarView(
              children: [
                FriseTab(room: room, view: view),
                BetsTab(room: room, view: view),
                ShopTab(room: room, view: view),
                StatsTab(view: view),
                MemoriesTab(room: room, view: view),
                PointsTab(view: view),
              ],
            );
            if ((view['players'] as List).length <= 2) return tabs;
            return Column(
              children: [
                _ExtraProfileBanner(room: room, view: view),
                Expanded(child: tabs),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// Plus de deux profils (tablette connectée avant la limite à 2 joueurs) :
/// on rattache le profil en trop au bon joueur pour que stats, paris et pactes
/// soient justes.
class _ExtraProfileBanner extends StatelessWidget {
  const _ExtraProfileBanner({required this.room, required this.view});
  final RoomController room;
  final Map<String, dynamic> view;

  List<Map> get _players => (view['players'] as List).cast<Map>();

  String _label(Map p) => '${p['id'] == view['me'] ? 'Moi' : p['name']} (🪙 ${p['balance']})';

  Future<void> _fix(BuildContext context) async {
    final me = view['me'];
    // On ne peut pas supprimer son propre profil depuis son appareil.
    final from = await showDialog<Map>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('Quel profil est en trop ?'),
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(24, 0, 24, 8),
            child: Text('Celui créé par l\'appareil en plus (tablette…).', style: TextStyle(color: AppColors.textDim)),
          ),
          for (final p in _players)
            if (p['id'] != me) SimpleDialogOption(onPressed: () => Navigator.pop(ctx, p), child: Text(_label(p))),
        ],
      ),
    );
    if (from == null || !context.mounted) return;
    final into = await showDialog<String>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: Text('À qui appartient « ${from['name']} » ?'),
        children: [
          Container(
            constraints: const BoxConstraints(maxWidth: 420),
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
            child: Text(
              'Ses points, notes et paris seront ajoutés à ce profil, puis « ${from['name']} » disparaîtra. '
              'L\'appareil concerné demandera qui l\'utilise.',
              style: const TextStyle(color: AppColors.textDim),
            ),
          ),
          for (final p in _players)
            if (p['id'] != from['id'])
              SimpleDialogOption(onPressed: () => Navigator.pop(ctx, p['id'] as String), child: Text(_label(p))),
        ],
      ),
    );
    if (into == null) return;
    try {
      await room.game('mergePlayer', {'from': from['id'], 'into': into});
    } on GameError catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
      }
    }
  }

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    color: const Color(0xFF3A2A0A),
    padding: const EdgeInsets.fromLTRB(20, 10, 12, 10),
    child: Row(
      children: [
        const Icon(Icons.tablet_android, color: Colors.amber),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            'Il y a ${_players.length} profils (${_players.map((p) => p['name']).join(', ')}) : '
            'un appareil en plus en a créé un. Le jeu se joue à deux.',
          ),
        ),
        TextButton(onPressed: () => _fix(context), child: const Text('Corriger')),
      ],
    ),
  );
}

class _Empty extends StatelessWidget {
  const _Empty(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(32),
      child: Text(
        text,
        textAlign: TextAlign.center,
        style: const TextStyle(color: AppColors.textDim, fontSize: 16),
      ),
    ),
  );
}

String formatDate(int ms, {bool time = true}) {
  final d = DateTime.fromMillisecondsSinceEpoch(ms);
  String two(int v) => v.toString().padLeft(2, '0');
  return '${two(d.day)}/${two(d.month)}/${d.year}${time ? ' ${two(d.hour)}:${two(d.minute)}' : ''}';
}

/// Soldes et historique des mouvements de points.
class PointsTab extends StatelessWidget {
  const PointsTab({super.key, required this.view});
  final Map<String, dynamic> view;

  @override
  Widget build(BuildContext context) {
    final players = (view['players'] as List).cast<Map>();
    final ledger = (view['ledger'] as List).cast<Map>();
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            for (final p in players)
              Container(
                width: 220,
                padding: const EdgeInsets.all(18),
                decoration: BoxDecoration(
                  color: p['id'] == view['me'] ? const Color(0xFF3A0D10) : AppColors.surface,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      p['id'] == view['me'] ? 'Toi' : (p['name'] as String),
                      style: const TextStyle(color: AppColors.textDim),
                    ),
                    const SizedBox(height: 4),
                    Text('🪙 ${p['balance']}', style: const TextStyle(fontSize: 30, fontWeight: FontWeight.w900)),
                  ],
                ),
              ),
          ],
        ),
        const SizedBox(height: 24),
        const Text('Historique', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
        const SizedBox(height: 4),
        const Text(
          'Chaque gain et chaque dépense. Le solde est la somme de ces mouvements.',
          style: TextStyle(color: AppColors.textDim, fontSize: 13),
        ),
        const SizedBox(height: 8),
        for (final e in ledger)
          ListTile(
            contentPadding: EdgeInsets.zero,
            dense: true,
            title: Text(e['reason'] as String? ?? ''),
            subtitle: Text(formatDate((e['at'] as num).toInt())),
            trailing: Text(
              '${(e['amount'] as num) > 0 ? '+' : ''}${e['amount']}',
              style: TextStyle(
                fontWeight: FontWeight.w800,
                fontSize: 16,
                color: (e['amount'] as num) > 0 ? AppColors.green : Colors.redAccent,
              ),
            ),
          ),
      ],
    );
  }
}

/// Cloche des notifications (trahison du pacte, joker, bon à honorer…).
class NoticesButton extends StatelessWidget {
  const NoticesButton({super.key, required this.room});
  final RoomController room;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<Map<String, dynamic>?>(
    valueListenable: room.gameView,
    builder: (context, view, _) {
      final notices = (view?['notices'] as List? ?? const []).cast<Map>();
      final unread = notices.where((n) => n['read'] != true).length;
      if (view == null) return const SizedBox.shrink();
      return IconButton(
        tooltip: 'Notifications',
        icon: Badge(isLabelVisible: unread > 0, label: Text('$unread'), child: const Icon(Icons.notifications_none)),
        onPressed: () {
          if (unread > 0) room.game('noticesRead').catchError((_) => null);
          showModalBottomSheet<void>(
            context: context,
            showDragHandle: true,
            builder: (_) => notices.isEmpty
                ? const SizedBox(height: 160, child: Center(child: Text('Aucune notification.')))
                : ListView(
                    shrinkWrap: true,
                    children: [
                      for (final n in notices)
                        ListTile(
                          leading: Icon(
                            Icons.circle,
                            size: 10,
                            color: n['read'] == true ? Colors.transparent : AppColors.red,
                          ),
                          title: Text(n['text'] as String? ?? ''),
                          subtitle: Text(formatDate((n['at'] as num).toInt())),
                        ),
                    ],
                  ),
          );
        },
      );
    },
  );
}

/// Solde de points (en haut de l'écran).
class PointsChip extends StatelessWidget {
  const PointsChip({super.key, required this.room, required this.onTap});
  final RoomController room;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<Map<String, dynamic>?>(
    valueListenable: room.gameView,
    builder: (context, view, _) => view == null
        ? const SizedBox.shrink()
        : TextButton(
            onPressed: onTap,
            style: TextButton.styleFrom(foregroundColor: Colors.white),
            child: Text('🪙 ${view['balance']}', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
          ),
  );
}
