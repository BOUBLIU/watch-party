import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:watch_party/main.dart' show messengerKey, navigatorKey;
import 'package:watch_party/services/library.dart';
import 'package:watch_party/services/settings.dart';
import 'package:watch_party/ui/app/shell.dart';
import 'package:watch_party/ui/settings/settings_page.dart';

import '../youtube/fake_browser.dart';
import 'youtube_switch_test.dart' show FakeRoom;

/// L'onglet YouTube dans l'écran principal d'un téléphone.
void main() {
  const android = TargetPlatformVariant({TargetPlatform.android});
  late FakeBrowser browser;
  late FakeRoom room;

  Future<void> open(WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({'autoTailscale': false, 'youtubeTab': true});
    browser = FakeBrowser();
    addTearDown(browser.dispose);
    room = FakeRoom(await Settings.load(), await Library.load());
    tester.view
      ..physicalSize = const Size(360, 740)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigatorKey,
        scaffoldMessengerKey: messengerKey,
        home: Shell(room: room, youtubeSupported: true),
      ),
    );
    await tester.pump();
  }

  testWidgets('allumé : l\'onglet est dans la barre du bas', variant: android, (tester) async {
    await open(tester);
    expect(find.text('YouTube'), findsOneWidget);
    expect(browser.urls, isEmpty, reason: 'pas encore ouvert');
  });

  testWidgets('mode test : pas d\'onglet, les cookies seraient les vrais', variant: android, (tester) async {
    await open(tester);
    room.settings.testMode = true;
    room.notifyListeners();
    await tester.pump();
    expect(find.text('YouTube'), findsNothing);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: YoutubeTabSwitch(settings: room.settings)),
      ),
    );
    expect(find.textContaining('mode test'), findsOneWidget);
  });
}
