import 'package:material_ui/material_ui.dart';

import '../models.dart';
import '../room_controller.dart';
import 'detail_page.dart';

class CatalogTab extends StatefulWidget {
  const CatalogTab({super.key, required this.room});

  final RoomController room;

  @override
  State<CatalogTab> createState() => _CatalogTabState();
}

class _CatalogTabState extends State<CatalogTab> {
  String _type = 'movie';
  String _query = '';
  final _search = TextEditingController();
  late Future<List<MetaItem>> _items = _load();

  Future<List<MetaItem>> _load() => widget.room.addons.catalog(_type, search: _query.isEmpty ? null : _query);

  void _reload() => setState(() => _items = _load());

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _search,
                  decoration: InputDecoration(
                    prefixIcon: const Icon(Icons.search),
                    hintText: 'Rechercher un film ou une série',
                    isDense: true,
                    suffixIcon: _query.isEmpty
                        ? null
                        : IconButton(
                            icon: const Icon(Icons.clear),
                            onPressed: () {
                              _search.clear();
                              _query = '';
                              _reload();
                            },
                          ),
                  ),
                  textInputAction: TextInputAction.search,
                  onSubmitted: (v) {
                    _query = v.trim();
                    _reload();
                  },
                ),
              ),
              const SizedBox(width: 12),
              SegmentedButton<String>(
                segments: const [
                  ButtonSegment(value: 'movie', label: Text('Films'), icon: Icon(Icons.movie)),
                  ButtonSegment(value: 'series', label: Text('Séries'), icon: Icon(Icons.tv)),
                ],
                selected: {_type},
                showSelectedIcon: false,
                onSelectionChanged: (s) {
                  _type = s.first;
                  _reload();
                },
              ),
            ],
          ),
        ),
        Expanded(
          child: FutureBuilder<List<MetaItem>>(
            future: _items,
            builder: (context, snap) {
              if (snap.connectionState != ConnectionState.done) {
                return const Center(child: CircularProgressIndicator());
              }
              if (snap.hasError) {
                return Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text('Catalogue indisponible : ${snap.error}'),
                      TextButton(onPressed: _reload, child: const Text('Réessayer')),
                    ],
                  ),
                );
              }
              final items = snap.data!;
              if (items.isEmpty) return const Center(child: Text('Aucun résultat'));
              return GridView.builder(
                padding: const EdgeInsets.all(16),
                gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                  maxCrossAxisExtent: 170,
                  childAspectRatio: 0.56,
                  crossAxisSpacing: 12,
                  mainAxisSpacing: 12,
                ),
                itemCount: items.length,
                itemBuilder: (context, i) => _PosterCard(
                  item: items[i],
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => DetailPage(room: widget.room, item: items[i]),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

class _PosterCard extends StatelessWidget {
  const _PosterCard({required this.item, required this.onTap});

  final MetaItem item;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: Container(
                color: theme.colorScheme.surfaceContainerHighest,
                width: double.infinity,
                child: item.poster == null
                    ? const Icon(Icons.movie, size: 48)
                    : Image.network(
                        item.poster!,
                        fit: BoxFit.cover,
                        errorBuilder: (_, _, _) => const Icon(Icons.broken_image),
                      ),
              ),
            ),
          ),
          const SizedBox(height: 6),
          Text(item.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodyMedium),
          if (item.releaseInfo != null)
            Text(
              item.releaseInfo!,
              style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
        ],
      ),
    );
  }
}
