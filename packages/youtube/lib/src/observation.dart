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

/// Une vidéo s'ouvre, avec son [titre] (vide si la page ne le dit pas).
class VideoChoisie extends Observation {
  VideoChoisie(super.id, {required this.automatique, required this.titre});

  /// YouTube a enchaîné tout seul à la fin de la précédente : personne ne l'a choisie.
  final bool automatique;
  final String titre;
}

enum TypeGeste { lecture, pause, avance }

/// La personne a agi elle-même dans la page (bouton de YouTube, clavier), à la [position] donnée.
class Geste extends Observation {
  Geste(super.id, this.type, this.position);
  final TypeGeste type;
  final double position;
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
const canalObservation = 'youtube';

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
  ['choix', final String id, final bool automatique, final String titre] => VideoChoisie(
    id,
    automatique: automatique,
    titre: _uneLigne(titre),
  ),
  ['geste', final String id, final String type, final num position]
      when position.isFinite && position >= 0 && TypeGeste.values.any((t) => t.name == type) =>
    Geste(id, TypeGeste.values.byName(type), position.toDouble()),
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

/// Les évènements que nos commandes vont provoquer, pour ne pas les prendre
/// pour des gestes de la personne.
const _attendus = "window[Symbol.for('commandes')]";

/// Exécute [action] sur l'élément `video`, puis rend le nouvel état.
/// `avant` est l'état au moment de la commande.
String scriptCommande(String action) =>
    '''
(() => {
  const lireEtat = $_lireEtat;
  const avant = lireEtat();
  if (!avant) return null;
  const video = document.querySelector('#movie_player video');
  const enPause = video.paused, position = video.currentTime;
  $action
  const attendre = (type) => ($_attendus ??= []).push({ type, fin: Date.now() + 1000 });
  if (video.paused !== enPause) attendre(video.paused ? 'pause' : 'play');
  if (video.currentTime !== position) attendre('seeking');
  return JSON.stringify(lireEtat());
})()''';

/// Regarde la page quatre fois par seconde : envoie l'état de la lecture, et
/// signale les changements (vidéo, pub, erreur).
const scriptObservation =
    '''
(() => {
  let vue = null, enPub = false, prete = false, erreur = false;
  // Vidéo arrivée à sa fin, et vidéo qui vient de s'ouvrir mais pas encore annoncée.
  let finie = false, choix = null;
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
  // Un vrai clic ou une vraie touche : ce qui change juste après vient de la
  // personne, pas de YouTube (pub, enchaînement) ni de l'app.
  let dernier = -Infinity, appuye = false;
  const toucher = (e, appui) => {
    if (!e.isTrusted) return;
    dernier = performance.now();
    appuye = appui;
  };
  addEventListener('pointerdown', (e) => toucher(e, true), true);
  addEventListener('pointerup', (e) => toucher(e, false), true);
  addEventListener('pointercancel', (e) => toucher(e, false), true);
  addEventListener('keydown', (e) => toucher(e, false), true);
  // Bouton relâché hors de la page.
  addEventListener('pointermove', (e) => { if (!e.buttons) appuye = false; }, true);
  const vientDeToucher = (ms) => appuye || performance.now() - dernier < ms;
  // Vrai si c'est une commande de l'app qui a provoqué cet évènement.
  const commande = (type) => {
    const file = ($_attendus || []).filter((a) => a.fin > Date.now());
    const i = file.findIndex((a) => a.type === type);
    if (i >= 0) file.splice(i, 1);
    $_attendus = file;
    return i >= 0;
  };
  for (const [type, geste] of [['play', 'lecture'], ['pause', 'pause'], ['seeking', 'avance']]) {
    document.addEventListener(type, (e) => {
      if (e.target !== document.querySelector('#movie_player video')) return;
      if (commande(type) || !vientDeToucher(1000)) return;
      const etat = lireEtat();
      if (etat && !etat.horsVideo && !(type === 'pause' && e.target.ended)) dire('geste', etat.id, geste, etat.position);
    }, true);
  }
  for (const type of ['ended', 'seeking', 'playing']) {
    document.addEventListener(type, () => {
      const etat = lireEtat();
      if (etat && !etat.horsVideo) finie = type === 'ended';
    }, true);
  }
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
      // Un clic sur une suggestion met un moment à changer la page.
      choix = { automatique: finie && !vientDeToucher(5000), depuis: Date.now() };
      finie = false;
    }
    if (!id) return;
    const lecteur = document.querySelector('#movie_player');
    if (choix) {
      const infos = (lecteur && lecteur.getVideoData && lecteur.getVideoData()) || {};
      const titre = infos.video_id === id && infos.title;
      // Le titre arrive un peu après : on ne l'attend pas longtemps.
      if (titre || Date.now() - choix.depuis > 1500) {
        dire('choix', id, choix.automatique, String(titre || ''));
        choix = null;
      }
    }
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
