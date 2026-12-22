import 'package:material_ui/material_ui.dart';

import '../../models.dart';
import '../../services/library.dart';
import '../../services/source_picker.dart';
import '../common/components.dart';
import '../common/theme.dart';
import '../common/widgets.dart';

/// Feuille « Choisir la source », pour un film ou pour n'importe quel épisode
/// d'une série.
///
/// Série sur grand écran : saisons et épisodes à gauche, sources de l'épisode
/// choisi à droite. Sur téléphone : saisons et épisodes en pastilles (toutes
/// visibles, sur plusieurs lignes), puis les sources en dessous.
///
/// [load] cherche les sources d'une vidéo (déjà triées, la meilleure en premier).
/// [onPick] est appelé avec la vidéo et la source choisies, une fois la feuille fermée.
Future<void> showSourceSheet(
  BuildContext context, {
  required String title,
  String? image,
  List<MetaVideo> episodes = const [],
  required String videoId,
  required Future<List<StreamSource>?> Function(String videoId) load,
  required void Function(String videoId, MetaVideo? episode, StreamSource source) onPick,
  String? preferGroup,
  double? Function(String videoId)? progress,
}) {
  final size = MediaQuery.sizeOf(context);
  final series = episodes.isNotEmpty;
  final twoPanes = series && size.width >= 900;
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: AppColors.surface,
    constraints: BoxConstraints(maxWidth: twoPanes ? 1040 : (size.width >= 900 ? 760 : double.infinity)),
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
    builder: (sheet) {
      Widget content(ScrollController? scroll) => _SourceSheet(
        scroll: scroll,
        twoPanes: twoPanes,
        title: title,
        image: image,
        episodes: episodes,
        videoId: videoId,
        load: load,
        preferGroup: preferGroup,
        progress: progress,
        onPick: (id, ep, s) {
          Navigator.pop(sheet);
          onPick(id, ep, s);
        },
      );
      // Deux colonnes : hauteur fixe, chaque colonne défile de son côté.
      if (twoPanes) return SizedBox(height: size.height * 0.86, child: content(null));
      return DraggableScrollableSheet(
        expand: false,
        initialChildSize: size.width >= 900 ? 0.82 : 0.88,
        maxChildSize: 0.95,
        builder: (context, scroll) => content(scroll),
      );
    },
  );
}

class _SourceSheet extends StatefulWidget {
  const _SourceSheet({
    required this.scroll,
    required this.twoPanes,
    required this.title,
    required this.image,
    required this.episodes,
    required this.videoId,
    required this.load,
    required this.onPick,
    required this.preferGroup,
    required this.progress,
  });

  final ScrollController? scroll;
  final bool twoPanes;
  final String title;
  final String? image;
  final List<MetaVideo> episodes;
  final String videoId;
  final Future<List<StreamSource>?> Function(String videoId) load;
  final void Function(String videoId, MetaVideo? episode, StreamSource source) onPick;
  final String? preferGroup;
  final double? Function(String videoId)? progress;

  @override
  State<_SourceSheet> createState() => _SourceSheetState();
}

class _SourceSheetState extends State<_SourceSheet> {
  late String _videoId = widget.videoId;
  late int? _season = _episode?.season;

  /// Sources déjà cherchées : revenir sur un épisode est immédiat.
  final _cache = <String, Future<List<StreamSource>?>>{};
  final _selectedKey = GlobalKey();
  final _sourcesScroll = ScrollController();

  MetaVideo? get _episode => widget.episodes.where((e) => e.id == _videoId).firstOrNull;
  bool get _series => widget.episodes.isNotEmpty;

  Future<List<StreamSource>?> _sources(String id) => _cache.putIfAbsent(id, () => widget.load(id));

  List<int> get _seasons {
    final s = {for (final e in widget.episodes) e.season}.toList()
      ..sort((a, b) => a == 0 ? 1 : (b == 0 ? -1 : a.compareTo(b)));
    return s;
  }

  int get _currentSeason {
    final seasons = _seasons;
    return _season ?? seasons.firstWhere((s) => s > 0, orElse: () => seasons.first);
  }

  List<MetaVideo> get _seasonEpisodes =>
      widget.episodes.where((e) => e.season == _currentSeason).toList()..sort((a, b) => a.episode.compareTo(b.episode));

  bool _watched(MetaVideo e) => (widget.progress?.call(e.id) ?? 0) >= Library.finishedAt;

  @override
  void initState() {
    super.initState();
    _revealSelected();
  }

  @override
  void dispose() {
    _sourcesScroll.dispose();
    super.dispose();
  }

  /// Fait défiler la liste des épisodes jusqu'à celui choisi.
  void _revealSelected() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctx = _selectedKey.currentContext;
      if (ctx != null) Scrollable.ensureVisible(ctx, alignment: 0.4, duration: Motion.normal);
    });
  }

  void _select(String id) {
    if (id == _videoId) return;
    setState(() => _videoId = id);
    if (_sourcesScroll.hasClients) _sourcesScroll.jumpTo(0);
  }

  void _pickSeason(int s) {
    setState(() => _season = s);
    _revealSelected();
  }

  @override
  Widget build(BuildContext context) {
    final ep = _episode;
    if (widget.twoPanes) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _header(null),
          const Divider(height: 1),
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(width: 320, child: _episodeColumn()),
                const VerticalDivider(width: 1),
                Expanded(
                  child: CustomScrollView(
                    controller: _sourcesScroll,
                    slivers: [
                      SliverToBoxAdapter(child: _episodeBanner(ep)),
                      ..._sourceSlivers(ep),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      );
    }
    return CustomScrollView(
      controller: widget.scroll,
      slivers: [
        SliverToBoxAdapter(child: _header(ep)),
        if (_series) SliverToBoxAdapter(child: _episodeGrid()),
        ..._sourceSlivers(ep),
      ],
    );
  }

  /// Liste des sources de la vidéo choisie (chargement, vide, ou cartes).
  List<Widget> _sourceSlivers(MetaVideo? ep) => [
    FutureBuilder<List<StreamSource>?>(
      key: ValueKey(_videoId),
      future: _sources(_videoId),
      builder: (context, snap) {
        if (snap.connectionState != ConnectionState.done) {
          return const SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.all(Space.xxl),
              child: Column(
                children: [
                  CircularProgressIndicator(),
                  SizedBox(height: Space.md),
                  Text('Recherche des sources…', style: TextStyle(color: AppColors.textDim)),
                ],
              ),
            ),
          );
        }
        final list = snap.data ?? const <StreamSource>[];
        if (list.isEmpty) {
          return const SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.symmetric(vertical: Space.xl),
              child: EmptyState(
                icon: Icons.search_off,
                title: 'Aucune source trouvée',
                message: 'Ton addon ne propose rien pour cette vidéo pour l\'instant. Réessaie plus tard.',
              ),
            ),
          );
        }
        return SliverMainAxisGroup(
          slivers: [
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(Space.xl, Space.md, Space.xl, Space.sm),
                child: Text(
                  '${list.length} source${list.length > 1 ? 's' : ''} · la première est celle que l\'app choisirait',
                  style: const TextStyle(color: AppColors.textDim, fontSize: 13),
                ),
              ),
            ),
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(Space.lg, 0, Space.lg, Space.xl),
              sliver: SliverList.separated(
                itemCount: list.length,
                separatorBuilder: (_, _) => const SizedBox(height: Space.sm),
                itemBuilder: (context, i) => SourceCard(
                  source: list[i],
                  recommended: i == 0,
                  sameRelease:
                      widget.preferGroup != null &&
                      SourcePicker.releaseGroup(list[i]) == widget.preferGroup!.toUpperCase(),
                  onTap: () => widget.onPick(_videoId, ep, list[i]),
                ),
              ),
            ),
          ],
        );
      },
    ),
  ];

  Widget _header(MetaVideo? ep) {
    final image = ep?.thumbnail ?? widget.image;
    return Padding(
      padding: const EdgeInsets.fromLTRB(Space.xl, 0, Space.md, Space.md),
      child: Row(
        children: [
          if (image != null) ...[
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: AnimatedSwitcher(
                duration: Motion.normal,
                child: SizedBox(
                  key: ValueKey(image),
                  width: ep != null ? 112 : 48,
                  height: ep != null ? 63 : 72,
                  child: NetImage(image, width: 112),
                ),
              ),
            ),
            const SizedBox(width: Space.lg),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const _Overline('CHOISIR LA SOURCE'),
                const SizedBox(height: 2),
                Text(
                  widget.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800, height: 1.25),
                ),
                if (ep != null)
                  Text(
                    _episodeLine(ep),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: AppColors.textDim, fontSize: 14),
                  ),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Fermer',
            icon: const Icon(Icons.close),
            onPressed: () => Navigator.of(context).maybePop(),
          ),
        ],
      ),
    );
  }

  static String _episodeLine(MetaVideo ep) {
    final head = ep.season == 0 ? 'Bonus · Épisode ${ep.episode}' : 'Saison ${ep.season} · Épisode ${ep.episode}';
    final named = ep.title != null && ep.title != 'Épisode ${ep.episode}';
    return named ? '$head — ${ep.title}' : head;
  }

  /// Saisons, sous forme de pastilles (rien de caché dans un menu).
  Widget _seasonChips() {
    final seasons = _seasons;
    return Wrap(
      spacing: Space.sm,
      runSpacing: Space.sm,
      children: [
        for (final s in seasons)
          _Pill(label: s == 0 ? 'Bonus' : 'Saison $s', selected: s == _currentSeason, onTap: () => _pickSeason(s)),
      ],
    );
  }

  /// Grand écran, colonne de gauche : saisons puis tous les épisodes.
  Widget _episodeColumn() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Padding(padding: const EdgeInsets.fromLTRB(Space.lg, Space.lg, Space.lg, Space.md), child: _seasonChips()),
      Expanded(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(Space.sm, 0, Space.sm, Space.lg),
          children: [
            for (final e in _seasonEpisodes)
              _EpisodeRow(
                key: e.id == _videoId ? _selectedKey : null,
                episode: e,
                selected: e.id == _videoId,
                watched: _watched(e),
                onTap: () => _select(e.id),
              ),
          ],
        ),
      ),
    ],
  );

  /// Grand écran, en haut des sources : l'épisode choisi.
  Widget _episodeBanner(MetaVideo? ep) {
    if (ep == null) return const SizedBox(height: Space.sm);
    return Padding(
      padding: const EdgeInsets.fromLTRB(Space.xl, Space.lg, Space.xl, 0),
      child: Row(
        children: [
          if (ep.thumbnail != null) ...[
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: SizedBox(width: 128, height: 72, child: NetImage(ep.thumbnail, width: 128)),
            ),
            const SizedBox(width: Space.lg),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _Overline(ep.season == 0 ? 'BONUS · ÉPISODE ${ep.episode}' : 'S${ep.season} · ÉPISODE ${ep.episode}'),
                const SizedBox(height: 2),
                Text(
                  ep.title ?? 'Épisode ${ep.episode}',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, height: 1.3),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// Téléphone : saisons puis épisodes en pastilles, sur plusieurs lignes.
  Widget _episodeGrid() => Padding(
    padding: const EdgeInsets.fromLTRB(Space.xl, 0, Space.xl, Space.sm),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (_seasons.length > 1) ...[_seasonChips(), const SizedBox(height: Space.md)],
        Wrap(
          spacing: Space.sm,
          runSpacing: Space.sm,
          children: [
            for (final e in _seasonEpisodes)
              Tooltip(
                message: e.title ?? 'Épisode ${e.episode}',
                child: _Pill(
                  label: 'É${e.episode}',
                  selected: e.id == _videoId,
                  watched: _watched(e),
                  minWidth: 52,
                  semanticLabel: 'Épisode ${e.episode}',
                  onTap: () => _select(e.id),
                ),
              ),
          ],
        ),
      ],
    ),
  );
}

/// Petit titre en capitales au-dessus d'un titre.
class _Overline extends StatelessWidget {
  const _Overline(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Text(
    text,
    style: const TextStyle(color: AppColors.accentText, fontSize: 12, fontWeight: FontWeight.w800, letterSpacing: 1.2),
  );
}

/// Pastille (saison ou épisode) : pleine quand elle est choisie.
class _Pill extends StatelessWidget {
  const _Pill({
    required this.label,
    required this.selected,
    required this.onTap,
    this.watched = false,
    this.minWidth = 0,
    this.semanticLabel,
  });

  final String label;
  final bool selected;
  final bool watched;
  final double minWidth;
  final String? semanticLabel;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Pressable(
    zoom: false,
    radius: 20,
    onTap: onTap,
    semanticLabel: '${semanticLabel ?? label}${selected ? ', choisi' : ''}${watched ? ', vu' : ''}',
    child: AnimatedContainer(
      duration: Motion.fast,
      height: 40,
      constraints: BoxConstraints(minWidth: minWidth),
      padding: const EdgeInsets.symmetric(horizontal: Space.lg),
      decoration: BoxDecoration(
        color: selected ? AppColors.cream : AppColors.surfaceHigh,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(
            label,
            style: TextStyle(color: selected ? AppColors.ink : Colors.white, fontWeight: FontWeight.w700, fontSize: 14),
          ),
          if (watched) ...[
            const SizedBox(width: 4),
            Icon(Icons.check, size: 14, color: selected ? AppColors.ink : AppColors.green),
          ],
        ],
      ),
    ),
  );
}

/// Ligne d'épisode de la colonne de gauche : numéro, titre, « vu ».
class _EpisodeRow extends StatelessWidget {
  const _EpisodeRow({
    super.key,
    required this.episode,
    required this.selected,
    required this.watched,
    required this.onTap,
  });

  final MetaVideo episode;
  final bool selected;
  final bool watched;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final title = episode.title ?? 'Épisode ${episode.episode}';
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Pressable(
        zoom: false,
        radius: 10,
        onTap: onTap,
        semanticLabel: 'Épisode ${episode.episode}, $title${selected ? ', choisi' : ''}${watched ? ', vu' : ''}',
        child: AnimatedContainer(
          duration: Motion.fast,
          constraints: const BoxConstraints(minHeight: 52),
          padding: const EdgeInsets.symmetric(horizontal: Space.md, vertical: Space.sm),
          decoration: BoxDecoration(
            color: selected ? AppColors.accent.withValues(alpha: 0.22) : Colors.transparent,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: selected ? AppColors.accentText.withValues(alpha: 0.7) : Colors.transparent),
          ),
          child: Row(
            children: [
              SizedBox(
                width: 30,
                child: Text(
                  '${episode.episode}',
                  style: TextStyle(
                    color: selected ? AppColors.accentText : AppColors.textDim,
                    fontWeight: FontWeight.w800,
                    fontSize: 15,
                  ),
                ),
              ),
              Expanded(
                child: Text(
                  title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 14, height: 1.3, fontWeight: selected ? FontWeight.w700 : FontWeight.w500),
                ),
              ),
              if (watched) ...[
                const SizedBox(width: Space.sm),
                const Icon(Icons.check_circle, size: 18, color: AppColors.green, semanticLabel: 'Vu'),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Une source : qualité en grand, puis langue, instantané ou non, taille,
/// nom exact de la version.
class SourceCard extends StatelessWidget {
  const SourceCard({
    super.key,
    required this.source,
    required this.recommended,
    required this.onTap,
    this.sameRelease = false,
  });

  final StreamSource source;
  final bool recommended;
  final bool sameRelease;
  final VoidCallback onTap;

  static (String, Color) qualityLabel(int q) => switch (q) {
    2160 => ('4K', const Color(0xFFB388FF)),
    1080 => ('1080p', const Color(0xFF64B5F6)),
    720 => ('720p', const Color(0xFF4DD0C4)),
    480 => ('SD', AppColors.textDim),
    _ => ('?', AppColors.textDim),
  };

  @override
  Widget build(BuildContext context) {
    final s = source;
    final (q, qColor) = qualityLabel(SourcePicker.quality(s));
    final lang = SourcePicker.language(s);
    final size = SourcePicker.size(s);
    final seeds = SourcePicker.seeders(s);
    final cached = SourcePicker.cached(s);
    final details = [?size, if (seeds != null) '$seeds sources', s.addonName].join(' · ');
    return Pressable(
      zoom: false,
      radius: 12,
      onTap: onTap,
      semanticLabel: 'Lire cette source : ${SourcePicker.badge(s)}',
      child: Container(
        padding: const EdgeInsets.all(Space.md),
        decoration: BoxDecoration(
          color: recommended ? AppColors.amber.withValues(alpha: 0.07) : Colors.white.withValues(alpha: 0.04),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: recommended ? AppColors.amber.withValues(alpha: 0.55) : Colors.white.withValues(alpha: 0.08),
          ),
        ),
        child: Row(
          children: [
            Container(
              width: 64,
              height: 56,
              alignment: Alignment.center,
              decoration: BoxDecoration(color: qColor.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(10)),
              child: Text(
                q,
                style: TextStyle(color: qColor, fontWeight: FontWeight.w900, fontSize: 16),
              ),
            ),
            const SizedBox(width: Space.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      if (recommended) const StatusChip(icon: Icons.star, label: 'Recommandée', color: AppColors.amber),
                      if (sameRelease)
                        const StatusChip(icon: Icons.link, label: 'Même version', color: Color(0xFF64B5F6)),
                      if (lang != null) StatusChip(icon: Icons.translate, label: lang, color: Colors.white),
                      if (cached)
                        const StatusChip(icon: Icons.bolt, label: 'Instantanée', color: AppColors.green)
                      else
                        const StatusChip(icon: Icons.hourglass_top, label: 'À télécharger', color: AppColors.warning),
                      if (SourcePicker.risky(s))
                        const StatusChip(
                          icon: Icons.warning_amber,
                          label: 'Peut être illisible',
                          color: AppColors.warning,
                        ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    SourcePicker.release(s),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 13, height: 1.35),
                  ),
                  if (details.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(details, style: const TextStyle(color: AppColors.textDim, fontSize: 12.5)),
                  ],
                ],
              ),
            ),
            const SizedBox(width: Space.sm),
            const Icon(Icons.play_circle_fill, size: 32),
          ],
        ),
      ),
    );
  }
}
