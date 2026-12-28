import '../models.dart';

/// Qualité préférée pour le choix automatique de la source.
enum QualityPref {
  hd('1080p (recommandé)'),
  uhd('4K si disponible'),
  saver('720p (connexion lente)');

  const QualityPref(this.label);
  final String label;
}

/// Choisit tout seul la meilleure source, pour qu'un clic sur « Lecture » suffise.
///
/// Critères, par ordre d'importance : déjà en cache chez TorBox (démarre
/// instantanément), pas de version « caméra », la langue (français / MULTI),
/// puis la qualité demandée.
class SourcePicker {
  static final _cam = RegExp(r'\b(cam|camrip|hdcam|ts|telesync|hdts|tc|screener|scr)\b');
  static final _french = RegExp(r'\b(french|truefrench|vff|vfq|vfi|vf2|vf|fr)\b|🇫🇷');
  static final _multi = RegExp(r'\bmulti\b');
  static final _vostfr = RegExp(r'\bvostfr\b');

  /// Qualité détectée (2160, 1080, 720, 480) ou 0 si inconnue.
  static int quality(StreamSource s) {
    final t = '${s.name} ${s.description}'.toLowerCase();
    if (t.contains('2160') || RegExp(r'\b4k\b|\buhd\b').hasMatch(t)) return 2160;
    if (t.contains('1080')) return 1080;
    if (t.contains('720')) return 720;
    if (t.contains('480') || t.contains('sd ')) return 480;
    return 0;
  }

  /// Source en cache chez le débrideur (« [TB+] », « ⚡ », « cached »…).
  static bool cached(StreamSource s) {
    final t = '${s.name} ${s.description}'.toLowerCase();
    if (t.contains('download') || t.contains('⏳')) return false;
    return t.contains('+]') || t.contains('⚡') || t.contains('cached') || t.contains('instant');
  }

  static final _group = RegExp(r'-([A-Za-z0-9]{2,20})(?:\.(?:mkv|mp4|avi|m4v|ts))?\s*$');
  static final _stats = RegExp('[👤💾⚙🌐]');
  static final _size = RegExp(r'💾\s*([\d.,]+)\s*([KMGT])B', caseSensitive: false);
  static final _seeds = RegExp(r'👤\s*(\d+)');

  /// Lignes « nom de fichier » de la description (sans la ligne de stats).
  static List<String> _names(StreamSource s) => [
    for (final l in s.description.split('\n'))
      if (l.trim().isNotEmpty && !_stats.hasMatch(l)) l.trim(),
  ];

  /// Nom de la version (le fichier, ou le dossier du pack s'il n'y a que lui).
  static String release(StreamSource s) {
    final names = _names(s);
    if (names.isEmpty) return s.name.replaceAll('\n', ' ');
    return names.last;
  }

  /// Équipe qui a publié la version (« SADPANDA » dans « …x264-SADPANDA.mkv ») :
  /// la même pour tous les épisodes d'un pack, sert à garder la même version
  /// d'un épisode à l'autre.
  static String? releaseGroup(StreamSource s) {
    for (final n in _names(s).reversed) {
      final m = _group.firstMatch(n);
      if (m != null) return m.group(1)!.toUpperCase();
    }
    return null;
  }

  /// Équipe de publication d'après le lien de lecture (le nom du fichier est
  /// à la fin : « …/Pride.And.Prejudice.E03.1080p.BluRay.x264-SADPANDA.mkv »).
  static String? groupFromUrl(String url) {
    try {
      final segments = Uri.parse(url).pathSegments.where((s) => s.isNotEmpty);
      if (segments.isEmpty) return null;
      final name = segments.last; // déjà décodé par pathSegments
      if (!RegExp(r'\.(mkv|mp4|avi|m4v|ts)$', caseSensitive: false).hasMatch(name)) return null;
      return _group.firstMatch(name)?.group(1)?.toUpperCase();
    } catch (_) {
      return null;
    }
  }

  /// Taille du fichier, en français (« 1,2 Go »), ou null.
  static String? size(StreamSource s) {
    final m = _size.firstMatch(s.description);
    if (m == null) return null;
    final unit = const {'K': 'Ko', 'M': 'Mo', 'G': 'Go', 'T': 'To'}[m.group(2)!.toUpperCase()];
    return '${m.group(1)!.replaceAll('.', ',')} $unit';
  }

  /// Nombre de sources (« seeders ») annoncé, ou null.
  static int? seeders(StreamSource s) => int.tryParse(_seeds.firstMatch(s.description)?.group(1) ?? '');

  /// Langue repérée dans le nom : VF, MULTI, VOSTFR, ou null.
  static String? language(StreamSource s) {
    final t = '${s.name} ${s.description}'.toLowerCase();
    if (_french.hasMatch(t)) return 'VF';
    if (_multi.hasMatch(t)) return 'MULTI';
    if (_vostfr.hasMatch(t)) return 'VOSTFR';
    return null;
  }

  /// Format souvent illisible sur PC (AV1, TrueHD / Atmos).
  static bool risky(StreamSource s) {
    final t = '${s.name} ${s.description}'.toLowerCase();
    return RegExp(r'\bav1\b').hasMatch(t) || t.contains('truehd') || t.contains('atmos');
  }

  static int score(StreamSource s, {QualityPref pref = QualityPref.hd, bool frenchFirst = true, String? preferGroup}) {
    final t = '${s.name} ${s.description}'.toLowerCase();
    var score = 0;
    // Version choisie à la main pour un autre épisode de la série : on la garde.
    if (preferGroup != null && releaseGroup(s) == preferGroup.toUpperCase()) score += 70;
    if (cached(s)) score += 100;
    if (t.contains('download')) score -= 60;
    if (_cam.hasMatch(t)) score -= 300;
    // Formats que beaucoup de PC lisent mal : AV1 (pas de décodage matériel sur
    // les cartes un peu anciennes) et audio TrueHD / Atmos (film sans son).
    if (RegExp(r'\bav1\b').hasMatch(t)) score -= 40;
    if (t.contains('truehd') || t.contains('atmos')) score -= 40;
    if (frenchFirst) {
      if (_french.hasMatch(t)) {
        score += 45;
      } else if (_multi.hasMatch(t)) {
        score += 40;
      } else if (_vostfr.hasMatch(t)) {
        score += 10;
      }
    }
    final q = quality(s);
    score += switch (pref) {
      QualityPref.hd => const {1080: 50, 720: 30, 2160: 20, 480: 5}[q] ?? 10,
      QualityPref.uhd => const {2160: 50, 1080: 40, 720: 20, 480: 5}[q] ?? 10,
      QualityPref.saver => const {720: 50, 1080: 35, 480: 30, 2160: 0}[q] ?? 10,
    };
    return score;
  }

  /// Sources lisibles triées de la meilleure à la moins bonne. À score égal,
  /// l'ordre des addons (déjà trié par pertinence) est conservé.
  static List<StreamSource> rank(
    List<StreamSource> sources, {
    QualityPref pref = QualityPref.hd,
    bool frenchFirst = true,
    String? preferGroup,
  }) {
    final playable = sources.where((s) => s.playable).toList();
    final scores = {
      for (final s in playable) s: score(s, pref: pref, frenchFirst: frenchFirst, preferGroup: preferGroup),
    };
    final indexed = playable.asMap().entries.toList()
      ..sort((a, b) {
        final c = scores[b.value]!.compareTo(scores[a.value]!);
        return c != 0 ? c : a.key.compareTo(b.key);
      });
    return [for (final e in indexed) e.value];
  }

  /// Petit résumé lisible d'une source : « 1080p · FR · ⚡ ».
  static String badge(StreamSource s) {
    final q = quality(s);
    return [if (q == 2160) '4K' else if (q > 0) '${q}p', ?language(s), if (cached(s)) '⚡ instantané'].join(' · ');
  }
}
