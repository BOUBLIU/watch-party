import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'room_code.dart';
import 'source_picker.dart';

/// Décodage vidéo.
enum HwDecode {
  /// Carte graphique avec copie : compatible avec toutes les cartes (recommandé).
  compatible('auto-copy', 'Compatible (recommandé)'),

  /// Carte graphique en direct : un peu plus léger, mais plante sur certains PC.
  direct('auto', 'Direct (plus léger)'),

  /// Processeur uniquement : dernier recours.
  software('no', 'Logiciel (processeur)');

  const HwDecode(this.mpvValue, this.label);
  final String mpvValue;
  final String label;
}

/// Rôle de cet appareil : il crée le salon (le PC) ou il le rejoint.
enum DeviceRole { host, guest }

/// Réglages enregistrés sur l'appareil (jamais envoyés ailleurs).
class Settings {
  Settings._(this._prefs);

  final SharedPreferences _prefs;

  static Future<Settings> load() async {
    final prefs = await SharedPreferences.getInstance();
    // Ancienne clé API Claude (paris générés par IA, supprimés) : on l'efface.
    if (prefs.containsKey('claudeKey')) {
      await prefs.remove('claudeKey');
      await prefs.remove('claudeModel');
    }
    return Settings._(prefs);
  }

  /// Données brutes (JSON) d'autres services légers, ex. le swipe hors ligne.
  /// Version (équipe de publication) choisie à la main pour une série : les
  /// épisodes suivants la prennent en priorité.
  String? sourceGroup(String metaId) => _prefs.getString('sourceGroup.$metaId');
  void setSourceGroup(String metaId, String? group) =>
      group == null ? _prefs.remove('sourceGroup.$metaId') : _prefs.setString('sourceGroup.$metaId', group);

  String? raw(String key) => _prefs.getString(key);
  void setRaw(String key, String value) => _prefs.setString(key, value);

  /// Filtres du swipe (propres à cet appareil) : `movie`, `series` ou vide.
  String get swipeType => _prefs.getString('swipeType') ?? '';
  set swipeType(String v) => _prefs.setString('swipeType', v);
  String get swipeGenre => _prefs.getString('swipeGenre') ?? '';
  set swipeGenre(String v) => _prefs.setString('swipeGenre', v);

  /// Durée maximale en minutes (0 = toutes).
  int get swipeMaxMinutes => _prefs.getInt('swipeMaxMinutes') ?? 0;
  set swipeMaxMinutes(int v) => _prefs.setInt('swipeMaxMinutes', v);

  /// Version écartée avec « Plus tard » : la fenêtre ne la repropose pas.
  int get skippedUpdate => _prefs.getInt('skippedUpdate') ?? 0;
  set skippedUpdate(int v) => _prefs.setInt('skippedUpdate', v);

  /// Version en cours d'installation : au redémarrage, on dit si ça a marché.
  int get pendingUpdate => _prefs.getInt('pendingUpdate') ?? 0;
  set pendingUpdate(int v) => _prefs.setInt('pendingUpdate', v);

  String get name => _prefs.getString('name') ?? '';
  set name(String v) => _prefs.setString('name', v.trim());

  /// URLs des addons Stremio (ex. l'addon TorBox, qui contient ta clé API).
  List<String> get addons => _prefs.getStringList('addons') ?? const [];
  set addons(List<String> v) => _prefs.setStringList('addons', v);

  int get port => _prefs.getInt('port') ?? 8642;
  set port(int v) => _prefs.setInt('port', v);

  String get lastHost => _prefs.getString('lastHost') ?? '';
  set lastHost(String v) => _prefs.setString('lastHost', v.trim());

  String get lastCode => _prefs.getString('lastCode') ?? '';
  set lastCode(String v) => _prefs.setString('lastCode', v.trim());

  /// Invité : passer par le PC de l'hôte au lieu du lien direct.
  bool get preferRelay => _prefs.getBool('preferRelay') ?? false;
  set preferRelay(bool v) => _prefs.setBool('preferRelay', v);

  // ---------------------------------------------------- Sans manipulation

  /// Premier lancement terminé (prénom et rôle choisis).
  bool get onboarded => _prefs.getBool('onboarded') ?? false;
  set onboarded(bool v) => _prefs.setBool('onboarded', v);

  DeviceRole? get role => switch (_prefs.getString('role')) {
    'host' => DeviceRole.host,
    'guest' => DeviceRole.guest,
    _ => null,
  };
  set role(DeviceRole? v) => v == null ? _prefs.remove('role') : _prefs.setString('role', v.name);

  /// Code du salon fixe : il ne change jamais, l'invitée n'a pas à le retaper.
  String get roomCode {
    var code = _prefs.getString('roomCode');
    if (code == null || code.length != 6) {
      code = generateCode();
      _prefs.setString('roomCode', code);
    }
    return code;
  }

  void regenerateRoomCode() => _prefs.setString('roomCode', generateCode());

  /// Hôte : ouvrir le salon automatiquement au lancement de l'app.
  bool get autoHost => _prefs.getBool('autoHost') ?? true;
  set autoHost(bool v) => _prefs.setBool('autoHost', v);

  // ----------------------------------------------------------------- Jeu

  /// Identifiant stable de cet appareil (points, notes, paris…).
  String get userId {
    var id = _prefs.getString('userId');
    if (id == null || id.length < 8) {
      final r = Random.secure();
      id = List.generate(16, (_) => r.nextInt(16).toRadixString(16)).join();
      _prefs.setString('userId', id);
    }
    return id;
  }

  /// Change l'identité de cet appareil (ex. la tablette devient « Léa »).
  set userId(String id) => _prefs.setString('userId', id);

  /// Mode test : un salon d'essai sur cet appareil, avec des données de jeu
  /// à part. Les vraies données (sur le PC de l'hôte) ne sont jamais touchées.
  bool get testMode => _prefs.getBool('testMode') ?? false;
  set testMode(bool v) => _prefs.setBool('testMode', v);

  /// En mode test : on joue le rôle du partenaire simulé.
  bool get testAsPartner => _prefs.getBool('testAsPartner') ?? false;
  set testAsPartner(bool v) => _prefs.setBool('testAsPartner', v);

  // ---------------------------------------------------------------- X-Ray

  /// Clé TMDB (clé API v3 ou jeton d'accès v4). Reste sur cet appareil.
  String get tmdbKey => _prefs.getString('tmdbKey') ?? '';
  set tmdbKey(String v) => _prefs.setString('tmdbKey', v.trim());

  /// Afficher le X-Ray quand on met en pause.
  /// Animation des choupis au lancement de l'app, avec ou sans le son.
  bool get launchAnimation => _prefs.getBool('launchAnimation') ?? true;
  set launchAnimation(bool v) => _prefs.setBool('launchAnimation', v);
  bool get launchSound => _prefs.getBool('launchSound') ?? true;
  set launchSound(bool v) => _prefs.setBool('launchSound', v);

  bool get xrayOnPause => _prefs.getBool('xrayOnPause') ?? true;
  set xrayOnPause(bool v) => _prefs.setBool('xrayOnPause', v);

  /// Hôte : accepter aussi les appareils du réseau local (box, Wi-Fi de la
  /// maison) sans Tailscale. Désactivé : Tailscale et cet appareil seulement.
  bool get allowLocalNetwork => _prefs.getBool('allowLocalNetwork') ?? false;
  set allowLocalNetwork(bool v) => _prefs.setBool('allowLocalNetwork', v);

  /// Onglet YouTube (Windows seulement) : éteint tant qu'on ne l'a pas demandé.
  /// L'écran principal suit ce réglage en direct.
  late final ValueNotifier<bool> youtubeTab = ValueNotifier(_prefs.getBool('youtubeTab') ?? false)
    ..addListener(() => _prefs.setBool('youtubeTab', youtubeTab.value));

  /// Lancer et connecter Tailscale automatiquement à l'ouverture de l'app (PC).
  bool get autoTailscale => _prefs.getBool('autoTailscale') ?? true;
  set autoTailscale(bool v) => _prefs.setBool('autoTailscale', v);

  /// Invité : rejoindre automatiquement le dernier salon (et réessayer tant
  /// que l'hôte n'est pas en ligne).
  bool get autoJoin => _prefs.getBool('autoJoin') ?? true;
  set autoJoin(bool v) => _prefs.setBool('autoJoin', v);

  // ---------------------------------------------------- Choix des sources

  QualityPref get quality =>
      QualityPref.values.firstWhere((q) => q.name == _prefs.getString('quality'), orElse: () => QualityPref.hd);
  set quality(QualityPref v) => _prefs.setString('quality', v.name);

  HwDecode get hwdec => HwDecode.values.firstWhere(
    (h) => h.name == _prefs.getString('hwdec'),
    orElse: () => Platform.isAndroid ? HwDecode.direct : HwDecode.compatible,
  );
  set hwdec(HwDecode v) => _prefs.setString('hwdec', v.name);

  bool get frenchFirst => _prefs.getBool('frenchFirst') ?? true;
  set frenchFirst(bool v) => _prefs.setBool('frenchFirst', v);

  /// Volume du lecteur (0–100), gardé d'un lancement à l'autre.
  double get volume => (_prefs.getDouble('volume') ?? 100).clamp(0, 100).toDouble();
  set volume(double v) => _prefs.setDouble('volume', v.clamp(0, 100).toDouble());

  /// Taille des sous-titres (1 = normale).
  double get subtitleScale => (_prefs.getDouble('subtitleScale') ?? 1).clamp(0.5, 2.5).toDouble();
  set subtitleScale(double v) => _prefs.setDouble('subtitleScale', v.clamp(0.5, 2.5).toDouble());
}
