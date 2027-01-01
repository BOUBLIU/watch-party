import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';

import 'observation.dart';

/// Ce qu'une synchronisation attend d'un lecteur. Recopié du contrat de
/// l'app hôte, que ce paquet ne connaît pas.
abstract class SyncPlayer {
  /// Position et durée en secondes (durée 0 : vidéo pas encore chargée).
  double get position;
  double get duration;
  bool get playing;
  bool get buffering;
  double get rate;
  Future<void> play();
  Future<void> pause();
  Future<void> seek(double seconds);
  Future<void> setRate(double rate);
}

/// La vidéo d'une page YouTube, vue comme un lecteur.
///
/// La page ne peut pas répondre à l'instant : elle envoie son état quatre fois
/// par seconde, avec l'heure de la mesure, et la position est estimée entre deux.
class LecteurYoutube extends ChangeNotifier implements SyncPlayer {
  LecteurYoutube({int Function()? maintenant})
    : _maintenant = maintenant ?? (() => DateTime.now().millisecondsSinceEpoch);

  /// Même horloge que la page (`Date.now()`) : elles tournent sur le même appareil.
  final int Function() _maintenant;

  /// Sans nouvelles depuis ce temps, on n'estime plus.
  static const _silenceMax = 3000;

  /// Une page qui se ferme peut ne jamais répondre à une commande.
  static const _attenteReponse = Duration(seconds: 2);

  Future<Object?> Function(String js)? _executer;
  EtatLecture? _etat;

  /// Position et durée de la vidéo elle-même (celles de la page sont celles de la pub pendant une pub).
  double _position = 0;
  double _duree = 0;

  int _enCours = 0;

  /// Les états mesurés avant la dernière commande sont périmés.
  int _perimeAvant = 0;
  final _ecarts = <double>[];

  /// Le navigateur annonce « lecture » une centaine de ms avant que la vidéo
  /// avance. La synchro laisse passer ce moment (0,8 s après un départ) : la
  /// mesure de l'écart aussi.
  static const _stabilisation = 800;
  int _stableA = 0;

  Object? _page;

  /// Relie les commandes à la [page] ouverte.
  void brancher(Future<Object?> Function(String js) executer, {Object? page}) {
    _executer = executer;
    _page = page;
  }

  /// La [page] se ferme : plus de vidéo, plus de commandes. Sans effet si une
  /// autre page l'a déjà remplacée.
  void debrancher(Object? page) {
    if (page != _page) return;
    _page = _executer = null;
    _etat = null;
    _position = _duree = 0;
    _ecarts.clear();
  }

  String? get videoId => _etat?.id;

  /// La personne a agi elle-même dans la page, ou une autre vidéo s'est ouverte.
  void Function(Geste geste)? onGeste;
  void Function(VideoChoisie choix)? onChoix;

  String? _prete, _refusee;
  VideoChoisie? _choisie;

  /// La vidéo affichée peut être lue (un direct n'a pas de durée).
  bool get pret => videoId != null && (_duree > 0 || _prete == videoId);

  /// YouTube affiche une erreur à la place de la vidéo.
  bool get refusee => videoId != null && _refusee == videoId;

  /// Titre de la vidéo affichée, s'il est connu.
  String? get titre => switch (_choisie) {
    VideoChoisie(:final id, :final titre) when id == videoId && titre.isNotEmpty => titre,
    _ => null,
  };

  /// Tout ce que dit la page.
  void observer(Observation o) {
    switch (o) {
      case EtatLecture():
        recevoir(o);
      case VideoOuverte():
        _prete = _refusee = null;
      case VideoPrete():
        _prete = o.id;
      case ErreurVideo():
        _refusee = o.id;
      case VideoChoisie():
        _choisie = o;
        onChoix?.call(o);
      case Geste():
        onGeste?.call(o);
      case PubVue() || PubFinie():
        break; // Déjà dans l'état.
    }
  }

  /// La page n'est plus celle d'une vidéo.
  void quitter() {
    if (_etat == null) return;
    _etat = null;
    _position = _duree = 0;
    _ecarts.clear();
    notifyListeners();
  }

  /// Vrai pendant une pub (ou quand la page contient encore la vidéo d'avant).
  bool get horsVideo => _etat?.horsVideo ?? false;

  /// Plus grand écart récent entre la position estimée et la vraie, en secondes
  /// (`null` : rien mesuré encore).
  double? get ecartEstimation => _ecarts.isEmpty ? null : _ecarts.reduce(max);

  /// État envoyé par la page.
  void recevoir(EtatLecture e) {
    if (_enCours > 0 || e.date < _perimeAvant) return;
    final avant = _etat;
    if (avant == null || avant.id != e.id || !_avance(avant) || !_avance(e)) {
      _stableA = e.date + _stabilisation;
    } else if (avant.date >= _stableA && avant.vitesse == e.vitesse) {
      _ecarts.add((_estimer(e.date) - e.position).abs());
      if (_ecarts.length > 40) _ecarts.removeAt(0);
    }
    _prendre(e);
  }

  static bool _avance(EtatLecture e) => e.lecture && !e.charge && !e.horsVideo;

  void _prendre(EtatLecture e) {
    if (_etat?.id != e.id) {
      _position = _duree = 0;
      _ecarts.clear();
    }
    _etat = e;
    if (!e.horsVideo) {
      _position = e.position;
      _duree = e.duree;
    }
    notifyListeners();
  }

  double _estimer(int heure) {
    final e = _etat;
    if (e == null || !_avance(e)) return _position;
    final ecoule = (heure - e.date).clamp(0, _silenceMax) / 1000;
    return min(_position + ecoule * e.vitesse, max(_duree, _position));
  }

  @override
  double get position => _estimer(_maintenant());
  @override
  double get duration => _duree;
  @override
  bool get playing => _etat?.lecture ?? false;
  @override
  bool get buffering {
    final e = _etat;
    if (e == null) return false;
    return e.charge || e.horsVideo || (e.lecture && _maintenant() - e.date > _silenceMax);
  }

  @override
  double get rate => _etat?.vitesse ?? 1;

  // Pendant une pub, seule la lecture est acceptée. Une pub compte comme un
  // chargement, donc le salon met tout le monde en pause pour attendre : si la
  // pub se mettait en pause elle aussi, elle ne finirait jamais.
  @override
  Future<void> play() {
    _stableA = _maintenant() + _stabilisation;
    return _commander('const p = video.play(); if (p) p.catch(() => {});');
  }

  @override
  Future<void> pause() => _commander('if (!avant.horsVideo) video.pause();');
  @override
  Future<void> seek(double seconds) async {
    if (!seconds.isFinite) return;
    _stableA = _maintenant() + _stabilisation;
    await _commander(
      'if (!avant.horsVideo) video.currentTime = ${max(0.0, seconds).toStringAsFixed(3)};',
      vers: seconds,
    );
  }

  @override
  Future<void> setRate(double rate) async {
    if (!rate.isFinite || rate <= 0) return;
    await _commander('if (!avant.horsVideo) video.playbackRate = ${rate.toStringAsFixed(3)};');
  }

  /// Exécute [action] dans la page, qui répond avec son nouvel état.
  Future<void> _commander(String action, {double? vers}) async {
    final executer = _executer;
    if (executer == null) return;
    final e = _etat;
    // Une avance compte tout de suite, sans attendre la page.
    if (vers != null && e != null && !e.horsVideo) {
      _position = max(0, vers);
      _etat = e.aLHeure(_maintenant());
    }
    _enCours++;
    Object? reponse;
    try {
      reponse = await executer(scriptCommande(action)).timeout(_attenteReponse);
    } catch (e) {
      // Page fermée, en train de changer, ou muette : les prochains états diront où elle en est.
      debugPrint('Commande sans réponse : $e');
    } finally {
      _enCours--;
      _perimeAvant = _maintenant();
    }
    if (reponse is! String) return;
    final etat = lireObservation(['etat', jsonDecode(reponse)]);
    // Une autre commande est partie entre-temps : c'est sa réponse qui comptera.
    if (etat is EtatLecture && _enCours == 0 && _executer != null) _prendre(etat);
  }
}
