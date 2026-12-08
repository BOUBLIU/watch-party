import 'package:material_ui/material_ui.dart';

import '../room_controller.dart';
import 'bets_widgets.dart';
import 'episode_end_page.dart';
import 'shop_tab.dart';
import 'stats_tabs.dart';
import 'theme.dart';

/// Espace « Nous » : paris, boutique, points, notes, stats et souvenirs.
class TogetherPage extends StatelessWidget {
  const TogetherPage({super.key, required this.room, this.initialTab = 0, this.embedded = false});

  final RoomController room;
  final int initialTab;

  /// Affiché dans un onglet de l'accueil (pas de bouton retour).
  final bool embedded;

  static const tabs = ['Paris', 'Boutique', 'Stats', 'Souvenirs', 'Points', 'Notes'];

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
            return TabBarView(
              children: [
                BetsTab(room: room, view: view),
                ShopTab(room: room, view: view),
                StatsTab(view: view),
                MemoriesTab(room: room, view: view),
                PointsTab(view: view),
                RatingsTab(room: room, view: view),
              ],
            );
          },
        ),
      ),
    );
  }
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

/// Notes des épisodes vus ensemble.
class RatingsTab extends StatelessWidget {
  const RatingsTab({super.key, required this.room, required this.view});
  final RoomController room;
  final Map<String, dynamic> view;

  @override
  Widget build(BuildContext context) {
    final eps = (view['episodes'] as List).cast<Map<String, dynamic>>();
    if (eps.isEmpty) return const _Empty('Les épisodes vus ensemble jusqu\'au bout apparaîtront ici.');
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        for (final e in eps)
          Card(
            margin: const EdgeInsets.only(bottom: 10),
            child: ListTile(
              title: Text(e['title'] as String? ?? ''),
              subtitle: Text(
                e['mine'] == null
                    ? 'À noter'
                    : e['revealed'] == true
                    ? 'Notes révélées${e['bigDisagreement'] == true ? ' · ⚡ Gros désaccord' : ''}'
                    : 'En attente de l\'autre note',
              ),
              trailing: e['mine'] == null
                  ? const Icon(Icons.star_outline_rounded, color: Colors.amber)
                  : Stars(value: ((e['mine'] as Map)['stars'] as num).toInt(), size: 16),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => EpisodeEndPage(room: room, episodeKey: e['key'] as String),
                ),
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
