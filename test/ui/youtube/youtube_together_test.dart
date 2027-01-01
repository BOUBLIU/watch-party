import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:watch_party/ui/youtube/youtube_tab.dart';

import 'fake_browser.dart';
import 'fake_youtube_room.dart';

/// L'onglet YouTube relié au salon.
void main() {
  const a = 'aqz-KE-bpKQ', b = 'dQw4w9WgXcQ';
  const windows = TargetPlatformVariant({TargetPlatform.windows});
  late FakeBrowser browser;
  late FakeYoutubeRoom room;

  setUp(() {
    browser = FakeBrowser();
    room = FakeYoutubeRoom();
  });
  tearDown(() => browser.dispose());

  Future<void> open(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: YoutubeTab(
            filmOpen: ValueNotifier(false),
            testMode: false,
            newClient: browser.client,
            youtube: room.youtube,
          ),
        ),
      ),
    );
    await settle(tester, () => find.byType(Texture).evaluate().isNotEmpty);
  }

  /// Ferme l'onglet, et laisse partir ce qu'il dit au salon en se fermant.
  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 3));
  }

  final together = find.text('Regarder ensemble');

  testWidgets('« Regarder ensemble » lance la vidéo affichée, où elle en est', variant: windows, (tester) async {
    await open(tester);
    expect(browser.urls, ['https://www.youtube.com']);
    expect(together, findsNothing, reason: 'sur l\'accueil, rien à lancer');
    await browser.watch(a, position: 42, playing: false);
    await tester.pump();
    await tester.tap(together);
    expect(room.sent, [
      {
        'type': 'load',
        'media': {'title': 'Titre $a', 'url': 'youtube:$a', 'metaType': 'youtube'},
        'position': 42.0,
      },
    ]);
    await close(tester);
  });

  testWidgets('hors du salon : pas de bouton', variant: windows, (tester) async {
    room.inRoom = false;
    await open(tester);
    await browser.watch(a);
    await tester.pump();
    expect(together, findsNothing);
    await close(tester);
  });

  testWidgets('ouvert sur la vidéo du salon, puis sur la suivante', variant: windows, (tester) async {
    expect(room.launch(a), isTrue);
    await open(tester);
    expect(browser.urls, ['https://www.youtube.com/watch?v=$a']);
    await browser.watch(a);
    await tester.pump();
    expect(find.text('Ensemble'), findsOneWidget);
    room.launch(b);
    await tester.pump();
    expect(browser.urls.last, 'https://www.youtube.com/watch?v=$b');
    expect(browser.calls.where((c) => c == 'createInAppWebView'), hasLength(1), reason: 'la même page');
    await close(tester);
  });

  testWidgets('les boutons de YouTube commandent le salon', variant: windows, (tester) async {
    room.launch(a, playing: true);
    await open(tester);
    await browser.watch(a);
    await tester.runAsync(() => room.youtube.tick());
    await browser.say(['geste', a, 'pause', 12]);
    expect(room.transports, [('pause', 12.0)]);
    await tester.pump();
    expect(find.text('En pause (Boub)'), findsOneWidget);
    await browser.say(['geste', a, 'avance', 30]);
    expect(room.transports.last, ('seek', 30.0));
    await close(tester);
  });

  testWidgets('on dit qui on attend', variant: windows, (tester) async {
    room.launch(a, waitingFor: 'Léa');
    await open(tester);
    expect(find.text('Attente de Léa…'), findsOneWidget);
    await close(tester);
  });

  testWidgets('quitter l\'onglet met le salon en pause', variant: windows, (tester) async {
    room.launch(a, playing: true);
    await open(tester);
    await browser.watch(a);
    await close(tester);
    expect(room.transports.map((t) => t.$1), ['pause']);
  });

  testWidgets('« Arrêter » : la page reste, chacun de son côté', variant: windows, (tester) async {
    room.launch(a);
    await open(tester);
    await browser.watch(a);
    await tester.pump();
    await tester.tap(find.text('Arrêter'));
    await tester.pump();
    expect(together, findsOneWidget);
    expect(find.byType(Texture), findsOneWidget);
    await browser.watch(b);
    expect(room.sent.where((m) => m['type'] == 'load'), isEmpty);
    await close(tester);
  });

  testWidgets('la page a planté : « Réessayer » retrouve la vidéo du salon', variant: windows, (tester) async {
    room.launch(a);
    await open(tester);
    await browser.watch(a);
    await browser.event('onWebContentProcessDidTerminate', {});
    await tester.pump();
    await tester.tap(find.text('Réessayer'));
    await settle(tester, () => find.byType(Texture).evaluate().isNotEmpty);
    expect(browser.urls, hasLength(2));
    expect(browser.urls.last, endsWith('watch?v=$a'));
    await close(tester);
  });

  testWidgets('fenêtre étroite : la barre ne déborde pas', variant: windows, (tester) async {
    tester.view
      ..physicalSize = const Size(420, 800)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    room.launch(a, waitingFor: 'Une personne au nom très long');
    await open(tester);
    await close(tester);
  });
}
