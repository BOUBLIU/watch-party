import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'model.dart';

/// Sauvegarde des données du jeu dans un fichier JSON sur le PC de l'hôte.
/// Écriture atomique (fichier temporaire puis renommage) et regroupée.
class GameStore {
  GameStore(this.file);
  final File file;
  Timer? _pending;

  GameData load() {
    try {
      if (file.existsSync()) {
        final json = jsonDecode(file.readAsStringSync());
        if (json is Map) return GameData.fromJson(json.cast<String, dynamic>());
      }
    } catch (_) {
      // Fichier illisible : on le met de côté plutôt que de l'écraser.
      try {
        // Une seule copie de secours (remplacée), jamais une accumulation.
        file.copySync('${file.path}.illisible');
      } catch (_) {}
    }
    return GameData();
  }

  /// Efface le fichier (données de test).
  void delete() {
    _pending?.cancel();
    _pending = null;
    for (final f in [file, File('${file.path}.tmp'), File('${file.path}.illisible')]) {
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
      final tmp = File('${file.path}.tmp');
      tmp.writeAsStringSync(jsonEncode(data.toJson()), flush: true);
      tmp.renameSync(file.path);
    } catch (_) {}
  }
}
