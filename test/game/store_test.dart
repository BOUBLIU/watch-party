import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:watch_party/game/engine.dart';
import 'package:watch_party/game/store.dart';

void main() {
  late Directory dir;
  var today = DateTime(2026, 12, 1, 20);
  setUp(() => dir = Directory.systemTemp.createTempSync('jeu'));
  tearDown(() => dir.deleteSync(recursive: true));

  GameStore store() => GameStore(File('${dir.path}/choupiflix-jeu.json'), clock: () => today);

  GameEngine engine(GameStore s) => GameEngine(data: s.load());

  test('une copie datée par jour, les 7 dernières gardées', () {
    var s = store();
    final e = engine(s)..ensurePlayer('a', 'Boub');
    s.saveNow(e.data); // premier enregistrement : rien à copier encore
    for (var i = 0; i < 10; i++) {
      today = DateTime(2026, 12, 2 + i, 21);
      s = store();
      final e2 = engine(s)..ensurePlayer('p$i', 'P$i');
      s.saveNow(e2.data);
      s.saveNow(e2.data); // deux fois le même jour : une seule copie
    }
    final b = s.backups();
    expect(b.length, GameStore.keepBackups);
    expect(b.first.date, DateTime(2026, 12, 11));
    expect(b.last.date, DateTime(2026, 12, 5));
  });

  test('fichier abîmé : gardé à côté, dernière copie lisible rechargée, avec un message', () {
    today = DateTime(2026, 12, 1, 20);
    var s = store();
    var e = engine(s)..ensurePlayer('a', 'Boub');
    s.saveNow(e.data);
    today = DateTime(2026, 12, 2, 20);
    s = store();
    e = engine(s)..ensurePlayer('b', 'Léa');
    s.saveNow(e.data); // copie du 02/12 (avec Boub seul)

    File('${dir.path}/choupiflix-jeu.json').writeAsStringSync('{"players": [ tronqu');
    s = store();
    final data = s.load();
    expect(data.players.keys, ['a'], reason: 'copie du 02/12');
    expect(s.warning, contains('illisible'));
    expect(s.warning, contains('02/12/2026'));
    final aside = dir.listSync().whereType<File>().where((f) => f.path.contains('illisible')).toList();
    expect(aside, hasLength(1));
    expect(aside.single.readAsStringSync(), contains('tronqu'), reason: 'l\'original n\'est jamais écrasé');

    // L'enregistrement suivant n'écrase pas la copie abîmée.
    s.saveNow(data);
    expect(aside.single.existsSync(), isTrue);
  });

  test('aucune sauvegarde lisible : départ de zéro, mais jamais en silence', () {
    File('${dir.path}/choupiflix-jeu.json').writeAsStringSync('pas du json');
    final s = store();
    expect(s.load().players, isEmpty);
    expect(s.warning, contains('repart de zéro'));
  });

  test('premier lancement : pas de message', () {
    final s = store();
    expect(s.load().players, isEmpty);
    expect(s.warning, isNull);
  });

  test('export puis import : l\'historique actuel est gardé à côté', () {
    final s = store();
    final e = engine(s)..ensurePlayer('a', 'Boub');
    s.saveNow(e.data);
    final out = s.export(e.data, File('${dir.path}/exports/${s.exportName()}'));

    e.ensurePlayer('b', 'Léa');
    s.saveNow(e.data);
    e.restore(s.import(out));
    expect(e.data.players.keys, ['a']);
    expect(store().load().players.keys, ['a'], reason: 'importé sur disque');
    expect(dir.listSync().whereType<File>().where((f) => f.path.contains('avant-import')), hasLength(1));

    final junk = File('${dir.path}/autre.json')..writeAsStringSync('{"x": 1}');
    expect(() => s.import(junk), throwsFormatException);
  });
}
