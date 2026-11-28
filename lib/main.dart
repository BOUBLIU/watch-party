import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

import 'room_controller.dart';
import 'services/settings.dart';
import 'ui/home_page.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  final settings = await Settings.load();
  runApp(WatchPartyApp(room: RoomController(settings)));
}

final navigatorKey = GlobalKey<NavigatorState>();

class WatchPartyApp extends StatelessWidget {
  const WatchPartyApp({super.key, required this.room});

  final RoomController room;

  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.fromSeed(
      seedColor: const Color(0xFF7B5CFF),
      brightness: Brightness.dark,
      surface: const Color(0xFF0F0E17),
    );
    return MaterialApp(
      title: 'Watch Party',
      debugShowCheckedModeBanner: false,
      navigatorKey: navigatorKey,
      theme: ThemeData(
        colorScheme: scheme,
        scaffoldBackgroundColor: scheme.surface,
        useMaterial3: true,
        inputDecorationTheme: const InputDecorationTheme(border: OutlineInputBorder()),
      ),
      home: HomePage(room: room),
    );
  }
}
