import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../models.dart';
import '../../room_controller.dart';
import 'home_view.dart';
import '../common/components.dart';
import '../common/theme.dart';
import '../common/widgets.dart';

/// Grille d'affiches qui s'adapte à la largeur.
class PosterGrid extends StatelessWidget {
  const PosterGrid({super.key, required this.items, required this.onOpen, this.topPadding = 0});

  final List<MetaItem> items;
  final OpenItem onOpen;
  final double topPadding;

  @override
  Widget build(BuildContext context) {
    final w = posterWidth(context);
    final pad = edgePadding(context);
    return SliverPadding(
      padding: EdgeInsets.fromLTRB(pad, topPadding, pad, 32),
      sliver: SliverGrid(
        gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: w + 10,
          childAspectRatio: 1 / 1.5,
          crossAxisSpacing: Space.md,
          mainAxisSpacing: Space.lg,
        ),
        delegate: SliverChildBuilderDelegate(
          (context, i) => LayoutBuilder(
            builder: (context, c) => PosterCard(
              title: items[i].name,
              poster: items[i].poster,
              width: c.maxWidth,
              onTap: () => onOpen(items[i]),
            ),
          ),
          childCount: items.length,
        ),
      ),
    );
  }
}

double _topBarSpace(BuildContext context) => MediaQuery.paddingOf(context).top + 84;

/// Onglets Films / Séries : genres en pastilles, puis la grille.
class BrowseView extends StatefulWidget {
  const BrowseView({super.key, required this.room, required this.type, required this.onOpen});

  final RoomController room;
  final String type;
  final OpenItem onOpen;

  @override
  State<BrowseView> createState() => _BrowseViewState();
}

class _BrowseViewState extends State<BrowseView> {
  static const genres = [
    (null, 'Populaires'),
    ('Action', 'Action'),
    ('Comedy', 'Comédie'),
    ('Drama', 'Drame'),
    ('Thriller', 'Thriller'),
    ('Crime', 'Policier'),
    ('Sci-Fi', 'Science-fiction'),
    ('Animation', 'Animation'),
    ('Horror', 'Horreur'),
    ('Romance', 'Romance'),
    ('Family', 'Famille'),
    ('Documentary', 'Documentaire'),
  ];
  String? _genre;
  late Future<List<MetaItem>> _items = _load();

  Future<List<MetaItem>> _load() => widget.room.addons.catalog(widget.type, genre: _genre);

  @override
  Widget build(BuildContext context) {
    final pad = edgePadding(context);
    return CustomScrollView(
      slivers: [
        SliverPadding(
          padding: EdgeInsets.fromLTRB(pad, _topBarSpace(context), pad, 12),
          sliver: SliverToBoxAdapter(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Semantics(
                  header: true,
                  child: Text(
                    widget.type == 'movie' ? 'Films' : 'Séries',
                    style: Theme.of(context).textTheme.headlineMedium,
                  ),
                ),
                const SizedBox(height: Space.lg),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final g in genres)
                      ChoiceChip(
                        label: Text(g.$2),
                        selected: _genre == g.$1,
                        showCheckmark: false,
                        selectedColor: AppColors.cream,
                        labelStyle: TextStyle(color: _genre == g.$1 ? AppColors.ink : Colors.white),
                        backgroundColor: AppColors.surfaceHigh,
                        side: BorderSide.none,
                        onSelected: (_) => setState(() {
                          _genre = g.$1;
                          _items = _load();
                        }),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
        FutureBuilder<List<MetaItem>>(
          future: _items,
          builder: (context, snap) {
            if (snap.connectionState != ConnectionState.done) return const _SkeletonGrid();
            if (snap.hasError) {
              return SliverFillRemaining(
                hasScrollBody: false,
                child: ErrorState(
                  message: 'Le catalogue ne répond pas. Vérifie ta connexion internet.',
                  onRetry: () => setState(() => _items = _load()),
                ),
              );
            }
            if (snap.data!.isEmpty) {
              return const SliverFillRemaining(
                hasScrollBody: false,
                child: EmptyState(icon: Icons.movie_filter_outlined, message: 'Rien dans ce genre pour l\'instant.'),
              );
            }
            return PosterGrid(items: snap.data!, onOpen: widget.onOpen, topPadding: Space.sm);
          },
        ),
      ],
    );
  }
}

class MyListView extends StatelessWidget {
  const MyListView({super.key, required this.room, required this.onOpen});

  final RoomController room;
  final OpenItem onOpen;

  @override
  Widget build(BuildContext context) {
    final pad = edgePadding(context);
    return ListenableBuilder(
      listenable: room.library,
      builder: (context, _) {
        final items = room.library.myList;
        return CustomScrollView(
          slivers: [
            SliverPadding(
              padding: EdgeInsets.fromLTRB(pad, _topBarSpace(context), pad, 12),
              sliver: SliverToBoxAdapter(
                child: Semantics(
                  header: true,
                  child: Text('Ma liste', style: Theme.of(context).textTheme.headlineMedium),
                ),
              ),
            ),
            if (items.isEmpty)
              const SliverFillRemaining(
                hasScrollBody: false,
                child: EmptyState(
                  icon: Icons.bookmark_border,
                  title: 'Ta liste est vide',
                  message: 'Sur la fiche d\'un film ou d\'une série, appuie sur « + Ma liste » pour le garder ici.',
                ),
              )
            else
              PosterGrid(items: items, onOpen: onOpen),
          ],
        );
      },
    );
  }
}

/// Recherche dans les films et les séries en même temps.
class SearchView extends StatefulWidget {
  const SearchView({super.key, required this.room, required this.onOpen});

  final RoomController room;
  final OpenItem onOpen;

  @override
  State<SearchView> createState() => _SearchViewState();
}

class _SearchViewState extends State<SearchView> {
  final _controller = TextEditingController();
  Timer? _debounce;
  Future<List<MetaItem>>? _results;

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    super.dispose();
  }

  void _onChanged(String q) {
    _debounce?.cancel();
    // On attend que la saisie se calme (pas une requête par lettre).
    _debounce = Timer(const Duration(milliseconds: 400), () {
      final query = q.trim();
      setState(() => _results = query.length < 2 ? null : _search(query));
    });
  }

  Future<List<MetaItem>> _search(String q) async {
    final addons = widget.room.addons;
    final both = await Future.wait([
      addons.catalog('movie', search: q).catchError((_) => <MetaItem>[]),
      addons.catalog('series', search: q).catchError((_) => <MetaItem>[]),
    ]);
    // Alterne films et séries pour que les meilleurs résultats des deux remontent.
    final out = <MetaItem>[];
    for (var i = 0; i < 40; i++) {
      if (i < both[0].length) out.add(both[0][i]);
      if (i < both[1].length) out.add(both[1][i]);
    }
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final pad = edgePadding(context);
    return CustomScrollView(
      slivers: [
        SliverPadding(
          padding: EdgeInsets.fromLTRB(pad, _topBarSpace(context), pad, 12),
          sliver: SliverToBoxAdapter(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: readableWidth),
              child: TextField(
                controller: _controller,
                autofocus: true,
                onChanged: _onChanged,
                textInputAction: TextInputAction.search,
                style: const TextStyle(fontSize: 18),
                decoration: InputDecoration(
                  prefixIcon: const Icon(Icons.search),
                  hintText: 'Titres, séries, films…',
                  // Effacer la recherche d'un clic.
                  suffixIcon: ListenableBuilder(
                    listenable: _controller,
                    builder: (context, _) => _controller.text.isEmpty
                        ? const SizedBox.shrink()
                        : IconButton(
                            tooltip: 'Effacer',
                            icon: const Icon(Icons.close),
                            onPressed: () {
                              _controller.clear();
                              _onChanged('');
                            },
                          ),
                  ),
                ),
              ),
            ),
          ),
        ),
        if (_results == null)
          const SliverFillRemaining(
            hasScrollBody: false,
            child: EmptyState(
              icon: Icons.search,
              message: 'Tape au moins 2 lettres du nom d\'un film ou d\'une série.',
            ),
          )
        else
          FutureBuilder<List<MetaItem>>(
            future: _results,
            builder: (context, snap) {
              if (snap.connectionState != ConnectionState.done) return const _SkeletonGrid();
              final items = snap.data ?? const [];
              if (items.isEmpty) {
                return SliverFillRemaining(
                  hasScrollBody: false,
                  child: EmptyState(
                    icon: Icons.search_off,
                    title: 'Aucun résultat',
                    message:
                        'Rien pour « ${_controller.text.trim()} ». Vérifie l\'orthographe ou essaie le titre original.',
                  ),
                );
              }
              return PosterGrid(items: items, onOpen: widget.onOpen);
            },
          ),
      ],
    );
  }
}

/// Grille d'emplacements pendant le chargement.
class _SkeletonGrid extends StatelessWidget {
  const _SkeletonGrid();

  @override
  Widget build(BuildContext context) {
    final w = posterWidth(context);
    final pad = edgePadding(context);
    return SliverPadding(
      padding: EdgeInsets.fromLTRB(pad, Space.sm, pad, Space.xxl),
      sliver: SliverGrid(
        gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: w + 10,
          childAspectRatio: 1 / 1.5,
          crossAxisSpacing: Space.md,
          mainAxisSpacing: Space.lg,
        ),
        delegate: SliverChildBuilderDelegate((_, _) => const Skeleton(), childCount: 18),
      ),
    );
  }
}
