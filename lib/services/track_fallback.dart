/// Choix d'une piste de secours quand le lecteur intégré ne sait pas décoder
/// celle qui est choisie (son TrueHD, sous-titres en image PGS…).
library;

/// Ce qu'on sait d'une piste (audio ou sous-titres).
class TrackInfo {
  const TrackInfo({required this.id, this.codec, this.language, this.title});
  final String id;
  final String? codec;
  final String? language;
  final String? title;
}

/// Sous-titres en image (Blu-ray, DVD) : le lecteur ne les affiche pas.
bool isImageSubtitle(String? codec) {
  final c = (codec ?? '').toLowerCase();
  return c.contains('pgs') || c.contains('dvd_sub') || c.contains('dvdsub') || c.contains('dvb_sub');
}

const _french = {'fr', 'fre', 'fra', 'french', 'vff', 'vfq', 'vf'};

bool _sameLanguage(TrackInfo a, TrackInfo b) =>
    a.language != null && b.language != null && a.language!.toLowerCase() == b.language!.toLowerCase();

bool _isFrench(TrackInfo t) =>
    _french.contains((t.language ?? '').toLowerCase()) ||
    RegExp(r'\b(french|français|vff|vf)\b', caseSensitive: false).hasMatch(t.title ?? '');

TrackInfo? _best(List<TrackInfo> candidates, TrackInfo? current) {
  if (candidates.isEmpty) return null;
  if (current != null) {
    final same = candidates.where((t) => _sameLanguage(t, current)).firstOrNull;
    if (same != null) return same;
  }
  return candidates.where(_isFrench).firstOrNull ?? candidates.first;
}

bool _real(TrackInfo t) => t.id != 'auto' && t.id != 'no';

/// Autre piste audio lisible, de préférence dans la même langue, sinon en
/// français. `null` : aucune autre piste.
TrackInfo? replacementAudio(List<TrackInfo> all, TrackInfo? current, Set<String> badCodecs) {
  final ok = [
    for (final t in all)
      if (_real(t) && t.id != current?.id && !badCodecs.contains((t.codec ?? '').toLowerCase())) t,
  ];
  return _best(ok, current);
}

/// Autres sous-titres en texte, de préférence dans la même langue.
/// `null` : aucun, il faut les désactiver.
TrackInfo? replacementSubtitle(List<TrackInfo> all, TrackInfo? current) {
  final ok = [
    for (final t in all)
      if (_real(t) && t.id != current?.id && !isImageSubtitle(t.codec)) t,
  ];
  if (ok.isEmpty) return null;
  if (current != null) {
    final same = ok.where((t) => _sameLanguage(t, current)).firstOrNull;
    if (same != null) return same;
  }
  // Pas la même langue : mieux vaut pas de sous-titres que des sous-titres
  // dans une langue qu'on n'a pas choisie… sauf s'ils sont en français.
  return ok.where(_isFrench).firstOrNull;
}
