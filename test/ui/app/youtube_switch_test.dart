import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:watch_party/main.dart' show navigatorKey;
import 'package:watch_party/models.dart';
import 'package:watch_party/room_controller.dart';
import 'package:watch_party/services/addons.dart';
import 'package:watch_party/services/library.dart';
import 'package:watch_party/services/settings.dart';
import 'package:watch_party/ui/app/shell.dart';
import 'package:watch_party/ui/settings/settings_page.dart';
import 'package:watch_party/ui/youtube/youtube_tab.dart';

import '../youtube/fake_browser.dart';

class _NoNetwork implements AddonService {
  @override
  Future<List<MetaItem>> catalog(String type, {String id = 'top', String? search, String? genre}) async => const [];
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

/// Le salon sans lecteur mpv ni réseau : juste ce que lit l'écran principal.
class FakeRoom extends ChangeNotifier implements RoomController {
  FakeRoom(this.settings, this.library);
  @override
  final Settings settings;
  @override
  final Library library;
  @override
  final addons = _NoNetwork();
  @override
  final storeWarning = ValueNotifier<String?>(null);
  @override
  final gameView = ValueNotifier<Map<String, dynamic>?>(null);
  final films = StreamController<MediaInfo>.broadcast(sync: true);
  @override
  Stream<MediaInfo> get mediaLoaded => films.stream;
  @override
  Stream<Map<String, dynamic>> get gameEvents => const Stream.empty();
  @override
  bool get testMode => settings.testMode;
  @override
  RoomStatus get status => RoomStatus.idle;
  @override
  List<Member> get members => const [];
  @override
  String get myName => 'PC';
  @override
  bool get badCode => false;
  @override
  dynamic noSuchMethod(Invocation i) => null;
}

void main() {
  late FakeBrowser browser;
  late FakeRoom room;
  const windows = TargetPlatformVariant({TargetPlatform.windows});

  setUp(() async {
    SharedPreferences.setMockInitialValues({'autoTailscale': false});
    browser = FakeBrowser();
    room = FakeRoom(await Settings.load(), await Library.load());
  });
  tearDown(() => browser.dispose());

  Future<void> open(WidgetTester tester, {bool supported = true, Size size = const Size(1400, 900)}) async {
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigatorKey,
        home: Shell(room: room, youtubeSupported: supported),
      ),
    );
    await tester.pump();
  }

  Future<void> openTab(WidgetTester tester) async {
    await tester.ensureVisible(find.text('YouTube'));
    await tester.tap(find.text('YouTube'));
    await tester.pump();
  }

  testWidgets('éteint au départ : pas d\'onglet, et rien de YouTube ne démarre', variant: windows, (tester) async {
    await open(tester);
    expect(find.text('Films'), findsWidgets);
    expect(find.text('YouTube'), findsNothing);
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    expect(browser.calls.where((c) => c != 'getApplicationSupportDirectory'), isEmpty);
    expect(browser.dir.listSync(), isEmpty);
  });

  testWidgets('l\'interrupteur montre l\'onglet, et le retire même s\'il est ouvert', variant: windows, (tester) async {
    await open(tester);
    room.settings.youtubeTab.value = true;
    await tester.pump();
    expect(browser.calls, isNot(contains('start')), reason: 'allumé, mais pas encore ouvert');
    await openTab(tester);
    await settle(tester, () => browser.calls.contains('start'));
    expect(find.byType(YoutubeTab), findsOneWidget);
    room.settings.youtubeTab.value = false;
    await tester.pump();
    expect(find.byType(YoutubeTab), findsNothing);
    expect(find.text('YouTube'), findsNothing);
  });

  testWidgets('allumé mais pas sur Windows : pas d\'onglet', (tester) async {
    room.settings.youtubeTab.value = true;
    await open(tester, supported: false);
    expect(find.text('YouTube'), findsNothing);
    await open(tester, supported: false, size: const Size(420, 900));
    expect(find.text('YouTube'), findsNothing);
  });

  for (final (name, size) in [('grande', const Size(1400, 900)), ('étroite', const Size(700, 900))]) {
    testWidgets('fenêtre $name : la page commence sous la barre du haut', variant: windows, (tester) async {
      room.settings.youtubeTab.value = true;
      await open(tester, size: size);
      await openTab(tester);
      final bar = tester.getRect(find.byType(RoomPill));
      expect(tester.getRect(find.byType(YoutubeTab)).top, greaterThanOrEqualTo(bar.bottom));
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('fenêtre moyenne : un onglet de plus ne cache pas les réglages', (tester) async {
    room.settings.youtubeTab.value = true;
    await open(tester, size: const Size(950, 900));
    expect(tester.getRect(find.byTooltip('Réglages')).right, lessThanOrEqualTo(950));
  });

  testWidgets('le réglage est éteint par défaut et gardé', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: YoutubeTabSwitch(settings: room.settings)),
      ),
    );
    expect(tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value, isFalse);
    await tester.tap(find.byType(SwitchListTile));
    await tester.pump();
    expect(tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value, isTrue);
    expect((await Settings.load()).youtubeTab.value, isTrue);
  });

  // En dernier : le lecteur, qui a besoin de mpv, n'est jamais dessiné ni refermé ici.
  testWidgets('un film lancé par l\'autre dans le salon met YouTube en pause', variant: windows, (tester) async {
    await http.runWithClient(() async {
      room.settings.youtubeTab.value = true;
      await open(tester);
      await openTab(tester);
      await settle(tester, () => find.byType(Texture).evaluate().isNotEmpty);
      expect((playerOpen.value, browser.scripts.length), (false, 0));
      room.films.add(MediaInfo(url: 'http://exemple/film.mkv', title: 'Film'));
      expect(playerOpen.value, isTrue);
      expect(browser.scripts.single, contains('.pause()'));
      await tester.pumpWidget(const SizedBox());
    }, browser.client);
  });
}
