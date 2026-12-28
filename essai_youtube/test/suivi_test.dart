import 'package:essai_youtube/observation.dart';
import 'package:essai_youtube/suivi.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';

const _v1 = 'aqz-KE-bpKQ', _v2 = 'dQw4w9WgXcQ';

void main() {
  group('messages de la page', () {
    test('les messages prévus sont compris', () {
      expect(lireObservation(['ouverte', _v1]), isA<VideoOuverte>().having((o) => o.id, 'id', _v1));
      expect(lireObservation(['prete', _v1]), isA<VideoPrete>());
      expect(lireObservation(['pub', _v1]), isA<PubVue>());
      expect(lireObservation(['finPub', _v1]), isA<PubFinie>());
      expect(
        lireObservation(['erreur', _v1, 'Vidéo\nprivée | x']),
        isA<ErreurVideo>().having((o) => o.raison, 'raison', 'Vidéo privée x'),
      );
      expect((lireObservation(['erreur', _v1, 'a' * 5000])! as ErreurVideo).raison.length, 200);
    });

    for (final args in <List<dynamic>>[
      [],
      ['prete'],
      ['prete', 12],
      ['prete', 'pas un identifiant'],
      ['autre', _v1],
      [
        {'type': 'prete'},
      ],
      ['erreur', _v1],
    ]) {
      test('ignore $args', () => expect(lireObservation(args), isNull));
    }
  });

  group('suivi', () {
    late List<String> notes;
    void essai(String nom, void Function(FakeAsync t, Suivi s) corps) => test(
      nom,
      () => fakeAsync((t) {
        notes = [];
        final s = Suivi((type, id, [detail]) => notes.add([type, id, ?detail].join(' ')));
        corps(t, s);
        s.dispose();
      }),
    );

    essai('vidéo prête à temps : aucun échec', (t, s) {
      s.recevoir(VideoOuverte(_v1));
      t.elapse(const Duration(seconds: 19));
      s.recevoir(VideoPrete(_v1));
      t.elapse(const Duration(minutes: 5));
      expect(notes, ['video $_v1']);
    });

    essai('rien en 20 s : un échec, un seul', (t, s) {
      s.recevoir(VideoOuverte(_v1));
      t.elapse(const Duration(minutes: 5));
      expect(notes, ['video $_v1', 'echec $_v1 rien au bout de 20 s']);
    });

    essai('erreur affichée par YouTube : un seul échec', (t, s) {
      s.recevoir(VideoOuverte(_v1));
      s.recevoir(ErreurVideo(_v1, 'Vidéo privée'));
      s.recevoir(ErreurVideo(_v1, 'Vidéo privée'));
      t.elapse(const Duration(minutes: 5));
      expect(notes, ['video $_v1', 'echec $_v1 Vidéo privée']);
    });

    essai('erreur en pleine lecture : comptée', (t, s) {
      s
        ..recevoir(VideoOuverte(_v1))
        ..recevoir(VideoPrete(_v1));
      t.elapse(const Duration(minutes: 3));
      s.recevoir(ErreurVideo(_v1, 'Une erreur est survenue'));
      expect(notes.last, 'echec $_v1 Une erreur est survenue');
    });

    essai('une longue pub n\'est pas un échec, un blocage après elle si', (t, s) {
      s
        ..recevoir(VideoOuverte(_v1))
        ..recevoir(PubVue(_v1));
      t.elapse(const Duration(seconds: 60));
      expect(notes, ['video $_v1', 'pub $_v1']);
      s.recevoir(PubFinie(_v1));
      t.elapse(const Duration(seconds: 21));
      expect(notes.last, startsWith('echec $_v1'));
    });

    essai('pub au milieu d\'une vidéo déjà prête : pas d\'échec après', (t, s) {
      s
        ..recevoir(VideoOuverte(_v1))
        ..recevoir(VideoPrete(_v1))
        ..recevoir(PubVue(_v1))
        ..recevoir(PubFinie(_v1));
      t.elapse(const Duration(minutes: 5));
      expect(notes, ['video $_v1', 'pub $_v1']);
    });

    essai('passage à une autre vidéo dans la page : chacune comptée une fois', (t, s) {
      s.recevoir(VideoOuverte(_v1));
      t.elapse(const Duration(seconds: 5));
      s.recevoir(VideoOuverte(_v2));
      s.recevoir(VideoPrete(_v1)); // en retard : ne vaut pas pour la nouvelle
      t.elapse(const Duration(seconds: 21));
      expect(notes, ['video $_v1', 'video $_v2', 'echec $_v2 rien au bout de 20 s']);
    });

    essai('écran des cookies avant la vidéo : ni échec ni double compte', (t, s) {
      s.recevoir(VideoOuverte(_v1));
      s.quitter();
      t.elapse(const Duration(minutes: 1));
      s.recevoir(VideoOuverte(_v1));
      t.elapse(const Duration(seconds: 5));
      s.recevoir(VideoPrete(_v1));
      expect(notes, ['video $_v1']);
    });

    essai('même vidéo rouverte après un échec : nouvel essai compté', (t, s) {
      s.recevoir(VideoOuverte(_v1));
      t.elapse(const Duration(seconds: 21));
      s.recevoir(VideoOuverte(_v1));
      s.recevoir(VideoPrete(_v1));
      expect(notes.where((n) => n == 'video $_v1').length, 2);
    });
  });
}
