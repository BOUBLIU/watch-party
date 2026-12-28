import 'package:flutter_test/flutter_test.dart';
import 'package:watch_party/models.dart';
import 'package:watch_party/services/episodes.dart';
import 'package:watch_party/services/source_picker.dart';

StreamSource src(String name, String desc, String file) =>
    StreamSource(addonName: 'Torrentio', name: name, description: desc, url: 'https://torbox.example/dl/$file');

final show = MetaItem(
  id: 'tt1',
  type: 'series',
  name: 'Orgueil',
  videos: [
    MetaVideo(id: 'tt1:2:1', season: 2, episode: 1, title: 'Retour'),
    MetaVideo(id: 'tt1:0:1', season: 0, episode: 1, title: 'Bonus'),
    MetaVideo(id: 'tt1:1:2', season: 1, episode: 2),
    MetaVideo(id: 'tt1:1:1', season: 1, episode: 1, title: 'Début'),
  ],
);

void main() {
  group('épisodes', () {
    test('épisode suivant : dans l\'ordre, saison suivante après la fin, sans les bonus', () {
      final eps = sortedEpisodes(show);
      expect(eps.map((v) => v.id), ['tt1:0:1', 'tt1:1:1', 'tt1:1:2', 'tt1:2:1']);
      expect(nextEpisode(show, eps[1])?.id, 'tt1:1:2');
      expect(nextEpisode(show, eps[2])?.id, 'tt1:2:1');
      expect(nextEpisode(show, eps[3]), isNull);
    });

    test('média envoyé au lecteur : titre, épisode suivant, finale', () {
      final s = src('1080p', 'Orgueil.S01E01.1080p-GRP.mkv', 'a.mkv');
      final ep = show.videos.firstWhere((v) => v.id == 'tt1:1:1');
      final m = mediaFor(show, s, ep.id, ep);
      expect(m.title, 'Orgueil — S01E01');
      expect(m.episodeLabel, 'S1:É1 · Début');
      expect(m.nextVideoId, 'tt1:1:2');
      expect(m.nextLabel, 'S1:É2');
      expect(m.isFinale, isFalse);
      final last = show.videos.firstWhere((v) => v.id == 'tt1:2:1');
      expect(mediaFor(show, s, last.id, last).isFinale, isTrue);
    });

    test('changer de source garde tout le reste', () {
      final ep = show.videos.firstWhere((v) => v.id == 'tt1:1:1');
      final m = mediaFor(show, src('a', 'x', 'a.mkv'), ep.id, ep);
      final n = m.withSource('https://autre/b.mkv', {'X': '1'});
      expect(n.url, 'https://autre/b.mkv');
      expect(n.httpHeaders, {'X': '1'});
      expect(
        n.toJson()
          ..remove('url')
          ..remove('httpHeaders'),
        m.toJson()
          ..remove('url')
          ..remove('httpHeaders'),
      );
    });
  });

  group('source de secours', () {
    final failing = src(
      'Torrentio\n1080p',
      'Orgueil.S01E01.1080p.WEB.x264-SADPANDA.mkv',
      'Orgueil.S01E01.1080p.WEB.x264-SADPANDA.mkv',
    );
    final sameGroup = src('Torrentio\n720p', 'Orgueil.S01E01.720p.WEB.x264-SADPANDA.mkv', 'b-SADPANDA.mkv');
    final other = src('Torrentio\n1080p', 'Orgueil.S01E01.1080p.WEB.x264-OTHER.mkv', 'c-OTHER.mkv');
    final all = [failing, other, sameGroup];

    test('équipe de publication lue dans le lien', () {
      expect(SourcePicker.groupFromUrl(failing.url!), 'SADPANDA');
      expect(SourcePicker.groupFromUrl('https://x/dl/Film%20Name.2020.1080p-FGT.mp4'), 'FGT');
      expect(SourcePicker.groupFromUrl('https://x/dl/Am%C3%A9lie.100%25.2001.1080p-FGT.mkv'), 'FGT');
      expect(SourcePicker.groupFromUrl('https://x/relay?token=abc'), isNull);
      expect(SourcePicker.groupFromUrl('pas un lien'), isNull);
    });

    test('jamais la source qui vient d\'échouer', () {
      final next = replacementSource(all, failedUrl: failing.url!, tried: {});
      expect(next, isNotNull);
      expect(next!.url, isNot(failing.url));
    });

    test('même version de préférence (équipe tirée du lien qui échoue)', () {
      final next = replacementSource(all, failedUrl: failing.url!, tried: {});
      expect(next!.url, sameGroup.url);
    });

    test('ne réessaie pas une source déjà essayée, et s\'arrête quand tout a été essayé', () {
      final tried = {failing.url!, sameGroup.url!};
      expect(replacementSource(all, failedUrl: failing.url!, tried: tried)!.url, other.url);
      tried.add(other.url!);
      expect(replacementSource(all, failedUrl: failing.url!, tried: tried), isNull);
    });

    test('version choisie sur la fiche : prioritaire sur celle du lien', () {
      final next = replacementSource(all, failedUrl: failing.url!, tried: {}, preferGroup: 'OTHER');
      expect(next!.url, other.url);
    });
  });
}
