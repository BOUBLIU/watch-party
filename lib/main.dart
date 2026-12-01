import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

import 'room_controller.dart';
import 'services/library.dart';
import 'services/settings.dart';
import 'ui/onboarding_page.dart';
import 'ui/shell.dart';
import 'ui/theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  final (settings, library) = await (Settings.load(), Library.load()).wait;
  runApp(WatchPartyApp(room: RoomController(settings, library)));
}

final navigatorKey = GlobalKey<NavigatorState>();

class WatchPartyApp extends StatefulWidget {
  const WatchPartyApp({super.key, required this.room});

  final RoomController room;

  @override
  State<WatchPartyApp> createState() => _WatchPartyAppState();
}

class _WatchPartyAppState extends State<WatchPartyApp> {
  late bool _onboarded = widget.room.settings.onboarded;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Watch Party',
      debugShowCheckedModeBanner: false,
      navigatorKey: navigatorKey,
      theme: buildTheme(),
      home: _onboarded
          ? Shell(room: widget.room)
          : OnboardingPage(room: widget.room, onDone: () => setState(() => _onboarded = true)),
    );
  }
}
