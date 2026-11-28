import 'package:shared_preferences/shared_preferences.dart';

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
}
