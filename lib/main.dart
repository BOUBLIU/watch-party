import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

import 'room_controller.dart';
import 'services/diag.dart';
import 'services/library.dart';
import 'services/settings.dart';
import 'services/windows_installer.dart';
import 'ui/common/components.dart';
import 'ui/app/launch_animation.dart';
import 'ui/app/onboarding_page.dart';
import 'ui/app/shell.dart';
import 'ui/app/test_banner.dart';
import 'ui/app/update_ui.dart';
import 'ui/common/theme.dart';

Future<void> main(List<String> args) async {
  // Mode installation d'une mise à jour (Windows) : pas d'interface.
  final install = Platform.isWindows ? InstallArgs.parse(args) : null;
  if (install != null) await runWindowsInstall(install);
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  await Diag.init();
  Diag.log('Démarrage (${Platform.operatingSystem}, version $appVersion)');
  FlutterError.onError = (details) {
    Diag.log('Erreur interface : ${details.exceptionAsString()}');
    FlutterError.presentError(details);
  };
  PlatformDispatcher.instance.onError = (error, stack) {
    Diag.log('Erreur : $error\n${stack.toString().split('\n').take(6).join('\n')}');
    return true;
  };
  if (Platform.isAndroid) {
    // Moins d'images gardées en mémoire sur téléphone : la vidéo en a besoin.
    PaintingBinding.instance.imageCache.maximumSizeBytes = 48 << 20;
  }
  InputMode.init();
  final (settings, library) = await (Settings.load(), Library.load()).wait;
  runApp(WatchPartyApp(room: RoomController(settings, library)..onNotice = notify));
}

final navigatorKey = GlobalKey<NavigatorState>();
final messengerKey = GlobalKey<ScaffoldMessengerState>();

/// Version (identifiant du commit), fournie par la compilation GitHub Actions.
const appVersion = String.fromEnvironment('APP_VERSION', defaultValue: 'dev');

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
      title: 'Choupiflix',
      debugShowCheckedModeBanner: false,
      navigatorKey: navigatorKey,
      scaffoldMessengerKey: messengerKey,
      theme: buildTheme(),
      builder: (context, child) => LaunchAnimation(
        settings: widget.room.settings,
        child: UndoShortcut(
          child: UpdateFrame(
            room: widget.room,
            child: TestModeFrame(room: widget.room, child: child ?? const SizedBox.shrink()),
          ),
        ),
      ),
      home: _onboarded
          ? Shell(room: widget.room, youtube: widget.room.youtube)
          : OnboardingPage(room: widget.room, onDone: () => setState(() => _onboarded = true)),
    );
  }
}
