import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:watch_party/game/engine.dart';
import 'package:watch_party/game/model.dart';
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

  test('mode test : jamais de copie datée ni de rechargement de votre historique', () {
    today = DateTime(2026, 12, 1, 20);
    var real = store();
    final e = engine(real)..ensurePlayer('a', 'Boub');
    real.saveNow(e.data);
    today = DateTime(2026, 12, 2, 20);
    real = store();
    real.saveNow(engine(real).data); // copie datée du 02/12 (vraies données)

    final testFile = File('${dir.path}/choupiflix-jeu-test.json');
    var t = GameStore(testFile, clock: () => today, keepCopies: false);
    final te = GameEngine(data: t.load())..ensurePlayer('test-moi', 'Moi (test)');
    today = DateTime(2026, 12, 3, 20);
    t.saveNow(te.data);
    t.saveNow(te.data);
    // « Effacer les données de test » : on repart de zéro, pas de votre historique.
    t.delete();
    t = GameStore(testFile, clock: () => today, keepCopies: false);
    expect(t.load().players, isEmpty);
    expect(t.warning, isNull);
    // Les copies de l'historique n'ont pas bougé.
    expect(real.backups().map((b) => b.date), [DateTime(2026, 12, 2)]);
    expect(Directory('${dir.path}/choupiflix-jeu-test-sauvegardes').existsSync(), isFalse);
  });

  test('copie de test laissée par une ancienne version : mise de côté, jamais rechargée', () {
    bool foreign(GameData d) => d.players.containsKey('test-moi');
    today = DateTime(2026, 12, 1, 20);
    var real = GameStore(File('${dir.path}/choupiflix-jeu.json'), clock: () => today, isForeign: foreign);
    final e = GameEngine(data: real.load())..ensurePlayer('a', 'Boub');
    real.saveNow(e.data);
    today = DateTime(2026, 12, 2, 20);
    real.saveNow(e.data); // copie du 02/12 : vraie
    // Ancienne version : la copie du 03/12 contient les données de test.
    final polluted = File('${dir.path}/choupiflix-jeu-sauvegardes/choupiflix-jeu-2026-12-03.json');
    real.export(
      GameData()
        ..players['test-moi'] = (GameEngine(data: GameData())..ensurePlayer('test-moi', 'T')).data.players['test-moi']!,
      polluted,
    );
    File('${dir.path}/choupiflix-jeu.json').deleteSync();

    today = DateTime(2026, 12, 4, 20);
    real = GameStore(File('${dir.path}/choupiflix-jeu.json'), clock: () => today, isForeign: foreign);
    final back = real.load();
    expect(back.players.keys, ['a']);
    expect(real.warning, contains('02/12/2026'));
    expect(polluted.existsSync(), isFalse);
    expect(
      File('${dir.path}/choupiflix-jeu-sauvegardes/choupiflix-jeu-pas-a-vous-2026-12-03.json').existsSync(),
      isTrue,
    );
  });

  test('copie du jour impossible : le jeu s\'enregistre quand même, et le journal le dit', () {
    final logs = <String>[];
    final s = store()..onLog = logs.add;
    final e = engine(s)..ensurePlayer('a', 'Boub');
    s.saveNow(e.data);
    // Le dossier des copies ne peut pas être créé (un fichier porte son nom).
    File('${dir.path}/choupiflix-jeu-sauvegardes').writeAsStringSync('');
    today = DateTime(2026, 12, 2, 20);
    e.ensurePlayer('b', 'Léa');
    expect(s.saveNow(e.data), isTrue);
    expect(GameStore.read(File('${dir.path}/choupiflix-jeu.json')).players.keys, containsAll(['a', 'b']));
    expect(logs.single, startsWith('Jeu : copie du jour impossible'));
  });

  test('écriture bloquée (antivirus) : réessayée seule, prévenue au 3ᵉ échec d\'affilée', () async {
    final logs = <String>[];
    final warnings = <String>[];
    final s = GameStore(File('${dir.path}/choupiflix-jeu.json'), clock: () => today, retryDelay: Duration.zero)
      ..onLog = logs.add
      ..onSaveFailing = warnings.add;
    final e = engine(s)..ensurePlayer('a', 'Boub');
    // Le fichier temporaire ne peut pas être écrit : un dossier porte son nom.
    final blocker = Directory('${dir.path}/choupiflix-jeu.json.tmp')..createSync();
    expect(s.saveNow(e.data), isFalse);
    expect(warnings, isEmpty);
    await Future<void>.delayed(const Duration(milliseconds: 50)); // 2ᵉ et 3ᵉ essais
    expect(warnings, hasLength(1));
    expect(warnings.single, contains('3 essais ratés'));
    expect(logs.where((l) => l.startsWith('Jeu : sauvegarde impossible')), isNotEmpty);
    expect(logs.join(), isNot(contains(dir.path)), reason: 'pas de chemin (nom de session) au journal');

    blocker.deleteSync();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(GameStore.read(File('${dir.path}/choupiflix-jeu.json')).players.keys, ['a']);
    expect(logs.last, startsWith('Jeu : sauvegarde réussie après'));
    s.delete(); // plus d'essai en attente
  });
}
