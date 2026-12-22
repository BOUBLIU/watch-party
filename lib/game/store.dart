import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'model.dart';

/// Une sauvegarde du jeu disponible (copie datée ou export).
class GameBackup {
  GameBackup(this.file, this.date);
  final File file;
  final DateTime date;
}

/// Sauvegarde des données du jeu dans un fichier JSON sur le PC de l'hôte.
/// Écriture atomique (fichier temporaire puis renommage) et regroupée.
///
/// Protection de l'historique commun :
/// - une copie datée par jour dans `choupiflix-jeu-sauvegardes/` (les
///   [keepBackups] plus récentes sont gardées) ;
/// - fichier illisible au démarrage : il est mis de côté sous un nom daté
///   (jamais écrasé), la dernière copie lisible est rechargée et [warning]
///   l'explique ;
/// - export / import d'un fichier.
class GameStore {
  GameStore(this.file, {DateTime Function()? clock}) : _now = clock ?? DateTime.now;
  final File file;
  final DateTime Function() _now;
  Timer? _pending;

  /// Copies datées gardées (une par jour).
  static const keepBackups = 7;

  /// Message à montrer après [load] quand le fichier n'a pas pu être lu.
  String? warning;

  /// Vrai quand le dernier [load] a lu le fichier sans problème : on peut
  /// alors en faire une copie datée.
  bool _loadedOk = false;

  Directory get backupDir => Directory('${file.parent.path}/choupiflix-jeu-sauvegardes');

  static String _day(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  static String _stamp(DateTime d) =>
      '${_day(d)}_${d.hour.toString().padLeft(2, '0')}${d.minute.toString().padLeft(2, '0')}${d.second.toString().padLeft(2, '0')}';

  static final _backupName = RegExp(r'^choupiflix-jeu-(\d{4})-(\d{2})-(\d{2})\.json$');

  /// Lit [f] ; lève une exception si le fichier n'est pas une sauvegarde du jeu.
  static GameData read(File f) {
    final json = jsonDecode(f.readAsStringSync());
    if (json is! Map) throw const FormatException('ce n\'est pas une sauvegarde du jeu');
    final map = json.cast<String, dynamic>();
    if (!map.containsKey('players')) throw const FormatException('ce n\'est pas une sauvegarde du jeu');
    return GameData.fromJson(map);
  }

  /// Copies datées, la plus récente d'abord.
  List<GameBackup> backups() {
    final out = <GameBackup>[];
    try {
      if (!backupDir.existsSync()) return out;
      for (final f in backupDir.listSync().whereType<File>()) {
        final m = _backupName.firstMatch(f.uri.pathSegments.last);
        if (m == null) continue;
        out.add(GameBackup(f, DateTime(int.parse(m.group(1)!), int.parse(m.group(2)!), int.parse(m.group(3)!))));
      }
    } catch (_) {}
    out.sort((a, b) => b.date.compareTo(a.date));
    return out;
  }

  GameData load() {
    warning = null;
    _loadedOk = false;
    if (!file.existsSync()) {
      // Premier lancement… ou fichier disparu : une copie datée peut le remplacer.
      final restored = _fromBackups();
      if (restored != null) {
        warning =
            'Le fichier du jeu avait disparu : votre historique a été rechargé depuis la sauvegarde du '
            '${_fr(restored.$2)}.';
        return restored.$1;
      }
      _loadedOk = true;
      return GameData();
    }
    try {
      final data = read(file);
      _loadedOk = true;
      return data;
    } catch (e) {
      // Fichier illisible : mis de côté sous un nom daté (jamais écrasé).
      String kept = '';
      try {
        final aside = File('${file.parent.path}/choupiflix-jeu-illisible-${_stamp(_now())}.json');
        file.renameSync(aside.path);
        kept = aside.uri.pathSegments.last;
      } catch (_) {}
      final restored = _fromBackups();
      if (restored != null) {
        warning =
            'Le fichier du jeu était illisible ($e). Votre historique a été rechargé depuis la sauvegarde du '
            '${_fr(restored.$2)} : ce qui s\'est passé depuis est perdu.'
            '${kept.isEmpty ? '' : ' Le fichier abîmé est gardé à côté : $kept.'}';
        return restored.$1;
      }
      warning =
          'Le fichier du jeu était illisible ($e) et aucune sauvegarde n\'a pu être relue : le jeu repart de zéro.'
          '${kept.isEmpty ? '' : ' Le fichier abîmé est gardé à côté : $kept.'}';
      return GameData();
    }
  }

  (GameData, DateTime)? _fromBackups() {
    for (final b in backups()) {
      try {
        return (read(b.file), b.date);
      } catch (_) {}
    }
    return null;
  }

  static String _fr(DateTime d) =>
      '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';

  /// Efface le fichier (données de test).
  void delete() {
    _pending?.cancel();
    _pending = null;
    for (final f in [file, File('${file.path}.tmp')]) {
      try {
        if (f.existsSync()) f.deleteSync();
      } catch (_) {}
    }
  }

  void scheduleSave(GameData data, {Duration delay = const Duration(milliseconds: 400)}) {
    // Une sauvegarde plus proche est déjà prévue : on la garde.
    if (_pending != null && _pending!.isActive && delay > const Duration(seconds: 1)) return;
    _pending?.cancel();
    _pending = Timer(delay, () => saveNow(data));
  }

  void saveNow(GameData data) {
    _pending?.cancel();
    _pending = null;
    try {
      file.parent.createSync(recursive: true);
      _dailyBackup();
      final tmp = File('${file.path}.tmp');
      tmp.writeAsStringSync(jsonEncode(data.toJson()), flush: true);
      tmp.renameSync(file.path);
      _loadedOk = true;
    } catch (_) {}
  }

  /// Avant la première écriture du jour : copie datée du fichier actuel (s'il
  /// a été lu sans problème), puis on ne garde que les [keepBackups] dernières.
  void _dailyBackup() {
    if (!_loadedOk || !file.existsSync()) return;
    final today = File('${backupDir.path}/choupiflix-jeu-${_day(_now())}.json');
    if (today.existsSync()) return;
    backupDir.createSync(recursive: true);
    file.copySync(today.path);
    final all = backups();
    for (final old in all.skip(keepBackups)) {
      try {
        old.file.deleteSync();
      } catch (_) {}
    }
  }

  /// Écrit [data] dans [target] (export). Renvoie le fichier écrit.
  File export(GameData data, File target) {
    target.parent.createSync(recursive: true);
    target.writeAsStringSync(const JsonEncoder.withIndent(' ').convert(data.toJson()), flush: true);
    return target;
  }

  /// Nom proposé pour un export.
  String exportName() => 'choupiflix-jeu-export-${_stamp(_now())}.json';

  /// Relit [source] (export ou copie datée). Le fichier actuel est d'abord mis
  /// de côté (`choupiflix-jeu-avant-import-….json`), puis remplacé.
  GameData import(File source) {
    final data = read(source);
    if (file.existsSync()) {
      file.copySync('${file.parent.path}/choupiflix-jeu-avant-import-${_stamp(_now())}.json');
    }
    _loadedOk = true;
    saveNow(data);
    return data;
  }
}
