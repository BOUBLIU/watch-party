import 'package:material_ui/material_ui.dart';

import '../models.dart';
import '../room_controller.dart';
import '../services/addons.dart';
import 'home_page.dart';

class DetailPage extends StatefulWidget {
  const DetailPage({super.key, required this.room, required this.item});

  final RoomController room;
  final MetaItem item;

  @override
  State<DetailPage> createState() => _DetailPageState();
}

class _DetailPageState extends State<DetailPage> {
  late final Future<MetaItem?> _meta = widget.room.addons
      .meta(widget.item.type, widget.item.id)
      .catchError((_) => widget.item);
  int? _season;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(widget.item.name)),
      body: FutureBuilder<MetaItem?>(
        future: _meta,
        builder: (context, snap) {
          if (snap.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          final meta = snap.data ?? widget.item;
          final isSeries = meta.type == 'series';
          final seasons = {for (final v in meta.videos) v.season}.toList()..sort();
          final realSeasons = seasons.where((s) => s > 0).toList();
          _season ??= realSeasons.isNotEmpty ? realSeasons.first : (seasons.isNotEmpty ? seasons.first : null);
          final episodes = meta.videos.where((v) => v.season == _season).toList()
            ..sort((a, b) => a.episode.compareTo(b.episode));

          return ListView(
            padding: const EdgeInsets.all(20),
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (meta.poster != null)
                    ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: Image.network(
                        meta.poster!,
                        width: 140,
                        fit: BoxFit.cover,
                        errorBuilder: (_, _, _) => const SizedBox(width: 140),
                      ),
                    ),
                  const SizedBox(width: 20),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(meta.name, style: theme.textTheme.headlineSmall),
                        const SizedBox(height: 6),
                        Text(
                          [
                            if (meta.releaseInfo != null) meta.releaseInfo!,
                            if (meta.imdbRating != null) '★ ${meta.imdbRating}',
                            ...meta.genres.take(3),
                          ].join(' · '),
                        ),
                        const SizedBox(height: 12),
                        if (meta.description != null) Text(meta.description!),
                        const SizedBox(height: 16),
                        if (!isSeries)
                          FilledButton.icon(
                            onPressed: () => _pickSource(meta, meta.id, meta.name),
                            icon: const Icon(Icons.play_arrow),
                            label: Text(widget.room.inRoom ? 'Lancer pour le salon' : 'Choisir une source'),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
              if (isSeries) ...[
                const SizedBox(height: 24),
                if (seasons.isNotEmpty)
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final s in seasons)
                        ChoiceChip(
                          label: Text(s == 0 ? 'Bonus' : 'Saison $s'),
                          selected: s == _season,
                          onSelected: (_) => setState(() => _season = s),
                        ),
                    ],
                  ),
                const SizedBox(height: 8),
                for (final ep in episodes)
                  ListTile(
                    leading: ep.thumbnail == null
                        ? CircleAvatar(child: Text('${ep.episode}'))
                        : ClipRRect(
                            borderRadius: BorderRadius.circular(6),
                            child: Image.network(
                              ep.thumbnail!,
                              width: 96,
                              fit: BoxFit.cover,
                              errorBuilder: (_, _, _) => CircleAvatar(child: Text('${ep.episode}')),
                            ),
                          ),
                    title: Text('${ep.episode}. ${ep.title ?? 'Épisode ${ep.episode}'}'),
                    subtitle: ep.overview == null
                        ? null
                        : Text(ep.overview!, maxLines: 2, overflow: TextOverflow.ellipsis),
                    onTap: () => _pickSource(
                      meta,
                      ep.id,
                      '${meta.name} — S${ep.season.toString().padLeft(2, '0')}E${ep.episode.toString().padLeft(2, '0')}',
                    ),
                  ),
              ],
            ],
          );
        },
      ),
    );
  }

  void _pickSource(MetaItem meta, String videoId, String title) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => SourcesPage(room: widget.room, meta: meta, videoId: videoId, title: title),
      ),
    );
  }
}

class SourcesPage extends StatefulWidget {
  const SourcesPage({super.key, required this.room, required this.meta, required this.videoId, required this.title});

  final RoomController room;
  final MetaItem meta;
  final String videoId;
  final String title;

  @override
  State<SourcesPage> createState() => _SourcesPageState();
}

class _SourcesPageState extends State<SourcesPage> {
  late final Future<StreamResults> _results = widget.room.addons.streams(
    widget.room.settings.addons,
    widget.meta.type,
    widget.videoId,
  );
  String _filter = '';

  Future<void> _launch(StreamSource s) async {
    final room = widget.room;
    final media = MediaInfo(
      title: widget.title,
      url: s.url!,
      poster: widget.meta.poster,
      metaType: widget.meta.type,
      metaId: widget.meta.id,
      videoId: widget.videoId,
      httpHeaders: s.httpHeaders,
    );
    final solo = !room.inRoom;
    await room.launch(media);
    if (!mounted) return;
    Navigator.of(context).popUntil((r) => r.isFirst);
    // En salon, le lecteur s'ouvre tout seul quand le serveur confirme.
    if (solo) openPlayer(room);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(widget.title)),
      body: widget.room.settings.addons.isEmpty
          ? const Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text('Ajoute d\'abord ton addon TorBox dans l\'onglet Réglages.', textAlign: TextAlign.center),
              ),
            )
          : FutureBuilder<StreamResults>(
              future: _results,
              builder: (context, snap) {
                if (snap.connectionState != ConnectionState.done) {
                  return const Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [CircularProgressIndicator(), SizedBox(height: 12), Text('Recherche des sources…')],
                    ),
                  );
                }
                final res = snap.data!;
                final f = _filter.toLowerCase();
                final list = res.streams
                    .where((s) => f.isEmpty || '${s.name} ${s.description}'.toLowerCase().contains(f))
                    .toList();
                return Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                      child: TextField(
                        decoration: const InputDecoration(
                          prefixIcon: Icon(Icons.filter_list),
                          hintText: 'Filtrer (1080p, 4K, FRENCH, MULTI…)',
                          isDense: true,
                        ),
                        onChanged: (v) => setState(() => _filter = v),
                      ),
                    ),
                    for (final e in res.errors)
                      ListTile(
                        dense: true,
                        leading: Icon(Icons.warning_amber, color: theme.colorScheme.error),
                        title: Text('Addon en erreur — $e'),
                      ),
                    if (list.isEmpty) const Expanded(child: Center(child: Text('Aucune source trouvée.'))),
                    if (list.isNotEmpty)
                      Expanded(
                        child: ListView.separated(
                          itemCount: list.length,
                          separatorBuilder: (_, _) => const Divider(height: 1),
                          itemBuilder: (context, i) {
                            final s = list[i];
                            return ListTile(
                              enabled: s.playable,
                              leading: Icon(s.playable ? Icons.play_circle_outline : Icons.block),
                              title: Text(s.name.replaceAll('\n', ' ')),
                              subtitle: Text(
                                s.playable
                                    ? s.description
                                    : '${s.description}\nTorrent brut : non lisible directement. Utilise l\'addon TorBox.',
                                maxLines: 4,
                                overflow: TextOverflow.ellipsis,
                              ),
                              isThreeLine: true,
                              onTap: s.playable ? () => _launch(s) : null,
                            );
                          },
                        ),
                      ),
                  ],
                );
              },
            ),
    );
  }
}
