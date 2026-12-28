import 'package:material_ui/material_ui.dart';

import '../../game/engine.dart' show GameError;
import '../../room_controller.dart';
import 'bets_widgets.dart';
import '../common/components.dart';
import 'frise_tab.dart';
import '../room/room_page.dart';
import 'shop_tab.dart';
import 'stats_tabs.dart';
import '../common/theme.dart';

/// Espace « Nous » : frise de ce qu'on a vu (notes et commentaires), paris,
/// boutique, stats, souvenirs et points.
class TogetherPage extends StatelessWidget {
  const TogetherPage({super.key, required this.room, this.initialTab = 0, this.embedded = false});

  final RoomController room;
  final int initialTab;

  /// Affiché dans un onglet de l'accueil (pas de bouton retour).
  final bool embedded;

  /// Cinq onglets au plus (loi de Hick) : l'historique des points s'ouvre
  /// depuis le solde, en haut de l'écran.
  static const tabs = ['Frise', 'Paris', 'Boutique', 'Stats', 'Souvenirs'];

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
            tabAlignment: TabAlignment.center,
            tabs: [for (final t in tabs) Tab(text: t, height: 48)],
          ),
        ),
        body: ValueListenableBuilder<Map<String, dynamic>?>(
          valueListenable: room.gameView,
          builder: (context, view, _) {
            if (view == null) {
              return EmptyState(
                icon: Icons.favorite_border,
                title: 'Pas encore connecté·e',
                message:
                    'Vos points, notes, paris et souvenirs sont gardés sur le PC de l\'hôte. '
                    'Rejoins le salon pour les retrouver.',
                action: FilledButton.icon(
                  icon: const Icon(Icons.group_add_outlined),
                  label: const Text('Regarder ensemble'),
                  onPressed: () =>
                      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => RoomPage(room: room))),
                ),
              );
            }
            final tabs = TabBarView(
              children: [
                FriseTab(room: room, view: view),
                BetsTab(room: room, view: view),
                ShopTab(room: room, view: view),
                StatsTab(view: view),
                MemoriesTab(room: room, view: view),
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

  List<Map<dynamic, dynamic>> get _players => (view['players'] as List).cast<Map<dynamic, dynamic>>();

  String _label(Map<dynamic, dynamic> p) => '${p['id'] == view['me'] ? 'Moi' : p['name']} (🪙 ${p['balance']})';

  Future<void> _fix(BuildContext context) async {
    final me = view['me'];
    // On ne peut pas supprimer son propre profil depuis son appareil.
    final from = await showDialog<Map<dynamic, dynamic>>(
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

String formatDate(int ms, {bool time = true}) {
  final d = DateTime.fromMillisecondsSinceEpoch(ms);
  String two(int v) => v.toString().padLeft(2, '0');
  return '${two(d.day)}/${two(d.month)}/${d.year}${time ? ' ${two(d.hour)}:${two(d.minute)}' : ''}';
}

/// Soldes et historique des mouvements de points (feuille ouverte depuis le
/// solde en haut de l'écran).
class PointsTab extends StatelessWidget {
  const PointsTab({super.key, required this.view, this.controller});
  final Map<String, dynamic> view;
  final ScrollController? controller;

  @override
  Widget build(BuildContext context) {
    final players = (view['players'] as List).cast<Map<dynamic, dynamic>>();
    final ledger = (view['ledger'] as List).cast<Map<dynamic, dynamic>>();
    return ListView(
      controller: controller,
      padding: const EdgeInsets.fromLTRB(Space.xl, 0, Space.xl, Space.xl),
      children: [
        const SectionTitle(
          'Points',
          subtitle: 'Chaque gain et chaque dépense. Le solde est la somme de ces mouvements.',
        ),
        Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            for (final p in players)
              Container(
                width: 220,
                padding: const EdgeInsets.all(18),
                decoration: BoxDecoration(
                  color: p['id'] == view['me'] ? const Color(0xFF4A3346) : AppColors.surfaceHigh,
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
        const SizedBox(height: Space.xl),
        const SectionTitle('Historique'),
        if (ledger.isEmpty) Text('Aucun mouvement pour l\'instant.', style: Theme.of(context).textTheme.bodySmall),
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
                color: (e['amount'] as num) > 0 ? AppColors.green : AppColors.danger,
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
      final notices = (view?['notices'] as List? ?? const []).cast<Map<dynamic, dynamic>>();
      final unread = notices.where((n) => n['read'] != true).length;
      if (view == null) return const SizedBox.shrink();
      return IconButton(
        tooltip: unread > 0 ? 'Notifications ($unread non lues)' : 'Notifications',
        icon: Badge(isLabelVisible: unread > 0, label: Text('$unread'), child: const Icon(Icons.notifications_none)),
        onPressed: () {
          if (unread > 0) room.game('noticesRead').catchError((_) => null);
          showModalBottomSheet<void>(
            context: context,
            isScrollControlled: true,
            builder: (_) => notices.isEmpty
                ? const SizedBox(
                    height: 220,
                    child: EmptyState(icon: Icons.notifications_none, message: 'Aucune notification pour l\'instant.'),
                  )
                : ConstrainedBox(
                    constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.7),
                    child: ListView(
                      shrinkWrap: true,
                      padding: const EdgeInsets.only(bottom: Space.lg),
                      children: [
                        const Padding(
                          padding: EdgeInsets.symmetric(horizontal: Space.xl),
                          child: SectionTitle('Notifications'),
                        ),
                        for (final n in notices)
                          ListTile(
                            contentPadding: const EdgeInsets.symmetric(horizontal: Space.xl),
                            // Non lue : point rouge ET texte en gras ET mot « Nouveau ».
                            leading: Icon(
                              n['read'] == true ? Icons.notifications_none : Icons.circle,
                              size: n['read'] == true ? 20 : 12,
                              color: n['read'] == true ? AppColors.textDim : AppColors.danger,
                            ),
                            title: Text(
                              n['text'] as String? ?? '',
                              style: TextStyle(fontWeight: n['read'] == true ? FontWeight.w400 : FontWeight.w700),
                            ),
                            subtitle: Text(
                              '${n['read'] == true ? '' : 'Nouveau · '}${formatDate((n['at'] as num).toInt())}',
                            ),
                          ),
                      ],
                    ),
                  ),
          );
        },
      );
    },
  );
}

/// Solde de points (en haut de l'écran) : un appui montre l'historique.
class PointsChip extends StatelessWidget {
  const PointsChip({super.key, required this.room});
  final RoomController room;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<Map<String, dynamic>?>(
    valueListenable: room.gameView,
    builder: (context, view, _) => view == null
        ? const SizedBox.shrink()
        : Tooltip(
            message: 'Tes points : voir l\'historique',
            child: TextButton(
              onPressed: () => showModalBottomSheet<void>(
                context: context,
                isScrollControlled: true,
                builder: (_) => DraggableScrollableSheet(
                  expand: false,
                  initialChildSize: 0.6,
                  maxChildSize: 0.92,
                  builder: (_, controller) => ValueListenableBuilder<Map<String, dynamic>?>(
                    valueListenable: room.gameView,
                    builder: (_, v, _) => v == null
                        ? const EmptyState(message: 'Connexion au salon perdue.')
                        : PointsTab(view: v, controller: controller),
                  ),
                ),
              ),
              style: TextButton.styleFrom(
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(horizontal: 10),
              ),
              // Le solde s'anime quand il change (gain ou dépense).
              child: TweenAnimationBuilder<double>(
                tween: Tween(end: (view['balance'] as num).toDouble()),
                duration: const Duration(milliseconds: 600),
                curve: Motion.curve,
                builder: (_, v, _) =>
                    Text('🪙 ${v.round()}', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
              ),
            ),
          ),
  );
}
