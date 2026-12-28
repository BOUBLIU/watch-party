import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// L'onglet YouTube reste séparé du reste de l'app : un seul fichier le relie.
void main() {
  const tab = 'lib/ui/youtube/youtube_tab.dart';

  Iterable<File> files(String dir, String extension) =>
      Directory(dir)
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.endsWith(extension) && !f.path.contains('/build/'));
  String path(File f) => f.path.replaceAll('\\', '/');

  test('un seul fichier de Choupiflix importe le paquet youtube', () {
    // Directement, ou par son navigateur intégré.
    final import = RegExp(
      r'''^\s*(?:import|export)\s+['"](?:package:(?:youtube|flutter_inappwebview\w*)/|[^'"]*packages/youtube/)''',
      multiLine: true,
    );
    final found = [
      for (final dir in ['lib', 'test'])
        for (final f in files(dir, '.dart'))
          if (import.hasMatch(f.readAsStringSync())) path(f),
    ];
    expect(found, [tab], reason: 'seul l\'onglet connaît le paquet youtube (CLAUDE.md)');
  });

  test('le paquet youtube ne connaît rien de Choupiflix', () {
    final bad = [
      for (final f in files('packages/youtube/lib', '.dart'))
        for (final m in RegExp(
          r'''^\s*(?:import|export)\s+['"]([^'"]+)''',
          multiLine: true,
        ).allMatches(f.readAsStringSync()))
          if (m[1]!.startsWith('package:watch_party') || m[1]!.contains('../')) '${path(f)} → ${m[1]}',
    ];
    expect(bad, isEmpty);
  });

  test('aucun fichier d\'uBlock (GPL) dans le dépôt', () {
    final tracked = Process.runSync('git', ['ls-files']).stdout as String;
    final bad = [
      for (final line in tracked.split('\n'))
        if (RegExp(r'(ublock|scriptlet|filtres).*\.(js|precedents|ecartes)$', caseSensitive: false).hasMatch(line))
          line,
    ];
    expect(tracked, isNotEmpty);
    expect(bad, isEmpty, reason: 'chaque appareil les télécharge chez uBlock');
  });
}
