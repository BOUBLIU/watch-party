import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'diag.dart';

enum TailscaleState {
  /// Pas encore vérifié, ou pas sur Windows.
  unknown('Tailscale'),
  starting('Tailscale démarre…'),
  connected('Tailscale connecté'),
  needsLogin('Tailscale : connexion à ton compte requise'),
  stopped('Tailscale arrêté'),
  notInstalled('Tailscale n\'est pas installé');

  const TailscaleState(this.label);
  final String label;
}

/// Démarre et connecte Tailscale tout seul au lancement de l'app (Windows).
///
/// 1. lance l'application Tailscale (l'icône près de l'horloge) si elle n'est
///    pas ouverte ;
/// 2. si Tailscale est arrêté, le reconnecte (`tailscale up`) ;
/// 3. si le compte n'est pas connecté, la fenêtre de Tailscale reste ouverte
///    pour se connecter (une seule fois).
class Tailscale {
  static final state = ValueNotifier<TailscaleState>(TailscaleState.unknown);

  static const _dirs = [r'C:\Program Files\Tailscale', r'C:\Program Files (x86)\Tailscale'];

  static String? _find(String exe) {
    for (final d in _dirs) {
      final f = File('$d\\$exe');
      if (f.existsSync()) return f.path;
    }
    return null;
  }

  static Future<TailscaleState> _status(String cli) async {
    try {
      final r = await Process.run(cli, ['status', '--json']).timeout(const Duration(seconds: 8));
      final out = r.stdout.toString();
      final start = out.indexOf('{');
      if (start < 0) return TailscaleState.starting;
      final json = jsonDecode(out.substring(start));
      return switch (json is Map ? json['BackendState'] : null) {
        'Running' => TailscaleState.connected,
        'NeedsLogin' || 'NeedsMachineAuth' => TailscaleState.needsLogin,
        'Stopped' => TailscaleState.stopped,
        _ => TailscaleState.starting,
      };
    } catch (_) {
      // Le service ne répond pas encore (il démarre).
      return TailscaleState.starting;
    }
  }

  static Future<bool> _isRunning(String exeName) async {
    try {
      final r = await Process.run('tasklist', ['/FI', 'IMAGENAME eq $exeName', '/NH']);
      return r.stdout.toString().toLowerCase().contains(exeName.toLowerCase());
    } catch (_) {
      return false;
    }
  }

  static Future<void> ensureRunning() async {
    if (!Platform.isWindows) return;
    final cli = _find('tailscale.exe');
    final gui = _find('tailscale-ipn.exe');
    if (cli == null) {
      state.value = TailscaleState.notInstalled;
      Diag.log('Tailscale : non installé');
      return;
    }
    state.value = TailscaleState.starting;
    try {
      if (gui != null && !await _isRunning('tailscale-ipn.exe')) {
        Diag.log('Tailscale : lancement de l\'application');
        await Process.start(gui, const [], mode: ProcessStartMode.detached);
      }
      // Le service peut mettre quelques secondes à répondre après le lancement.
      var s = await _status(cli);
      for (var i = 0; i < 10 && s == TailscaleState.starting; i++) {
        await Future<void>.delayed(const Duration(seconds: 1));
        s = await _status(cli);
      }
      if (s == TailscaleState.stopped) {
        Diag.log('Tailscale : reconnexion');
        final r = await Process.run(cli, ['up']).timeout(const Duration(seconds: 20));
        if (r.exitCode != 0) Diag.log('Tailscale : ${r.stderr.toString().trim()}');
        for (var i = 0; i < 10 && s != TailscaleState.connected; i++) {
          await Future<void>.delayed(const Duration(seconds: 1));
          s = await _status(cli);
        }
      }
      state.value = s;
      Diag.log('Tailscale : ${s.label}');
    } catch (e) {
      state.value = TailscaleState.unknown;
      Diag.log('Tailscale : impossible de vérifier ($e)');
    }
  }
}
