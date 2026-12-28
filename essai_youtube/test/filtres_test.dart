import 'dart:convert';
import 'dart:io';

import 'package:essai_youtube/filtres.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const _a = '11111111-1111-1111-1111-111111111111';
const _b = '22222222-2222-2222-2222-222222222222';
const _commit = '1fa52935f7f2c05f6940652bbd65f665275aab63';

/// Un faux fichier uBlock : même forme que les vrais, qui finissent tous par
/// l'identifiant partagé.
String _faux(String nom, [String id = _a]) => '(function($nom){/* $nom — é */})("$id");\n\nvoid 0;\n';

void main() {
  late Directory dossier;
  late File fichier;

  setUp(() {
    dossier = Directory.systemTemp.createTempSync('filtres');
    fichier = File('${dossier.path}/filtres.js');
  });
  tearDown(() => dossier.deleteSync(recursive: true));

  MockClient client({String commit = _commit, Map<String, String>? remplace, int code = 200, List<Uri>? vus}) =>
      MockClient((r) async {
        vus?.add(r.url);
        if (r.url.host == 'api.github.com') return http.Response(commit, 200);
        final nom = r.url.pathSegments.last;
        final corps = remplace?[nom] ?? _faux(nom.replaceAll(RegExp('[^a-z]'), ''));
        return http.Response.bytes(utf8.encode(corps), code);
      });

  test('assemble début, filtres, fin, dans cet ordre', () {
    final s = assembler(_faux('debut'), _faux('milieu'), _faux('fin'));
    expect(s.indexOf('(debut)'), lessThan(s.indexOf('(milieu)')));
    expect(s.indexOf('(milieu)'), lessThan(s.indexOf('(fin)')));
  });

  test('refuse des fichiers de versions différentes', () {
    expect(() => assembler(_faux('a'), _faux('b', _b), _faux('c')), throwsA(isA<FiltresInvalides>()));
  });

  test('refuse un fichier sans identifiant (page d\'erreur, téléchargement coupé)', () {
    expect(() => assembler(_faux('a'), '(function(', _faux('c')), throwsA(isA<FiltresInvalides>()));
  });

  test('télécharge les trois fichiers du même commit, puis les relit', () async {
    final vus = <Uri>[];
    final depot = DepotFiltres(fichier, client(vus: vus));
    final f = await depot.telecharger();
    expect(f.commit, _commit);
    final fichiers = vus.where((u) => u.host == 'raw.githubusercontent.com').toList();
    expect(fichiers.map((u) => u.pathSegments.last).toSet(), {
      'scriptlet-begin.js',
      'ublock-filters.js',
      'scriptlet-end.js',
    });
    expect(fichiers.every((u) => u.path.contains('/$_commit/')), isTrue);
    final relu = await depot.lire();
    expect(relu!.commit, f.commit);
    expect(relu.script, f.script);
  });

  test('un téléchargement raté laisse les anciens filtres en place', () async {
    final ancien = await DepotFiltres(fichier, client()).telecharger();
    await expectLater(DepotFiltres(fichier, client(code: 404)).telecharger(), throwsA(isA<FiltresInvalides>()));
    await expectLater(
      DepotFiltres(fichier, client(remplace: {'scriptlet-end.js': _faux('fin', _b)})).telecharger(),
      throwsA(isA<FiltresInvalides>()),
    );
    await expectLater(
      DepotFiltres(fichier, MockClient((_) async => throw const SocketException('hors ligne'))).telecharger(),
      throwsA(isA<FiltresInvalides>()),
    );
    expect((await DepotFiltres(fichier, client()).lire())!.script, ancien.script);
  });

  test('refuse un commit qui n\'en est pas un', () {
    expect(DepotFiltres(fichier, client(commit: '<html>')).telecharger(), throwsA(isA<FiltresInvalides>()));
  });

  test('rien de gardé, ou fichier abîmé : null', () async {
    final depot = DepotFiltres(fichier, client());
    expect(await depot.lire(), isNull);
    fichier.writeAsStringSync('n\'importe quoi');
    expect(await depot.lire(), isNull);
    final bon = await depot.telecharger();
    fichier.writeAsStringSync(fichier.readAsStringSync().substring(0, bon.script.length ~/ 2));
    expect(await depot.lire(), isNull, reason: 'coupé en plein milieu');
  });
}
