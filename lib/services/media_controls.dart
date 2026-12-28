import 'dart:io';

import 'package:flutter/services.dart';

/// Commandes de lecture du système (Android) : écran verrouillé, volet des
/// notifications, image dans l'image.
class MediaControls {
  MediaControls._();

  static const _channel = MethodChannel('choupiflix/media');
  static bool _wired = false;

  /// Action reçue : `play`, `pause`, `rewind`, `forward`, `next`, ou `seek`
  /// (avec la position en millisecondes).
  static void Function(String action, int? positionMs)? onAction;

  static bool get supported => Platform.isAndroid;

  static void _wire() {
    if (_wired) return;
    _wired = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method != 'action') return;
      final args = call.arguments;
      if (args is! Map) return;
      final action = args['action'];
      if (action is String) onAction?.call(action, (args['position'] as num?)?.toInt());
    });
  }

  /// Affiche ou met à jour les commandes.
  static Future<void> update({
    required String title,
    String subtitle = '',
    required bool playing,
    required Duration position,
    required Duration duration,
    bool hasNext = false,
  }) async {
    if (!supported) return;
    _wire();
    try {
      await _channel.invokeMethod('update', {
        'title': title,
        'subtitle': subtitle,
        'playing': playing,
        'position': position.inMilliseconds,
        'duration': duration.inMilliseconds,
        'hasNext': hasNext,
      });
    } catch (_) {
      // Commandes de l'écran verrouillé indisponibles (ancien Android) : la lecture n'en dépend pas.
    }
  }

  static Future<void> clear() async {
    if (!supported) return;
    try {
      await _channel.invokeMethod('clear');
    } catch (_) {
      // Idem : rien à effacer.
    }
  }

  /// Android 13 et plus : les commandes sur l'écran verrouillé passent par une
  /// notification, il faut donc l'autorisation (demandée une seule fois).
  static Future<void> askPermission() async {
    if (!supported) return;
    try {
      await _channel.invokeMethod('askNotifications');
    } catch (_) {
      // Refus ou ancien Android : les commandes de l'écran verrouillé n'apparaîtront pas.
    }
  }
}
