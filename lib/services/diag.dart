import 'secret_links.dart';

import 'dart:convert';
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

  /// Taille maximale du journal : au-delà, on ne garde que la fin.
  static const _maxBytes = 200 * 1024;
  static int _writes = 0;
  static String? _lastMessage;
  static int _lastAt = 0;
  static int _repeats = 0;

  /// Vrai si l'app s'est fermée pendant une lecture lors de la session précédente.
  static bool crashedLastTime = false;

  static Future<void> init() async {
    try {
      final dir = await getApplicationSupportDirectory();
      final file = File('${dir.path}/diagnostic.log');
      if (file.existsSync() && file.lengthSync() > _maxBytes) _trim(file);
      _file = file;
      _marker = File('${dir.path}/playing.marker');
      crashedLastTime = _marker!.existsSync();
      if (crashedLastTime) log('⚠ La session précédente s\'est arrêtée pendant la lecture.');
      if (crashedLastTime) _marker!.deleteSync();
    } catch (_) {
      // Pas de journal possible : tant pis, l'app fonctionne quand même.
    }
  }

  /// Pour les tests : écrire dans ce fichier.
  @visibleForTesting
  static void useFile(File f) {
    _file = f;
    _writes = 0;
    _lastMessage = null;
  }

  static void log(String message) {
    // Jamais de clé TorBox (ou autre) dans le journal : il est copié, collé, envoyé.
    message = LinkSecrets.redact(message);
    final now = DateTime.now().millisecondsSinceEpoch;
    // Le même message répété (ex. avertissement audio du lecteur) : écrit une
    // fois par minute au plus, pour ne pas solliciter le disque en boucle.
    if (message == _lastMessage && now - _lastAt < 60000) {
      _repeats++;
      return;
    }
    final repeated = _repeats > 0 && _lastMessage != null ? '(message précédent répété $_repeats fois)\n' : '';
    _lastMessage = message;
    _lastAt = now;
    _repeats = 0;
    final line = '$repeated${DateTime.now().toIso8601String().substring(0, 19)} $message\n';
    debugPrint(line.trimRight());
    try {
      final f = _file;
      if (f == null) return;
      f.writeAsStringSync(line, mode: FileMode.append, flush: true);
      // Plafond vérifié aussi pendant la session (pas seulement au démarrage).
      if (++_writes % 100 == 0 && f.lengthSync() > _maxBytes) _trim(f);
    } catch (_) {
      // Le journal ne peut pas noter ses propres erreurs : ligne perdue, l'app continue.
    }
  }

  /// Lit le journal même si une ligne a été coupée en plein caractère
  /// (app fermée brutalement pendant une écriture).
  static String _readText(File f) => utf8.decode(f.readAsBytesSync(), allowMalformed: true);

  /// Ne garde que la fin du journal, à partir d'un début de ligne.
  static void _trim(File f) {
    final text = _readText(f);
    var tail = text.substring(text.length - _maxBytes ~/ 2);
    final nl = tail.indexOf('\n');
    if (nl >= 0) tail = tail.substring(nl + 1);
    f.writeAsStringSync(tail);
  }

  /// À appeler à l'ouverture / fermeture du lecteur.
  static void playing(bool value) {
    try {
      if (value) {
        _marker?.writeAsStringSync('1', flush: true);
      } else if (_marker?.existsSync() ?? false) {
        _marker!.deleteSync();
      }
    } catch (_) {
      // Marqueur de lancement non écrit : seul le message « l'app s'est fermée » en dépend.
    }
  }

  static String read() {
    try {
      final f = _file;
      return f == null || !f.existsSync() ? '' : _readText(f);
    } catch (_) {
      return '';
    }
  }

  static void clear() {
    try {
      _file?.writeAsStringSync('');
    } catch (_) {
      // Fichier du journal verrouillé : il sera réduit au prochain lancement.
    }
  }
}
