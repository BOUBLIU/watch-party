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
        file.copySync('${file.path}.illisible-${DateTime.now().millisecondsSinceEpoch}');
      } catch (_) {}
    }
    return GameData();
  }

  void scheduleSave(GameData data) {
    _pending?.cancel();
    _pending = Timer(const Duration(milliseconds: 400), () => saveNow(data));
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
