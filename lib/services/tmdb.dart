import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../game/config.dart';
import '../game/taste.dart';
import '../models.dart';

/// Un acteur dans le panneau X-Ray.
class CastMember {
  CastMember({required this.id, required this.name, this.character, this.photo});
  final int id;
  final String name;
  final String? character;
  final String? photo;
}

/// Ce qu'affiche le panneau X-Ray à la pause.
class XRayInfo {
  XRayInfo({
    this.title,
    this.overview,
    this.cast = const [],
    this.directors = const [],
    this.rating,
    this.runtime,
    this.seasons,
    this.episodes,
  });
  final String? title;
  final String? overview;
  final List<CastMember> cast;

  /// Réalisateurs (créateurs pour une série entière).
  final List<String> directors;
  final double? rating;

  /// Durée en minutes : du film, de l'épisode, ou d'un épisode type de la série.
  final int? runtime;

  /// Série entière : nombre de saisons et d'épisodes.
  final int? seasons;
  final int? episodes;
}

int? _minutes(Object? details) {
  if (details is! Map) return null;
  final r = details['runtime'];
  if (r is num && r > 0) return r.toInt();
  final list = details['episode_run_time'];
  final first = list is List && list.isNotEmpty ? list.first : null;
  if (first is num && first > 0) return first.toInt();
  return null;
}

class KnownFor {
  KnownFor({required this.tmdbId, required this.mediaType, required this.title, this.poster, this.year});
  final int tmdbId;

  /// `movie` ou `tv`.
  final String mediaType;
  final String title;
  final String? poster;
  final String? year;
}

class PersonInfo {
  PersonInfo({required this.name, this.photo, this.bio, this.birthday, this.place, this.knownFor = const []});
  final String name;
  final String? photo;
  final String? bio;
  final String? birthday;
  final String? place;
  final List<KnownFor> knownFor;
}

class TmdbUnavailable implements Exception {
  @override
  String toString() => 'Ajoute ta clé TMDB dans Réglages → X-Ray.';
}

/// Accès à TMDB (base de films gratuite) pour le X-Ray.
///
/// - Avec une clé (sur le PC de l'hôte) : requêtes directes.
/// - Sans clé, dans un salon : les requêtes passent par le PC de l'hôte, qui
///   ajoute sa clé. L'invité·e n'a rien à configurer.
class Tmdb {
  Tmdb({required this.key, required this.relay, this.apiBase = api, http.Client? client})
    : _http = client ?? http.Client();

  final String apiBase;

  /// URL de l'API (modifiable à la compilation, pour les tests).
  static const api = String.fromEnvironment('TMDB_API', defaultValue: 'https://api.themoviedb.org/3');
  static const images = 'https://image.tmdb.org/t/p';

  /// Clé saisie dans les réglages (clé API v3 ou jeton d'accès v4).
  final String Function() key;

  /// Adresse du relais du salon (`http://hôte:port/tmdb?code=…`), si on est invité·e.
  final Uri? Function() relay;
  final http.Client _http;
  final _cache = <String, Future<Object?>>{};

  bool get available => key().trim().isNotEmpty || relay() != null;

  static String? photo(String? path, {String size = 'w185'}) =>
      path == null || path.isEmpty ? null : '$images/$size$path';

  /// Ajoute la clé à une requête : clé v3 en paramètre, jeton v4 en en-tête.
  static (Uri, Map<String, String>) authorize(Uri uri, String key) {
    final k = key.trim();
    if (k.length > 40) return (uri, {'Authorization': 'Bearer $k'});
    return (uri.replace(queryParameters: {...uri.queryParameters, 'api_key': k}), const {});
  }

  /// [keep] : garder la réponse en mémoire (X-Ray). Les fiches du swipe ont
  /// leur propre cache sur disque.
  Future<Object?> _get(String path, [Map<String, String> query = const {}, bool keep = true]) {
    final q = {'language': 'fr-FR', ...query};
    final k = key().trim();
    late final Uri uri;
    var headers = const <String, String>{};
    if (k.isNotEmpty) {
      (uri, headers) = authorize(Uri.parse('$apiBase/$path').replace(queryParameters: q), k);
    } else {
      final r = relay();
      if (r == null) return Future.error(TmdbUnavailable());
      uri = r.replace(path: '${r.path}/$path', queryParameters: {...r.queryParameters, ...q});
    }
    final cacheKey = uri.replace(queryParameters: {...uri.queryParameters}..remove('api_key')).toString();
    if (!keep) return _fetch(uri, headers, cacheKey);
    return _cache.putIfAbsent(cacheKey, () => _fetch(uri, headers, cacheKey));
  }

  Future<Object?> _fetch(Uri uri, Map<String, String> headers, String cacheKey) async {
    final res = await _http.get(uri, headers: headers).timeout(const Duration(seconds: 15));
    // En cas d'échec, cette requête même est retirée du cache (sans l'attendre :
    // c'est elle qui tourne) pour que la prochaine demande réessaie.
    if (res.statusCode == 401) {
      unawaited(_cache.remove(cacheKey));
      throw Exception('Clé TMDB refusée : vérifie-la dans Réglages → X-Ray.');
    }
    if (res.statusCode != 200) {
      unawaited(_cache.remove(cacheKey));
      throw Exception('TMDB : erreur ${res.statusCode}');
    }
    return jsonDecode(utf8.decode(res.bodyBytes));
  }

  /// Vérifie une clé (bouton « Vérifier » des réglages).
  Future<bool> check(String key) async {
    final (uri, headers) = authorize(Uri.parse('$apiBase/configuration'), key);
    try {
      final res = await _http.get(uri, headers: headers).timeout(const Duration(seconds: 10));
      return res.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  static List<Map<dynamic, dynamic>> _list(Object? json, String field) =>
      json is Map && json[field] is List ? (json[field] as List).whereType<Map<dynamic, dynamic>>().toList() : const [];

  static CastMember _cast(Map<dynamic, dynamic> c) => CastMember(
    id: (c['id'] as num).toInt(),
    name: (c['name'] ?? '').toString(),
    character: (c['character'] as String?)?.trim().isEmpty ?? true ? null : c['character'] as String,
    photo: photo(c['profile_path'] as String?),
  );

  static String? _text(Object? json, String field) {
    final v = json is Map ? json[field] : null;
    return v is String && v.trim().isNotEmpty ? v.trim() : null;
  }

  /// Infos X-Ray du film / de l'épisode en cours.
  Future<XRayInfo> xray(MediaInfo m) async {
    final imdb = m.metaId;
    if (imdb == null || !imdb.startsWith('tt')) throw Exception('Pas d\'infos pour cette vidéo.');
    final found = await _get('find/$imdb', {'external_source': 'imdb_id'});

    if (m.metaType == 'series') {
      final tv = _list(found, 'tv_results');
      if (tv.isEmpty) throw Exception('Série introuvable sur TMDB.');
      final id = tv.first['id'];
      final parts = (m.videoId ?? '').split(':');
      final s = parts.length >= 3 ? int.tryParse(parts[1]) : null;
      final e = parts.length >= 3 ? int.tryParse(parts[2]) : null;
      if (s == null || e == null) {
        final (details, credits) = await (
          _get('tv/$id').catchError((_) => null),
          _get('tv/$id/aggregate_credits'),
        ).wait;
        return XRayInfo(
          title: m.name,
          overview: _text(details, 'overview') ?? _text(tv.first, 'overview'),
          cast: _aggregate(credits),
          directors: [for (final c in _list(details, 'created_by')) ?_text(c, 'name')],
          rating: (details is Map ? details['vote_average'] as num? : null)?.toDouble(),
          runtime: _minutes(details),
          seasons: (details is Map ? details['number_of_seasons'] as num? : null)?.toInt(),
          episodes: (details is Map ? details['number_of_episodes'] as num? : null)?.toInt(),
        );
      }
      final base = 'tv/$id/season/$s/episode/$e';
      final (details, credits) = await (_get(base), _get('$base/credits')).wait;
      var overview = _text(details, 'overview');
      overview ??= _text(await _get(base, {'language': 'en-US'}).catchError((_) => null), 'overview');
      final cast = [..._list(credits, 'cast'), ..._list(credits, 'guest_stars')].map(_cast);
      return XRayInfo(
        title: 'S$s:É$e${_text(details, 'name') != null ? ' · ${_text(details, 'name')}' : ''}',
        overview: overview,
        cast: _dedupe(cast),
        directors: [
          for (final c in _list(details, 'crew'))
            if (c['job'] == 'Director') c['name'].toString(),
        ],
        rating: (details is Map ? details['vote_average'] as num? : null)?.toDouble(),
        runtime: _minutes(details),
      );
    }

    final movies = _list(found, 'movie_results');
    if (movies.isEmpty) throw Exception('Film introuvable sur TMDB.');
    final id = movies.first['id'];
    final (details, credits) = await (_get('movie/$id'), _get('movie/$id/credits')).wait;
    var overview = _text(details, 'overview');
    overview ??= _text(await _get('movie/$id', {'language': 'en-US'}).catchError((_) => null), 'overview');
    return XRayInfo(
      title: _text(details, 'title') ?? m.name,
      overview: overview,
      cast: _dedupe(_list(credits, 'cast').map(_cast)),
      directors: [
        for (final c in _list(credits, 'crew'))
          if (c['job'] == 'Director') c['name'].toString(),
      ],
      rating: (details is Map ? details['vote_average'] as num? : null)?.toDouble(),
      runtime: _minutes(details),
    );
  }

  static List<CastMember> _aggregate(Object? credits) => _dedupe(
    _list(credits, 'cast').map((c) {
      final roles = c['roles'];
      final character = roles is List && roles.isNotEmpty && roles.first is Map ? roles.first['character'] : null;
      return CastMember(
        id: (c['id'] as num).toInt(),
        name: (c['name'] ?? '').toString(),
        character: character is String && character.isNotEmpty ? character : null,
        photo: photo(c['profile_path'] as String?),
      );
    }),
  );

  static List<CastMember> _dedupe(Iterable<CastMember> cast) {
    final seen = <int>{};
    return [
      for (final c in cast)
        if (seen.add(c.id)) c,
    ].take(40).toList();
  }

  /// Fiche d'un acteur : bio (français, sinon anglais) et films connus.
  Future<PersonInfo> person(int id) async {
    final (p, credits) = await (_get('person/$id'), _get('person/$id/combined_credits')).wait;
    var bio = _text(p, 'biography');
    bio ??= _text(await _get('person/$id', {'language': 'en-US'}).catchError((_) => null), 'biography');
    final seen = <int>{};
    final known = _list(credits, 'cast').where((c) => c['media_type'] == 'movie' || c['media_type'] == 'tv').toList()
      ..sort((a, b) => ((b['popularity'] as num?) ?? 0).compareTo((a['popularity'] as num?) ?? 0));
    return PersonInfo(
      name: _text(p, 'name') ?? '',
      photo: photo(p is Map ? p['profile_path'] as String? : null, size: 'w342'),
      bio: bio,
      birthday: _text(p, 'birthday'),
      place: _text(p, 'place_of_birth'),
      knownFor: [
        for (final c in known)
          if (seen.add((c['id'] as num).toInt()))
            KnownFor(
              tmdbId: (c['id'] as num).toInt(),
              mediaType: c['media_type'] as String,
              title: (c['title'] ?? c['name'] ?? '').toString(),
              poster: photo(c['poster_path'] as String?, size: 'w185'),
              year: ((c['release_date'] ?? c['first_air_date']) as String?)?.split('-').first,
            ),
      ].take(16).toList(),
    );
  }

  /// Identifiant IMDb d'un film / d'une série TMDB (pour l'ouvrir dans Choupiflix).
  Future<String?> imdbId(KnownFor k) async {
    final ids = await _get('${k.mediaType}/${k.tmdbId}/external_ids');
    return _text(ids, 'imdb_id');
  }

  /// Genres TMDB → genres du catalogue Stremio (le format des filtres du swipe).
  static const _genres = {
    28: ['Action'],
    12: ['Adventure'],
    16: ['Animation'],
    35: ['Comedy'],
    80: ['Crime'],
    99: ['Documentary'],
    18: ['Drama'],
    10751: ['Family'],
    14: ['Fantasy'],
    36: ['History'],
    27: ['Horror'],
    10402: ['Music'],
    9648: ['Mystery'],
    10749: ['Romance'],
    878: ['Sci-Fi'],
    53: ['Thriller'],
    10752: ['War'],
    37: ['Western'],
    10759: ['Action', 'Adventure'],
    10762: ['Family'],
    10764: ['Reality-TV'],
    10765: ['Sci-Fi', 'Fantasy'],
    10767: ['Talk-Show'],
    10768: ['War'],
  };

  /// Identifiant TMDB d'un titre IMDb (null s'il est inconnu).
  Future<int?> findId(String imdbId, String type) async {
    final kind = type == 'series' ? 'tv' : 'movie';
    final found = await _get('find/$imdbId', {'external_source': 'imdb_id'}, false);
    final hits = _list(found, '${kind}_results');
    return hits.isEmpty ? null : (hits.first['id'] as num?)?.toInt();
  }

  /// Fiche d'un titre pour l'algo du swipe : de quoi l'afficher, ses genres,
  /// réalisateurs, acteurs, mots-clés et titres recommandés. Null sans
  /// identifiant IMDb (impossible à lire dans Choupiflix).
  Future<TitleMeta?> titleMeta(String type, int tmdbId, {required int now}) async {
    final kind = type == 'series' ? 'tv' : 'movie';
    final d = await _get('$kind/$tmdbId', {
      'append_to_response': 'credits,keywords,recommendations,external_ids',
    }, false);
    if (d is! Map) return null;
    final imdb = _text(d['external_ids'], 'imdb_id') ?? _text(d, 'imdb_id');
    final name = _text(d, kind == 'tv' ? 'name' : 'title');
    if (imdb == null || !imdb.startsWith('tt') || name == null) return null;
    final runtimes = d['episode_run_time'];
    final runtime = d['runtime'] ?? (runtimes is List && runtimes.isNotEmpty ? runtimes.first : null);
    final date = _text(d, kind == 'tv' ? 'first_air_date' : 'release_date');
    final vote = d['vote_average'];
    final credits = d['credits'];
    final cast = _list(credits, 'cast').toList()
      ..sort((a, b) => ((a['order'] as num?) ?? 999).compareTo((b['order'] as num?) ?? 999));
    final directors = kind == 'tv'
        ? [for (final c in _list(d, 'created_by')) ?_text(c, 'name')]
        : [
            for (final c in _list(credits, 'crew'))
              if (c['job'] == 'Director') ?_text(c, 'name'),
          ];
    final keywords = _list(d['keywords'], kind == 'tv' ? 'results' : 'keywords');
    return TitleMeta(
      id: imdb,
      type: type == 'series' ? 'series' : 'movie',
      name: name,
      tmdbId: tmdbId,
      poster: photo(d['poster_path'] as String?, size: 'w500'),
      background: photo(d['backdrop_path'] as String?, size: 'w1280'),
      year: date != null && date.length >= 4 ? date.substring(0, 4) : null,
      description: _text(d, 'overview'),
      genres: {for (final g in _list(d, 'genres')) ...?_genres[(g['id'] as num?)?.toInt()]}.toList(),
      runtime: runtime is num && runtime > 0 ? runtime.toInt() : null,
      rating: vote is num && vote > 0 ? (vote * 10).round() / 10 : null,
      votes: (d['vote_count'] as num?)?.toInt() ?? 0,
      directors: directors.toSet().take(3).toList(),
      cast: [for (final c in cast.take(GameConfig.tasteTopCast)) ?_text(c, 'name')],
      keywords: [for (final k in keywords.take(GameConfig.tasteTopKeywords)) ?_text(k, 'name')],
      recos: [
        for (final r in _list(d['recommendations'], 'results').take(12))
          if (r['id'] is num) (r['id'] as num).toInt(),
      ],
      fetchedAt: now,
    );
  }
}
