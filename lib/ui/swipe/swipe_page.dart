import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../game/engine.dart' show GameError;
import '../../game/model.dart' show SwipeChoice;
import '../../game/swipe.dart' show SwipeFilters;
import '../../models.dart';
import '../../room_controller.dart';
import '../common/components.dart';
import '../catalog/detail_page.dart';
import '../common/poster_color.dart';
import '../room/room_page.dart';
import '../common/theme.dart';
import '../player/xray_panel.dart';

/// Genres du catalogue → libellés affichés.
const swipeGenres = {
  'Action': 'Action',
  'Adventure': 'Aventure',
  'Animation': 'Animation',
  'Comedy': 'Comédie',
  'Crime': 'Policier',
  'Documentary': 'Documentaire',
  'Drama': 'Drame',
  'Family': 'Famille',
  'Fantasy': 'Fantastique',
  'History': 'Histoire',
  'Horror': 'Horreur',
  'Mystery': 'Mystère',
  'Romance': 'Romance',
  'Sci-Fi': 'Science-fiction',
  'Thriller': 'Thriller',
  'War': 'Guerre',
  'Western': 'Western',
};

String _duration(int minutes, String type) {
  if (type == 'series') return '$minutes min/ép.';
  final h = minutes ~/ 60, m = minutes % 60;
  return h == 0 ? '$m min' : '$h h ${m.toString().padLeft(2, '0')}';
}

/// « 2019 · Comédie, Drame · 1 h 52 · ★ 7,8 »
String cardFacts(Map<dynamic, dynamic> card) => [
  if (card['year'] != null) '${card['year']}',
  if (card['type'] == 'series') 'Série',
  if ((card['genres'] as List?)?.isNotEmpty ?? false)
    (card['genres'] as List).take(2).map((g) => swipeGenres[g] ?? '$g').join(', '),
  if (card['runtime'] is num) _duration((card['runtime'] as num).toInt(), '${card['type']}'),
  if (card['rating'] is num) '★ ${(card['rating'] as num).toStringAsFixed(1).replaceAll('.', ',')}',
].join(' · ');

MetaItem cardItem(Map<dynamic, dynamic> card) => MetaItem(
  id: card['id'] as String,
  type: card['type'] == 'series' ? 'series' : 'movie',
  name: (card['name'] as String?) ?? '',
  poster: card['poster'] as String?,
  background: card['background'] as String?,
  description: card['description'] as String?,
  releaseInfo: card['year']?.toString(),
  genres: [for (final g in (card['genres'] as List?) ?? const []) swipeGenres[g] ?? '$g'],
);

/// Mode swipe : chacun vote de son côté ; deux « oui », c'est un match.
class SwipePage extends StatefulWidget {
  const SwipePage({super.key, required this.room});
  final RoomController room;

  @override
  State<SwipePage> createState() => _SwipePageState();
}

class _SwipePageState extends State<SwipePage> {
  RoomController get room => widget.room;
  final _deck = GlobalKey<_CardStackState>();
  final _focus = FocusNode(debugLabel: 'swipe');
  List<Map<String, dynamic>> _cards = [];
  final _voted = <String>{};

  /// Votes de la séance, pour « Annuler » (offline : resté sur l'appareil).
  final _history = <({Map<String, dynamic> card, SwipeChoice choice, bool offline})>[];
  bool _loading = false;
  String? _error;
  bool _wasInRoom = false;

  /// Pas connecté au PC de l'hôte : on swipe le paquet gardé sur l'appareil.
  bool get _offline => room.gameView.value == null || !room.inRoom;

  late String _type = room.settings.swipeType;
  late String _genre = room.settings.swipeGenre;
  late int _maxMinutes = room.settings.swipeMaxMinutes;

  Map<String, dynamic> get _filters => {
    if (_type.isNotEmpty) 'type': _type,
    if (_genre.isNotEmpty) 'genre': _genre,
    if (_maxMinutes > 0) 'maxMinutes': _maxMinutes,
  };

  @override
  void initState() {
    super.initState();
    room.gameView.addListener(_onView);
    _onView();
  }

  @override
  void dispose() {
    room.gameView.removeListener(_onView);
    _focus.dispose();
    super.dispose();
  }

  void _onView() {
    final ready = room.gameView.value != null && room.inRoom;
    if (ready && !_wasInRoom) unawaited(_load(reset: true));
    if (!ready && (_wasInRoom || _cards.isEmpty)) _loadOffline();
    _wasInRoom = ready;
    if (mounted) setState(() {});
  }

  void _loadOffline() {
    _voted.clear();
    _history.clear();
    Undo.register(null);
    _error = null;
    _cards = room.swipeOffline.cards(SwipeFilters.fromJson(_filters));
    if (mounted) _precache();
  }

  Future<void> _load({bool reset = false}) async {
    if (_loading) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final r = await room.game('swipeDeck', {'filters': _filters}) as Map;
      final fresh = (r['cards'] as List).cast<Map<dynamic, dynamic>>().map((c) => c.cast<String, dynamic>());
      if (!mounted) return;
      setState(() {
        if (reset) {
          // Reconnexion ou changement de joueur : le serveur fait foi.
          _voted.clear();
          _history.clear();
          Undo.register(null);
        }
        final known = {for (final c in reset ? const <Map<dynamic, dynamic>>[] : _cards) c['id']};
        _cards = [
          if (!reset) ..._cards,
          for (final c in fresh)
            if (!known.contains(c['id']) && !_voted.contains(c['id']) && !room.swipeOffline.isQueued(c['id'] as String))
              c,
        ];
      });
      _precache();
      // Après une reconnexion, le Focus est recréé : les flèches doivent
      // marcher tout de suite (sauf si une fenêtre est ouverte par-dessus).
      if (ModalRoute.of(context)?.isCurrent ?? true) _focus.requestFocus();
    } on GameError catch (e) {
      if (mounted) {
        setState(
          () => _error = e.message.startsWith('Action inconnue')
              ? 'Le PC de l\'hôte doit mettre Choupiflix à jour pour le mode swipe.'
              : e.message,
        );
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _precache() {
    for (final c in _cards.take(4)) {
      final p = c['poster'];
      if (p is String) unawaited(precacheImage(NetworkImage(p), context).catchError((_) {}));
    }
  }

  void _setFilters({String? type, String? genre, int? maxMinutes}) {
    setState(() {
      if (type != null) room.settings.swipeType = _type = type;
      if (genre != null) room.settings.swipeGenre = _genre = genre;
      if (maxMinutes != null) room.settings.swipeMaxMinutes = _maxMinutes = maxMinutes;
      _cards = [];
    });
    if (_offline) {
      setState(_loadOffline);
    } else {
      unawaited(_load(reset: true));
    }
  }

  /// Appelé une fois la carte partie (animation finie).
  Future<void> _vote(SwipeChoice choice) async {
    if (_cards.isEmpty) return;
    final card = _cards.first;
    final id = card['id'] as String;
    final offline = _offline;
    setState(() {
      _cards.removeAt(0);
      _voted.add(id);
      _history.add((card: card, choice: choice, offline: offline));
    });
    Undo.register(_undo);
    _precache();
    if (offline) {
      room.swipeOffline.enqueue(card, choice, DateTime.now().millisecondsSinceEpoch);
      return;
    }
    if (_cards.length < 6) unawaited(_load());
    try {
      await room.game('swipeVote', {'metaId': id, 'choice': choice.name});
      room.swipeOffline.markVoted(id);
      // Un match s'annonce tout seul (événement envoyé à vous deux).
    } on GameError catch (e) {
      if (!mounted) return;
      if (!room.inRoom) {
        // Connexion perdue pendant le vote : il partira à la reconnexion.
        room.swipeOffline.enqueue(card, choice, DateTime.now().millisecondsSinceEpoch);
        final i = _history.lastIndexWhere((h) => h.card['id'] == id);
        if (i >= 0) _history[i] = (card: card, choice: choice, offline: true);
        return;
      }
      setState(() {
        _history.removeWhere((h) => h.card['id'] == id);
        _voted.remove(id);
        _cards.insert(0, card);
      });
      notify(e.message);
    }
  }

  Future<void> _undo() async {
    if (_history.isEmpty) return;
    final last = _history.removeLast();
    final card = last.card;
    final id = card['id'] as String;
    if (last.offline) {
      room.swipeOffline.unqueue(id);
      setState(() {
        _voted.remove(id);
        _cards.insert(0, card);
      });
      Undo.register(_history.isEmpty ? null : _undo);
      return;
    }
    try {
      await room.game('swipeUndo', {'metaId': id});
      if (!mounted) return;
      setState(() {
        _voted.remove(id);
        _cards.insert(0, card);
      });
      Undo.register(_history.isEmpty ? null : _undo);
    } on GameError catch (e) {
      notify(e.message);
    }
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent e) {
    if (e is! KeyDownEvent) return KeyEventResult.ignored;
    final choice = switch (e.logicalKey) {
      LogicalKeyboardKey.arrowLeft => SwipeChoice.no,
      LogicalKeyboardKey.arrowRight => SwipeChoice.yes,
      LogicalKeyboardKey.arrowUp => SwipeChoice.love,
      LogicalKeyboardKey.arrowDown => SwipeChoice.seen,
      _ => null,
    };
    if (choice == null || _cards.isEmpty) return KeyEventResult.ignored;
    _deck.currentState?.swipe(choice);
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.paddingOf(context).top + 84;
    final view = room.gameView.value;
    final offline = _offline;
    if (offline && !room.swipeOffline.hasDeck && _cards.isEmpty) {
      return Padding(
        padding: EdgeInsets.only(top: top),
        child: EmptyState(
          icon: Icons.style_outlined,
          title: 'Swipez ensemble',
          message:
              'Chacun vote de son côté pour des films et des séries. Quand vous dites oui tous les deux, '
              'c\'est un match. Rejoins le salon une première fois : ensuite, tu pourras aussi swiper sans connexion.',
          action: FilledButton.icon(
            icon: const Icon(Icons.group_add_outlined),
            label: const Text('Regarder ensemble'),
            onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => RoomPage(room: room))),
          ),
        ),
      );
    }
    final swipe = (view?['swipe'] as Map?) ?? const {};
    final matches = ((swipe['matches'] as List?) ?? const []).cast<Map<dynamic, dynamic>>();
    final waiting = room.swipeOffline.queue.length;
    final current = _cards.firstOrNull;
    _watchTint(current);
    final wide = MediaQuery.sizeOf(context).width >= 900;
    final tint = _tint ?? AppColors.background;
    final buttons = _Buttons(
      enabled: _cards.isNotEmpty,
      canUndo: _history.isNotEmpty,
      onChoice: (c) => _deck.currentState?.swipe(c),
      onUndo: _undo,
    );
    return Focus(
      focusNode: _focus,
      autofocus: true,
      onKeyEvent: _onKey,
      // Fond : la couleur dominante de l'affiche de la carte en cours.
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 500),
        curve: Motion.curve,
        color: tint,
        child: _Shade(
          child: Padding(
            padding: EdgeInsets.fromLTRB(Space.lg, top, Space.lg, Space.md),
            child: Column(
              children: [
                _Filters(
                  type: _type,
                  genre: _genre,
                  maxMinutes: _maxMinutes,
                  matches: offline ? null : matches.length,
                  onChanged: _setFilters,
                  onMatches: () => _showMatches(context, matches),
                  onLikes: () => _showLikes(context),
                ),
                if (offline) ...[const SizedBox(height: Space.sm), _OfflineBanner(waiting: waiting)],
                const SizedBox(height: Space.md),
                if (wide && current != null)
                  // Grand écran : le X-Ray de la carte en cours à droite, pour
                  // savoir à quoi on dit oui (résumé, durée, réalisateur, acteurs).
                  Expanded(
                    // Largeur limitée et centrée : la carte et la fiche restent
                    // côte à côte, sans grand vide entre elles.
                    child: Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 920),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Expanded(
                              child: Column(
                                children: [
                                  Expanded(child: _body()),
                                  const SizedBox(height: Space.md),
                                  buttons,
                                ],
                              ),
                            ),
                            const SizedBox(width: Space.xl),
                            SizedBox(
                              width: MediaQuery.sizeOf(context).width >= 1300 ? 420 : 380,
                              child: SingleChildScrollView(
                                child: XRayDetails(
                                  key: ValueKey(current['id']),
                                  room: room,
                                  meta: cardItem(current),
                                  runtime: (current['runtime'] as num?)?.toInt(),
                                  rating: (current['rating'] as num?)?.toDouble(),
                                  showOverview: true,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  )
                else ...[
                  Expanded(child: _body()),
                  const SizedBox(height: Space.md),
                  buttons,
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Color? _tint;
  String? _tintFor;

  /// Charge la couleur de l'affiche quand la carte du dessus change.
  void _watchTint(Map<String, dynamic>? card) {
    final id = card?['id'] as String?;
    if (id == _tintFor) return;
    _tintFor = id;
    final poster = card?['poster'] as String?;
    posterColor(poster).then((c) {
      if (!mounted || _tintFor != id) return;
      setState(() => _tint = c == null ? null : backgroundTint(c));
    });
  }

  Widget _body() {
    if (_error != null) {
      return ErrorState(message: _error!, onRetry: () => _load(reset: true));
    }
    if (_cards.isEmpty) {
      if (_loading) return const Center(child: CircularProgressIndicator());
      return EmptyState(
        icon: Icons.style_outlined,
        title: 'Plus de cartes pour l\'instant',
        message: _filters.isEmpty
            ? (_offline
                  ? 'Tu as voté toutes les cartes gardées sur l\'appareil. Les suivantes arriveront à la prochaine connexion.'
                  : 'Vous avez tout voté ! De nouvelles cartes arrivent au fil de vos séances.')
            : 'Aucune carte avec ces filtres. Élargis-les pour en voir d\'autres.',
        action: _filters.isEmpty
            ? (_offline
                  ? null
                  : OutlinedButton.icon(
                      icon: const Icon(Icons.refresh),
                      label: const Text('Recharger'),
                      onPressed: () => _load(reset: true),
                    ))
            : OutlinedButton.icon(
                icon: const Icon(Icons.filter_alt_off_outlined),
                label: const Text('Retirer les filtres'),
                onPressed: () => _setFilters(type: '', genre: '', maxMinutes: 0),
              ),
      );
    }
    return _CardStack(key: _deck, cards: _cards, onVote: _vote, onTap: (c) => showXRay(context, room, cardItem(c)));
  }

  void _showMatches(BuildContext context, List<Map<dynamic, dynamic>> matches) => showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (sheet) => SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.7),
        child: matches.isEmpty
            ? const EmptyState(
                icon: Icons.favorite_border,
                title: 'Pas encore de match',
                message: 'Quand vous dites oui tous les deux au même titre, il apparaît ici et sur l\'accueil.',
              )
            : ListView(
                shrinkWrap: true,
                padding: const EdgeInsets.fromLTRB(Space.lg, 0, Space.lg, Space.lg),
                children: [
                  const SectionTitle('Vos matchs'),
                  for (final m in matches)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: ClipRRect(
                        borderRadius: BorderRadius.circular(6),
                        child: SizedBox(width: 40, height: 60, child: _Poster(url: m['poster'] as String?)),
                      ),
                      title: Text('${m['name']}'),
                      subtitle: Text(cardFacts(m), maxLines: 1, overflow: TextOverflow.ellipsis),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () {
                        Navigator.of(sheet).pop();
                        Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => DetailPage(room: room, item: cardItem(m)),
                          ),
                        );
                      },
                    ),
                ],
              ),
      ),
    ),
  );
}

extension on _SwipePageState {
  /// « Mes likes » : mes oui et coups de cœur (jamais ceux de l'autre).
  void _showLikes(BuildContext context) => showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (sheet) => SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.8),
        child: FutureBuilder<List<Map<String, dynamic>>>(
          future: _fetchLikes(),
          builder: (context, snap) {
            final likes = snap.data ?? room.swipeOffline.likes;
            if (likes.isEmpty) {
              if (snap.connectionState != ConnectionState.done) {
                return const Padding(
                  padding: EdgeInsets.all(Space.xxl),
                  child: Center(child: CircularProgressIndicator()),
                );
              }
              return const EmptyState(
                icon: Icons.thumb_up_alt_outlined,
                title: 'Pas encore de like',
                message:
                    'Les titres auxquels tu dis oui (→) ou coup de cœur (↑) apparaissent ici. Toi seul·e les vois.',
              );
            }
            return ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.fromLTRB(Space.lg, 0, Space.lg, Space.lg),
              children: [
                SectionTitle(
                  'Mes likes',
                  subtitle: '${likes.length} titre${likes.length > 1 ? 's' : ''} · visibles par toi seul·e',
                ),
                for (final m in likes)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: ClipRRect(
                      borderRadius: BorderRadius.circular(6),
                      child: SizedBox(width: 40, height: 60, child: _Poster(url: m['poster'] as String?)),
                    ),
                    title: Row(
                      children: [
                        Flexible(child: Text('${m['name']}', maxLines: 1, overflow: TextOverflow.ellipsis)),
                        if (m['love'] == true) ...[
                          const SizedBox(width: Space.xs),
                          const Icon(Icons.favorite, size: 16, color: AppColors.danger, semanticLabel: 'Coup de cœur'),
                        ],
                      ],
                    ),
                    subtitle: Text(
                      [
                        if (m['pending'] == true) 'En attente d\'envoi',
                        if (m['match'] == true) 'Match 💞',
                        if (m['watched'] == true) 'Vu ensemble',
                        cardFacts(m),
                      ].where((t) => t.isNotEmpty).join(' · '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () {
                      Navigator.of(sheet).pop();
                      Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => DetailPage(room: room, item: cardItem(m)),
                        ),
                      );
                    },
                  ),
              ],
            );
          },
        ),
      ),
    ),
  );

  /// En ligne : la liste à jour depuis l'hôte (et gardée pour plus tard).
  Future<List<Map<String, dynamic>>> _fetchLikes() async {
    if (_offline) return room.swipeOffline.likes;
    try {
      final r = await room.game('swipeLikes') as Map;
      room.swipeOffline.saveLikes([
        for (final l in (r['likes'] as List? ?? const []))
          if (l is Map) l.cast<String, dynamic>(),
      ]);
    } catch (_) {
      // Hôte injoignable : on garde les likes déjà en mémoire sur cet appareil.
    }
    return room.swipeOffline.likes;
  }
}

/// Bandeau « hors ligne » : les votes partiront à la prochaine connexion.
class _OfflineBanner extends StatelessWidget {
  const _OfflineBanner({required this.waiting});
  final int waiting;

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: const EdgeInsets.symmetric(horizontal: Space.md, vertical: Space.sm),
    decoration: BoxDecoration(color: AppColors.surfaceHigh, borderRadius: BorderRadius.circular(10)),
    child: Row(
      children: [
        const Icon(Icons.cloud_off_outlined, size: 18, color: AppColors.amber),
        const SizedBox(width: Space.sm),
        Expanded(
          child: Text(
            waiting == 0
                ? 'Hors ligne : tes votes seront envoyés au PC de l\'hôte à la prochaine connexion.'
                : 'Hors ligne · $waiting vote${waiting > 1 ? 's' : ''} en attente, envoyé${waiting > 1 ? 's' : ''} à la prochaine connexion.',
            style: const TextStyle(fontSize: 13.5),
          ),
        ),
      ],
    ),
  );
}

class _Filters extends StatelessWidget {
  const _Filters({
    required this.type,
    required this.genre,
    required this.maxMinutes,
    required this.matches,
    required this.onChanged,
    required this.onMatches,
    required this.onLikes,
  });
  final String type;
  final String genre;
  final int maxMinutes;

  /// null : hors ligne (les matchs se calculent sur l'hôte).
  final int? matches;
  final void Function({String? type, String? genre, int? maxMinutes}) onChanged;
  final VoidCallback onMatches;
  final VoidCallback onLikes;

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: Space.sm,
    runSpacing: Space.sm,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: [
      SegmentedButton<String>(
        segments: const [
          ButtonSegment(value: '', label: Text('Tout')),
          ButtonSegment(value: 'movie', label: Text('Films')),
          ButtonSegment(value: 'series', label: Text('Séries')),
        ],
        selected: {type},
        showSelectedIcon: false,
        onSelectionChanged: (v) => onChanged(type: v.first),
      ),
      MenuAnchor(
        menuChildren: [
          MenuItemButton(
            onPressed: () => onChanged(genre: ''),
            child: const Text('Tous les genres'),
          ),
          for (final g in swipeGenres.entries)
            MenuItemButton(
              onPressed: () => onChanged(genre: g.key),
              child: Text(g.value),
            ),
        ],
        builder: (context, menu, _) => FilterChip(
          selected: genre.isNotEmpty,
          label: Text(genre.isEmpty ? 'Genre' : swipeGenres[genre] ?? genre),
          avatar: const Icon(Icons.theaters_outlined, size: 18),
          onSelected: (_) => menu.isOpen ? menu.close() : menu.open(),
        ),
      ),
      FilterChip(
        selected: maxMinutes > 0,
        label: const Text('Moins de 2 h'),
        avatar: const Icon(Icons.timer_outlined, size: 18),
        onSelected: (on) => onChanged(maxMinutes: on ? 120 : 0),
      ),
      if (matches != null)
        ActionChip(
          avatar: const Icon(Icons.favorite, size: 18, color: AppColors.danger),
          label: Text(matches == 0 ? 'Vos matchs' : 'Vos matchs ($matches)'),
          onPressed: onMatches,
        ),
      ActionChip(
        avatar: const Icon(Icons.thumb_up_alt_outlined, size: 18),
        label: const Text('Mes likes'),
        onPressed: onLikes,
      ),
    ],
  );
}

class _Buttons extends StatelessWidget {
  const _Buttons({required this.enabled, required this.canUndo, required this.onChoice, required this.onUndo});
  final bool enabled;
  final bool canUndo;
  final ValueChanged<SwipeChoice> onChoice;
  final VoidCallback onUndo;

  Widget _round({
    required IconData icon,
    required String tip,
    required Color color,
    required VoidCallback? onPressed,
    double size = 56,
  }) => Tooltip(
    message: tip,
    child: Semantics(
      button: true,
      label: tip,
      child: SizedBox.square(
        dimension: size,
        child: OutlinedButton(
          style: OutlinedButton.styleFrom(
            shape: const CircleBorder(),
            padding: EdgeInsets.zero,
            minimumSize: Size.square(size),
            foregroundColor: color,
            side: BorderSide(color: onPressed == null ? AppColors.surfaceHigh : color.withValues(alpha: 0.6), width: 2),
          ),
          onPressed: onPressed,
          child: Icon(icon, size: size * 0.45),
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => Row(
    mainAxisAlignment: MainAxisAlignment.center,
    children: [
      _round(
        icon: Icons.undo,
        tip: 'Annuler le dernier vote (Ctrl+Z)',
        color: AppColors.textDim,
        size: 44,
        onPressed: canUndo ? onUndo : null,
      ),
      const SizedBox(width: Space.md),
      _round(
        icon: Icons.close,
        tip: 'Non (←)',
        color: AppColors.danger,
        onPressed: enabled ? () => onChoice(SwipeChoice.no) : null,
      ),
      const SizedBox(width: Space.md),
      _round(
        icon: Icons.favorite,
        tip: 'Coup de cœur (↑)',
        color: const Color(0xFFFF6FAE),
        size: 64,
        onPressed: enabled ? () => onChoice(SwipeChoice.love) : null,
      ),
      const SizedBox(width: Space.md),
      _round(
        icon: Icons.check,
        tip: 'Oui (→)',
        color: AppColors.green,
        onPressed: enabled ? () => onChoice(SwipeChoice.yes) : null,
      ),
      const SizedBox(width: Space.md),
      _round(
        icon: Icons.visibility_outlined,
        tip: 'Déjà vu (↓)',
        color: AppColors.textDim,
        size: 44,
        onPressed: enabled ? () => onChoice(SwipeChoice.seen) : null,
      ),
    ],
  );
}

/// Pile de 3 cartes : celle du dessus suit le doigt, pivote, puis part.
class _CardStack extends StatefulWidget {
  const _CardStack({super.key, required this.cards, required this.onVote, required this.onTap});
  final List<Map<String, dynamic>> cards;
  final ValueChanged<SwipeChoice> onVote;
  final ValueChanged<Map<String, dynamic>> onTap;

  @override
  State<_CardStack> createState() => _CardStackState();
}

class _CardStackState extends State<_CardStack> with SingleTickerProviderStateMixin {
  late final _anim = AnimationController(vsync: this, duration: const Duration(milliseconds: 260));
  Offset _drag = Offset.zero;
  Animation<Offset>? _flight;
  Size _size = Size.zero;
  bool _leaving = false;

  Offset get _offset => _flight?.value ?? _drag;

  @override
  void initState() {
    super.initState();
    _anim.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _anim.dispose();
    super.dispose();
  }

  Duration get _duration =>
      MediaQuery.of(context).disableAnimations ? Duration.zero : const Duration(milliseconds: 260);

  /// Fait partir la carte du dessus (bouton, clavier ou fin de glissé).
  Future<void> swipe(SwipeChoice choice) async {
    if (_leaving || widget.cards.isEmpty) return;
    _leaving = true;
    final w = _size.width, h = _size.height;
    final from = _offset;
    final to = switch (choice) {
      SwipeChoice.yes => Offset(w * 1.6, from.dy + 40),
      SwipeChoice.no => Offset(-w * 1.6, from.dy + 40),
      SwipeChoice.love => Offset(from.dx, -h * 1.4),
      SwipeChoice.seen => Offset(from.dx, h * 1.4),
    };
    _anim.duration = _duration;
    _flight = Tween(begin: from, end: to).animate(CurvedAnimation(parent: _anim, curve: Curves.easeIn));
    await _anim.forward(from: 0);
    _flight = null;
    _drag = Offset.zero;
    _leaving = false;
    widget.onVote(choice);
  }

  Future<void> _springBack() async {
    _anim.duration = _duration;
    _flight = Tween(begin: _drag, end: Offset.zero).animate(CurvedAnimation(parent: _anim, curve: Curves.easeOutBack));
    await _anim.forward(from: 0);
    _flight = null;
    _drag = Offset.zero;
  }

  void _onEnd(DragEndDetails d) {
    final dx = _drag.dx, dy = _drag.dy;
    final v = d.velocity.pixelsPerSecond;
    if (dx > _size.width * 0.3 || v.dx > 900) return unawaited(swipe(SwipeChoice.yes));
    if (dx < -_size.width * 0.3 || v.dx < -900) return unawaited(swipe(SwipeChoice.no));
    if (dy < -_size.height * 0.22 || v.dy < -900) return unawaited(swipe(SwipeChoice.love));
    unawaited(_springBack());
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, c) {
      // Carte au format affiche (2:3), la plus grande possible.
      final h = math.min(c.maxHeight, c.maxWidth * 1.5);
      _size = Size(h / 1.5, h);
      final visible = widget.cards.take(3).toList();
      final o = _offset;
      final progress = (o.dx.abs() / (_size.width * 0.3)).clamp(0.0, 1.0);
      return Center(
        child: SizedBox.fromSize(
          size: _size,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              for (var i = visible.length - 1; i >= 0; i--)
                if (i == 0)
                  Transform.translate(
                    offset: o,
                    child: Transform.rotate(
                      angle: o.dx / _size.width * 0.35,
                      child: GestureDetector(
                        onTap: () => widget.onTap(visible[0]),
                        onPanUpdate: _leaving ? null : (d) => setState(() => _drag += d.delta),
                        onPanEnd: _leaving ? null : _onEnd,
                        child: _SwipeCard(
                          key: ValueKey(visible[0]['id']),
                          card: visible[0],
                          yes: o.dx > 0 ? progress : 0,
                          no: o.dx < 0 ? progress : 0,
                          love: o.dy < 0 && o.dy.abs() > o.dx.abs()
                              ? (o.dy.abs() / (_size.height * 0.22)).clamp(0.0, 1.0)
                              : 0,
                        ),
                      ),
                    ),
                  )
                else
                  // Cartes suivantes : un peu plus petites, elles avancent quand on glisse.
                  Transform.translate(
                    offset: Offset(0, (i - progress * 0.9) * 14),
                    child: Transform.scale(
                      scale: 1 - (i - progress * 0.9) * 0.05,
                      child: ExcludeSemantics(
                        child: _SwipeCard(key: ValueKey(visible[i]['id']), card: visible[i]),
                      ),
                    ),
                  ),
            ],
          ),
        ),
      );
    },
  );
}

class _Poster extends StatelessWidget {
  const _Poster({required this.url});
  final String? url;

  @override
  Widget build(BuildContext context) => url == null
      ? Container(
          color: AppColors.surfaceHigh,
          child: const Icon(Icons.movie_outlined, color: AppColors.textDim),
        )
      : Image.network(
          url!,
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) => Container(
            color: AppColors.surfaceHigh,
            child: const Icon(Icons.movie_outlined, color: AppColors.textDim),
          ),
        );
}

class _SwipeCard extends StatelessWidget {
  const _SwipeCard({super.key, required this.card, this.yes = 0, this.no = 0, this.love = 0});
  final Map<String, dynamic> card;
  final double yes;
  final double no;
  final double love;

  Widget _stamp(String text, Color color, double opacity, Alignment align, double angle) => Align(
    alignment: align,
    child: Padding(
      padding: const EdgeInsets.all(Space.xl),
      child: Opacity(
        opacity: opacity,
        child: Transform.rotate(
          angle: angle,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            decoration: BoxDecoration(
              border: Border.all(color: color, width: 4),
              borderRadius: BorderRadius.circular(8),
              color: Colors.black.withValues(alpha: 0.25),
            ),
            child: Text(
              text,
              style: TextStyle(color: color, fontSize: 34, fontWeight: FontWeight.w900, letterSpacing: 2),
            ),
          ),
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final facts = cardFacts(card);
    final reason = card['reason'] as String?;
    return Semantics(
      label: '${card['name']}. $facts. ${reason ?? ''}',
      hint: 'Appuie pour voir qui joue dedans',
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(18),
          boxShadow: const [BoxShadow(color: Color(0x99000000), blurRadius: 24, offset: Offset(0, 10))],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(18),
          child: Stack(
            fit: StackFit.expand,
            children: [
              _Poster(url: card['poster'] as String?),
              const DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    stops: [0.45, 1],
                    colors: [Color(0x00000000), Color(0xF2000000)],
                  ),
                ),
              ),
              Positioned(
                left: Space.lg,
                right: Space.lg,
                bottom: Space.lg,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      '${card['name']}',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w900, height: 1.1),
                    ),
                    if (facts.isNotEmpty) ...[
                      const SizedBox(height: Space.xs),
                      Text(facts, style: const TextStyle(fontSize: 14, color: Color(0xFFE0E0E0))),
                    ],
                    if (reason != null) ...[
                      const SizedBox(height: Space.sm),
                      Row(
                        children: [
                          const Icon(Icons.auto_awesome, size: 14, color: AppColors.amber),
                          const SizedBox(width: Space.xs),
                          Expanded(
                            child: Text(
                              reason,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 13, color: AppColors.amber),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
              if (yes > 0) _stamp('OUI', AppColors.green, yes, Alignment.topLeft, -0.3),
              if (no > 0) _stamp('NON', AppColors.danger, no, Alignment.topRight, 0.3),
              if (love > 0) _stamp('COUP DE CŒUR', const Color(0xFFFF6FAE), love, Alignment.center, -0.15),
            ],
          ),
        ),
      ),
    );
  }
}

/// « C'est un match 💞 » : regarder maintenant, ou garder pour plus tard.
class MatchDialog extends StatelessWidget {
  const MatchDialog({super.key, required this.room, required this.match});
  final RoomController room;
  final Map<dynamic, dynamic> match;

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('C\'est un match 💞', textAlign: TextAlign.center),
    content: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 360),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: SizedBox(width: 180, height: 270, child: _Poster(url: match['poster'] as String?)),
          ),
          const SizedBox(height: Space.md),
          Text(
            '${match['name']}',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: Space.xs),
          Text(
            'Vous avez dit oui tous les deux.',
            textAlign: TextAlign.center,
            style: const TextStyle(color: AppColors.textDim),
          ),
        ],
      ),
    ),
    actionsAlignment: MainAxisAlignment.center,
    actions: [
      TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Plus tard')),
      FilledButton.icon(
        icon: const Icon(Icons.play_arrow),
        label: const Text('Regarder maintenant'),
        onPressed: () {
          Navigator.of(context).pop();
          Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => DetailPage(room: room, item: cardItem(match), autoPlay: true),
            ),
          );
        },
      ),
    ],
  );
}

/// Assombrit doucement le bas du fond teinté (le texte reste lisible).
class _Shade extends StatelessWidget {
  const _Shade({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      const IgnorePointer(
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(0x00000000), Color(0x40000000), Color(0x80000000)],
            ),
          ),
        ),
      ),
      child,
    ],
  );
}
