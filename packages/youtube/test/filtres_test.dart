import 'dart:convert';
import 'dart:io';

import 'package:youtube/src/filtres.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'faux_ubol.dart';

const _b = '22222222-2222-2222-2222-222222222222';
const _commit = '1fa52935f7f2c05f6940652bbd65f665275aab63';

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
        final corps = remplace?[nom] ?? fauxFichier(r.url.path);
        return http.Response.bytes(utf8.encode(corps), code);
      });

  test('assemble début, filtres, fin, dans cet ordre', () {
    final s = assembler(fauxScript('debut'), fauxScript('milieu'), fauxScript('fin'));
    expect(s.indexOf('(debut)'), lessThan(s.indexOf('(milieu)')));
    expect(s.indexOf('(milieu)'), lessThan(s.indexOf('(fin)')));
  });

  test('refuse des fichiers de versions différentes', () {
    expect(() => assembler(fauxScript('a'), fauxScript('b', _b), fauxScript('c')), throwsA(isA<FiltresInvalides>()));
  });

  test('refuse un fichier sans identifiant (page d\'erreur, téléchargement coupé)', () {
    expect(() => assembler(fauxScript('a'), '(function(', fauxScript('c')), throwsA(isA<FiltresInvalides>()));
  });

  test('télécharge tout au même commit, sépare les deux mondes, puis relit pareil', () async {
    final vus = <Uri>[];
    final depot = DepotFiltres(fichier, client(vus: vus));
    final f = await depot.telecharger();
    expect(f.commit, _commit);
    final fichiers = vus.where((u) => u.host == 'raw.githubusercontent.com').map((u) => u.path).toList();
    expect(fichiers.every((c) => c.contains('/$_commit/')), isTrue);
    expect(fichiers.map((c) => c.split('/scripting/').last).toSet(), {
      for (final monde in ['main', 'isolated'])
        for (final nom in ['scriptlet-begin', 'ublock-filters', 'scriptlet-end']) 'scriptlet/$monde/$nom.js',
      'specific/ublock-filters.json',
      'specific/easylist.json',
    });
    expect(f.script, allOf(contains('main_ublockfiltersjs'), isNot(contains('isolated_'))));
    expect(f.isole, allOf(contains('isolated_ublockfiltersjs'), contains('.pub'), isNot(contains('main_'))));
    final relu = await depot.lire();
    expect((relu!.commit, relu.script, relu.isole), (f.commit, f.script, f.isole));
  });

  test('GitHub limite cette adresse internet (téléphones en 4G) : le commit vient d\'ailleurs', () async {
    final limite = MockClient((r) async {
      if (r.url.host == 'api.github.com') return http.Response('rate limit exceeded', 403);
      if (r.url.host != 'github.com') return http.Response.bytes(utf8.encode(fauxFichier(r.url.path)), 200);
      return http.Response(
        '001e# service=git-upload-pack\n00000159${'b' * 40} HEAD\x00multi_ack symref=HEAD:refs/heads/main\n'
        '003f${'c' * 40} refs/heads/autre\n003d$_commit refs/heads/main\n0000',
        200,
      );
    });
    expect((await DepotFiltres(fichier, limite).telecharger()).commit, _commit);
  });

  test('filtres gardés par une ancienne version (sans le monde isolé) : à retélécharger', () async {
    final trois = [
      for (final n in ['a', 'b', 'c']) fauxScript(n),
    ].join('\n');
    fichier.writeAsStringSync('// uBOL-home $_commit\n$trois');
    expect(await DepotFiltres(fichier, client()).lire(), isNull);
  });

  test('un téléchargement raté laisse les anciens filtres en place', () async {
    final ancien = await DepotFiltres(fichier, client()).telecharger();
    await expectLater(DepotFiltres(fichier, client(code: 404)).telecharger(), throwsA(isA<FiltresInvalides>()));
    await expectLater(
      DepotFiltres(fichier, client(remplace: {'scriptlet-end.js': fauxScript('fin', _b)})).telecharger(),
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
    final entier = fichier.readAsStringSync();
    for (final longueur in [bon.script.length ~/ 2, bon.script.length + 60, entier.length - 20]) {
      fichier.writeAsStringSync(entier.substring(0, longueur));
      expect(await depot.lire(), isNull, reason: 'coupé à $longueur');
    }
  });

  group('filtres précédents', () {
    const autre = '2fa52935f7f2c05f6940652bbd65f665275aab63';
    const encore = '3fa52935f7f2c05f6940652bbd65f665275aab63';

    /// Une version dont le contenu change avec [marque].
    MockClient version(String commit, String marque) =>
        client(commit: commit, remplace: {'ublock-filters.js': fauxScript('filtres$marque')});

    test('une nouvelle version garde l\'ancienne, et on peut y revenir', () async {
      final un = await DepotFiltres(fichier, version(_commit, 'A')).telecharger();
      final depot = DepotFiltres(fichier, version(autre, 'B'));
      expect(await depot.peutRevenir(), isFalse, reason: 'une seule version connue');
      await depot.telecharger();
      expect(await depot.peutRevenir(), isTrue);
      expect((await depot.revenir())!.script, un.script);
      expect((await depot.lire())!.script, un.script, reason: 'gardé après un redémarrage');
      expect(await depot.peutRevenir(), isFalse);
    });

    test('même contenu : l\'ancienne version n\'est pas perdue', () async {
      final un = await DepotFiltres(fichier, version(_commit, 'A')).telecharger();
      await DepotFiltres(fichier, version(autre, 'B')).telecharger();
      final depot = DepotFiltres(fichier, version(encore, 'B'));
      expect((await depot.telecharger()).commit, encore);
      expect((await depot.revenir())!.script, un.script);
    });

    test('seules les règles de masquage changent : c\'est aussi une nouvelle version', () async {
      final un = await DepotFiltres(fichier, version(_commit, 'A')).telecharger();
      final liste = fausseListe(
        ['.neuve'],
        {
          'youtube.com': [0],
        },
      );
      final depot = DepotFiltres(
        fichier,
        client(commit: autre, remplace: {'ublock-filters.js': fauxScript('filtresA'), 'easylist.json': liste}),
      );
      expect((await depot.telecharger()).isole, contains('.neuve'));
      expect((await depot.revenir())!.isole, un.isole);
    });

    test('la mise à jour automatique ne remet pas les filtres écartés, la manuelle si', () async {
      final un = await DepotFiltres(fichier, version(_commit, 'A')).telecharger();
      final depot = DepotFiltres(fichier, version(autre, 'B'));
      final deux = await depot.telecharger();
      await depot.revenir();
      expect((await depot.telecharger()).script, un.script);
      expect((await depot.lire())!.script, un.script);
      expect((await depot.telecharger(memeEcartes: true)).script, deux.script);
      expect((await depot.telecharger()).script, deux.script, reason: 'plus écartés');
    });

    test('filtres abîmés : les précédents servent en attendant', () async {
      final un = await DepotFiltres(fichier, version(_commit, 'A')).telecharger();
      final depot = DepotFiltres(fichier, version(autre, 'B'));
      await depot.telecharger();
      fichier.writeAsStringSync('n\'importe quoi');
      expect((await depot.lire())!.script, un.script);
    });

    test('rien de précédent : revenir ne change rien', () async {
      final un = await DepotFiltres(fichier, client()).telecharger();
      final depot = DepotFiltres(fichier, client());
      expect(await depot.revenir(), isNull);
      expect((await depot.lire())!.script, un.script);
    });
  });

  test('à revérifier après un jour, même quand rien n\'a changé', () async {
    final depot = DepotFiltres(fichier, client());
    expect(await depot.aVerifier(), isTrue);
    await depot.telecharger();
    expect(await depot.aVerifier(), isFalse);
    fichier.setLastModifiedSync(DateTime.now().subtract(const Duration(hours: 25)));
    expect(await depot.aVerifier(), isTrue);
    await depot.telecharger();
    expect(await depot.aVerifier(), isFalse);
  });

  test('sur un téléphone, masque aussi ce qui est propre à la version mobile', () async {
    final liste = fausseListe(
      ['.www', '.mobile'],
      {
        'youtube.com': [0],
        'm.youtube.com': [1],
      },
    );
    Future<String> isole({required bool mobile}) async =>
        (await DepotFiltres(fichier, client(remplace: {'easylist.json': liste}), mobile: mobile).telecharger()).isole;
    expect(await isole(mobile: true), contains('".mobile"'));
    expect(await isole(mobile: false), isNot(contains('".mobile"')));
  });
}
