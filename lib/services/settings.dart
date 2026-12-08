import 'dart:io';
import 'dart:math';

import 'package:shared_preferences/shared_preferences.dart';

import '../game/config.dart';
import '../sync/sync_server.dart';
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

  static Future<Settings> load() async => Settings._(await SharedPreferences.getInstance());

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
      code = SyncServer.generateCode();
      _prefs.setString('roomCode', code);
    }
    return code;
  }

  void regenerateRoomCode() => _prefs.setString('roomCode', SyncServer.generateCode());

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

  /// Clé API Claude (hôte uniquement) : les paris et l'arbitrage sont générés
  /// par le serveur du salon, sur ce PC. L'invité·e n'en a pas besoin.
  String get claudeKey => _prefs.getString('claudeKey') ?? '';
  set claudeKey(String v) => _prefs.setString('claudeKey', v.trim());

  String get claudeModel => _prefs.getString('claudeModel') ?? GameConfig.defaultClaudeModel;
  set claudeModel(String v) => _prefs.setString('claudeModel', v);

  // ---------------------------------------------------------------- X-Ray

  /// Clé TMDB (clé API v3 ou jeton d'accès v4). Reste sur cet appareil.
  String get tmdbKey => _prefs.getString('tmdbKey') ?? '';
  set tmdbKey(String v) => _prefs.setString('tmdbKey', v.trim());

  /// Afficher le X-Ray quand on met en pause.
  bool get xrayOnPause => _prefs.getBool('xrayOnPause') ?? true;
  set xrayOnPause(bool v) => _prefs.setBool('xrayOnPause', v);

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
}
