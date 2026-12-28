import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// CLAUDE.md : « Pas de `catch (_) {}` sans commentaire qui le justifie. »
/// Une erreur avalée sans un mot cache les bugs : chaque `catch` vide dit
/// pourquoi on peut l'ignorer (ou écrit au journal).
void main() {
  test('aucun catch vide sans commentaire', () {
    final empty = RegExp(r'catch\s*\([^)]*\)\s*\{\s*\}');
    final bad = <String>[];
    for (final f in Directory('lib').listSync(recursive: true).whereType<File>()) {
      if (!f.path.endsWith('.dart')) continue;
      final text = f.readAsStringSync();
      for (final m in empty.allMatches(text)) {
        bad.add('${f.path}:${'\n'.allMatches(text.substring(0, m.start)).length + 1}');
      }
    }
    expect(bad, isEmpty, reason: 'Écrire dans le catch pourquoi l\'erreur est sans conséquence, ou la journaliser.');
  });
}
