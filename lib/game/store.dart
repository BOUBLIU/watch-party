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
///
/// [keepCopies] faux (mode test) : ni copie datée, ni rechargement depuis une
/// copie — le mode test ne touche jamais aux sauvegardes de votre historique.
/// [isForeign] : reconnaît une copie qui n'est pas de ce jeu (par exemple des
/// données de test arrivées là par une ancienne version) ; elle est mise de
/// côté sous un autre nom au lieu d'être rechargée.
class GameStore {
  GameStore(
    this.file, {
    DateTime Function()? clock,
    this.keepCopies = true,
    this.isForeign,
    this.retryDelay = const Duration(seconds: 5),
  }) : _now = clock ?? DateTime.now,
       _stem = _stemOf(file);
  final File file;
  final bool keepCopies;
  final bool Function(GameData data)? isForeign;

  /// Attente avant de réessayer une écriture ratée (un antivirus qui bloque le
  /// fichier le relâche en général vite).
  final Duration retryDelay;

  /// Problèmes d'écriture, pour le journal (le jeu ne dépend pas des services).
  void Function(String message)? onLog;

  /// Appelé au [failuresBeforeWarning]ᵉ échec d'affilée : à montrer à l'écran.
  void Function(String message)? onSaveFailing;

  static const failuresBeforeWarning = 3;
  int _failures = 0;
  Timer? _retry;

  /// Nom du fichier sans `.json` (`choupiflix-jeu`) : préfixe des copies.
  final String _stem;

  static String _stemOf(File f) {
    final name = f.uri.pathSegments.last;
    return name.endsWith('.json') ? name.substring(0, name.length - 5) : name;
  }

  final DateTime Function() _now;
  Timer? _pending;

  /// Copies datées gardées (une par jour).
  static const keepBackups = 7;

  /// Message à montrer après [load] quand le fichier n'a pas pu être lu.
  String? warning;

  /// Vrai quand le dernier [load] a lu le fichier sans problème : on peut
  /// alors en faire une copie datée.
  bool _loadedOk = false;

  /// Jour de la dernière copie datée vérifiée (une seule fois par jour).
  String? _backupDay;

  Directory get backupDir => Directory('${file.parent.path}/$_stem-sauvegardes');

  static String _day(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  static String _stamp(DateTime d) =>
      '${_day(d)}_${d.hour.toString().padLeft(2, '0')}${d.minute.toString().padLeft(2, '0')}${d.second.toString().padLeft(2, '0')}';

  late final _backupName = RegExp('^${RegExp.escape(_stem)}-(\\d{4})-(\\d{2})-(\\d{2})\\.json\$');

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
    if (!keepCopies) return out;
    try {
      if (!backupDir.existsSync()) return out;
      for (final f in backupDir.listSync().whereType<File>()) {
        final m = _backupName.firstMatch(f.uri.pathSegments.last);
        if (m == null) continue;
        out.add(GameBackup(f, DateTime(int.parse(m.group(1)!), int.parse(m.group(2)!), int.parse(m.group(3)!))));
      }
    } catch (_) {
      // Dossier des copies illisible : aucune copie à proposer.
    }
    out.sort((a, b) => b.date.compareTo(a.date));
    return out;
  }

  GameData load() {
    warning = null;
    _loadedOk = false;
    if (keepCopies) _dropForeign();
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
        final aside = File('${file.parent.path}/$_stem-illisible-${_stamp(_now())}.json');
        file.renameSync(aside.path);
        kept = aside.uri.pathSegments.last;
      } catch (_) {
        // Pas pu le mettre de côté : il sera écrasé à la prochaine sauvegarde, le message le dit.
      }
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
      GameData data;
      try {
        data = read(b.file);
      } catch (_) {
        continue;
      }
      if (isForeign?.call(data) ?? false) {
        _setAside(b.file);
        continue;
      }
      return (data, b.date);
    }
    return null;
  }

  /// Copie étrangère (données de test) : renommée pour ne plus jamais être
  /// rechargée ni compter parmi les copies gardées. Rien n'est effacé.
  void _setAside(File f) {
    try {
      final name = f.uri.pathSegments.last.replaceFirst('$_stem-', '$_stem-pas-a-vous-');
      f.renameSync('${f.parent.path}/$name');
    } catch (e) {
      onLog?.call('Jeu : copie étrangère pas mise de côté (${_why(e)})');
    }
  }

  /// Met de côté les copies étrangères parmi les copies datées.
  void _dropForeign() {
    if (isForeign == null) return;
    for (final b in backups()) {
      try {
        if (isForeign!(read(b.file))) _setAside(b.file);
      } catch (_) {
        // Copie illisible : laissée telle quelle, elle ne sera pas proposée.
      }
    }
  }

  static String _fr(DateTime d) =>
      '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';

  /// Efface le fichier (données de test).
  void delete() {
    _pending?.cancel();
    _pending = null;
    _retry?.cancel();
    _retry = null;
    for (final f in [file, File('${file.path}.tmp')]) {
      try {
        if (f.existsSync()) f.deleteSync();
      } catch (_) {
        // Fichier encore ouvert : il sera écrasé par la prochaine partie.
      }
    }
  }

  void scheduleSave(GameData data, {Duration delay = const Duration(milliseconds: 400)}) {
    // Une sauvegarde plus proche est déjà prévue : on la garde.
    if (_pending != null && _pending!.isActive && delay > const Duration(seconds: 1)) return;
    _pending?.cancel();
    _pending = Timer(delay, () => saveNow(data));
  }

  /// Écrit [data] tout de suite. Faux si l'écriture a raté : elle est alors
  /// retentée après [retryDelay], et signalée au [failuresBeforeWarning]ᵉ échec.
  bool saveNow(GameData data) {
    _pending?.cancel();
    _pending = null;
    _retry?.cancel();
    _retry = null;
    // La copie du jour à part : si elle rate, l'écriture du jeu se fait quand même.
    try {
      _dailyBackup();
    } catch (e) {
      onLog?.call('Jeu : copie du jour impossible (${_why(e)})');
    }
    try {
      file.parent.createSync(recursive: true);
      final tmp = File('${file.path}.tmp');
      tmp.writeAsStringSync(jsonEncode(data.toJson()), flush: true);
      tmp.renameSync(file.path);
      _loadedOk = true;
      if (_failures > 0) onLog?.call('Jeu : sauvegarde réussie après $_failures échec(s)');
      _failures = 0;
      return true;
    } catch (e) {
      _failures++;
      onLog?.call('Jeu : sauvegarde impossible, essai $_failures (${_why(e)})');
      if (_failures == failuresBeforeWarning) {
        onSaveFailing?.call(
          'Le jeu n\'arrive pas à s\'enregistrer sur ce PC ($_failures essais ratés) : un antivirus ou un autre '
          'programme bloque peut-être le fichier. Choupiflix réessaie tout seul ; si ce message revient, '
          'redémarre le PC.',
        );
      }
      _retry = Timer(retryDelay, () => saveNow(data));
      return false;
    }
  }

  /// La raison d'un échec d'écriture, sans le chemin (il contient le nom de
  /// la session Windows).
  static String _why(Object e) => e is FileSystemException
      ? [e.message, ?e.osError?.message].where((s) => s.isNotEmpty).join(' : ')
      : '${e.runtimeType}';

  /// Avant la première écriture du jour : copie datée du fichier actuel (s'il
  /// a été lu sans problème), puis on ne garde que les [keepBackups] dernières.
  void _dailyBackup() {
    if (!keepCopies || !_loadedOk || !file.existsSync()) return;
    final day = _day(_now());
    if (_backupDay == day) return; // déjà fait aujourd'hui
    final today = File('${backupDir.path}/$_stem-$day.json');
    if (today.existsSync()) {
      _backupDay = day;
      // Copie du jour écrite par autre chose que ce jeu (ancienne version en
      // mode test) : remplacée par la bonne.
      try {
        if (!(isForeign?.call(read(today)) ?? false)) return;
        _setAside(today);
      } catch (_) {
        return;
      }
    }
    backupDir.createSync(recursive: true);
    file.copySync(today.path);
    // Seulement une fois la copie faite : ratée, elle sera retentée à la prochaine écriture.
    _backupDay = day;
    final all = backups();
    for (final old in all.skip(keepBackups)) {
      try {
        old.file.deleteSync();
      } catch (_) {
        // Vieille copie pas effacée : retentée à la prochaine copie du jour.
      }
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
