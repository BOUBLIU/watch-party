import 'package:essai_youtube/lien_youtube.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const id = 'aqz-KE-bpKQ';

  for (final lien in [
    'https://www.youtube.com/watch?v=$id',
    'https://www.youtube.com/watch?list=PL123&v=$id&t=42s',
    'https://m.youtube.com/watch?v=$id',
    'youtube.com/watch?v=$id',
    'https://youtu.be/$id?si=abc',
    'https://www.youtube.com/shorts/$id',
    'https://www.youtube.com/live/$id?feature=share',
    '  $id  ',
  ]) {
    test('reconnaît « $lien »', () => expect(idVideo(lien), id));
  }

  for (final texte in [
    '',
    'bonjour',
    'https://www.youtube.com/',
    'https://www.youtube.com/watch?v=',
    'https://www.youtube.com/watch?v=trop-court',
    'https://youtube.com.pirate.fr/watch?v=$id',
    'https://vimeo.com/$id',
    'http://[mauvais',
  ]) {
    test('refuse « $texte »', () => expect(idVideo(texte), isNull));
  }

  test('ouvre la page normale', () {
    expect(pageVideo(id).toString(), 'https://www.youtube.com/watch?v=$id');
  });
}
