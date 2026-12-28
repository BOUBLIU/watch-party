import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:essai_youtube/lecteur_youtube.dart';
import 'package:essai_youtube/observation.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';

// La vraie synchro de Choupiflix, pour vérifier qu'elle sait piloter YouTube.
// ignore: avoid_relative_lib_imports
import '../../lib/models.dart';
// ignore: avoid_relative_lib_imports
import '../../lib/sync/playback_sync.dart' as choupiflix;

const _v1 = 'aqz-KE-bpKQ', _v2 = 'dQw4w9WgXcQ';

/// Une page YouTube simulée : elle avance avec l'horloge, répond avec du
/// retard, et ne donne son état que quatre fois par seconde.
class FaussePage {
  FaussePage(this.t, {this.retard = const Duration(milliseconds: 15)}) {
    lecteur = LecteurYoutube(maintenant: heure)..brancher(executer);
    Timer.periodic(const Duration(milliseconds: 250), (_) => envoyer());
  }
  final FakeAsync t;
  final Duration retard;
  late final LecteurYoutube lecteur;
  final commandes = <String>[];

  String id = _v1;
  double duree = 600;
  bool lecture = false, charge = false, pub = false, muette = false;
  double vitesse = 1;
  double _pos = 0;
  int _depuis = 0;

  /// Temps (ms) entre « lecture » annoncée et la vidéo qui avance vraiment.
  int demarrage = 0;

  int heure() => 1000000 + t.elapsed.inMilliseconds;
  double get position =>
      min(duree, _pos + (lecture && !charge && !pub ? max(0, heure() - _depuis) / 1000 * vitesse : 0));
  void changer(void Function() f) {
    _pos = position;
    _depuis = heure();
    f();
  }

  void allerA(double s) => changer(() => _pos = s);

  Map<String, Object?> etat() => {
    'id': id,
    'position': pub ? 3.0 : position,
    'duree': pub ? 15 : duree,
    'lecture': lecture,
    'charge': charge || pub,
    'vitesse': vitesse,
    'horsVideo': pub,
    'date': heure(),
  };

  void envoyer() {
    if (muette) return;
    final e = lireObservation(['etat', etat()])! as EtatLecture;
    Timer(retard, () => lecteur.recevoir(e));
  }

  Future<Object?> executer(String js) async {
    await Future<void>.delayed(retard);
    final nombre = RegExp(r'(?:currentTime|playbackRate) = ([0-9.]+);').firstMatch(js);
    changer(() {
      if (js.contains('.play()')) {
        commandes.add('lecture');
        lecture = true;
        _depuis += demarrage;
      } else if (js.contains('.pause()')) {
        commandes.add('pause');
        if (!pub) lecture = false;
      } else if (js.contains('currentTime = ')) {
        commandes.add('avance ${nombre![1]}');
        if (!pub) {
          _pos = double.parse(nombre[1]!);
          _depuis += demarrage;
        }
      } else if (js.contains('playbackRate = ')) {
        commandes.add('vitesse ${nombre![1]}');
        if (!pub) vitesse = double.parse(nombre[1]!);
      }
    });
    final reponse = jsonEncode(etat());
    await Future<void>.delayed(retard);
    return reponse;
  }
}

/// Le contrat est le même mot pour mot ; seul le nom du type diffère entre les deux projets.
class _PourChoupiflix implements choupiflix.SyncPlayer {
  _PourChoupiflix(this.l);
  final SyncPlayer l;
  @override
  double get position => l.position;
  @override
  double get duration => l.duration;
  @override
  bool get playing => l.playing;
  @override
  bool get buffering => l.buffering;
  @override
  double get rate => l.rate;
  @override
  Future<void> play() => l.play();
  @override
  Future<void> pause() => l.pause();
  @override
  Future<void> seek(double seconds) => l.seek(seconds);
  @override
  Future<void> setRate(double rate) => l.setRate(rate);
}

void main() {
  group('messages d\'état', () {
    Map<String, Object?> bon() => {
      'id': _v1,
      'position': 12.5,
      'duree': 600,
      'lecture': true,
      'charge': false,
      'vitesse': 1,
      'horsVideo': false,
      'date': 1767000000000,
    };

    test('compris', () {
      final e = lireObservation(['etat', bon()])! as EtatLecture;
      expect((e.id, e.position, e.duree, e.lecture, e.charge, e.vitesse), (_v1, 12.5, 600.0, true, false, 1.0));
    });

    for (final (nom, champ, valeur) in [
      ('identifiant faux', 'id', '<script>'),
      ('position négative', 'position', -1),
      ('position infinie', 'position', double.infinity),
      ('durée en texte', 'duree', '600'),
      ('lecture absente', 'lecture', null),
      ('vitesse nulle', 'vitesse', 0),
      ('vitesse absurde', 'vitesse', 100),
      ('date absente', 'date', null),
    ]) {
      test('refuse : $nom', () => expect(lireObservation(['etat', bon()..[champ] = valeur]), isNull));
    }
  });

  void essai(String nom, void Function(FakeAsync t, FaussePage p) corps) =>
      test(nom, () => fakeAsync((t) => corps(t, FaussePage(t))));

  group('position estimée', () {
    essai('exacte entre deux envois, à toute vitesse', (t, p) {
      p.changer(() {
        p.lecture = true;
        p.vitesse = 1.05;
      });
      t.elapse(const Duration(seconds: 2));
      for (var i = 0; i < 40; i++) {
        t.elapse(const Duration(milliseconds: 37));
        expect(p.lecteur.position, closeTo(p.position, 0.005));
      }
    });

    essai('figée en pause et pendant un chargement', (t, p) {
      p.allerA(42);
      t.elapse(const Duration(seconds: 2));
      expect(p.lecteur.position, 42);
      p.changer(() {
        p.lecture = true;
        p.charge = true;
      });
      t.elapse(const Duration(seconds: 2));
      expect(p.lecteur.position, 42);
      expect(p.lecteur.buffering, isTrue);
    });

    essai('jamais au-delà de la fin', (t, p) {
      p.allerA(599.9);
      p.changer(() => p.lecture = true);
      t.elapse(const Duration(milliseconds: 300));
      p.muette = true;
      t.elapse(const Duration(seconds: 2));
      expect(p.lecteur.position, 600);
    });

    essai('page muette pendant la lecture : arrêtée au bout de 3 s, et en chargement', (t, p) {
      p.changer(() => p.lecture = true);
      t.elapse(const Duration(seconds: 1));
      p.muette = true;
      final avant = p.lecteur.position;
      t.elapse(const Duration(seconds: 30));
      expect(p.lecteur.position, lessThan(avant + 3.3));
      expect(p.lecteur.buffering, isTrue);
    });

    essai('avance : la nouvelle position compte tout de suite, sans retour en arrière', (t, p) {
      p.changer(() => p.lecture = true);
      t.elapse(const Duration(milliseconds: 1249)); // un envoi est en route
      unawaited(p.lecteur.seek(300));
      for (var i = 0; i < 100; i++) {
        expect(p.lecteur.position, inInclusiveRange(299.9, 302));
        t.elapse(const Duration(milliseconds: 10));
      }
    });

    essai('écart d\'estimation mesuré', (t, p) {
      p.changer(() => p.lecture = true);
      t.elapse(const Duration(seconds: 3));
      expect(p.lecteur.ecartEstimation, lessThan(0.005));
    });

    essai('écart : le démarrage du lecteur ne compte pas, comme pour la synchro', (t, p) {
      p.demarrage = 100;
      t.elapse(const Duration(seconds: 1));
      expect(p.lecteur.ecartEstimation, isNull, reason: 'rien mesuré encore');
      unawaited(p.lecteur.play());
      t.elapse(const Duration(seconds: 3));
      expect(p.lecteur.ecartEstimation, lessThan(0.005));
      unawaited(p.lecteur.seek(200));
      t.elapse(const Duration(seconds: 3));
      expect(p.lecteur.ecartEstimation, lessThan(0.005));
    });

    essai('écart : une vraie erreur en pleine lecture est bien comptée', (t, p) {
      p.changer(() => p.lecture = true);
      t.elapse(const Duration(seconds: 3));
      p.allerA(p.position - 0.2);
      t.elapse(const Duration(seconds: 1));
      expect(p.lecteur.ecartEstimation, closeTo(0.2, 0.005));
    });
  });

  group('pub', () {
    essai('compte comme un chargement, position de la vidéo gardée', (t, p) {
      p.allerA(100);
      t.elapse(const Duration(seconds: 1));
      p.changer(() => p.pub = p.lecture = true);
      t.elapse(const Duration(seconds: 5));
      expect(p.lecteur.buffering, isTrue);
      expect((p.lecteur.position, p.lecteur.duration), (100.0, 600.0));
    });

    essai('avant la vidéo : durée inconnue, donc pas encore ouverte', (t, p) {
      p.changer(() => p.pub = p.lecture = true);
      t.elapse(const Duration(seconds: 5));
      expect(p.lecteur.duration, 0);
    });
  });

  essai('changement de vidéo : rien ne reste de l\'ancienne', (t, p) {
    p.allerA(100);
    t.elapse(const Duration(seconds: 1));
    p.changer(() {
      p.id = _v2;
      p.pub = true;
    });
    t.elapse(const Duration(seconds: 1));
    expect((p.lecteur.videoId, p.lecteur.position, p.lecteur.duration), (_v2, 0.0, 0.0));
  });

  test('page fermée ou qui ne répond pas : les commandes rendent la main', () {
    fakeAsync((t) {
      final l = LecteurYoutube();
      var finies = 0;
      l.play().then((_) => finies++);
      l.brancher((_) => Completer<Object?>().future);
      l.pause().then((_) => finies++);
      l.brancher((_) async => throw StateError('page fermée'));
      l.seek(3).then((_) => finies++);
      t.elapse(const Duration(seconds: 5));
      expect(finies, 3);
    });
  });

  test('nouvelle vue (filtres mis à jour) : fermer l\'ancienne ne coupe pas la nouvelle', () async {
    final recus = <String>[];
    Future<Object?> vers(String nom) async {
      recus.add(nom);
      return null;
    }

    final l = LecteurYoutube()
      ..brancher((_) => vers('ancienne'), page: 1)
      ..brancher((_) => vers('nouvelle'), page: 2)
      ..debrancher(1);
    await l.play();
    l.debrancher(2);
    await l.play();
    expect(recus, ['nouvelle']);
  });

  test('une valeur impossible n\'arrive jamais à la page', () async {
    final recus = <String>[];
    final l = LecteurYoutube()
      ..brancher((js) async {
        recus.add(js);
        return null;
      });
    await l.seek(double.nan);
    await l.setRate(double.infinity);
    expect(recus, isEmpty);
  });

  group('piloté par la vraie synchro de Choupiflix', () {
    late PlaybackState salon;
    choupiflix.PlaybackSync brancher(FakeAsync t, FaussePage p) {
      final s = choupiflix.PlaybackSync(
        player: _PourChoupiflix(p.lecteur),
        remote: () => salon,
        serverNow: p.heure,
        ready: () => true,
        clock: p.heure,
      );
      Timer.periodic(const Duration(milliseconds: 500), (_) => s.correct());
      return s;
    }

    PlaybackState etat(FaussePage p, double position, {bool lecture = true}) =>
        PlaybackState(playing: lecture, position: position, updatedAt: p.heure());

    essai('« Lecture » lance la vidéo et la cale à moins de 60 ms, puis elle y reste', (t, p) {
      t.elapse(const Duration(seconds: 1));
      salon = etat(p, 100);
      final s = brancher(t, p);
      s.apply();
      t.elapse(const Duration(seconds: 12));
      final avances = p.commandes.where((c) => c.startsWith('avance')).length;
      for (var i = 0; i < 60; i++) {
        t.elapse(const Duration(seconds: 1));
        expect((p.position - salon.positionAt(p.heure())).abs(), lessThan(0.06));
      }
      expect(p.commandes.where((c) => c.startsWith('avance')).length, avances, reason: 'aucun saut une fois calée');
    });

    essai('pub chez l\'un, salon en pause pour l\'attendre : la pub finit, puis tout repart calé', (t, p) {
      t.elapse(const Duration(seconds: 1));
      salon = etat(p, 100);
      final s = brancher(t, p);
      s.apply();
      t.elapse(const Duration(seconds: 10));
      p.changer(() => p.pub = true);
      t.elapse(const Duration(seconds: 1));
      expect(p.lecteur.buffering, isTrue);
      salon = etat(p, salon.positionAt(p.heure()), lecture: false);
      s.apply();
      t.elapse(const Duration(seconds: 5));
      expect(p.lecture, isTrue, reason: 'une pub en pause ne finirait jamais');
      p.changer(() => p.pub = false);
      t.elapse(const Duration(seconds: 3));
      expect(p.lecture, isFalse, reason: 'le salon est encore en pause');
      expect(p.position, closeTo(salon.position, 0.25));
      salon = etat(p, salon.position);
      s.apply();
      t.elapse(const Duration(seconds: 15));
      expect(p.position, closeTo(salon.positionAt(p.heure()), 0.06));
    });
  });
}
