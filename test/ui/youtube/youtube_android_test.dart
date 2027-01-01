import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:watch_party/ui/youtube/youtube_tab.dart';

import 'fake_browser.dart';
import 'fake_youtube_room.dart';

/// L'onglet YouTube sur un téléphone.
void main() {
  const a = 'aqz-KE-bpKQ';
  const android = TargetPlatformVariant({TargetPlatform.android});
  late FakeBrowser browser;
  late FakeYoutubeRoom room;
  var exits = 0;

  setUp(() {
    browser = FakeBrowser();
    room = FakeYoutubeRoom();
    exits = 0;
  });
  tearDown(() => browser.dispose());

  Future<void> open(WidgetTester tester, {bool Function()? done}) async {
    tester.view
      ..physicalSize = const Size(360, 740)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: YoutubeTab(
            filmOpen: ValueNotifier(false),
            testMode: false,
            newClient: browser.client,
            youtube: room.youtube,
            onExit: () => exits++,
          ),
        ),
      ),
    );
    await settle(tester, done ?? () => browser.urls.isNotEmpty);
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 3));
  }

  testWidgets('s\'ouvre sur la vidéo du salon, et tout tient à l\'écran', variant: android, (tester) async {
    room.launch(a, waitingFor: 'Une personne au nom très long');
    await open(tester);
    expect(browser.urls.single, endsWith('watch?v=$a'));
    expect(browser.calls, isNot(contains('start')), reason: 'propre à Windows');
    expect(find.textContaining('Attente de'), findsOneWidget);
    await tester.tap(find.byTooltip('Filtres'));
    await tester.pumpAndSettle();
    expect(find.text('Mettre à jour les filtres'), findsOneWidget);
    expect(find.text('Filtres précédents'), findsOneWidget);
    await close(tester);
  });

  testWidgets('navigateur trop ancien : dit quoi mettre à jour', variant: android, (tester) async {
    browser.version = null;
    await open(tester, done: () => find.text('YouTube indisponible').evaluate().isNotEmpty);
    expect(find.textContaining('Android System WebView'), findsOneWidget);
    expect(browser.urls, isEmpty);
    await close(tester);
  });

  testWidgets('Retour : plein écran, puis page d\'avant, puis l\'accueil de Choupiflix', variant: android, (
    tester,
  ) async {
    await open(tester);
    Future<void> back() async {
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
    }

    browser.answers.addAll({'evaluateJavascript': true, 'canGoBack': true});
    await back();
    expect(browser.scripts.last, contains('exitFullscreen'));
    expect((browser.calls.contains('goBack'), exits), (false, 0));
    browser.answers['evaluateJavascript'] = false;
    await back();
    expect((browser.calls.contains('goBack'), exits), (true, 0));
    browser.answers['canGoBack'] = false;
    await back();
    expect(exits, 1);
    await close(tester);
  });

  testWidgets('app plus à l\'écran : tout s\'arrête et le salon se met en pause', variant: android, (tester) async {
    room.launch(a, playing: true);
    await open(tester);
    await browser.watch(a);
    for (final state in [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await tester.pump();
    expect(room.transports.map((t) => t.$1), ['pause']);
    expect(browser.scripts.last, contains('__suspendu = true'));
    for (final state in [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await tester.pump();
    expect(browser.scripts.last, contains('__suspendu = false'));
    await close(tester);
  });
}
