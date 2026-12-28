import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:youtube/youtube.dart';

import 'faux_navigateur.dart';

void main() {
  late FauxNavigateur faux;
  late Navigateur navigateur;
  late List<String> pannes;
  final suspendu = ValueNotifier(false);
  const windows = TargetPlatformVariant({TargetPlatform.windows});
  final filtres = Filtres('essai', '/* filtres */', isole: '/* isolé */');

  Future<void> ouvrir(WidgetTester t, {String? id}) async {
    faux = FauxNavigateur();
    navigateur = (await Navigateur.creer('/essai'))!;
    pannes = [];
    suspendu.value = false;
    await t.pumpWidget(
      PageYoutube(
        navigateur: navigateur,
        filtres: filtres,
        demande: (id: id, numero: 1),
        suspendu: suspendu,
        onPanne: pannes.add,
      ),
    );
    await t.pump();
  }

  testWidgets('ouvre l\'accueil avec les filtres, et sans rien écouter', variant: windows, (t) async {
    await ouvrir(t);
    final page = faux.dernierePage;
    expect((page['initialUrlRequest'] as Map)['url'], 'https://www.youtube.com');
    final scripts = (page['initialUserScripts'] as List).cast<Map>();
    expect(scripts.map((s) => (s['source'], (s['contentWorld'] as Map)['name'])), [
      ('/* filtres */', 'page'),
      ('/* isolé */', 'filtres'),
    ]);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('refermée : la page est détruite', variant: windows, (t) async {
    await ouvrir(t);
    await t.pumpWidget(const SizedBox());
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    expect((faux.creees, faux.detruites), (1, 1));
  });

  testWidgets('suspendue : tout s\'arrête, pub comprise, tant que ça dure', variant: windows, (t) async {
    await ouvrir(t);
    var n = faux.appels.length;
    suspendu.value = true;
    await t.pump();
    final [script] = faux.scripts(n);
    expect(script, contains("querySelectorAll('video, audio')"));
    expect(script, isNot(contains('horsVideo')), reason: 'une pub s\'arrête aussi');
    n = faux.appels.length;
    await t.pump(const Duration(seconds: 3));
    expect(faux.scripts(n), hasLength(3), reason: 'redemandé si la page a changé');
    suspendu.value = false;
    n = faux.appels.length;
    await t.pump(const Duration(seconds: 3));
    expect(faux.scripts(n).where((s) => s.contains('.pause()')), isEmpty);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('suspendue avant d\'être prête : ne joue pas en arrivant', variant: windows, (t) async {
    faux = FauxNavigateur();
    suspendu.value = true;
    await t.pumpWidget(
      PageYoutube(
        navigateur: (await Navigateur.creer('/essai'))!,
        filtres: filtres,
        demande: (id: 'aqz-KE-bpKQ', numero: 1),
        suspendu: suspendu,
      ),
    );
    await t.pump();
    expect(faux.scripts(), isNotEmpty);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('la page plante : signalé une fois refermable', variant: windows, (t) async {
    await ouvrir(t);
    await faux.evenement('onWebContentProcessDidTerminate', {});
    await faux.evenement('onRenderProcessGone', {'didCrash': true});
    expect(pannes, hasLength(2));
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('pas de connexion : signalé ; page abandonnée en route : non', variant: windows, (t) async {
    await ouvrir(t);
    Future<void> erreur(int type) => faux.evenement('onReceivedError', {
      'request': {'url': 'https://www.youtube.com/', 'isForMainFrame': true},
      'error': {'type': type, 'description': ''},
    });
    await erreur(14); // annulée
    expect(pannes, isEmpty);
    await erreur(13); // adresse introuvable
    expect(pannes.single, contains('connexion internet'));
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('le navigateur ne s\'ouvre pas : signalé au bout de 30 s', variant: windows, (t) async {
    faux = FauxNavigateur()..muet = true;
    pannes = [];
    await t.pumpWidget(
      PageYoutube(
        navigateur: (await Navigateur.creer('/essai'))!,
        filtres: filtres,
        demande: (id: null, numero: 1),
        onPanne: pannes.add,
      ),
    );
    await t.pump();
    await t.pump(PageYoutube.ouvertureMax);
    expect(pannes, hasLength(1));
    await t.pumpWidget(const SizedBox());
  });
}
