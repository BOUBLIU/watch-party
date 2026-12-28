import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Le plugin Windows, remplacé par ses canaux : ce que l'app lui demande, et ses réponses.
class FauxNavigateur {
  FauxNavigateur() {
    final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    void repondre(String canal, Future<Object?>? Function(MethodCall a) f) {
      m.setMockMethodCallHandler(MethodChannel(canal), (a) {
        appels.add(a);
        return f(a);
      });
    }

    const base = 'com.pichillilorenzo';
    repondre('$base/flutter_webview_environment', (a) async => a.method == 'getAvailableVersion' ? version : null);
    repondre('$base/flutter_inappwebview_manager', (a) async {
      if (a.method != 'createInAppWebView') return null;
      if (muet) return Completer<Object?>().future;
      final id = ++_id;
      repondre('$base/flutter_inappwebview_$id', (_) async => null);
      repondre('$base/custom_platform_view_$id', (_) async => null);
      repondre('$base/custom_platform_view_${id}_events', (_) async => null);
      return id;
    });
  }

  static int _id = 0;
  String? version = '140.0';

  /// Ne répond jamais à une demande de page.
  bool muet = false;
  final appels = <MethodCall>[];

  int get creees => appels.where((a) => a.method == 'createInAppWebView').length;
  int get detruites => appels.where((a) => a.method == 'dispose').length;
  Map<Object?, Object?> get dernierePage =>
      appels.lastWhere((a) => a.method == 'createInAppWebView').arguments as Map<Object?, Object?>;

  /// Les scripts exécutés dans la page depuis [depuis].
  List<String> scripts([int depuis = 0]) => [
    for (final a in appels.skip(depuis))
      if (a.method == 'evaluateJavascript') (a.arguments as Map)['source'] as String,
  ];

  /// Un événement envoyé par la page.
  Future<void> evenement(String nom, Map<String, Object?> arguments) =>
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.handlePlatformMessage(
        'com.pichillilorenzo/flutter_inappwebview_$_id',
        const StandardMethodCodec().encodeMethodCall(MethodCall(nom, arguments)),
        (r) => r == null ? throw StateError('Personne n\'écoute $nom') : const StandardMethodCodec().decodeEnvelope(r),
      );
}
