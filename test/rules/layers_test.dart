import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Les règles de rangement de CLAUDE.md, vérifiées à chaque construction.
///
/// - `game/` ne dépend que de lui-même (et de Dart) : les règles du jeu se
///   testent sans réseau ni écran ;
/// - `services/` ne dépend jamais de `sync/`, `room/` ni `ui/` ;
/// - `sync/` ne dépend jamais de `room/` ni `ui/`.
void main() {
  /// Imports internes de chaque fichier de [dir], chemins relatifs à `lib/`.
  Map<String, List<String>> importsOf(String dir) {
    final out = <String, List<String>>{};
    final import = RegExp(r"^(?:import|export)\s+'([^']+)'", multiLine: true);
    for (final f in Directory('lib/$dir').listSync(recursive: true).whereType<File>()) {
      if (!f.path.endsWith('.dart')) continue;
      final here = f.absolute.parent.uri;
      out[f.path] = [
        for (final m in import.allMatches(f.readAsStringSync()))
          if (!m.group(1)!.startsWith('dart:'))
            if (m.group(1)!.startsWith('package:watch_party/'))
              m.group(1)!.substring('package:watch_party/'.length)
            else if (!m.group(1)!.startsWith('package:'))
              here.resolve(m.group(1)!).path.split('/lib/').last,
      ];
    }
    return out;
  }

  void expectNone(String dir, bool Function(String target) forbidden, String rule) {
    final bad = [
      for (final e in importsOf(dir).entries)
        for (final t in e.value)
          if (forbidden(t)) '${e.key} → $t',
    ];
    expect(bad, isEmpty, reason: rule);
  }

  bool under(String t, List<String> dirs) => dirs.any((d) => t.startsWith('$d/'));

  test('game/ ne dépend que de lui-même', () {
    expectNone('game', (t) => !t.startsWith('game/'), 'game/ : règles du jeu sans réseau, écran ni services');
  });

  test('services/ ne dépend ni du salon ni des écrans', () {
    expectNone(
      'services',
      (t) => under(t, ['sync', 'room', 'ui']) || t == 'room_controller.dart' || t == 'main.dart',
      'services/ ne dépend jamais de sync/, room/ ni ui/ (CLAUDE.md)',
    );
  });

  test('sync/ ne dépend ni du contrôleur ni des écrans', () {
    expectNone(
      'sync',
      (t) => under(t, ['room', 'ui']) || t == 'room_controller.dart' || t == 'main.dart',
      'sync/ : le réseau du salon ne dépend pas des écrans',
    );
  });
}
