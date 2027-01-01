import 'dart:async';

import 'observation.dart';

/// Transforme ce que dit la page en lignes de journal : `video`, `pub`, `echec`.
class Suivi {
  Suivi(this._noter, {this.delai = const Duration(seconds: 20)});
  final void Function(String type, String id, [String? detail]) _noter;

  /// Une vidéo qui n'est pas prête au bout de ce temps (hors pub) est un échec.
  final Duration delai;

  String? _id;

  /// Vrai tant qu'on attend que la vidéo soit prête.
  bool _attend = false;
  bool _enEchec = false;
  Timer? _limite;

  void recevoir(Observation o) {
    if (o is VideoOuverte) {
      // La même, pas encore prête : la page a été rechargée (écran des cookies).
      if (!(o.id == _id && _attend)) _noter('video', o.id);
      _id = o.id;
      _attend = true;
      _enEchec = false;
      _lancerLimite();
      return;
    }
    if (o.id != _id) return; // En retard : concerne la vidéo d'avant.
    switch (o) {
      case VideoPrete():
        _attend = false;
        _enEchec = false;
        _limite?.cancel();
      case PubVue():
        _noter('pub', o.id);
        _limite?.cancel();
      case PubFinie():
        if (_attend) _lancerLimite();
      case ErreurVideo(:final raison):
        _echec(raison);
      case VideoOuverte() || EtatLecture() || VideoChoisie() || Geste():
        break; // Traités ailleurs.
    }
  }

  /// La page n'est plus celle d'une vidéo (accueil, écran des cookies).
  void quitter() => _limite?.cancel();

  void _lancerLimite() {
    _limite?.cancel();
    _limite = Timer(delai, () => _echec('rien au bout de ${delai.inSeconds} s'));
  }

  void _echec(String raison) {
    _limite?.cancel();
    _attend = false;
    if (_enEchec) return;
    _enEchec = true;
    _noter('echec', _id!, raison);
  }

  void dispose() => _limite?.cancel();
}
