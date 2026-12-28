import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// Le navigateur intégré, le démarrage du plugin et le dossier de l'app,
/// remplacés par leurs canaux. L'onglet est testé tel quel, paquet compris.
class FakeBrowser {
  FakeBrowser() {
    _reply('plugins.flutter.io/path_provider', (_) async => dir.path);
    _reply('choupiflix/youtube', (_) async {
      if (!pluginLoads) throw PlatformException(code: 'plugin');
      return null;
    });
    _reply('$_base/flutter_webview_environment', (c) async => c.method == 'getAvailableVersion' ? version : null);
    _reply('$_base/flutter_inappwebview_manager', (c) async {
      if (c.method != 'createInAppWebView') return null;
      final id = ++_id;
      for (final name in [
        'flutter_inappwebview_$id',
        'custom_platform_view_$id',
        'custom_platform_view_${id}_events',
      ]) {
        _reply('$_base/$name', (_) async => null);
      }
      return id;
    });
  }

  static const _base = 'com.pichillilorenzo';
  static int _id = 0;

  final dir = Directory.systemTemp.createTempSync('youtube_tab');

  /// `null` : WebView2 n'est pas installé.
  String? version = '140.0';
  bool pluginLoads = true;
  bool online = true;

  /// Tout ce que l'onglet a demandé, téléchargements compris.
  final calls = <String>[];
  final scripts = <String>[];

  void _reply(String channel, Future<Object?> Function(MethodCall c) f) => TestDefaultBinaryMessengerBinding
      .instance
      .defaultBinaryMessenger
      .setMockMethodCallHandler(MethodChannel(channel), (c) {
        calls.add(c.method);
        if (c.method == 'evaluateJavascript') scripts.add((c.arguments as Map)['source'] as String);
        return f(c);
      });

  http.Client client() => MockClient((r) async {
    calls.add('GET ${r.url.host}');
    if (!online) throw const SocketException('hors ligne');
    return r.url.host == 'api.github.com'
        ? http.Response('a' * 40, 200)
        : http.Response(
            r.url.path.endsWith('.json')
                ? '{"selectors":[".pub"],"selectorLists":["0"],"selectorListRefs":[0],"hostnames":["youtube.com"]}'
                : '(function(){})("11111111-1111-1111-1111-111111111111");',
            200,
          );
  });

  Future<void> event(String name, Map<String, Object?> arguments) =>
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.handlePlatformMessage(
        '$_base/flutter_inappwebview_$_id',
        const StandardMethodCodec().encodeMethodCall(MethodCall(name, arguments)),
        (_) {},
      );

  void dispose() => dir.deleteSync(recursive: true);
}

/// Laisse passer les vrais fichiers et les réponses, puis redessine.
Future<void> settle(WidgetTester tester, bool Function() done) async {
  for (var i = 0; i < 200 && !done(); i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
    await tester.pump();
  }
  expect(done(), isTrue, reason: 'toujours pas prêt après 1 s');
}
