import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

/// Petit journal de diagnostic, écrit sur l'appareil.
///
/// Chaque ligne est écrite immédiatement sur le disque : même si l'app est
/// fermée brutalement (plantage du lecteur, manque de mémoire), les dernières
/// lignes expliquent ce qui se passait. Rien n'est envoyé ailleurs.
class Diag {
  static File? _file;
  static File? _marker;
  static const _maxBytes = 200 * 1024;

  /// Vrai si l'app s'est fermée pendant une lecture lors de la session précédente.
  static bool crashedLastTime = false;

  static Future<void> init() async {
    try {
      final dir = await getApplicationSupportDirectory();
      final file = File('${dir.path}/diagnostic.log');
      if (file.existsSync() && file.lengthSync() > _maxBytes) {
        // On garde la fin du journal.
        final text = file.readAsStringSync();
        file.writeAsStringSync(text.substring(text.length - _maxBytes ~/ 2));
      }
      _file = file;
      _marker = File('${dir.path}/playing.marker');
      crashedLastTime = _marker!.existsSync();
      if (crashedLastTime) log('⚠ La session précédente s\'est arrêtée pendant la lecture.');
      if (crashedLastTime) _marker!.deleteSync();
    } catch (_) {
      // Pas de journal possible : tant pis, l'app fonctionne quand même.
    }
  }

  static void log(String message) {
    final line = '${DateTime.now().toIso8601String().substring(0, 19)} $message\n';
    debugPrint(line.trimRight());
    try {
      _file?.writeAsStringSync(line, mode: FileMode.append, flush: true);
    } catch (_) {}
  }

  /// À appeler à l'ouverture / fermeture du lecteur.
  static void playing(bool value) {
    try {
      if (value) {
        _marker?.writeAsStringSync('1', flush: true);
      } else if (_marker?.existsSync() ?? false) {
        _marker!.deleteSync();
      }
    } catch (_) {}
  }

  static String read() {
    try {
      return _file?.readAsStringSync() ?? '';
    } catch (_) {
      return '';
    }
  }

  static void clear() {
    try {
      _file?.writeAsStringSync('');
    } catch (_) {}
  }
}
