import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../main.dart';
import '../../game/pact_invites.dart';
import '../../game/views.dart';
import '../../models.dart';
import '../../room/youtube_room.dart';
import '../../room_controller.dart';
import '../../services/diag.dart';
import '../../services/tailscale.dart';
import '../catalog/browse_view.dart';
import '../common/components.dart' show ChoupiflixLogo, afterNextFrame;
import '../catalog/detail_page.dart';
import '../game/together_page.dart';
import '../catalog/home_view.dart';
import '../game/pact_ui.dart' show PactAnswer, showPactInvite;
import '../player/player_page.dart';
import '../room/room_page.dart';
import '../settings/settings_page.dart';
import '../swipe/swipe_page.dart';
import '../common/theme.dart';
import '../youtube/youtube_tab.dart';

/// Écran principal : Accueil, Films, Séries, Ma liste, Recherche.
class Shell extends StatefulWidget {
  Shell({super.key, required this.room, this.youtube, bool? youtubeSupported})
    : youtubeSupported = youtubeSupported ?? (Platform.isWindows || Platform.isAndroid);

  final RoomController room;

  /// YouTube à deux.
  final YoutubeRoom? youtube;

  /// L'onglet YouTube existe sur Windows et Android (s'il est allumé dans les réglages).
  final bool youtubeSupported;

  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> {
  int _tab = 0;
  StreamSubscription<MediaInfo>? _sub;
  StreamSubscription<Map<String, dynamic>>? _gameSub;

  /// Notification : bandeau en bas de l'écran. (La fin d'épisode n'ouvre plus
  /// rien toute seule : on note avec le bouton « Noter » du lecteur.)
  void _onGameEvent(Map<String, dynamic> e) {
    switch (e['kind']) {
      case 'notice':
        // Proposition de pacte : « Répondre » rouvre la fenêtre Accepter / Refuser.
        final pact = e['pact'];
        messengerKey.currentState?.showSnackBar(
          SnackBar(
            content: Text(e['text'] as String? ?? ''),
            duration: Duration(seconds: pact is String ? 12 : 6),
            action: pact is String ? SnackBarAction(label: 'Répondre', onPressed: () => _answerPact(pact)) : null,
          ),
        );
      case 'swipeMatch':
        final m = e['match'];
        if (m is Map) _showMatch(m);
    }
  }

  /// Matchs déjà annoncés pendant cette session.
  final _shownMatches = <String>{};

  /// « C'est un match 💞 », en direct chez vous deux.
  void _showMatch(Map<dynamic, dynamic> match) {
    final id = '${match['id']}';
    if (!_shownMatches.add(id)) return;
    unawaited(widget.room.game('swipeSeen').catchError((_) => null));
    afterNextFrame(() {
      final ctx = navigatorKey.currentContext;
      if (ctx != null) {
        unawaited(
          showDialog<void>(
            context: ctx,
            builder: (_) => MatchDialog(room: widget.room, match: match),
          ),
        );
      }
    });
  }

  /// À l'ouverture : les matchs arrivés pendant que l'app était fermée.
  void _announceNewMatches(Map<String, dynamic> view) {
    final swipe = view['swipe'];
    if (swipe is! Map) return;
    final fresh = [
      for (final m in ((swipe['matches'] as List?) ?? const []).cast<Map<dynamic, dynamic>>())
        if (m['new'] == true && !_shownMatches.contains('${m['id']}')) m,
    ];
    if (fresh.isEmpty) return;
    if (fresh.length == 1) return _showMatch(fresh.single);
    _shownMatches.addAll(fresh.map((m) => '${m['id']}'));
    unawaited(widget.room.game('swipeSeen').catchError((_) => null));
    messengerKey.currentState?.showSnackBar(
      SnackBar(
        content: Text('${fresh.length} nouveaux matchs 💞'),
        duration: const Duration(seconds: 8),
        action: SnackBarAction(label: 'Voir', onPressed: () => setState(() => _tab = 0)),
      ),
    );
  }

  static const _tabs = [
    (Icons.home_outlined, Icons.home, 'Accueil'),
    (Icons.movie_outlined, Icons.movie, 'Films'),
    (Icons.tv_outlined, Icons.tv, 'Séries'),
    (Icons.bookmark_border, Icons.bookmark, 'Ma liste'),
    (Icons.search, Icons.search, 'Recherche'),
    (Icons.favorite_border, Icons.favorite, 'Nous'),
    (Icons.style_outlined, Icons.style, 'Swipe'),
    (Icons.smart_display_outlined, Icons.smart_display, 'YouTube'),
  ];
  static const _youtubeTab = 7;

  /// Onglets du haut (PC) et du bas (téléphone, où « Ma liste » est sur l'accueil).
  List<int> get _wideTabs => [0, 1, 2, 3, 6, 5, if (_youtube) _youtubeTab];
  List<int> get _phoneTabs => [0, 1, 2, 6, 5, 4, if (_youtube) _youtubeTab];

  bool get _youtube => _youtubeAvailable && widget.room.settings.youtubeTab.value;

  /// Sous Android, les cookies de YouTube sont les mêmes pour toute l'app : le
  /// mode test, qui ne touche jamais aux vraies données, s'en passe.
  bool get _youtubeAvailable =>
      widget.youtubeSupported && !(widget.room.testMode && defaultTargetPlatform == TargetPlatform.android);

  /// Onglet YouTube allumé ou éteint dans les réglages : éteint, il se ferme aussitôt.
  void _onYoutubeSetting() => setState(() {
    if (!_youtube && _tab == _youtubeTab) _tab = 0;
  });

  /// Une vidéo YouTube vient d'être lancée dans le salon : l'onglet s'ouvre, à
  /// la place du lecteur de films s'il est ouvert. Éteint, on propose de l'allumer.
  void _openYoutube() {
    if (_youtube) {
      if (_playerOpen.value) navigatorKey.currentState?.popUntil((route) => route.isFirst);
      setState(() => _tab = _youtubeTab);
      return;
    }
    widget.youtube?.unavailable();
    messengerKey.currentState?.showSnackBar(
      SnackBar(
        duration: const Duration(seconds: 12),
        content: Text(
          _youtubeAvailable
              ? 'Une vidéo YouTube est lancée dans le salon. Allume l\'onglet YouTube pour la regarder ensemble.'
              : widget.youtubeSupported
              ? 'YouTube n\'est pas disponible en mode test sur cet appareil.'
              : 'Une vidéo YouTube est lancée dans le salon. YouTube à deux ne marche que sur un PC Windows.',
        ),
        action: !_youtubeAvailable
            ? null
            : SnackBarAction(
                label: 'Allumer',
                onPressed: () {
                  widget.room.settings.youtubeTab.value = true;
                  if (mounted) _openYoutube();
                },
              ),
      ),
    );
  }

  late bool _testMode;

  @override
  void initState() {
    super.initState();
    _testMode = widget.room.testMode;
    // Quand quelqu'un lance un film dans le salon, le lecteur s'ouvre tout seul.
    _sub = widget.room.mediaLoaded.listen(
      (media) => media.youtubeId == null ? openPlayer(widget.room) : _openYoutube(),
    );
    _gameSub = widget.room.gameEvents.listen(_onGameEvent);
    widget.room.addListener(_onRoom);
    widget.room.settings.youtubeTab.addListener(_onYoutubeSetting);
    widget.room.storeWarning.addListener(_onStoreWarning);
    widget.room.gameView.addListener(_onGameView);
    // Salon ouvert / rejoint automatiquement : aucune manipulation.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      // Tailscale d'abord (sans attendre) : l'invité·e réessaie de toute façon
      // de se connecter tant que le PC de l'hôte n'est pas joignable.
      if (widget.room.settings.autoTailscale) Tailscale.ensureRunning();
      widget.room.autoConnect();
      if (Diag.crashedLastTime) {
        Diag.crashedLastTime = false;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            duration: const Duration(seconds: 12),
            content: const Text(
              'L\'app s\'est fermée pendant la lecture. Pour aider à corriger : '
              'Réglages → Diagnostic → Copier le journal, et envoie-le.',
            ),
            action: SnackBarAction(
              label: 'Réglages',
              onPressed: () => navigatorKey.currentState?.push(
                MaterialPageRoute<void>(builder: (_) => SettingsPage(room: widget.room)),
              ),
            ),
          ),
        );
      }
    });
  }

  @override
  void dispose() {
    _sub?.cancel();
    _gameSub?.cancel();
    widget.room.removeListener(_onRoom);
    widget.room.settings.youtubeTab.removeListener(_onYoutubeSetting);
    widget.room.storeWarning.removeListener(_onStoreWarning);
    widget.room.gameView.removeListener(_onGameView);
    super.dispose();
  }

  bool _askingIdentity = false;

  /// Propositions de pacte de l'autre : chacune s'ouvre une fois toute seule.
  final _pacts = PactInvites();

  void _onGameView() {
    final view = widget.room.gameView.value;
    if (view != null) _announceNewMatches(view);
    final p = _pacts.next(view);
    if (p != null) _showPact(p);
  }

  /// Depuis le bandeau « … te propose un pacte » : rouvre la fenêtre.
  void _answerPact(String metaId) {
    final p = PactInvites.pendingFor(widget.room.gameView.value, metaId);
    if (p != null && !_pacts.showing) _showPact(p);
  }

  void _showPact(Map<String, dynamic> p) {
    _pacts.opened(p);
    final series = p['seriesName'] ?? '?';
    afterNextFrame(() async {
      final ctx = navigatorKey.currentContext;
      if (ctx == null || !mounted) {
        Diag.log('Jeu : fenêtre du pacte sur $series pas ouverte (écran pas prêt), nouvel essai');
        _pacts.failed();
        return;
      }
      Diag.log('Jeu : proposition de pacte sur $series, fenêtre ouverte');
      final view = widget.room.gameView.value;
      final answer = await showPactInvite(
        ctx,
        pact: p,
        from: (view == null ? null : GameView(view).nameOf(p['proposedBy'] as String?)) ?? 'L\'autre',
        answer: (accept) => widget.room.game(accept ? 'pactAccept' : 'pactEnd', {'metaId': p['metaId']}),
      );
      Diag.log(
        'Jeu : pacte sur $series : ${switch (answer) {
          PactAnswer.accept => 'accepté',
          PactAnswer.refuse => 'refusé',
          PactAnswer.later || null => 'plus tard',
        }}',
      );
      _pacts.closed(p);
      if (mounted) _onGameView(); // une autre proposition en attente ?
    });
  }

  /// Le fichier du jeu était abîmé au démarrage : on le dit clairement.
  void _onStoreWarning() {
    final text = widget.room.storeWarning.value;
    if (text == null) return;
    afterNextFrame(() {
      final ctx = navigatorKey.currentContext;
      if (ctx == null) return;
      showDialog<void>(
        context: ctx,
        builder: (dialog) => AlertDialog(
          icon: const Icon(Icons.warning_amber_rounded, color: Colors.amber),
          title: const Text('Historique du jeu'),
          content: Text('$text\n\nLes sauvegardes sont dans Réglages → Sauvegardes du jeu.'),
          actions: [FilledButton(onPressed: () => Navigator.pop(dialog), child: const Text('Compris'))],
        ),
      );
    });
  }

  void _onRoom() {
    // L'onglet YouTube change de dossier avec le mode test.
    if (_testMode != widget.room.testMode) {
      _testMode = widget.room.testMode;
      _onYoutubeSetting();
    }
    final choices = widget.room.identityChoices;
    if (choices != null && !_askingIdentity) {
      _askingIdentity = true;
      afterNextFrame(() => _askIdentity(choices));
    }
  }

  /// Un 3ᵉ appareil (tablette…) rejoint : il appartient à l'un de vous deux.
  Future<void> _askIdentity(List<({String id, String name})> choices) async {
    final ctx = navigatorKey.currentContext;
    if (ctx == null) {
      _askingIdentity = false;
      return;
    }
    final id = await showDialog<String>(
      context: ctx,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: const Text('Qui utilise cet appareil ?'),
        content: const Text(
          'Vous êtes déjà deux dans le jeu. Cet appareil va partager les points, '
          'les notes et les paris de la personne choisie.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Juste regarder')),
          for (final p in choices) FilledButton(onPressed: () => Navigator.pop(ctx, p.id), child: Text(p.name)),
        ],
      ),
    );
    _askingIdentity = false;
    if (id == null) {
      widget.room.skipIdentity();
    } else {
      await widget.room.chooseIdentity(id);
    }
  }

  void _open(MetaItem item, {bool autoPlay = false}) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => DetailPage(room: widget.room, item: item, autoPlay: autoPlay),
      ),
    );
  }

  Widget _page() => switch (_tab) {
    0 => HomeView(room: widget.room, onOpen: _open),
    1 => BrowseView(key: const ValueKey('movie'), room: widget.room, type: 'movie', onOpen: _open),
    2 => BrowseView(key: const ValueKey('series'), room: widget.room, type: 'series', onOpen: _open),
    3 => MyListView(room: widget.room, onOpen: _open),
    5 => TogetherPage(room: widget.room, embedded: true),
    6 => SwipePage(room: widget.room),
    _youtubeTab => YoutubeTab(
      key: ValueKey('youtube-$_testMode'),
      filmOpen: playerOpen,
      testMode: _testMode,
      youtube: widget.youtube,
      onExit: () => setState(() => _tab = 0),
    ),
    _ => SearchView(room: widget.room, onOpen: _open),
  };

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 900;
    final bar = _TopBar(
      room: widget.room,
      tab: _tab,
      tabs: _wideTabs,
      compact: !wide,
      onTab: (i) => setState(() => _tab = i),
    );
    // La page YouTube commence sous la barre ; les autres passent derrière.
    final body = _tab == _youtubeTab
        ? Column(
            children: [
              bar,
              Expanded(child: _page()),
            ],
          )
        : Stack(
            children: [
              Positioned.fill(child: _page()),
              Positioned(top: 0, left: 0, right: 0, child: bar),
            ],
          );
    if (wide) return Scaffold(body: body);
    return Scaffold(
      body: body,
      bottomNavigationBar: NavigationBar(
        selectedIndex: _phoneTabs.contains(_tab) ? _phoneTabs.indexOf(_tab) : 0,
        onDestinationSelected: (i) => setState(() => _tab = _phoneTabs[i]),
        destinations: [
          for (final t in _phoneTabs.map((i) => _tabs[i]))
            NavigationDestination(
              icon: Icon(t.$1, color: AppColors.textDim),
              selectedIcon: Icon(t.$2, color: Colors.white),
              label: t.$3,
            ),
        ],
      ),
    );
  }
}

class _TopBar extends StatelessWidget {
  const _TopBar({required this.room, required this.tab, required this.tabs, required this.onTab, this.compact = false});

  final RoomController room;
  final int tab;

  /// Onglets montrés sur grand écran.
  final List<int> tabs;
  final ValueChanged<int> onTab;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final pad = compact ? 12.0 : 48.0;
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xE6000000), Color(0x00000000)],
        ),
      ),
      padding: EdgeInsets.fromLTRB(pad, MediaQuery.paddingOf(context).top + 10, pad, 24),
      child: Row(
        children: [
          Semantics(
            header: true,
            label: 'Choupiflix',
            child: ExcludeSemantics(
              child: ChoupiflixLogo(height: compact ? 30 : 38, wordmark: !compact),
            ),
          ),
          if (!compact) ...[
            const SizedBox(width: 36),
            // Fenêtre trop étroite pour tous les onglets : ils défilent, et les
            // boutons de droite restent visibles.
            Expanded(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (final i in tabs)
                      Semantics(
                        selected: tab == i,
                        child: TextButton(
                          onPressed: () => onTab(i),
                          style: TextButton.styleFrom(
                            foregroundColor: tab == i ? Colors.white : AppColors.textDim,
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                          ),
                          // Onglet actif : gras ET souligné (pas seulement plus clair).
                          child: AnimatedContainer(
                            duration: Motion.fast,
                            padding: const EdgeInsets.symmetric(vertical: 4),
                            decoration: BoxDecoration(
                              border: Border(
                                bottom: BorderSide(
                                  color: tab == i ? AppColors.accentText : Colors.transparent,
                                  width: 2,
                                ),
                              ),
                            ),
                            child: Text(
                              _ShellState._tabs[i].$3,
                              style: TextStyle(fontWeight: tab == i ? FontWeight.w700 : FontWeight.w500, fontSize: 15),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ] else
            const Spacer(),
          if (!compact)
            IconButton(
              tooltip: 'Rechercher',
              onPressed: () => onTab(4),
              icon: Icon(Icons.search, color: tab == 4 ? Colors.white : AppColors.textDim),
            ),
          PointsChip(room: room),
          NoticesButton(room: room),
          RoomPill(room: room),
          IconButton(
            tooltip: 'Réglages',
            icon: const Icon(Icons.settings_outlined),
            onPressed: () =>
                Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => SettingsPage(room: room))),
          ),
        ],
      ),
    );
  }
}

/// Pastille « Regarder ensemble » : état du salon en un coup d'œil.
class RoomPill extends StatelessWidget {
  const RoomPill({super.key, required this.room});

  final RoomController room;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: room,
      builder: (context, _) {
        final others = room.members.where((m) => m.name != room.myName).map((m) => m.name).toList();
        // Chaque état a sa propre icône en plus de sa couleur.
        final (IconData icon, Color dot, String label) = switch (room.status) {
          RoomStatus.connected when room.testMode => (Icons.science_outlined, AppColors.amber, 'Mode test'),
          RoomStatus.connected when others.isNotEmpty => (Icons.people, AppColors.green, 'Avec ${others.join(', ')}'),
          RoomStatus.connected => (
            Icons.check_circle_outline,
            AppColors.green,
            room.isHost ? 'Salon ouvert' : 'Connecté',
          ),
          RoomStatus.searching => (Icons.sync, AppColors.warning, 'Recherche de l\'hôte…'),
          RoomStatus.connecting => (Icons.sync, AppColors.warning, 'Connexion…'),
          _ when room.badCode => (Icons.link_off, AppColors.danger, 'Nouvelle invitation requise'),
          _ when room.error != null => (Icons.error_outline, AppColors.danger, 'Connexion impossible'),
          _ => (Icons.group_add_outlined, Colors.white, 'Regarder ensemble'),
        };
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: OutlinedButton.icon(
            style: OutlinedButton.styleFrom(
              foregroundColor: Colors.white,
              side: const BorderSide(color: AppColors.outline),
              shape: const StadiumBorder(),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            ),
            onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => RoomPage(room: room))),
            icon: Icon(icon, size: 18, color: dot),
            label: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width < 500 ? 110 : 220),
              child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
          ),
        );
      },
    );
  }
}

final _playerOpen = ValueNotifier(false);

/// Vrai tant que l'écran du lecteur est ouvert : seul·e ou en salon, tout film
/// passe par [openPlayer].
ValueListenable<bool> get playerOpen => _playerOpen;

/// Ouvre l'écran du lecteur (une seule fois à la fois).
void openPlayer(RoomController room) {
  if (_playerOpen.value) return;
  final nav = navigatorKey.currentState;
  if (nav == null) return;
  _playerOpen.value = true;
  nav
      .push(MaterialPageRoute<void>(builder: (_) => PlayerPage(room: room)))
      .whenComplete(() => _playerOpen.value = false);
}
