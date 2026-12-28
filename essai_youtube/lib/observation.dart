/// Ce que la page YouTube nous dit d'elle-même.
sealed class Observation {
  Observation(this.id);
  final String id;
}

class VideoOuverte extends Observation {
  VideoOuverte(super.id);
}

/// La vidéo (pas une pub) est chargée et peut être lue.
class VideoPrete extends Observation {
  VideoPrete(super.id);
}

class PubVue extends Observation {
  PubVue(super.id);
}

class PubFinie extends Observation {
  PubFinie(super.id);
}

/// YouTube affiche une erreur à la place de la vidéo.
class ErreurVideo extends Observation {
  ErreurVideo(super.id, this.raison);
  final String raison;
}

/// Où en est la lecture, mesuré par la page à l'heure [date] (ms).
class EtatLecture extends Observation {
  EtatLecture(
    super.id, {
    required this.position,
    required this.duree,
    required this.lecture,
    required this.charge,
    required this.vitesse,
    required this.horsVideo,
    required this.date,
  });
  final double position;

  /// 0 : pas encore connue (ou un direct).
  final double duree;
  final bool lecture;
  final bool charge;
  final double vitesse;

  /// Ce qui passe n'est pas la vidéo demandée : une pub, ou la vidéo d'avant.
  final bool horsVideo;
  final int date;

  EtatLecture aLHeure(int date) => EtatLecture(
    id,
    position: position,
    duree: duree,
    lecture: lecture,
    charge: charge,
    vitesse: vitesse,
    horsVideo: horsVideo,
    date: date,
  );

  /// `null` si une seule valeur manque ou n'est pas plausible.
  static EtatLecture? lire(Object? json) => switch (json) {
    {
      'id': final String id,
      'position': final num position,
      'duree': final num duree,
      'lecture': final bool lecture,
      'charge': final bool charge,
      'vitesse': final num vitesse,
      'horsVideo': final bool horsVideo,
      'date': final num date,
    }
        when _id.hasMatch(id) &&
            position.isFinite &&
            position >= 0 &&
            duree.isFinite &&
            duree >= 0 &&
            vitesse > 0 &&
            vitesse <= 16 &&
            date.isFinite =>
      EtatLecture(
        id,
        position: position.toDouble(),
        duree: duree.toDouble(),
        lecture: lecture,
        charge: charge,
        vitesse: vitesse.toDouble(),
        horsVideo: horsVideo,
        date: date.toInt(),
      ),
    _ => null,
  };
}

/// Nom du canal entre la page et l'app.
const canalObservation = 'essaiYoutube';

final _id = RegExp(r'^[A-Za-z0-9_-]{11}$');

/// Lit un message de la page. Le code de YouTube peut appeler l'app lui aussi :
/// tout ce qui n'est pas exactement un message prévu est ignoré (`null`).
Observation? lireObservation(List<dynamic> args) => switch (args) {
  ['etat', final Object? json] => EtatLecture.lire(json),
  [_, final String id, ...] when !_id.hasMatch(id) => null,
  ['ouverte', final String id] => VideoOuverte(id),
  ['prete', final String id] => VideoPrete(id),
  ['pub', final String id] => PubVue(id),
  ['finPub', final String id] => PubFinie(id),
  ['erreur', final String id, final String raison] => ErreurVideo(id, _uneLigne(raison)),
  _ => null,
};

/// Sur une ligne, sans le séparateur du journal, et pas trop long.
String _uneLigne(String texte) {
  final t = texte.replaceAll(RegExp(r'[\s|]+'), ' ').trim();
  return t.length > 200 ? t.substring(0, 200) : t;
}

/// Lit l'état du lecteur dans la page (`null` : pas de vidéo).
const _lireEtat = '''
() => {
  const id = location.pathname === '/watch' ? new URLSearchParams(location.search).get('v') : null;
  const lecteur = document.querySelector('#movie_player');
  const video = lecteur && lecteur.querySelector('video');
  if (!id || !video) return null;
  // Juste après un changement de vidéo, le lecteur contient encore l'ancienne.
  const chargee = lecteur.getVideoData ? (lecteur.getVideoData() || {}).video_id : id;
  const horsVideo = lecteur.classList.contains('ad-showing') || (!!chargee && chargee !== id);
  return {
    id,
    position: video.currentTime,
    duree: Number.isFinite(video.duration) ? video.duration : 0,
    lecture: !video.paused && !video.ended,
    charge: !video.ended && (video.seeking || video.readyState < 3),
    vitesse: video.playbackRate,
    horsVideo,
    date: Date.now(),
  };
}''';

/// Exécute [action] sur l'élément `video`, puis rend le nouvel état.
/// `avant` est l'état au moment de la commande.
String scriptCommande(String action) =>
    '''
(() => {
  const lireEtat = $_lireEtat;
  const avant = lireEtat();
  if (!avant) return null;
  const video = document.querySelector('#movie_player video');
  $action
  return JSON.stringify(lireEtat());
})()''';

/// Regarde la page quatre fois par seconde : envoie l'état de la lecture, et
/// signale les changements (vidéo, pub, erreur).
const scriptObservation =
    '''
(() => {
  let vue = null, enPub = false, prete = false, erreur = false;
  // La réponse gardée dans la page ne vaut que pour la vidéo ouverte en premier.
  const premiere = new URLSearchParams(location.search).get('v');
  const refus = (id) => {
    const etat = id === premiere && (window.ytInitialPlayerResponse || {}).playabilityStatus;
    if (!etat || !['ERROR', 'UNPLAYABLE', 'LOGIN_REQUIRED'].includes(etat.status)) return null;
    return etat.reason || etat.status;
  };
  const lireEtat = $_lireEtat;
  const dire = (...args) => {
    const pont = window.flutter_inappwebview;
    if (pont && pont.callHandler) pont.callHandler('$canalObservation', ...args);
  };
  const direEtat = () => {
    const etat = lireEtat();
    if (etat) dire('etat', etat);
  };
  // Sans attendre le prochain tour quand quelque chose change.
  for (const type of ['play', 'pause', 'seeking', 'seeked', 'waiting', 'playing', 'ratechange', 'ended']) {
    document.addEventListener(type, direEtat, true);
  }
  setInterval(() => {
    if (!window.flutter_inappwebview || !window.flutter_inappwebview.callHandler) return;
    direEtat();
    const id = location.pathname === '/watch' ? new URLSearchParams(location.search).get('v') : null;
    if (id !== vue) {
      vue = id;
      enPub = prete = erreur = false;
      if (id) dire('ouverte', id);
    }
    if (!id) return;
    const lecteur = document.querySelector('#movie_player');
    if (!lecteur) return;
    const pub = lecteur.classList.contains('ad-showing');
    if (pub !== enPub) {
      enPub = pub;
      dire(pub ? 'pub' : 'finPub', id);
    }
    // Juste après un changement de vidéo, le lecteur contient encore l'ancienne.
    const chargee = lecteur.getVideoData ? (lecteur.getVideoData() || {}).video_id : id;
    if (chargee && chargee !== id) return;
    const panneau = lecteur.querySelector('.ytp-error');
    const affichee = panneau && panneau.offsetParent !== null
      ? ((panneau.querySelector('.ytp-error-content-wrap-reason') || panneau).innerText || '').trim() || 'erreur sans explication'
      : null;
    const raison = refus(id) || affichee;
    if (raison) {
      if (!erreur) dire('erreur', id, raison);
      erreur = true;
      return;
    }
    erreur = false;
    const video = lecteur.querySelector('video');
    // « Prête » même en pause : la vue web peut refuser la lecture automatique.
    if (!pub && !prete && video && video.readyState >= 3) {
      prete = true;
      dire('prete', id);
    }
  }, 250);
})();
''';
