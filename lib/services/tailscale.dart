import 'dart:async';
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

  static Future<TailscaleState> _status(String cli) async => (await _report(cli)).state;

  static Future<TailscaleReport> _report(String cli, {Duration timeout = const Duration(seconds: 8)}) async {
    try {
      final p = await Process.start(cli, ['status', '--json']);
      final out = p.stdout.transform(utf8.decoder).join();
      unawaited(p.stderr.drain<void>());
      try {
        await p.exitCode.timeout(timeout);
      } on TimeoutException {
        // Service bloqué : on ne laisse pas un processus en attente derrière nous.
        p.kill();
        return const TailscaleReport(TailscaleState.starting);
      }
      return TailscaleReport.parse(await out);
    } catch (_) {
      // Le service ne répond pas encore (il démarre).
      return const TailscaleReport(TailscaleState.starting);
    }
  }

  /// État de Tailscale sur ce PC et appareils en ligne, pour expliquer
  /// pourquoi le salon ne répond pas. null : pas sur Windows, ou Tailscale
  /// introuvable à son emplacement habituel (on ne conclut rien).
  static Future<TailscaleReport?> report() async {
    if (!Platform.isWindows) return null;
    final cli = _find('tailscale.exe');
    if (cli == null) return null;
    // Au plus une demande toutes les 30 s : l'invité·e réessaie toutes les 8 s.
    final cached = _lastReport;
    if (cached != null && DateTime.now().difference(cached.at) < reportEvery) return cached.report;
    final r = await _report(cli, timeout: const Duration(seconds: 5));
    _lastReport = (at: DateTime.now(), report: r);
    state.value = r.state;
    return r;
  }

  static const reportEvery = Duration(seconds: 30);
  static ({DateTime at, TailscaleReport report})? _lastReport;

  /// Tailscale tombé après l'ouverture de l'app : on refait ce que fait le
  /// démarrage (relancer l'application, reconnecter s'il est arrêté), au plus
  /// une fois par minute.
  static Future<void> recover() async {
    final last = _lastRecover;
    if (_recovering || (last != null && DateTime.now().difference(last) < recoverEvery)) return;
    _lastRecover = DateTime.now();
    _recovering = true;
    try {
      Diag.log('Tailscale : pas connecté, nouvel essai');
      await ensureRunning();
    } finally {
      _recovering = false;
    }
  }

  static const recoverEvery = Duration(minutes: 1);
  static DateTime? _lastRecover;
  static bool _recovering = false;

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

/// Ce que dit `tailscale status --json`.
class TailscaleReport {
  const TailscaleReport(this.state, {this.selfOnline, this.peers = const {}});

  final TailscaleState state;

  /// Ce PC est en contact avec Tailscale (null : Tailscale ne le dit pas).
  final bool? selfOnline;

  /// Appareils du réseau Tailscale : adresse ou nom (en minuscules) → en ligne.
  final Map<String, bool> peers;

  /// [host] (adresse 100.x.y.z ou nom Tailscale) est-il en ligne ?
  /// null : ce n'est pas un appareil connu de Tailscale.
  bool? online(String host) => peers[host.trim().toLowerCase()];

  static TailscaleReport parse(String out) {
    final start = out.indexOf('{');
    if (start < 0) return const TailscaleReport(TailscaleState.starting);
    final Object? json;
    try {
      json = jsonDecode(out.substring(start));
    } on FormatException {
      return const TailscaleReport(TailscaleState.starting);
    }
    if (json is! Map) return const TailscaleReport(TailscaleState.starting);
    final state = switch (json['BackendState']) {
      'Running' => TailscaleState.connected,
      'NeedsLogin' || 'NeedsMachineAuth' => TailscaleState.needsLogin,
      'Stopped' => TailscaleState.stopped,
      _ => TailscaleState.starting,
    };
    final self = json['Self'];
    final selfOnline = self is Map && self['Online'] is bool ? self['Online'] as bool : null;
    final peers = <String, bool>{};
    final list = json['Peer'];
    if (list is Map) {
      for (final p in list.values) {
        if (p is! Map) continue;
        final online = p['Online'] == true;
        void add(Object? name) {
          if (name is String && name.isNotEmpty) peers[name.toLowerCase()] = online;
        }

        final ips = p['TailscaleIPs'];
        if (ips is List) ips.forEach(add);
        add(p['HostName']);
        final dns = p['DNSName'];
        if (dns is String && dns.isNotEmpty) {
          final full = dns.endsWith('.') ? dns.substring(0, dns.length - 1) : dns;
          add(full);
          add(full.split('.').first);
        }
      }
    }
    return TailscaleReport(state, selfOnline: selfOnline, peers: peers);
  }
}
