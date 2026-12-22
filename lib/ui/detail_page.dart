import 'package:material_ui/material_ui.dart';

import '../models.dart';
import '../room_controller.dart';
import '../services/library.dart';
import '../services/source_picker.dart';
import '../services/swipe_sources.dart';
import 'pact_ui.dart';
import 'poster_color.dart';
import 'settings_page.dart';
import 'shell.dart';
import 'source_sheet.dart';
import 'components.dart';
import 'theme.dart';
import 'widgets.dart';
import 'xray_panel.dart' show formatMinutes;

/// Fiche d'un film ou d'une série.
///
/// Un seul bouton « Lecture » / « Reprendre » : la meilleure source est choisie
/// automatiquement (en cache TorBox, en français, dans la qualité préférée).
class DetailPage extends StatefulWidget {
  const DetailPage({
    super.key,
    required this.room,
    required this.item,
    this.autoPlay = false,
    this.startVideoId,
    this.startAt,
  });

  final RoomController room;
  final MetaItem item;

  /// Lance tout de suite la lecture (bouton « Lecture » de l'accueil, « Reprendre »).
  final bool autoPlay;

  /// Retourner à un « moment préféré » : épisode et position précis.
  final String? startVideoId;
  final double? startAt;

  @override
  State<DetailPage> createState() => _DetailPageState();
}

/// Ce que lance le bouton principal.
class _Target {
  _Target({required this.videoId, required this.label, required this.startAt, this.episode});
  final String videoId;
  final String label;
  final double startAt;
  final MetaVideo? episode;
}

class _DetailPageState extends State<DetailPage> {
  RoomController get room => widget.room;
  Library get library => room.library;

  late final Future<MetaItem?> _meta = room.addons
      .meta(widget.item.type, widget.item.id)
      .catchError((_) => widget.item);
  MetaItem? _loaded;
  int? _season;

  /// videoId en cours de recherche de source (pour afficher le chargement).
  String? _busy;

  /// Couleur dominante de l'affiche : elle teinte tout le fond de la fiche.
  Color? _tint;

  void _loadTint(String? poster) {
    posterColor(poster).then((c) {
      if (mounted && c != null) setState(() => _tint = backgroundTint(c));
    });
  }

  @override
  void initState() {
    super.initState();
    _loadTint(widget.item.poster);
    _meta.then((m) {
      if (!mounted) return;
      final meta = m ?? widget.item;
      setState(() => _loaded = meta);
      if (_tint == null && meta.poster != widget.item.poster) _loadTint(meta.poster);
      if (widget.startVideoId != null) {
        final ep = meta.videos.where((v) => v.id == widget.startVideoId).firstOrNull;
        if (ep != null) setState(() => _season = ep.season);
        _play(meta, _Target(videoId: widget.startVideoId!, label: '', startAt: widget.startAt ?? 0, episode: ep));
        return;
      }
      final target = _primaryTarget(meta);
      if (target != null) {
        final ep = target.episode;
        if (ep != null) setState(() => _season = ep.season);
        if (widget.autoPlay) _play(meta, target);
      }
    });
  }

  List<MetaVideo> _episodes(MetaItem meta) =>
      meta.videos.toList()
        ..sort((a, b) => a.season != b.season ? a.season.compareTo(b.season) : a.episode.compareTo(b.episode));

  String _episodeLabel(MetaVideo v) => 'S${v.season}:É${v.episode}${v.title != null ? ' · ${v.title}' : ''}';

  /// Film : reprendre ou lire. Série : reprendre l'épisode en cours, ou
  /// passer au suivant s'il est fini, ou commencer au premier.
  _Target? _primaryTarget(MetaItem meta) {
    final entry = library.entryFor(meta.id);
    if (meta.type != 'series') {
      if (entry != null && !entry.finished) {
        return _Target(videoId: meta.id, label: 'Reprendre', startAt: entry.position);
      }
      return _Target(videoId: meta.id, label: 'Lecture', startAt: 0);
    }
    final eps = _episodes(meta).where((v) => v.season > 0).toList();
    if (eps.isEmpty) return null;
    if (entry != null) {
      final i = eps.indexWhere((v) => v.id == entry.videoId);
      if (i >= 0 && !entry.finished) {
        final v = eps[i];
        return _Target(
          videoId: v.id,
          label: 'Reprendre S${v.season}:É${v.episode}',
          startAt: entry.position,
          episode: v,
        );
      }
      if (i >= 0 && i + 1 < eps.length) {
        final v = eps[i + 1];
        return _Target(videoId: v.id, label: 'Lecture S${v.season}:É${v.episode}', startAt: 0, episode: v);
      }
    }
    final v = eps.first;
    return _Target(videoId: v.id, label: 'Lecture S${v.season}:É${v.episode}', startAt: 0, episode: v);
  }

  MediaInfo _media(MetaItem meta, StreamSource s, String videoId, MetaVideo? ep) => MediaInfo(
    title: ep == null
        ? meta.name
        : '${meta.name} — S${ep.season.toString().padLeft(2, '0')}E${ep.episode.toString().padLeft(2, '0')}',
    url: s.url!,
    poster: meta.poster,
    metaType: meta.type,
    metaId: meta.id,
    videoId: videoId,
    httpHeaders: s.httpHeaders,
    name: meta.name,
    background: ep?.thumbnail ?? meta.background,
    episodeLabel: ep == null ? null : _episodeLabel(ep),
    season: ep?.season,
    episode: ep?.episode,
    nextVideoId: ep == null ? null : _next(meta, ep)?.id,
    nextLabel: ep == null ? null : (_next(meta, ep) == null ? null : _episodeLabel(_next(meta, ep)!)),
    isFinale: ep != null && ep.season > 0 && _next(meta, ep) == null,
  );

  /// Épisode suivant (après une fin de saison : le premier de la saison suivante).
  MetaVideo? _next(MetaItem meta, MetaVideo ep) {
    final eps = _episodes(meta).where((v) => v.season > 0).toList();
    final i = eps.indexWhere((v) => v.id == ep.id);
    return i >= 0 && i + 1 < eps.length ? eps[i + 1] : null;
  }

  Future<List<StreamSource>?> _findSources(MetaItem meta, String videoId) async {
    final res = await room.findStreams(meta.type, videoId);
    if (res == null) {
      await _askForAddon();
      return null;
    }
    return SourcePicker.rank(
      res.streams,
      pref: room.settings.quality,
      frenchFirst: room.settings.frenchFirst,
      preferGroup: meta.type == 'series' ? room.settings.sourceGroup(meta.id) : null,
    );
  }

  /// Lecture en un clic : meilleure source, à la bonne position.
  /// Pacte « ensemble » : écran « Pacte actif » avant de lancer seul un
  /// épisode protégé.
  Future<bool> _pactOk(MetaItem meta, String videoId, MetaVideo? ep) async {
    if (meta.type != 'series' || ep == null) return true;
    return pactAllowsSolo(
      context,
      room,
      metaId: meta.id,
      videoId: videoId,
      episodeLabel: 'S${ep.season}:É${ep.episode}',
    );
  }

  Future<void> _play(MetaItem meta, _Target t) async {
    if (_busy != null) return;
    if (!await _pactOk(meta, t.videoId, t.episode) || !mounted) return;
    setState(() => _busy = t.videoId);
    try {
      final ranked = await _findSources(meta, t.videoId);
      if (ranked == null || !mounted) return;
      if (ranked.isEmpty) {
        _snack('Aucune source disponible pour l\'instant. Essaie plus tard ou un autre titre.');
        return;
      }
      await _launch(meta, ranked.first, t.videoId, t.episode, t.startAt);
    } catch (e) {
      _snack('Impossible de trouver une source : $e');
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  Future<void> _launch(MetaItem meta, StreamSource s, String videoId, MetaVideo? ep, double startAt) async {
    final solo = !room.inRoom;
    await room.launch(_media(meta, s, videoId, ep), startAt: startAt);
    // En salon, le lecteur s'ouvre tout seul chez tout le monde.
    if (solo) openPlayer(room);
  }

  /// Épisode à lancer depuis la liste : reprend là où on s'était arrêté.
  _Target _episodeTarget(MetaItem meta, MetaVideo ep) {
    final entry = library.entryFor(meta.id);
    final saved = library.episodeProgress(ep.id);
    final resume = entry != null && entry.videoId == ep.id && !entry.finished ? entry.position : 0.0;
    return _Target(videoId: ep.id, label: '', startAt: (saved ?? 0) < Library.finishedAt ? resume : 0, episode: ep);
  }

  /// Choix manuel de la source : pour le film, ou pour n'importe quel épisode
  /// (saison et épisode se changent dans la feuille). Pour une série, la
  /// version choisie est gardée pour les épisodes suivants.
  Future<void> _chooseSource(MetaItem meta, _Target t) {
    final series = meta.type == 'series';
    return showSourceSheet(
      context,
      title: meta.name,
      image: meta.poster,
      episodes: series ? _episodes(meta) : const [],
      videoId: t.videoId,
      preferGroup: series ? room.settings.sourceGroup(meta.id) : null,
      progress: library.episodeProgress,
      load: (id) => _findSources(meta, id),
      onPick: (id, ep, s) async {
        if (series) room.settings.setSourceGroup(meta.id, SourcePicker.releaseGroup(s));
        final target = ep == null || id == t.videoId ? t : _episodeTarget(meta, ep);
        if (await _pactOk(meta, id, ep)) await _launch(meta, s, id, ep, target.startAt);
      },
    );
  }

  Future<void> _askForAddon() => showDialog<void>(
    context: context,
    builder: (dialog) => AlertDialog(
      title: const Text('Ajoute ton addon TorBox'),
      content: const Text(
        'Pour lire des films, rejoins le salon (le PC de l\'hôte cherche les sources pour toi) '
        'ou colle une fois l\'URL de ton addon (Torrentio + TorBox) dans les réglages.',
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(dialog), child: const Text('Plus tard')),
        FilledButton(
          onPressed: () {
            Navigator.pop(dialog);
            Navigator.of(context).push(MaterialPageRoute(builder: (_) => SettingsPage(room: room)));
          },
          child: const Text('Ouvrir les réglages'),
        ),
      ],
    ),
  );

  void _snack(String text) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  @override
  Widget build(BuildContext context) {
    final meta = _loaded ?? widget.item;
    final size = MediaQuery.sizeOf(context);
    final wide = size.width >= 900;
    final pad = edgePadding(context);
    final tint = _tint ?? AppColors.background;
    // Bas de page un peu plus sombre que la teinte : le texte reste lisible.
    final deep = Color.lerp(tint, Colors.black, 0.45)!;
    final runtime = StremioTmdbSources.minutes(meta.runtime);
    final series = meta.type == 'series';
    final episodes = series && _loaded != null ? _episodesSection(meta) : null;
    // Grand écran, série : infos à gauche, épisodes à droite (tout se voit
    // sans faire défiler). Film : une seule colonne à largeur de lecture.
    final twoColumns = wide && episodes != null;
    return Scaffold(
      backgroundColor: AppColors.background,
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        leading: IconButton.filledTonal(
          tooltip: 'Retour',
          style: IconButton.styleFrom(backgroundColor: Colors.black54, foregroundColor: Colors.white),
          icon: const Icon(Icons.arrow_back),
          onPressed: () => Navigator.of(context).maybePop(),
        ),
      ),
      body: AnimatedContainer(
        duration: const Duration(milliseconds: 600),
        curve: Motion.curve,
        decoration: BoxDecoration(
          gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [tint, deep]),
        ),
        child: ListenableBuilder(
          listenable: Listenable.merge([library, room]),
          builder: (context, _) => ListView(
            padding: const EdgeInsets.only(bottom: 40),
            children: [
              _Backdrop(meta: meta, fade: tint, height: wide ? (size.width * 0.28).clamp(280.0, 420.0) : 240),
              Padding(
                padding: EdgeInsets.symmetric(horizontal: pad),
                child: twoColumns
                    ? Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            flex: 5,
                            child: Align(
                              alignment: Alignment.topLeft,
                              child: ConstrainedBox(
                                constraints: const BoxConstraints(maxWidth: readableWidth),
                                child: _info(meta, wide, runtime),
                              ),
                            ),
                          ),
                          const SizedBox(width: Space.xxl),
                          Expanded(flex: 6, child: episodes),
                        ],
                      )
                    : Align(
                        alignment: Alignment.topLeft,
                        child: ConstrainedBox(
                          constraints: BoxConstraints(maxWidth: wide ? 900 : double.infinity),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              _info(meta, wide, runtime),
                              if (episodes != null) ...[const SizedBox(height: Space.xxl), episodes],
                            ],
                          ),
                        ),
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _info(MetaItem meta, bool wide, int? runtime) {
    final target = _loaded == null ? null : _primaryTarget(meta);
    final entry = library.entryFor(meta.id);
    final showProgress = entry != null && !entry.finished && target != null && target.startAt > 0;
    final others = room.members.where((m) => m.name != room.myName).map((m) => m.name).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          meta.name,
          style: TextStyle(fontSize: wide ? 40 : 28, fontWeight: FontWeight.w900, height: 1.1),
        ),
        const SizedBox(height: 10),
        DefaultTextStyle.merge(
          style: const TextStyle(color: AppColors.textDim, fontSize: 15),
          child: Wrap(
            spacing: 14,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (meta.imdbRating != null)
                Text(
                  '★ ${meta.imdbRating}',
                  style: const TextStyle(color: AppColors.green, fontWeight: FontWeight.w700),
                ),
              if (meta.releaseInfo != null) Text(meta.releaseInfo!),
              if (runtime != null && meta.type != 'series') Text(formatMinutes(runtime)),
              if (meta.type == 'series') Text(_seriesFacts(meta, runtime)),
              if (meta.genres.isNotEmpty) Text(meta.genres.take(3).join(' • ')),
            ],
          ),
        ),
        const SizedBox(height: 20),
        if (target == null && _loaded == null)
          const SizedBox(height: 56, child: Center(child: CircularProgressIndicator()))
        else if (target != null) ...[
          SizedBox(
            width: wide ? 360 : double.infinity,
            child: PlayButton(
              label: _busy == target.videoId ? 'Recherche de la source…' : target.label,
              loading: _busy == target.videoId,
              onPressed: () => _play(meta, target),
            ),
          ),
          if (showProgress) ...[
            const SizedBox(height: 10),
            SizedBox(
              width: wide ? 360 : double.infinity,
              child: Row(
                children: [
                  Expanded(
                    child: ClipRRect(borderRadius: BorderRadius.circular(2), child: ProgressStrip(entry.fraction)),
                  ),
                  const SizedBox(width: 10),
                  Text(
                    'Reste ${formatRemaining(Duration(seconds: (entry.duration - entry.position).round()))}',
                    style: const TextStyle(color: AppColors.textDim, fontSize: 13),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 14),
          Wrap(
            spacing: 4,
            runSpacing: 4,
            children: [
              if (showProgress)
                _ActionIcon(
                  icon: Icons.replay,
                  label: 'Recommencer',
                  onTap: () =>
                      _play(meta, _Target(videoId: target.videoId, label: '', startAt: 0, episode: target.episode)),
                ),
              _ActionIcon(
                icon: library.inMyList(meta.id) ? Icons.check : Icons.add,
                label: library.inMyList(meta.id) ? 'Dans ma liste' : 'Ma liste',
                tooltip: library.inMyList(meta.id) ? 'Retirer de Ma liste' : 'Ajouter à Ma liste',
                onTap: () {
                  final added = !library.inMyList(meta.id);
                  library.toggleMyList(meta);
                  notify(
                    added ? '« ${meta.name} » ajouté à Ma liste.' : '« ${meta.name} » retiré de Ma liste.',
                    undo: () => library.toggleMyList(meta),
                  );
                },
              ),
              _ActionIcon(
                icon: Icons.tune,
                label: 'Sources',
                tooltip: 'Choisir la source à la main',
                onTap: () => _chooseSource(meta, target),
              ),
              if (meta.type == 'series')
                ValueListenableBuilder<Map<String, dynamic>?>(
                  valueListenable: room.gameView,
                  builder: (context, _, _) {
                    final pact = pactFor(room, meta.id);
                    final label = pact == null
                        ? 'Pacte'
                        : pact['status'] == 'active'
                        ? 'Pacte ${pact['mode'] == 'soft' ? 'souple' : 'strict'}'
                        : 'Pacte proposé';
                    return _ActionIcon(
                      icon: pact?['status'] == 'active' ? Icons.handshake : Icons.handshake_outlined,
                      label: label,
                      tooltip: 'Pacte « ensemble » : ne pas regarder cette série seul·e',
                      onTap: () =>
                          showPactSheet(context, room, metaId: meta.id, seriesName: meta.name, poster: meta.poster),
                    );
                  },
                ),
            ],
          ),
        ],
        if (room.inRoom && !room.testMode) ...[
          const SizedBox(height: 8),
          Row(
            children: [
              const Icon(Icons.group, size: 18, color: AppColors.green),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  others.isEmpty
                      ? 'Salon ouvert : la vidéo se lancera aussi pour ceux qui rejoignent'
                      : 'Se lancera aussi chez ${others.join(', ')}',
                  style: const TextStyle(color: AppColors.green),
                ),
              ),
            ],
          ),
        ],
        if (meta.description != null) ...[
          const SizedBox(height: Space.lg),
          // Ligne de 60 à 75 caractères : plus facile à lire.
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: readableWidth),
            child: Text(meta.description!, style: Theme.of(context).textTheme.bodyLarge),
          ),
        ],
      ],
    );
  }

  /// « Série · 3 saisons · ~45 min par épisode ».
  String _seriesFacts(MetaItem meta, int? runtime) {
    final seasons = {
      for (final v in meta.videos)
        if (v.season > 0) v.season,
    }.length;
    return [
      'Série',
      if (seasons > 0) '$seasons saison${seasons > 1 ? 's' : ''}',
      if (runtime != null) '~${formatMinutes(runtime)} par épisode',
    ].join(' · ');
  }

  Widget _episodesSection(MetaItem meta) {
    final all = _episodes(meta);
    final seasons = {for (final v in all) v.season}.toList()
      ..sort((a, b) => a == 0 ? 1 : (b == 0 ? -1 : a.compareTo(b)));
    if (seasons.isEmpty) return const SizedBox.shrink();
    final season = _season ?? seasons.firstWhere((s) => s > 0, orElse: () => seasons.first);
    final eps = all.where((v) => v.season == season).toList()..sort((a, b) => a.episode.compareTo(b.episode));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Épisodes', style: Theme.of(context).textTheme.headlineSmall),
        const SizedBox(height: Space.md),
        // Saisons en pastilles : toutes visibles, rien de caché dans un menu.
        if (seasons.length > 1) ...[
          Wrap(
            spacing: Space.sm,
            runSpacing: Space.sm,
            children: [
              for (final s in seasons)
                ChoiceChip(
                  label: Text(s == 0 ? 'Bonus' : 'Saison $s'),
                  selected: s == season,
                  showCheckmark: false,
                  selectedColor: AppColors.cream,
                  labelStyle: TextStyle(color: s == season ? AppColors.ink : Colors.white, fontWeight: FontWeight.w700),
                  backgroundColor: Colors.black.withValues(alpha: 0.25),
                  side: BorderSide.none,
                  onSelected: (_) => setState(() => _season = s),
                ),
            ],
          ),
          const SizedBox(height: Space.sm),
        ],
        Text(
          'Clique sur un épisode pour le lancer, ou sur « Sources » pour choisir la version.',
          style: const TextStyle(color: AppColors.textDim, fontSize: 13.5),
        ),
        const SizedBox(height: Space.xs),
        for (final ep in eps)
          _EpisodeTile(
            ep: ep,
            progress: library.episodeProgress(ep.id),
            loading: _busy == ep.id,
            onTap: () => _play(meta, _episodeTarget(meta, ep)),
            onSources: () => _chooseSource(meta, _episodeTarget(meta, ep)),
          ),
      ],
    );
  }
}

class _Backdrop extends StatelessWidget {
  const _Backdrop({required this.meta, required this.height, required this.fade});
  final MetaItem meta;
  final double height;

  /// Couleur dans laquelle l'image se fond (le fond de la fiche).
  final Color fade;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: height,
    child: Stack(
      fit: StackFit.expand,
      children: [
        NetImage(meta.background ?? meta.poster, width: MediaQuery.sizeOf(context).width),
        AnimatedContainer(
          duration: const Duration(milliseconds: 600),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.bottomCenter,
              end: Alignment.topCenter,
              colors: [fade, fade.withValues(alpha: 0.6), fade.withValues(alpha: 0.2), fade.withValues(alpha: 0)],
            ),
          ),
        ),
      ],
    ),
  );
}

class _ActionIcon extends StatelessWidget {
  const _ActionIcon({required this.icon, required this.label, required this.onTap, this.tooltip});
  final IconData icon;
  final String label;
  final String? tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: tooltip ?? label,
    child: Pressable(
      zoom: false,
      onTap: onTap,
      semanticLabel: tooltip ?? label,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minWidth: 96, minHeight: 64),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: Space.md, vertical: Space.sm),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              AnimatedSwitcher(
                duration: Motion.fast,
                child: Icon(icon, key: ValueKey(icon), size: 28),
              ),
              const SizedBox(height: Space.xs),
              Text(
                label,
                style: const TextStyle(fontSize: 12.5, color: AppColors.textDim, fontWeight: FontWeight.w600),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class _EpisodeTile extends StatelessWidget {
  const _EpisodeTile({
    required this.ep,
    required this.progress,
    required this.loading,
    required this.onTap,
    required this.onSources,
  });
  final MetaVideo ep;
  final double? progress;
  final bool loading;
  final VoidCallback onTap;

  /// Choisir la source de cet épisode (bouton, clic droit ou appui long).
  final VoidCallback onSources;

  @override
  Widget build(BuildContext context) {
    final compact = MediaQuery.sizeOf(context).width < 600;
    final thumbW = compact ? 130.0 : 180.0;
    final title = ep.title ?? 'Épisode ${ep.episode}';
    final watched = progress != null && progress! >= Library.finishedAt;
    return GestureDetector(
      onSecondaryTap: onSources,
      child: Pressable(
        zoom: false,
        onTap: onTap,
        onLongPress: onSources,
        semanticLabel: 'Épisode ${ep.episode}, $title${watched ? ', vu' : ''}',
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: Space.md, horizontal: Space.xs),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (!compact)
                SizedBox(
                  width: 36,
                  child: Padding(
                    padding: const EdgeInsets.only(top: 30),
                    child: Text('${ep.episode}', style: const TextStyle(fontSize: 22, color: AppColors.textDim)),
                  ),
                ),
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: SizedBox(
                  width: thumbW,
                  height: thumbW * 9 / 16,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      NetImage(ep.thumbnail, width: thumbW),
                      Center(
                        child: loading
                            ? const CircularProgressIndicator(semanticsLabel: 'Recherche de la source')
                            : Container(
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: Colors.black45,
                                  border: Border.all(color: Colors.white70),
                                ),
                                padding: const EdgeInsets.all(4),
                                child: const Icon(Icons.play_arrow),
                              ),
                      ),
                      if (progress != null) Positioned(left: 0, right: 0, bottom: 0, child: ProgressStrip(progress!)),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      compact ? '${ep.episode}. $title' : title,
                      style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
                    ),
                    if (watched) ...[
                      const SizedBox(height: Space.xs),
                      const StatusChip(icon: Icons.check, label: 'Vu', color: AppColors.green),
                    ],
                    if (ep.overview != null) ...[
                      const SizedBox(height: Space.xs),
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: readableWidth),
                        child: Text(
                          ep.overview!,
                          maxLines: compact ? 2 : 3,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: AppColors.textDim, fontSize: 13.5, height: 1.45),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: Space.sm),
              if (compact)
                IconButton(
                  tooltip: 'Choisir la source de cet épisode',
                  icon: const Icon(Icons.tune, color: AppColors.accentText),
                  onPressed: onSources,
                )
              else
                Tooltip(
                  message: 'Choisir la source de cet épisode',
                  child: TextButton.icon(
                    style: TextButton.styleFrom(foregroundColor: AppColors.accentText),
                    icon: const Icon(Icons.tune, size: 20),
                    label: const Text('Sources'),
                    onPressed: onSources,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
