import 'package:flutter_test/flutter_test.dart';
import 'package:youtube/youtube.dart';

const _a = 'aqz-KE-bpKQ', _b = 'dQw4w9WgXcQ';

EtatLecture _etat(String id, {double duree = 60, bool horsVideo = false}) => EtatLecture(
  id,
  position: 5,
  duree: duree,
  lecture: true,
  charge: false,
  vitesse: 1,
  horsVideo: horsVideo,
  date: 1000,
);

void main() {
  group('messages de la page', () {
    test('un geste de la personne', () {
      for (final (texte, type) in [
        ('lecture', TypeGeste.lecture),
        ('pause', TypeGeste.pause),
        ('avance', TypeGeste.avance),
      ]) {
        final o = lireObservation(['geste', _a, texte, 12.5]);
        expect(o, isA<Geste>());
        expect(((o! as Geste).type, (o as Geste).position, o.id), (type, 12.5, _a));
      }
    });

    test('une vidéo choisie, avec son titre sur une ligne', () {
      final o = lireObservation(['choix', _a, true, ' Un\n titre ']);
      expect(o, isA<VideoChoisie>());
      expect(((o! as VideoChoisie).automatique, (o as VideoChoisie).titre), (true, 'Un titre'));
    });

    test('tout ce qui n\'est pas exactement prévu est ignoré', () {
      for (final m in <List<Object?>>[
        ['geste', _a, 'efface', 1],
        ['geste', _a, 'pause', -1],
        ['geste', _a, 'pause', double.nan],
        ['geste', _a, 'pause', '1'],
        ['geste', _a, 'pause'],
        ['geste', 'trop-court', 'pause', 1],
        ['choix', _a, 'oui', 'titre'],
        ['choix', _a, true],
        ['choix', 'https://exemple', true, 'titre'],
      ]) {
        expect(lireObservation(m), isNull, reason: '$m');
      }
    });
  });

  group('lecteur', () {
    late LecteurYoutube lecteur;
    setUp(() => lecteur = LecteurYoutube(maintenant: () => 1000));

    test('prêt quand la durée est connue, jamais pendant une pub', () {
      lecteur.observer(_etat(_a, horsVideo: true));
      expect(lecteur.pret, isFalse);
      lecteur.observer(_etat(_a));
      expect(lecteur.pret, isTrue);
    });

    test('un direct n\'a pas de durée : prêt quand la page le dit', () {
      lecteur.observer(_etat(_a, duree: 0));
      expect(lecteur.pret, isFalse);
      lecteur.observer(VideoPrete(_a));
      expect(lecteur.pret, isTrue);
      lecteur.observer(_etat(_b, duree: 0));
      expect(lecteur.pret, isFalse, reason: 'une autre vidéo');
    });

    test('refusée par YouTube, puis rouverte', () {
      lecteur.observer(_etat(_a, duree: 0));
      lecteur.observer(ErreurVideo(_a, 'indisponible'));
      expect(lecteur.refusee, isTrue);
      lecteur.observer(VideoOuverte(_a));
      expect(lecteur.refusee, isFalse);
    });

    test('le titre est celui de la vidéo affichée', () {
      lecteur.observer(_etat(_a));
      lecteur.observer(VideoChoisie(_a, automatique: false, titre: 'Lapin'));
      expect(lecteur.titre, 'Lapin');
      lecteur.observer(_etat(_b));
      expect(lecteur.titre, isNull);
    });

    test('gestes et choix sont transmis ; quitter la vidéo l\'oublie', () {
      final recu = <String>[];
      lecteur
        ..onGeste = ((g) => recu.add(g.type.name))
        ..onChoix = ((c) => recu.add(c.titre));
      var change = 0;
      lecteur.addListener(() => change++);
      lecteur
        ..observer(_etat(_a))
        ..observer(Geste(_a, TypeGeste.pause, 5))
        ..observer(VideoChoisie(_a, automatique: false, titre: 'Lapin'));
      expect(recu, ['pause', 'Lapin']);
      final avant = change;
      lecteur.quitter();
      expect((lecteur.videoId, lecteur.duration, lecteur.pret), (null, 0, false));
      expect(change, avant + 1);
    });
  });
}
