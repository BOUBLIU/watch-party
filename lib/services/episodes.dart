import '../models.dart';
import 'source_picker.dart';

/// Épisodes d'une série, dans l'ordre (saison puis épisode).
List<MetaVideo> sortedEpisodes(MetaItem meta) =>
    meta.videos.toList()
      ..sort((a, b) => a.season != b.season ? a.season.compareTo(b.season) : a.episode.compareTo(b.episode));

/// « S1:É2 · Titre ».
String episodeLabel(MetaVideo v) => 'S${v.season}:É${v.episode}${v.title != null ? ' · ${v.title}' : ''}';

/// Épisode suivant (après une fin de saison : le premier de la saison suivante).
/// Les bonus (saison 0) sont ignorés.
MetaVideo? nextEpisode(MetaItem meta, MetaVideo ep) {
  final eps = sortedEpisodes(meta).where((v) => v.season > 0).toList();
  final i = eps.indexWhere((v) => v.id == ep.id);
  return i >= 0 && i + 1 < eps.length ? eps[i + 1] : null;
}

/// Ce qu'on envoie au lecteur (et au salon) pour lire [s].
MediaInfo mediaFor(MetaItem meta, StreamSource s, String videoId, MetaVideo? ep) {
  final next = ep == null ? null : nextEpisode(meta, ep);
  return MediaInfo(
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
    episodeLabel: ep == null ? null : episodeLabel(ep),
    season: ep?.season,
    episode: ep?.episode,
    nextVideoId: next?.id,
    nextLabel: next == null ? null : episodeLabel(next),
    isFinale: ep != null && ep.season > 0 && next == null,
  );
}

/// Source de remplacement quand [failedUrl] ne répond plus : la meilleure du
/// classement qui n'a pas encore été essayée, de la même version (équipe de
/// publication) si possible.
StreamSource? replacementSource(
  List<StreamSource> sources, {
  required String failedUrl,
  required Set<String> tried,
  QualityPref pref = QualityPref.hd,
  bool frenchFirst = true,
  String? preferGroup,
}) {
  final ranked = SourcePicker.rank(
    sources,
    pref: pref,
    frenchFirst: frenchFirst,
    preferGroup: preferGroup ?? SourcePicker.groupFromUrl(failedUrl),
  );
  for (final s in ranked) {
    if (s.url != failedUrl && !tried.contains(s.url)) return s;
  }
  return null;
}
