final _id = RegExp(r'^[A-Za-z0-9_-]{11}$');

/// Identifiant de la vidéo dans un lien YouTube collé (ou l'identifiant seul), sinon `null`.
String? idVideo(String texte) {
  final t = texte.trim();
  if (_id.hasMatch(t)) return t;
  final uri = Uri.tryParse(t.contains('://') ? t : 'https://$t');
  if (uri == null) return null;
  final morceaux = uri.pathSegments;
  final trouve = switch (uri.host.toLowerCase()) {
    'youtu.be' => morceaux.firstOrNull,
    'youtube.com' || 'www.youtube.com' || 'm.youtube.com' || 'music.youtube.com' => switch (morceaux) {
      ['watch', ...] => uri.queryParameters['v'],
      ['shorts' || 'live' || 'embed', final id, ...] => id,
      _ => null,
    },
    _ => null,
  };
  return trouve != null && _id.hasMatch(trouve) ? trouve : null;
}

const siteYoutube = 'https://www.youtube.com';
const siteYoutubeMobile = 'https://m.youtube.com';

/// La page normale de la vidéo (pas le lecteur intégré).
Uri pageVideo(String id, {String site = siteYoutube}) =>
    Uri.parse(site).replace(path: '/watch', queryParameters: {'v': id});
