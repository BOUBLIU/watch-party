import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:youtube/youtube.dart';

import 'faux_navigateur.dart';
import 'faux_ubol.dart';

const _utf8 = {'content-type': 'text/plain; charset=utf-8'};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dossier;
  late FauxNavigateur faux;
  late int demarrages;
  final notes = <String>[];

  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    dossier = Directory.systemTemp.createTempSync('session');
    faux = FauxNavigateur();
    demarrages = 0;
    notes.clear();
  });
  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    dossier.deleteSync(recursive: true);
  });

  http.Client client(String marque) => MockClient(
    (r) async => r.url.host == 'api.github.com'
        ? http.Response(marque * 40, 200)
        : http.Response(fauxFichier(r.url.path, marque: marque), 200, headers: _utf8),
  );
  final horsLigne = MockClient((_) async => throw const SocketException('hors ligne'));

  SessionYoutube session(http.Client c, {Future<void> Function()? moteur}) => SessionYoutube(
    dossier: () async => dossier,
    client: c,
    demarrerMoteur: moteur ?? () async => demarrages++,
    noter: notes.add,
  );

  test('rien ne démarre avant ouvrir()', () async {
    final s = session(client('a'));
    await pumpEventQueue();
    expect((demarrages, faux.appels.length, dossier.listSync().length), (0, 0, 0));
    await s.ouvrir();
    expect((demarrages, s.prete, s.panne), (1, true, null));
    s.dispose();
  });

  test('WebView2 absent : un message, puis ça repart une fois installé', () async {
    faux.version = null;
    final s = session(client('a'));
    await s.ouvrir();
    expect(s.panne, contains('WebView2'));
    expect(s.prete, isFalse);
    faux.version = '140.0';
    await s.ouvrir();
    expect((s.panne, s.prete), (null, true));
    s.dispose();
  });

  test('le plugin ne se charge pas : un message', () async {
    final s = session(client('a'), moteur: () async => throw StateError('dll absente'));
    await s.ouvrir();
    expect(s.panne, isNotNull);
    expect(notes.single, contains('dll absente'));
    s.dispose();
  });

  test('premiers filtres impossibles à télécharger : un message, puis réessai', () async {
    final s = session(horsLigne);
    await s.ouvrir();
    expect(s.panne, contains('filtres'));
    expect(s.prete, isFalse);
    s.dispose();
    final s2 = session(client('a'));
    await s2.ouvrir();
    expect(s2.prete, isTrue);
    s2.dispose();
  });

  test('mise à jour quotidienne ratée : la page s\'ouvre avec les filtres d\'avant', () async {
    final un = session(client('a'));
    await un.ouvrir();
    un.dispose();
    File('${dossier.path}/filtres.js').setLastModifiedSync(DateTime.now().subtract(const Duration(days: 2)));
    final s = session(horsLigne);
    await s.ouvrir();
    expect((s.prete, s.filtres!.commit), (true, 'a' * 40));
    while (s.avis == null) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(s.avis, contains('ceux d\'avant'));
    s.dispose();
  });

  test('mettre à jour puis revenir : la page est recréée à chaque fois', () async {
    final un = session(client('a'));
    await un.ouvrir();
    un.dispose();
    final s = session(client('b'));
    await s.ouvrir();
    final v = s.version;
    expect(s.peutRevenir, isFalse);
    await s.mettreAJour();
    expect((s.filtres!.commit, s.version, s.peutRevenir), ('b' * 40, v + 1, true));
    await s.revenir();
    expect((s.filtres!.commit, s.version, s.peutRevenir), ('a' * 40, v + 2, false));
    s.dispose();
  });

  test('filtres précédents bloqués par le disque : un avis, la page reste', () async {
    final un = session(client('a'));
    await un.ouvrir();
    un.dispose();
    final s = session(client('b'));
    await s.ouvrir();
    await s.mettreAJour();
    // Un dossier à la place du fichier : impossible de l'écrire.
    Directory('${dossier.path}/filtres.js.ecartes/x').createSync(recursive: true);
    await s.revenir();
    expect((s.panne, s.prete), (null, true));
    expect(s.avis, contains('impossible'));
    s.dispose();
  });

  test('après un plantage, le navigateur est recréé', () async {
    final s = session(client('a'));
    await s.ouvrir();
    final avant = s.navigateur;
    s.signalerPanne('La page YouTube a planté.');
    expect((s.prete, s.panne), (false, 'La page YouTube a planté.'));
    await s.ouvrir();
    expect(s.prete, isTrue);
    expect(s.navigateur, isNot(same(avant)));
    s.dispose();
  });

  test('refermée en plein démarrage : aucune erreur', () async {
    final s = session(client('a'));
    final f = s.ouvrir();
    s.dispose();
    await f;
  });
}
