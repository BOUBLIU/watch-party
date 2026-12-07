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

  static int score(StreamSource s, {QualityPref pref = QualityPref.hd, bool frenchFirst = true}) {
    final t = '${s.name} ${s.description}'.toLowerCase();
    var score = 0;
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
  }) {
    final playable = sources.where((s) => s.playable).toList();
    final scores = {for (final s in playable) s: score(s, pref: pref, frenchFirst: frenchFirst)};
    final indexed = playable.asMap().entries.toList()
      ..sort((a, b) {
        final c = scores[b.value]!.compareTo(scores[a.value]!);
        return c != 0 ? c : a.key.compareTo(b.key);
      });
    return [for (final e in indexed) e.value];
  }

  /// Petit résumé lisible d'une source : « 1080p · FR · ⚡ ».
  static String badge(StreamSource s) {
    final t = '${s.name} ${s.description}'.toLowerCase();
    final q = quality(s);
    return [
      if (q == 2160) '4K' else if (q > 0) '${q}p',
      if (_french.hasMatch(t)) 'VF' else if (_multi.hasMatch(t)) 'MULTI' else if (_vostfr.hasMatch(t)) 'VOSTFR',
      if (cached(s)) '⚡ instantané',
    ].join(' · ');
  }
}
