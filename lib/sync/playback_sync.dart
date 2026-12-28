import 'dart:async';

import '../models.dart';

/// Ce dont la synchronisation a besoin du lecteur : rien de plus. Le vrai
/// lecteur (media_kit) est branché par [RoomController] ; les tests utilisent
/// un faux lecteur qui avance avec une horloge simulée.
abstract class SyncPlayer {
  /// Position et durée en secondes (durée 0 : vidéo pas encore chargée).
  double get position;
  double get duration;
  bool get playing;
  bool get buffering;
  double get rate;
  Future<void> play();
  Future<void> pause();
  Future<void> seek(double seconds);
  Future<void> setRate(double rate);
}

/// Garde la vidéo locale calée sur l'état partagé du salon.
///
/// - [apply] : une action vient d'arriver (lecture, pause, avance…) ou la
///   vidéo vient de s'ouvrir : on se cale tout de suite. Un départ programmé
///   (« tout le monde démarre dans 0,4 s ») est attendu à l'arrêt sur la
///   bonne image, puis lancé pile au bon moment.
/// - [correct] : toutes les 0,5 s, corrige l'écart qui se creuse :
///   - écart < 40 ms : rien ;
///   - jusqu'à 1,5 s : vitesse ajustée proportionnellement (au plus ±5 %),
///     ce qui rattrape sans coupure ni saut visible ;
///   - au-delà : saut direct à la bonne position.
class PlaybackSync {
  PlaybackSync({
    required this.player,
    required this.remote,
    required this.serverNow,
    required this.ready,
    int Function()? clock,
  }) : _clock = clock ?? (() => DateTime.now().millisecondsSinceEpoch);

  final SyncPlayer player;

  /// État du salon (dernier reçu, ou mis à jour localement en attendant le serveur).
  final PlaybackState Function() remote;

  /// Heure du serveur, en millisecondes (horloge locale + décalage mesuré).
  final int Function() serverNow;

  /// Vrai quand la vidéo du salon est chargée et que l'écran du lecteur est ouvert.
  final bool Function() ready;
  final int Function() _clock;

  /// Écart mesuré avec le salon, en secondes (positif = en avance).
  double drift = 0;

  /// Écart lissé (moyenne glissante) pour ne pas réagir au bruit de mesure.
  double? _ema;

  /// Après une avance rapide, on laisse le lecteur se stabiliser avant de mesurer.
  int _settleUntil = 0;
  Timer? _scheduledStart;
  bool _correcting = false;

  static const toleranceS = 0.04;
  static const maxRateGap = 1.5;

  double _expected() => remote().positionAt(serverNow());

  /// Se cale sur [remote] maintenant (à appeler quand la vidéo est prête).
  Future<void> apply() async {
    final r = remote();
    final startIn = r.updatedAt - serverNow();
    if (r.playing && startIn > 0) {
      if (player.playing) await player.pause();
      if ((player.position - r.position).abs() > 0.1) await seek(r.position);
      _scheduledStart?.cancel();
      final version = r.version, at = r.updatedAt;
      // Attente recalculée APRÈS la pause et l'avance rapide : un saut lent ne
      // doit pas repousser le départ de cet appareil d'autant.
      final left = at - serverNow();
      if (left <= 0) return apply(); // heure de départ passée : on rejoint en cours
      _scheduledStart = Timer(Duration(milliseconds: left), () {
        final now = remote();
        if (now.version == version && now.updatedAt == at && now.playing && ready()) {
          _settleUntil = _clock() + 800;
          unawaited(player.play());
        }
      });
      return;
    }
    final expected = _expected();
    if (r.playing && !player.playing) await player.play();
    if (!r.playing && player.playing) await player.pause();
    if ((player.position - expected).abs() > (r.playing ? 0.5 : 0.15)) {
      await seek(r.playing ? expected + 0.1 : expected);
    }
  }

  /// Une correction (avance rapide…) peut durer plus de 0,5 s : jamais deux à la fois.
  /// Renvoie vrai si l'écart a été mesuré (pour l'afficher).
  Future<bool> correct() async {
    if (_correcting) return false;
    _correcting = true;
    try {
      return await _correctOnce();
    } finally {
      _correcting = false;
    }
  }

  Future<bool> _correctOnce() async {
    if (!ready()) return false;
    if (player.buffering || player.duration <= 0) {
      _ema = null;
      if (player.rate != 1.0) await player.setRate(1.0);
      return false;
    }
    final r = remote();
    final expected = _expected();
    if (expected >= player.duration - 1) return false; // fin du film
    if (r.updatedAt > serverNow()) return false; // départ programmé en cours

    if (r.playing != player.playing) {
      r.playing ? await player.play() : await player.pause();
    }
    if (_clock() < _settleUntil) return false;

    final raw = player.position - expected;
    if (!r.playing) {
      _ema = null;
      drift = raw;
      if (raw.abs() > 0.25) await seek(expected);
      if (player.rate != 1.0) await player.setRate(1.0);
      return true;
    }
    if (raw.abs() > maxRateGap) {
      drift = raw;
      // Petite avance pour compenser le temps que prend le saut lui-même.
      await seek(expected + 0.15);
      return true;
    }
    final ema = _ema == null ? raw : _ema! * 0.6 + raw * 0.4;
    _ema = ema;
    drift = ema;
    if ((player.rate - rateFor(ema)).abs() > 0.001) await player.setRate(rateFor(ema));
    return true;
  }

  /// Vitesse qui rattrape [gap] secondes en ~4 s, bornée à ±5 %, par pas de
  /// 0,5 % (évite des changements incessants).
  static double rateFor(double gap) {
    if (gap.abs() < toleranceS) return 1.0;
    final rate = (1.0 - gap / 4.0).clamp(0.95, 1.05);
    return (rate * 200).round() / 200;
  }

  /// Saut à [seconds] (jamais tant que la vidéo n'est pas chargée : le lecteur le refuse).
  Future<void> seek(double seconds) async {
    if (player.duration <= 0) return;
    _ema = null;
    if (player.rate != 1.0) await player.setRate(1.0);
    await player.seek(seconds < 0 ? 0 : seconds);
    _settleUntil = _clock() + 1500;
  }

  void dispose() => _scheduledStart?.cancel();
}
