import 'package:flutter_test/flutter_test.dart';
import 'package:watch_party/models.dart';
import 'package:watch_party/services/secret_links.dart';

const key = '0f1e2d3c-4b5a-6978-8796-a5b4c3d2e1f0';
const hash = 'aabbccddeeff00112233445566778899aabbccdd';
const resolve = 'https://torrentio.strem.fun/resolve/torbox/$key/$hash/null/0/Film.2020.1080p-GRP.mkv';

void main() {
  test('repère la clé dans un lien Torrentio, pas le hash du torrent', () {
    expect(LinkSecrets.secretsIn(resolve), {key});
    expect(LinkSecrets.hasSecret(resolve), isTrue);
    expect(LinkSecrets.hasSecret('https://cdn.example/dl/Film.mkv'), isFalse);
    expect(LinkSecrets.hasSecret('https://x/stream?apikey=abc123'), isTrue);
    expect(LinkSecrets.hasSecret('https://x/stream.mkv', {'Authorization': 'Bearer x'}), isTrue);
    // Real-Debrid : longue clé sans tirets.
    expect(
      LinkSecrets.hasSecret(
        'https://torrentio.strem.fun/resolve/realdebrid/ABCDEFGHIJ1234567890KLMNOPQRSTUV12345678ABCDEFGHIJKL/x',
      ),
      isTrue,
    );
  });

  test('nom de fichier avec un « % » ou des accents : la clé est trouvée, rien ne plante', () {
    const odd = 'https://torrentio.strem.fun/resolve/torbox/$key/$hash/null/0/Am%C3%A9lie%20100%25.mkv';
    expect(LinkSecrets.secretsIn(odd), {key});
    expect(LinkSecrets.secretsIn('https://x/resolve/torbox/$key/$hash/100%.mkv'), {key});
    expect(LinkSecrets.shareable('https://cdn.example/dl/Am%C3%A9lie%20100%.mkv', odd), isTrue);
    expect(LinkSecrets.shareable('https://cdn.example/dl/$key/100%.mkv', odd), isFalse);
  });

  test('lien final partageable seulement sans la clé', () {
    expect(LinkSecrets.shareable('https://store-1.tb-cdn.example/dl/9/Film.mkv?token=t', resolve), isTrue);
    expect(LinkSecrets.shareable(resolve, resolve), isFalse, reason: 'pas de redirection');
    expect(LinkSecrets.shareable('https://cdn.example/dl/$key/Film.mkv', resolve), isFalse);
    expect(LinkSecrets.shareable('https://cdn.example/Film.mkv', resolve, {'X': '1'}), isFalse);
    expect(LinkSecrets.shareable('ftp://cdn.example/Film.mkv', resolve), isFalse);
  });

  test('journal : clés masquées, le reste lisible', () {
    final t = LinkSecrets.redact('Erreur lecteur : Failed to open $resolve.');
    expect(t, isNot(contains(key)));
    expect(t, contains('/resolve/torbox/•••/'));
    expect(t, contains(hash), reason: 'le hash aide au diagnostic');
    expect(t, contains('Film.2020.1080p-GRP.mkv'));
    expect(LinkSecrets.redact('https://torrentio.strem.fun/torbox=$key|lang=fr/manifest.json'), isNot(contains(key)));
    expect(LinkSecrets.redact('GET https://api.x/v1?token=secret123&x=1'), contains('token=•••&x=1'));
    expect(
      LinkSecrets.redact('Source : passage à Show.S01E01.720p.HDTV.x264.VOSTFR-NTb.mkv (à 12 s)'),
      'Source : passage à Show.S01E01.720p.HDTV.x264.VOSTFR-NTb.mkv (à 12 s)',
    );
  });

  test('références : même lien, même référence, et la source reste lisible', () {
    final links = HiddenLinks(max: 2);
    final a = links.hide(resolve, null);
    expect(a, startsWith('${LinkSecrets.refScheme}:'));
    expect(a, isNot(contains(key)));
    expect(links.hide(resolve, null), a);
    expect(links.reveal(a)!.url, resolve);
    links.hide('https://a/1', null);
    links.hide('https://a/2', null);
    expect(links.reveal(a), isNull, reason: 'les plus anciennes sont oubliées');
    expect(StreamSource.fromJson('Hôte', {'name': 'T', 'url': a})?.url, a);
  });
}
