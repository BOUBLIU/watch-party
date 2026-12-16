import 'package:flutter_test/flutter_test.dart';
import 'package:watch_party/services/track_fallback.dart';

void main() {
  const auto = TrackInfo(id: 'auto'), no = TrackInfo(id: 'no');

  group('son illisible (TrueHD)', () {
    const truehd = TrackInfo(id: '1', codec: 'truehd', language: 'eng');
    const ac3En = TrackInfo(id: '2', codec: 'ac3', language: 'eng');
    const ac3Fr = TrackInfo(id: '3', codec: 'eac3', language: 'fre');
    const truehdFr = TrackInfo(id: '4', codec: 'truehd', language: 'fre');

    test('même langue en priorité', () {
      expect(replacementAudio([auto, no, truehd, ac3Fr, ac3En], truehd, {'truehd'})!.id, '2');
    });
    test('sinon le français', () {
      expect(replacementAudio([truehd, truehdFr, ac3Fr], truehd, {'truehd'})!.id, '3');
    });
    test('aucune piste lisible : rien', () {
      expect(replacementAudio([auto, truehd, truehdFr], truehd, {'truehd'}), isNull);
    });
  });

  group('sous-titres en image (PGS)', () {
    const pgsFr = TrackInfo(id: '1', codec: 'hdmv_pgs_subtitle', language: 'fre');
    const srtFr = TrackInfo(id: '2', codec: 'subrip', language: 'fre');
    const srtEn = TrackInfo(id: '3', codec: 'subrip', language: 'eng');
    const pgsEn = TrackInfo(id: '4', codec: 'hdmv_pgs_subtitle', language: 'eng');

    test('reconnus', () {
      expect(isImageSubtitle('hdmv_pgs_subtitle'), isTrue);
      expect(isImageSubtitle('dvd_subtitle'), isTrue);
      expect(isImageSubtitle('subrip'), isFalse);
      expect(isImageSubtitle(null), isFalse);
    });
    test('texte dans la même langue', () {
      expect(replacementSubtitle([no, pgsFr, srtEn, srtFr], pgsFr)!.id, '2');
    });
    test('autre langue : seulement si français', () {
      expect(replacementSubtitle([pgsEn, srtFr], pgsEn)!.id, '2');
      expect(replacementSubtitle([pgsFr, srtEn, pgsEn], pgsFr), isNull);
    });
  });
}
