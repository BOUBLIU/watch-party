import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'filtres.dart';
import 'vue_web.dart';

/// Tout ce qu'il faut avant d'afficher YouTube : le navigateur et les filtres.
///
/// Rien ne démarre avant [ouvrir]. Une panne devient un texte à afficher
/// ([panne]), jamais une erreur qui remonte dans l'app.
class SessionYoutube extends ChangeNotifier {
  SessionYoutube({required this._dossier, required this._client, this._demarrerMoteur, required this._noter});

  final Future<Directory> Function() _dossier;
  final http.Client _client;

  /// Charge le plugin natif, dans une app qui ne le charge pas à son lancement.
  final Future<void> Function()? _demarrerMoteur;

  /// Pour le journal de l'app : ni adresse ni vidéo regardée.
  final void Function(String message) _noter;

  static bool get _android => defaultTargetPlatform == TargetPlatform.android;

  static const _attenteMax = Duration(seconds: 30);

  DepotFiltres? _depot;
  Navigateur? _navigateur;
  Filtres? _filtres;
  String? _panne;
  String? _avis;

  /// Mise à jour quotidienne en cours : une seule à la fois touche aux fichiers.
  Future<void>? _verification;
  bool _occupee = false;
  bool _peutRevenir = false;
  bool _fermee = false;

  /// Change à chaque fois que la page doit être recréée.
  int _version = 0;
  int get version => _version;

  Navigateur? get navigateur => _navigateur;
  Filtres? get filtres => _filtres;

  /// Pourquoi YouTube ne peut pas s'afficher (`null` : tout va bien).
  String? get panne => _panne;

  /// À signaler sans gêner la page : des filtres pas mis à jour, par exemple.
  String? get avis => _avis;
  bool get occupee => _occupee;
  bool get peutRevenir => _peutRevenir;
  bool get prete => _panne == null && _navigateur != null && _filtres != null;

  /// Prépare tout, ou réessaie après une panne.
  Future<void> ouvrir() => _faire(() async {
    _panne = _avis = null;
    _changer();
    final dossier = await _dossier();
    final depot = _depot ??= DepotFiltres(File('${dossier.path}/filtres.js'), _client);
    if (_navigateur == null) {
      await _demarrerMoteur?.call().timeout(_attenteMax);
      if (_fermee) return;
      _navigateur = await Navigateur.creer('${dossier.path}/navigateur').timeout(_attenteMax);
      if (_navigateur == null) {
        _noter(_android ? 'navigateur du système trop ancien' : 'WebView2 absent');
        _panne = _android
            ? 'Le navigateur de cet appareil est trop ancien. Mets à jour « Android System WebView » '
                  'dans le Play Store, puis réessaie.'
            : 'Il manque « WebView2 Runtime » de Microsoft sur ce PC. Installe-le, puis réessaie.';
        return;
      }
    }
    final gardes = _filtres = await depot.lire();
    if (gardes == null) {
      _filtres = await depot.telecharger();
    } else if (await depot.aVerifier()) {
      // La page s'ouvre tout de suite avec les filtres gardés ; les nouveaux
      // serviront à la prochaine ouverture.
      _verification = _verifier(depot);
    }
    _peutRevenir = await depot.peutRevenir();
    _version++;
  });

  Future<void> _verifier(DepotFiltres depot) async {
    try {
      await depot.telecharger();
      _peutRevenir = await depot.peutRevenir();
    } on FiltresInvalides catch (e) {
      if (_fermee) return; // Onglet quitté pendant le téléchargement : pas une panne.
      _noter('filtres pas mis à jour ($e)');
      _avis = 'Filtres pas mis à jour : ceux d\'avant servent en attendant.';
    }
    _changer();
  }

  /// Prend les derniers filtres tout de suite, même s'ils avaient été écartés.
  Future<void> mettreAJour() => _faire(() async {
    final depot = _depot;
    if (depot == null) return;
    _avis = null;
    await _verification;
    final avant = _filtres;
    try {
      final neufs = _filtres = await depot.telecharger(memeEcartes: true);
      if (neufs.memeContenu(avant)) {
        _avis = 'Les filtres sont déjà à jour.';
      } else {
        _avis = 'Filtres mis à jour.';
        _version++;
      }
    } on FiltresInvalides catch (e) {
      _noter('filtres pas mis à jour ($e)');
      _avis = 'Filtres pas mis à jour : ceux d\'avant servent en attendant.';
    }
    _peutRevenir = await depot.peutRevenir();
  });

  /// Reprend les filtres d'avant la dernière mise à jour.
  Future<void> revenir() => _faire(() async {
    await _verification;
    final Filtres? avant;
    try {
      avant = await _depot?.revenir();
    } on FileSystemException catch (e) {
      _noter('retour aux filtres précédents impossible ($e)');
      _avis = 'Retour impossible : les filtres actuels restent en place.';
      return;
    }
    if (avant == null) return;
    _filtres = avant;
    _peutRevenir = false;
    _avis = 'Filtres précédents remis.';
    _version++;
  });

  void fermerAvis() {
    _avis = null;
    _changer();
  }

  /// La page a planté ou ne s'ouvre pas. Le prochain essai repart d'un navigateur neuf.
  void signalerPanne(String raison) {
    _noter(raison);
    _navigateur?.oublier();
    _navigateur = null;
    _panne = raison;
    _changer();
  }

  Future<void> _faire(Future<void> Function() action) async {
    if (_occupee || _fermee) return;
    _occupee = true;
    try {
      await action();
    } on FiltresInvalides catch (e) {
      _noter('filtres introuvables ($e)');
      _panne = 'Les filtres n\'ont pas pu être téléchargés. Vérifie la connexion internet, puis réessaie.';
    } catch (e) {
      // Tout le reste (plugin absent, dossier interdit, navigateur muet) reste dans l'onglet.
      _noter('démarrage impossible ($e)');
      _panne = 'YouTube n\'a pas pu démarrer sur ${_android ? 'cet appareil' : 'ce PC'}.';
    } finally {
      _occupee = false;
      _changer();
    }
  }

  void _changer() {
    if (!_fermee) notifyListeners();
  }

  @override
  void dispose() {
    _fermee = true;
    _client.close();
    super.dispose();
  }
}
