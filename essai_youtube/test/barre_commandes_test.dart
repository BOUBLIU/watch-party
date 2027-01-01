import 'package:essai_youtube/barre_commandes.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:youtube/youtube.dart';

void main() {
  const heure = 1767000000000;
  late LecteurYoutube lecteur;
  final recus = <String>[];

  EtatLecture etat({bool lecture = false, bool pub = false, bool charge = false}) => EtatLecture(
    'aqz-KE-bpKQ',
    position: 65,
    duree: 600,
    lecture: lecture,
    charge: charge,
    vitesse: 1,
    horsVideo: pub,
    date: heure,
  );

  Future<void> monter(WidgetTester t) async {
    recus.clear();
    lecteur = LecteurYoutube(maintenant: () => heure)
      ..brancher((js) async {
        recus.add(js);
        return null;
      });
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(body: BarreCommandes(lecteur: lecteur)),
      ),
    );
  }

  testWidgets('pas de vidéo : boutons inactifs', (t) async {
    await monter(t);
    await t.tap(find.byTooltip('Lecture'));
    expect(recus, isEmpty);
  });

  testWidgets('lecture, pause, avance et vitesse partent vers la page', (t) async {
    await monter(t);
    lecteur.recevoir(etat());
    await t.pump();
    expect(find.text('1:05 / 10:00'), findsOneWidget);
    await t.tap(find.byTooltip('Lecture'));
    expect(recus.last, contains('video.play()'));
    await t.pump();
    await t.tap(find.byTooltip('Avancer de 10 s'));
    expect(recus.last, contains('video.currentTime = 75.000'));
    await t.pump();
    await t.tap(find.text('×1.05'));
    expect(recus.last, contains('video.playbackRate = 1.050'));
  });

  testWidgets('dit ce que fait la vidéo', (t) async {
    await monter(t);
    for (final (e, texte) in [
      (etat(lecture: true), 'lecture'),
      (etat(), 'pause'),
      (etat(charge: true), 'chargement'),
      (etat(lecture: true, pub: true), 'pub (chargement)'),
    ]) {
      lecteur.recevoir(e);
      await t.pump();
      expect(find.textContaining('$texte · aqz-KE-bpKQ'), findsOneWidget);
    }
  });

  testWidgets('tient sur un téléphone, état compris', (t) async {
    t.view
      ..physicalSize = const Size(400, 800)
      ..devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await monter(t);
    lecteur.recevoir(etat());
    await t.pump();
    expect(t.takeException(), isNull);
    expect(t.getSize(find.textContaining('pause · aqz-KE-bpKQ')).width, greaterThan(300));
  });
}
