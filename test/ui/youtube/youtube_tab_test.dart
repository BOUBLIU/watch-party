import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:watch_party/ui/youtube/youtube_tab.dart';

import 'fake_browser.dart';

void main() {
  late FakeBrowser browser;
  final filmOpen = ValueNotifier(false);
  const windows = TargetPlatformVariant({TargetPlatform.windows});

  setUp(() {
    browser = FakeBrowser();
    filmOpen.value = false;
  });
  tearDown(() => browser.dispose());

  bool page() => find.byType(Texture).evaluate().isNotEmpty;
  bool failed() => find.text('YouTube indisponible').evaluate().isNotEmpty;

  /// Le reste de l'app, à côté : il doit continuer quoi qu'il arrive.
  var taps = 0;
  Future<void> open(WidgetTester tester, {bool testMode = false}) => tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Column(
          children: [
            TextButton(onPressed: () => taps++, child: const Text('Films')),
            Expanded(
              child: YoutubeTab(filmOpen: filmOpen, testMode: testMode, newClient: browser.client),
            ),
          ],
        ),
      ),
    ),
  );

  Future<void> expectFailure(WidgetTester tester, String text) async {
    await settle(tester, failed);
    expect(find.textContaining(text), findsOneWidget);
    expect(page(), isFalse);
    final before = taps;
    await tester.tap(find.text('Films'));
    expect(taps, before + 1, reason: 'le reste de l\'app répond toujours');
  }

  Future<void> retry(WidgetTester tester) async {
    await tester.tap(find.text('Réessayer'));
    await settle(tester, page);
    await tester.pumpWidget(const SizedBox());
  }

  testWidgets('s\'ouvre, avec son propre dossier', variant: windows, (tester) async {
    await open(tester);
    await settle(tester, page);
    expect(browser.dir.listSync().map((e) => e.uri.pathSegments.lastWhere((s) => s.isNotEmpty)), ['youtube']);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('mode test : un autre dossier', variant: windows, (tester) async {
    await open(tester, testMode: true);
    await settle(tester, page);
    expect(browser.dir.listSync().map((e) => e.uri.pathSegments.lastWhere((s) => s.isNotEmpty)), ['youtube-test']);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('panne : WebView2 absent, puis installé', variant: windows, (tester) async {
    browser.version = null;
    await open(tester);
    await expectFailure(tester, 'WebView2');
    browser.version = '140.0';
    await retry(tester);
  });

  testWidgets('panne : le plugin ne se charge pas', variant: windows, (tester) async {
    browser.pluginLoads = false;
    await open(tester);
    await expectFailure(tester, 'pas pu démarrer');
    browser.pluginLoads = true;
    await retry(tester);
  });

  testWidgets('panne : filtres impossibles à télécharger', variant: windows, (tester) async {
    browser.online = false;
    await open(tester);
    await expectFailure(tester, 'filtres');
    browser.online = true;
    await retry(tester);
  });

  testWidgets('panne : la page plante', variant: windows, (tester) async {
    await open(tester);
    await settle(tester, page);
    await browser.event('onWebContentProcessDidTerminate', {});
    await tester.pump();
    await expectFailure(tester, 'planté');
    await retry(tester);
  });

  testWidgets('un film s\'ouvre : tout s\'arrête dans la page', variant: windows, (tester) async {
    await open(tester);
    await settle(tester, page);
    expect(browser.scripts, isEmpty);
    filmOpen.value = true;
    await tester.pump();
    expect(browser.scripts.single, contains('.pause()'));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('quitter l\'onglet ferme la page', variant: windows, (tester) async {
    await open(tester);
    await settle(tester, page);
    expect(browser.calls, isNot(contains('dispose')));
    await tester.pumpWidget(const SizedBox());
    await settle(tester, () => browser.calls.contains('dispose'));
  });

  testWidgets('filtres précédents : bouton éteint tant qu\'il n\'y en a pas', variant: windows, (tester) async {
    await open(tester);
    await settle(tester, page);
    final button = tester.widget<TextButton>(find.widgetWithText(TextButton, 'Filtres précédents'));
    expect(button.onPressed, isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('une vidéo en cours n\'est jamais rechargée par un message de l\'onglet', variant: windows, (
    tester,
  ) async {
    await open(tester);
    await settle(tester, page);
    await browser.event('onUpdateVisitedHistory', {
      'url': 'https://www.youtube.com/watch?v=aqz-KE-bpKQ',
      'isReload': false,
    });
    browser.online = false;
    await tester.tap(find.text('Mettre à jour les filtres'));
    await settle(tester, () => find.textContaining('pas mis à jour').evaluate().isNotEmpty);
    await tester.tap(find.byTooltip('Fermer'));
    await tester.pump();
    expect(find.textContaining('pas mis à jour'), findsNothing);
    expect(browser.calls, isNot(contains('loadUrl')));
    expect(browser.calls.where((c) => c == 'createInAppWebView'), hasLength(1));
    await tester.pumpWidget(const SizedBox());
  });
}
