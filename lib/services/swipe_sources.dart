import '../game/swipe.dart';
import '../models.dart';
import 'addons.dart';
import 'tmdb.dart';

/// Cartes du swipe, côté hôte : catalogue Stremio (Cinemeta) et recommandations
/// TMDB (seulement si une clé TMDB est enregistrée sur le PC).
class StremioTmdbSources implements SwipeSources {
  StremioTmdbSources({required this.addons, required this.tmdb});
  final AddonService addons;
  final Tmdb tmdb;

  /// « 148 min », « 2h 28min » ou « 45 » → minutes.
  static int? minutes(String? runtime) {
    if (runtime == null) return null;
    final h = RegExp(r'(\d+)\s*h').firstMatch(runtime);
    final m = RegExp(r'(\d+)\s*m').firstMatch(runtime) ?? (h == null ? RegExp(r'(\d+)').firstMatch(runtime) : null);
    final total = (h == null ? 0 : int.parse(h.group(1)!) * 60) + (m == null ? 0 : int.parse(m.group(1)!));
    return total > 0 ? total : null;
  }

  static Map<String, dynamic> card(MetaItem m) {
    final year = RegExp(r'\d{4}').firstMatch(m.releaseInfo ?? '')?.group(0);
    final rating = double.tryParse(m.imdbRating ?? '');
    return {
      'id': m.id,
      'type': m.type == 'series' ? 'series' : 'movie',
      'name': m.name,
      'poster': ?m.poster,
      'background': ?m.background,
      'year': ?year,
      'genres': m.genres,
      'runtime': ?minutes(m.runtime),
      if (rating != null && rating > 0) 'rating': rating,
      'description': ?m.description,
    };
  }

  @override
  Future<List<Map<String, dynamic>>> popular(String type, {String? genre}) async =>
      (await addons.catalog(type, genre: genre)).where((m) => m.id.startsWith('tt')).map(card).toList();

  @override
  Future<List<Map<String, dynamic>>> recommendations(String metaId, String type) async =>
      tmdb.available ? tmdb.recommendations(metaId, type) : const [];
}
