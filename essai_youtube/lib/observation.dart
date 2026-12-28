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

/// Nom du canal entre la page et l'app.
const canalObservation = 'essaiYoutube';

final _id = RegExp(r'^[A-Za-z0-9_-]{11}$');

/// Lit un message de la page. Le code de YouTube peut appeler l'app lui aussi :
/// tout ce qui n'est pas exactement un message prévu est ignoré (`null`).
Observation? lireObservation(List<dynamic> args) => switch (args) {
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

/// Regarde la page quatre fois par seconde et signale seulement les changements.
/// Ne commande rien : la vidéo reste pilotée par la page.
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
  setInterval(() => {
    const pont = window.flutter_inappwebview;
    if (!pont || !pont.callHandler) return;
    const dire = (...args) => pont.callHandler('$canalObservation', ...args);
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
