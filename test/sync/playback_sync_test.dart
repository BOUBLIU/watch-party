import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:watch_party/models.dart';
import 'package:watch_party/sync/playback_sync.dart';

/// Faux lecteur : avance avec l'horloge simulée, à sa vitesse ([rate]) fois la
/// vitesse réelle de l'appareil ([speed], pour simuler une horloge qui dérive).
class FakePlayer implements SyncPlayer {
  FakePlayer(this.now, {this.speed = 1.0});

  final int Function() now;
  final double speed;
  double _pos = 0;
  int _at = 0;
  bool _playing = false;
  bool _buffering = false;
  double _rate = 1.0;
  int seeks = 0;

  /// Temps que prend une avance rapide (ms).
  int seekDelayMs = 0;

  void _settle() {
    final t = now();
    if (_playing && !_buffering) _pos += (t - _at) / 1000.0 * _rate * speed;
    _at = t;
  }

  @override
  double get position {
    _settle();
    return _pos;
  }

  @override
  double get duration => 3600;
  @override
  bool get playing => _playing;
  @override
  bool get buffering => _buffering;
  set buffering(bool v) {
    _settle();
    _buffering = v;
  }

  @override
  double get rate => _rate;

  @override
  Future<void> play() async {
    _settle();
    _playing = true;
  }

  @override
  Future<void> pause() async {
    _settle();
    _playing = false;
  }

  @override
  Future<void> seek(double seconds) async {
    seeks++;
    if (seekDelayMs > 0) await Future<void>.delayed(Duration(milliseconds: seekDelayMs));
    _settle();
    _pos = seconds;
  }

  @override
  Future<void> setRate(double rate) async {
    _settle();
    _rate = rate;
  }
}

/// Un appareil du salon : son lecteur, son horloge (décalée de [offsetMs] par
/// rapport au serveur) et sa synchronisation.
class Device {
  Device(this.fa, this.room, {int offsetMs = 0, int measureErrorMs = 0, double speed = 1.0}) {
    int local() => fa.elapsed.inMilliseconds + 1000000 - offsetMs;
    player = FakePlayer(local, speed: speed);
    sync = PlaybackSync(
      player: player,
      remote: () => room.state,
      // Heure du serveur estimée : horloge locale + décalage mesuré (avec une petite erreur).
      serverNow: () => local() + offsetMs + measureErrorMs,
      ready: () => ready,
      clock: local,
    );
  }

  final FakeAsync fa;
  final Room room;
  late final FakePlayer player;
  late final PlaybackSync sync;
  bool ready = true;

  /// Correction toutes les 0,5 s, comme dans l'app.
  void run(Duration d) {
    final end = fa.elapsed + d;
    while (fa.elapsed < end) {
      sync.correct();
      fa.elapse(const Duration(milliseconds: 500));
    }
  }
}

/// L'état partagé, tel que le serveur le diffuse.
class Room {
  Room(this.fa);
  final FakeAsync fa;
  PlaybackState state = PlaybackState(
    media: MediaInfo(title: 'Film', url: 'https://x/film.mkv'),
    version: 1,
  );
  int get serverNow => fa.elapsed.inMilliseconds + 1000000;
  double get expected => state.positionAt(serverNow);

  void set({required bool playing, required double position, int leadMs = 0}) => state = PlaybackState(
    media: state.media,
    version: state.version,
    playing: playing,
    position: position,
    updatedAt: serverNow + leadMs,
  );
}

void main() {
  test('départ programmé : les deux appareils démarrent ensemble, au même endroit', () {
    fakeAsync((fa) {
      final room = Room(fa);
      final a = Device(fa, room, offsetMs: 0);
      final b = Device(fa, room, offsetMs: 7300, measureErrorMs: 8);
      room.set(playing: true, position: 100, leadMs: 400);
      for (final d in [a, b]) {
        d.sync.apply();
      }
      fa.flushMicrotasks();
      // Avant le départ : à l'arrêt, sur la bonne image.
      fa.elapse(const Duration(milliseconds: 300));
      expect(a.player.playing, isFalse);
      expect(a.player.position, closeTo(100, 0.01));
      fa.elapse(const Duration(milliseconds: 200));
      expect(a.player.playing && b.player.playing, isTrue);
      a.run(const Duration(seconds: 10));
      b.run(const Duration(seconds: 0));
      expect(a.player.position, closeTo(room.expected, 0.05));
      expect(b.player.position, closeTo(a.player.position, 0.05));
    });
  });

  test('départ programmé avec une avance rapide lente : ce lecteur ne part pas en retard', () {
    fakeAsync((fa) {
      final room = Room(fa);
      final slow = Device(fa, room);
      final fast = Device(fa, room);
      slow.player.seekDelayMs = 250;
      room.set(playing: true, position: 100, leadMs: 400);
      slow.sync.apply();
      fast.sync.apply();
      fa.flushMicrotasks();
      fa.elapse(const Duration(milliseconds: 420));
      expect(fast.player.playing, isTrue);
      expect(slow.player.playing, isTrue, reason: 'le saut de 250 ms ne doit pas repousser le départ');
      expect(slow.player.position, closeTo(fast.player.position, 0.03));
    });
  });

  test('départ programmé, avance rapide plus longue que l\'attente : on part tout de suite, au bon endroit', () {
    fakeAsync((fa) {
      final room = Room(fa);
      final d = Device(fa, room);
      d.player.seekDelayMs = 600;
      room.set(playing: true, position: 100, leadMs: 400);
      d.sync.apply();
      fa.elapse(const Duration(milliseconds: 1300));
      expect(d.player.playing, isTrue);
      expect(d.player.position, closeTo(room.expected, 0.3));
    });
  });

  test('appareil qui dérive (+2 %) : rattrapé en douceur, sans saut', () {
    fakeAsync((fa) {
      final room = Room(fa);
      final fast = Device(fa, room, speed: 1.02);
      room.set(playing: true, position: 500);
      fast.sync.apply();
      fa.flushMicrotasks();
      final seeksBefore = fast.player.seeks;
      fast.run(const Duration(minutes: 2));
      expect((fast.player.position - room.expected).abs(), lessThan(0.1));
      expect(fast.player.rate, lessThan(1.0), reason: 'ralenti un peu pour rester calé');
      expect(fast.player.seeks, seeksBefore, reason: 'aucun saut visible');
    });
  });

  test('gros retard (après un chargement) : un seul saut à la bonne position', () {
    fakeAsync((fa) {
      final room = Room(fa);
      final d = Device(fa, room);
      room.set(playing: true, position: 1000);
      d.sync.apply();
      fa.flushMicrotasks();
      // Un vrai saut prend un peu de temps : compensé par une petite avance.
      d.player.seekDelayMs = 150;
      d.player.buffering = true;
      fa.elapse(const Duration(seconds: 6));
      d.player.buffering = false;
      final seeksBefore = d.player.seeks;
      d.run(const Duration(seconds: 10));
      expect(d.player.seeks - seeksBefore, 1);
      expect(d.player.position, closeTo(room.expected, 0.05));
      expect(d.player.rate, 1.0);
    });
  });

  test('pause : tout le monde s\'arrête sur la même image', () {
    fakeAsync((fa) {
      final room = Room(fa);
      final a = Device(fa, room);
      final b = Device(fa, room, offsetMs: -2500, measureErrorMs: -6);
      room.set(playing: true, position: 50);
      for (final d in [a, b]) {
        d.sync.apply();
      }
      fa.flushMicrotasks();
      a.run(const Duration(seconds: 3));
      room.set(playing: false, position: 53.2);
      for (final d in [a, b]) {
        d.sync.apply();
      }
      fa.flushMicrotasks();
      b.run(const Duration(seconds: 2));
      for (final d in [a, b]) {
        expect(d.player.playing, isFalse);
        expect(d.player.position, closeTo(53.2, 0.15));
      }
    });
  });

  test('pendant un chargement : vitesse normale, rien d\'autre', () {
    fakeAsync((fa) {
      final room = Room(fa);
      final d = Device(fa, room);
      room.set(playing: true, position: 10);
      d.sync.apply();
      fa.flushMicrotasks();
      d.player.setRate(1.03);
      d.player.buffering = true;
      d.run(const Duration(seconds: 2));
      expect(d.player.rate, 1.0);
    });
  });

  test('lecteur pas prêt (écran fermé, vidéo qui charge) : aucune correction', () {
    fakeAsync((fa) {
      final room = Room(fa);
      final d = Device(fa, room)..ready = false;
      room.set(playing: true, position: 300);
      d.run(const Duration(seconds: 5));
      expect(d.player.playing, isFalse);
      expect(d.player.seeks, 0);
    });
  });

  test('une avance rapide lente : jamais deux corrections en même temps', () {
    fakeAsync((fa) {
      final room = Room(fa);
      final d = Device(fa, room);
      room.set(playing: true, position: 2000);
      d.player.seekDelayMs = 2000;
      d.player.play();
      d.run(const Duration(seconds: 3));
      expect(d.player.seeks, 1);
    });
  });

  test('vitesse de rattrapage : bornée et par petits pas', () {
    expect(PlaybackSync.rateFor(0.02), 1.0);
    expect(PlaybackSync.rateFor(0.4), 0.95, reason: 'jamais plus de 5 % plus lent');
    expect(PlaybackSync.rateFor(1.0), 0.95);
    expect(PlaybackSync.rateFor(-1.0), 1.05);
    expect(PlaybackSync.rateFor(0.1), 0.975);
  });
}
