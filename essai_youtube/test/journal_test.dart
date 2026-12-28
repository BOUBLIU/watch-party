import 'dart:io';

import 'package:essai_youtube/journal.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory dossier;
  setUp(() => dossier = Directory.systemTemp.createTempSync('journal'));
  tearDown(() => dossier.deleteSync(recursive: true));

  test('le bilan est gardé d\'un lancement à l\'autre', () {
    final f = File('${dossier.path}/sous/journal.txt');
    Journal(f, maintenant: () => DateTime(2026, 12, 28, 21, 3, 9))
      ..noter('video', 'aqz-KE-bpKQ')
      ..noter('pub', 'aqz-KE-bpKQ')
      ..noter('video', 'dQw4w9WgXcQ')
      ..noter('echec', 'dQw4w9WgXcQ', 'Vidéo privée');
    expect(f.readAsLinesSync().last, '2026-12-28 21:03:09 | echec | dQw4w9WgXcQ | Vidéo privée');
    final b = Journal(f).bilan.value;
    expect((b.videos, b.pubs, b.echecs), (2, 1, 1));
  });

  test('pas encore de journal : tout à zéro', () {
    final b = Journal(File('${dossier.path}/journal.txt')).bilan.value;
    expect((b.videos, b.pubs, b.echecs), (0, 0, 0));
  });
}
