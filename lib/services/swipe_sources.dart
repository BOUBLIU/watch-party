import '../game/swipe.dart';
import '../game/taste.dart';
import '../models.dart';
import 'addons.dart';
import 'meta_cache.dart';
import 'tmdb.dart';

/// Cartes du swipe, côté hôte : catalogue Stremio (Cinemeta) et fiches TMDB
/// (seulement si une clé TMDB est enregistrée sur le PC).
class StremioTmdbSources implements SwipeSources {
  StremioTmdbSources({required this.addons, required this.tmdb, MetaCache? cache, int Function()? clock})
    : cache = cache ?? MetaCache(null),
      _clock = clock ?? (() => DateTime.now().millisecondsSinceEpoch);
  final AddonService addons;
  final Tmdb tmdb;
  final MetaCache cache;
  final int Function() _clock;

  /// Téléchargements en parallèle (TMDB accepte une quarantaine de requêtes
  /// par seconde ; on reste loin en dessous).
  static const _parallel = 6;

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

  /// Exécute [jobs] par petits groupes en parallèle ; une erreur n'arrête pas les autres.
  static Future<List<T?>> _batched<T>(List<Future<T?> Function()> jobs) async {
    final out = <T?>[];
    for (var i = 0; i < jobs.length; i += _parallel) {
      out.addAll(
        await Future.wait(
          jobs.skip(i).take(_parallel).map((j) async {
            try {
              return await j();
            } catch (_) {
              return null;
            }
          }),
        ),
      );
    }
    return out;
  }

  @override
  Future<Map<String, TitleMeta>> metas(List<SignalTitle> titles, FetchBudget budget) async {
    final out = <String, TitleMeta>{};
    final todo = <SignalTitle>[];
    for (final t in titles) {
      final m = cache.get(t.id);
      if (m != null) {
        out[t.id] = m;
      } else if (!cache.missing(t.id)) {
        todo.add(t);
      }
    }
    if (!tmdb.available) return out;
    final jobs = <Future<TitleMeta?> Function()>[];
    for (final t in todo) {
      if (!budget.take()) break;
      jobs.add(() async {
        final id = await tmdb.findId(t.id, t.type);
        final m = id == null ? null : await tmdb.titleMeta(t.type, id, now: _clock());
        // La fiche TMDB peut pointer vers un autre identifiant IMDb : on garde celui demandé.
        if (m == null || m.id != t.id) {
          cache.markMissing(t.id);
          return null;
        }
        cache.put(m);
        return m;
      });
    }
    for (final m in await _batched(jobs)) {
      if (m != null) out[m.id] = m;
    }
    return out;
  }

  @override
  Future<List<TitleMeta>> recommendations(TitleMeta seed, FetchBudget budget, {int limit = 8}) async {
    final out = <TitleMeta>[];
    final jobs = <Future<TitleMeta?> Function()>[];
    for (final id in seed.recos) {
      final cached = cache.byTmdb(seed.type, id);
      if (cached != null) {
        out.add(cached);
        continue;
      }
      final key = MetaCache.tmdbKey(seed.type, id);
      if (cache.missing(key) || !tmdb.available || out.length + jobs.length >= limit || !budget.take()) continue;
      jobs.add(() async {
        final m = await tmdb.titleMeta(seed.type, id, now: _clock());
        m == null ? cache.markMissing(key) : cache.put(m);
        return m;
      });
    }
    out.addAll((await _batched(jobs)).whereType<TitleMeta>());
    return out.take(limit).toList();
  }
}
