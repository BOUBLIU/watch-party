import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:watch_party/services/diag.dart';

void main() {
  late Directory dir;
  late File file;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('diag');
    file = File('${dir.path}/diagnostic.log');
    Diag.useFile(file);
  });
  tearDown(() => dir.delete(recursive: true));

  test('le journal ne dépasse jamais ~200 Ko, même pendant une longue session', () {
    for (var i = 0; i < 20000; i++) {
      Diag.log('message numéro $i avec un peu de texte pour remplir la ligne');
    }
    expect(file.lengthSync(), lessThan(220 * 1024));
    expect(file.readAsStringSync(), contains('message numéro 19999'));
  });

  test('un même message répété n\'est écrit qu\'une fois par minute', () {
    for (var i = 0; i < 5000; i++) {
      Diag.log('mpv warn ao/wasapi: Under-run');
    }
    Diag.log('autre chose');
    final text = file.readAsStringSync();
    expect('Under-run'.allMatches(text).length, 1);
    expect(text, contains('répété 4999 fois'));
  });

  test('journal abîmé (caractère coupé) : toujours lisible et réduit', () {
    file.writeAsBytesSync([...List.filled(300 * 1024, 0x61), 0x0A, 0xC3]);
    Diag.useFile(file);
    for (var i = 0; i < 100; i++) {
      Diag.log('ligne $i');
    }
    expect(file.lengthSync(), lessThan(220 * 1024));
    expect(Diag.read(), contains('ligne 99'));
  });
}
