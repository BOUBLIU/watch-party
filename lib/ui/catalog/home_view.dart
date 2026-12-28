import 'package:material_ui/material_ui.dart';

import '../../models.dart';
import '../../room_controller.dart';
import '../../services/library.dart';
import '../common/components.dart';
import '../swipe/swipe_page.dart' show cardItem;
import '../common/theme.dart';
import '../common/widgets.dart';

typedef OpenItem = void Function(MetaItem item, {bool autoPlay});

/// Accueil : une affiche à la une, puis « Reprendre », « Ma liste »,
/// les tendances et quelques genres.
class HomeView extends StatefulWidget {
  const HomeView({super.key, required this.room, required this.onOpen});

  final RoomController room;
  final OpenItem onOpen;

  @override
  State<HomeView> createState() => _HomeViewState();
}

class _HomeViewState extends State<HomeView> {
  late final addons = widget.room.addons;
  late final Future<List<MetaItem>> _movies = addons.catalog('movie');
  late final Future<List<MetaItem>> _series = addons.catalog('series');
  late final Future<List<MetaItem>> _topRated = addons.catalog('movie', id: 'imdbRating');
  late final Future<MetaItem?> _hero = _pickHero();

  static const _genres = [
    ('movie', 'Action', 'Films d\'action'),
    ('movie', 'Comedy', 'Comédies'),
    ('series', 'Crime', 'Séries policières'),
    ('movie', 'Animation', 'Animation'),
    ('movie', 'Sci-Fi', 'Science-fiction'),
    ('movie', 'Horror', 'Frissons'),
    ('movie', 'Romance', 'Romance'),
  ];
  late final _genreFutures = [for (final g in _genres) addons.catalog(g.$1, genre: g.$2)];

  Future<MetaItem?> _pickHero() async {
    final list = await _movies;
    if (list.isEmpty) return null;
    // On prend un des premiers au hasard (change à chaque lancement), avec sa fiche complète.
    final pick = list[DateTime.now().minute % (list.length < 5 ? list.length : 5)];
    return await addons.meta(pick.type, pick.id).catchError((_) => pick) ?? pick;
  }

  @override
  Widget build(BuildContext context) {
    final library = widget.room.library;
    return ListView(
      padding: const EdgeInsets.only(bottom: Space.xxxl),
      children: [
        FutureBuilder<MetaItem?>(
          future: _hero,
          builder: (context, snap) => _Hero(item: snap.data, library: library, onOpen: widget.onOpen),
        ),
        ListenableBuilder(
          listenable: library,
          builder: (context, _) => Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _ContinueRow(library: library, onOpen: widget.onOpen),
              _MatchesRow(room: widget.room, onOpen: widget.onOpen),
              if (library.myList.isNotEmpty)
                MediaRow(
                  title: 'Ma liste',
                  height: posterWidth(context) * 1.5 + 28,
                  itemCount: library.myList.length,
                  itemBuilder: (_, i) {
                    final m = library.myList[i];
                    return PosterCard(
                      title: m.name,
                      poster: m.poster,
                      width: posterWidth(context),
                      onTap: () => widget.onOpen(m),
                    );
                  },
                ),
            ],
          ),
        ),
        CatalogRow(title: 'Films tendances', future: _movies, onOpen: widget.onOpen),
        CatalogRow(title: 'Séries tendances', future: _series, onOpen: widget.onOpen),
        CatalogRow(title: 'Les mieux notés', future: _topRated, onOpen: widget.onOpen),
        for (var i = 0; i < _genres.length; i++)
          CatalogRow(title: _genres[i].$3, future: _genreFutures[i], onOpen: widget.onOpen),
      ],
    );
  }
}

class _Hero extends StatelessWidget {
  const _Hero({required this.item, required this.library, required this.onOpen});

  final MetaItem? item;
  final Library library;
  final OpenItem onOpen;

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final wide = size.width >= 900;
    final height = wide ? (size.width * 0.5).clamp(420.0, 680.0) : 520.0;
    final item = this.item;
    final pad = edgePadding(context);
    return SizedBox(
      height: height,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (item != null)
            NetImage(wide ? (item.background ?? item.poster) : (item.poster ?? item.background), width: size.width),
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.bottomCenter,
                end: Alignment.topCenter,
                colors: [
                  AppColors.background,
                  Color(0xB3191F3A),
                  Color(0x40191F3A),
                  Color(0x00191F3A),
                  Color(0x00191F3A),
                ],
              ),
            ),
          ),
          if (wide)
            const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [Color(0xCC141933), Color(0x66141933), Color(0x00141933), Color(0x00141933)],
                ),
              ),
            ),
          if (item != null)
            Positioned(
              left: pad,
              right: pad,
              bottom: 24,
              child: Column(
                crossAxisAlignment: wide ? CrossAxisAlignment.start : CrossAxisAlignment.center,
                children: [
                  ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: wide ? 520 : 320, maxHeight: wide ? 160 : 110),
                    child: item.logo != null
                        ? NetImage(item.logo, fit: BoxFit.contain, placeholder: _title(item, wide))
                        : _title(item, wide),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    [if (item.releaseInfo != null) item.releaseInfo!, ...item.genres.take(3)].join('  •  '),
                    style: const TextStyle(color: Color(0xE6FFFFFF), fontWeight: FontWeight.w500),
                  ),
                  if (wide && item.description != null) ...[
                    const SizedBox(height: 12),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 560),
                      child: Text(
                        item.description!,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 16, height: 1.5),
                      ),
                    ),
                  ],
                  const SizedBox(height: 18),
                  Wrap(
                    spacing: 12,
                    runSpacing: 8,
                    alignment: WrapAlignment.center,
                    children: [
                      PlayButton(label: 'Lecture', onPressed: () => onOpen(item, autoPlay: true)),
                      GreyButton(label: 'Plus d\'infos', icon: Icons.info_outline, onPressed: () => onOpen(item)),
                    ],
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _title(MetaItem item, bool wide) => Text(
    item.name,
    maxLines: 2,
    textAlign: wide ? TextAlign.start : TextAlign.center,
    style: TextStyle(fontSize: wide ? 52 : 36, fontWeight: FontWeight.w900, height: 1),
  );
}

/// « Reprendre » : vignettes larges avec la barre de progression.
class _ContinueRow extends StatelessWidget {
  const _ContinueRow({required this.library, required this.onOpen});

  final Library library;
  final OpenItem onOpen;

  @override
  Widget build(BuildContext context) {
    final entries = library.continueWatching;
    if (entries.isEmpty) return const SizedBox.shrink();
    final w = MediaQuery.sizeOf(context).width >= 900 ? 300.0 : 220.0;
    final text = Theme.of(context).textTheme;
    return MediaRow(
      title: 'Reprendre',
      height: w * 9 / 16 + 84,
      itemCount: entries.length,
      itemBuilder: (context, i) {
        final e = entries[i];
        final item = MetaItem(id: e.metaId, type: e.type, name: e.name, poster: e.poster, background: e.background);
        final remaining = Duration(seconds: (e.duration - e.position).round());
        final subtitle = e.finished
            ? 'Épisode suivant'
            : [if (e.episodeLabel != null) e.episodeLabel!, 'Reste ${formatRemaining(remaining)}'].join(' · ');
        return SizedBox(
          width: w,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Pressable(
                radius: 6,
                semanticLabel: 'Reprendre ${e.name}, $subtitle',
                onTap: () => onOpen(item, autoPlay: true),
                onLongPress: () => _menu(context, e, item),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: SizedBox(
                    width: w,
                    height: w * 9 / 16,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        NetImage(e.background ?? e.poster, width: w),
                        const ColoredBox(color: Color(0x33000000)),
                        Center(
                          child: Container(
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: Colors.black45,
                              border: Border.all(color: Colors.white, width: 2),
                            ),
                            padding: const EdgeInsets.all(6),
                            child: const Icon(Icons.play_arrow, size: 30),
                          ),
                        ),
                        Positioned(left: 0, right: 0, bottom: 0, child: ProgressStrip(e.finished ? 1 : e.fraction)),
                      ],
                    ),
                  ),
                ),
              ),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.only(top: Space.sm),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(e.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: text.titleSmall),
                          Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: text.bodySmall),
                        ],
                      ),
                    ),
                  ),
                  // Options visibles (avant : appui long ou clic droit seulement).
                  IconButton(
                    tooltip: 'Options pour ${e.name}',
                    icon: const Icon(Icons.more_vert, color: AppColors.textDim),
                    onPressed: () => _menu(context, e, item),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }

  void _menu(BuildContext context, WatchEntry e, MetaItem item) {
    showModalBottomSheet<void>(
      context: context,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(title: Text(e.name, style: Theme.of(context).textTheme.titleMedium)),
            ListTile(
              leading: const Icon(Icons.info_outline),
              title: const Text('Plus d\'infos'),
              onTap: () {
                Navigator.pop(context);
                onOpen(item);
              },
            ),
            ListTile(
              leading: const Icon(Icons.close),
              title: const Text('Retirer de « Reprendre »'),
              onTap: () {
                Navigator.pop(context);
                final removed = library.remove(e.metaId);
                if (removed != null) {
                  notify('« ${e.name} » retiré de « Reprendre ».', undo: () => library.restore(removed));
                }
              },
            ),
          ],
        ),
      ),
    );
  }
}

/// Titres matchés dans le swipe, pas encore regardés ensemble.
class _MatchesRow extends StatelessWidget {
  const _MatchesRow({required this.room, required this.onOpen});
  final RoomController room;
  final OpenItem onOpen;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<Map<String, dynamic>?>(
    valueListenable: room.gameView,
    builder: (context, view, _) {
      final swipe = view?['swipe'];
      final matches = swipe is Map
          ? ((swipe['matches'] as List?) ?? const []).cast<Map<dynamic, dynamic>>()
          : const <Map<dynamic, dynamic>>[];
      if (matches.isEmpty) return const SizedBox.shrink();
      return MediaRow(
        title: 'Vos matchs 💞',
        height: posterWidth(context) * 1.5 + 28,
        itemCount: matches.length,
        itemBuilder: (_, i) {
          final m = matches[i];
          return PosterCard(
            title: '${m['name']}',
            poster: m['poster'] as String?,
            width: posterWidth(context),
            onTap: () => onOpen(cardItem(m)),
          );
        },
      );
    },
  );
}
