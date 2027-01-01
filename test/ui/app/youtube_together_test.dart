import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:watch_party/main.dart' show messengerKey, navigatorKey;
import 'package:watch_party/models.dart';
import 'package:watch_party/services/library.dart';
import 'package:watch_party/services/settings.dart';
import 'package:watch_party/ui/app/shell.dart';
import 'package:watch_party/ui/youtube/youtube_tab.dart';

import '../youtube/fake_browser.dart';
import '../youtube/fake_youtube_room.dart';
import 'youtube_switch_test.dart' show FakeRoom;

/// Une vidéo YouTube lancée dans le salon, vue de l'écran principal.
void main() {
  const a = 'aqz-KE-bpKQ';
  const windows = TargetPlatformVariant({TargetPlatform.windows});
  late FakeBrowser browser;
  late FakeRoom room;
  late FakeYoutubeRoom salon;

  setUp(() async {
    SharedPreferences.setMockInitialValues({'autoTailscale': false});
    browser = FakeBrowser();
    room = FakeRoom(await Settings.load(), await Library.load());
    salon = FakeYoutubeRoom();
  });
  tearDown(() => browser.dispose());

  Future<void> open(WidgetTester tester, {bool supported = true}) async {
    tester.view
      ..physicalSize = const Size(1400, 900)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigatorKey,
        scaffoldMessengerKey: messengerKey,
        home: Shell(room: room, youtube: salon.youtube, youtubeSupported: supported),
      ),
    );
    await tester.pump();
  }

  Future<void> launch(WidgetTester tester) async {
    if (salon.launch(a)) room.films.add(salon.remote.media!);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
  }

  bool ready() => salon.sent.any((m) => m['type'] == 'ready');
  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 3));
  }

  /// L'onglet télécharge ses filtres : par le faux navigateur.
  void testShell(String name, Future<void> Function(WidgetTester tester) body) =>
      testWidgets(name, variant: windows, (tester) => http.runWithClient(() => body(tester), browser.client));

  testShell('onglet allumé : il s\'ouvre tout seul sur la vidéo', (tester) async {
    room.settings.youtubeTab.value = true;
    await open(tester);
    await launch(tester);
    expect(find.byType(YoutubeTab), findsOneWidget);
    await settle(tester, () => browser.urls.isNotEmpty);
    expect(browser.urls.single, endsWith('watch?v=$a'));
    expect(ready(), isFalse, reason: 'l\'autre attend que la vidéo soit ouverte');
    await close(tester);
  });

  testShell('onglet éteint : rien ne démarre, un message propose de l\'allumer', (tester) async {
    await open(tester);
    await launch(tester);
    expect(find.byType(YoutubeTab), findsNothing);
    expect(browser.calls, isNot(contains('start')));
    expect(ready(), isTrue, reason: 'l\'autre ne doit pas nous attendre');
    await tester.tap(find.text('Allumer'));
    await tester.pump();
    expect(room.settings.youtubeTab.value, isTrue);
    await settle(tester, () => browser.urls.isNotEmpty);
    expect(browser.urls.single, endsWith('watch?v=$a'));
    await close(tester);
  });

  testWidgets('téléphone : un message, et l\'autre n\'attend pas', (tester) async {
    await open(tester, supported: false);
    await launch(tester);
    expect(find.textContaining('PC Windows'), findsOneWidget);
    expect(find.text('Allumer'), findsNothing);
    expect(ready(), isTrue);
    await close(tester);
  });

  // En dernier : le lecteur, qui a besoin de mpv, n'est jamais dessiné ici.
  testShell('un film est ouvert : il se referme, l\'onglet prend la place', (tester) async {
    room.settings.youtubeTab.value = true;
    await open(tester);
    room.films.add(MediaInfo(url: 'http://exemple/film.mkv', title: 'Film'));
    expect(playerOpen.value, isTrue);
    salon.launch(a);
    room.films.add(salon.remote.media!);
    await tester.idle();
    expect(playerOpen.value, isFalse);
    await tester.pumpWidget(const SizedBox());
  });
}
