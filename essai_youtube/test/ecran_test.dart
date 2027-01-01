import 'dart:io';

import 'package:essai_youtube/ecran.dart';
import 'package:essai_youtube/journal.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:youtube/youtube.dart';

class FauxDepot implements DepotFiltres {
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i); // Le reste ne sert pas à cet écran.

  FauxDepot({this.garde});
  Filtres? garde;
  bool enPanne = false;
  int telechargements = 0;

  @override
  Future<Filtres?> lire() async => garde;
  @override
  Future<Filtres> telecharger({bool memeEcartes = false}) async {
    telechargements++;
    if (enPanne) throw FiltresInvalides('pas de réseau');
    return garde = Filtres('c$telechargements'.padRight(40, '0'), 'script $telechargements');
  }
}

void main() {
  late Directory dossier;
  late Journal journal;
  final ouvertes = <String>[];

  setUp(() {
    dossier = Directory.systemTemp.createTempSync('ecran');
    journal = Journal(File('${dossier.path}/journal.txt'));
    ouvertes.clear();
  });
  tearDown(() => dossier.deleteSync(recursive: true));

  Future<void> monter(WidgetTester t, FauxDepot depot) async {
    await t.pumpWidget(
      MaterialApp(
        home: EcranEssai(
          depot: depot,
          journal: journal,
          page: (filtres, demande) {
            ouvertes.add('${demande.id} avec ${filtres.script}');
            return Text('page ${demande.id}');
          },
        ),
      ),
    );
    await t.pumpAndSettle();
  }

  Future<void> coller(WidgetTester t, String lien) async {
    await t.enterText(find.byType(TextField), lien);
    await t.tap(find.text('Ouvrir'));
    await t.pumpAndSettle();
  }

  testWidgets('premier lancement : télécharge les filtres puis ouvre la vidéo collée', (t) async {
    final depot = FauxDepot();
    await monter(t, depot);
    expect(depot.telechargements, 1);
    await coller(t, 'https://youtu.be/aqz-KE-bpKQ');
    expect(find.text('page aqz-KE-bpKQ'), findsOneWidget);
    expect(ouvertes.last, 'aqz-KE-bpKQ avec script 1');
  });

  testWidgets('filtres déjà là : pas de téléchargement', (t) async {
    final depot = FauxDepot(garde: Filtres('a' * 40, 'gardé'));
    await monter(t, depot);
    expect(depot.telechargements, 0);
  });

  testWidgets('sans réseau au premier lancement : message, aucune page, puis « Réessayer »', (t) async {
    final depot = FauxDepot()..enPanne = true;
    await monter(t, depot);
    expect(find.textContaining('pas de réseau'), findsOneWidget);
    await coller(t, 'aqz-KE-bpKQ');
    expect(ouvertes, isEmpty, reason: 'jamais de page sans filtre');
    depot.enPanne = false;
    await t.tap(find.text('Réessayer'));
    await t.pumpAndSettle();
    expect(find.text('page aqz-KE-bpKQ'), findsOneWidget);
  });

  testWidgets('mise à jour des filtres ratée : on continue avec les anciens', (t) async {
    final depot = FauxDepot(garde: Filtres('a' * 40, 'gardé'));
    await monter(t, depot);
    await coller(t, 'aqz-KE-bpKQ');
    depot.enPanne = true;
    await t.tap(find.byTooltip('Mettre à jour les filtres'));
    await t.pump();
    expect(find.textContaining('pas de réseau'), findsOneWidget);
    expect(find.text('page aqz-KE-bpKQ'), findsOneWidget);
    expect(ouvertes.last, endsWith('gardé'));
  });

  testWidgets('lien qui n\'est pas de YouTube : message, aucune page', (t) async {
    await monter(t, FauxDepot());
    await coller(t, 'https://vimeo.com/123');
    expect(find.text('Ce lien n\'est pas une vidéo YouTube.'), findsOneWidget);
    expect(ouvertes, isEmpty);
  });

  testWidgets('le bilan s\'affiche et suit le journal', (t) async {
    await monter(t, FauxDepot());
    expect(find.text('0 vidéo · 0 pub · 0 échec'), findsOneWidget);
    journal
      ..noter('video', 'aqz-KE-bpKQ')
      ..noter('video', 'aqz-KE-bpKQ')
      ..noter('pub', 'aqz-KE-bpKQ');
    await t.pump();
    expect(find.text('2 vidéos · 1 pub · 0 échec'), findsOneWidget);
  });

  group('sur un téléphone', () {
    const android = TargetPlatformVariant({TargetPlatform.android});

    testWidgets('tout tient en largeur, page comprise', variant: android, (t) async {
      t.view
        ..physicalSize = const Size(320, 640)
        ..devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await monter(t, FauxDepot());
      await coller(t, 'https://youtu.be/aqz-KE-bpKQ');
      expect(find.text('page aqz-KE-bpKQ'), findsOneWidget);
      expect(t.takeException(), isNull);
      // La police des tests est bien plus large que la vraie.
      expect(t.getSize(find.byType(TextField)).width, greaterThan(150));
    });

    testWidgets('le journal s\'affiche dans l\'app', variant: android, (t) async {
      await monter(t, FauxDepot());
      await t.tap(find.byTooltip('Voir le journal'));
      await t.pumpAndSettle();
      expect(find.text('Rien pour l\'instant.'), findsOneWidget);
      await t.tap(find.text('Fermer'));
      await t.pumpAndSettle();
      journal.noter('pub', 'aqz-KE-bpKQ');
      await t.tap(find.byTooltip('Voir le journal'));
      await t.pumpAndSettle();
      expect(find.textContaining('| pub | aqz-KE-bpKQ'), findsOneWidget);
    });
  });
}
