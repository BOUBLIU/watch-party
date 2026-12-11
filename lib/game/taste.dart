import 'dart:math';

import 'config.dart';
import 'model.dart';

/// Fiche d'un titre pour l'algo : ce qu'il faut pour l'afficher (carte du
/// swipe) et ce qui sert à comparer les goûts (genres, réalisateurs, acteurs,
/// mots-clés, recommandations TMDB).
class TitleMeta {
  TitleMeta({
    required this.id,
    required this.type,
    required this.name,
    this.tmdbId = 0,
    this.poster,
    this.background,
    this.year,
    this.description,
    this.genres = const [],
    this.runtime,
    this.rating,
    this.votes = 0,
    this.directors = const [],
    this.cast = const [],
    this.keywords = const [],
    this.recos = const [],
    this.fetchedAt = 0,
  });

  /// Identifiant IMDb (`tt…`).
  final String id;

  /// `movie` ou `series`.
  final String type;
  final String name;

  /// 0 : pas de fiche TMDB (seulement la carte du catalogue).
  final int tmdbId;
  final String? poster;
  final String? background;
  final String? year;
  final String? description;

  /// Genres au format du catalogue Stremio (`Drama`, `Sci-Fi`…).
  final List<String> genres;
  final int? runtime;

  /// Note sur 10 et nombre de votes (TMDB, ou IMDb pour une carte du catalogue).
  final double? rating;
  final int votes;

  /// Réalisateurs (créateurs pour une série), acteurs principaux, mots-clés.
  final List<String> directors;
  final List<String> cast;
  final List<String> keywords;

  /// Titres recommandés par TMDB (identifiants TMDB du même type).
  final List<int> recos;
  final int fetchedAt;

  bool get detailed => tmdbId > 0;

  /// Carte du swipe (sans l'identifiant, qui sert de clé).
  Map<String, dynamic> card() => {
    'type': type,
    'name': name,
    'poster': ?poster,
    'background': ?background,
    'year': ?year,
    'genres': genres,
    'runtime': ?runtime,
    'rating': ?rating,
    'description': ?description,
  };

  /// Fiche minimale à partir d'une carte du catalogue (sans clé TMDB, l'algo
  /// apprend au moins les genres).
  static TitleMeta fromCard(String id, Map<String, dynamic> c) => TitleMeta(
    id: id,
    type: c['type'] == 'series' ? 'series' : 'movie',
    name: (c['name'] as String?) ?? '',
    poster: c['poster'] as String?,
    background: c['background'] as String?,
    year: c['year'] as String?,
    description: c['description'] as String?,
    genres: [for (final g in (c['genres'] as List?) ?? const []) '$g'],
    runtime: (c['runtime'] as num?)?.toInt(),
    rating: (c['rating'] as num?)?.toDouble(),
    // Note IMDb du catalogue : assez de votes pour être prise au sérieux.
    votes: c['rating'] is num ? GameConfig.qualityMinVotes : 0,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'type': type,
    'name': name,
    'tmdbId': tmdbId,
    'poster': ?poster,
    'background': ?background,
    'year': ?year,
    'description': ?description,
    'genres': genres,
    'runtime': ?runtime,
    'rating': ?rating,
    'votes': votes,
    'directors': directors,
    'cast': cast,
    'keywords': keywords,
    'recos': recos,
    'fetchedAt': fetchedAt,
  };

  static List<String> _strings(Object? v) => [for (final s in (v is List ? v : const [])) '$s'];

  static TitleMeta fromJson(Map<String, dynamic> j) => TitleMeta(
    id: (j['id'] as String?) ?? '',
    type: j['type'] == 'series' ? 'series' : 'movie',
    name: (j['name'] as String?) ?? '',
    tmdbId: (j['tmdbId'] as num?)?.toInt() ?? 0,
    poster: j['poster'] as String?,
    background: j['background'] as String?,
    year: j['year'] as String?,
    description: j['description'] as String?,
    genres: _strings(j['genres']),
    runtime: (j['runtime'] as num?)?.toInt(),
    rating: (j['rating'] as num?)?.toDouble(),
    votes: (j['votes'] as num?)?.toInt() ?? 0,
    directors: _strings(j['directors']),
    cast: _strings(j['cast']),
    keywords: _strings(j['keywords']),
    recos: [for (final r in (j['recos'] as List?) ?? const []) (r as num).toInt()],
    fetchedAt: (j['fetchedAt'] as num?)?.toInt() ?? 0,
  );

  /// Éléments comparables, par type : `g` genre, `d` réalisateur, `a` acteur,
  /// `k` mot-clé.
  Map<String, List<String>> get features => {
    'g': genres,
    'd': directors,
    'a': cast.take(GameConfig.tasteTopCast).toList(),
    'k': keywords.take(GameConfig.tasteTopKeywords).toList(),
  };
}

/// Un titre noté, voté ou regardé, avec son type (pour aller chercher sa fiche).
typedef SignalTitle = ({String id, String type});

/// Ce qu'on sait de vos goûts, à partir des données du jeu (sur l'hôte).
class Signals {
  Signals(this.data, this.now);
  final GameData data;
  final int now;

  /// Type de chaque titre dont on a un signal (`movie` / `series`).
  late final Map<String, String> types = _types();

  Map<String, String> _types() {
    final t = <String, String>{};
    for (final e in data.episodes.values) {
      t[e.info.metaId] = e.info.isSeries ? 'series' : 'movie';
    }
    for (final m in data.moments) {
      t.putIfAbsent(m.metaId, () => m.type == 'series' ? 'series' : 'movie');
    }
    for (final s in data.segments) {
      t.putIfAbsent(s.metaId, () => s.videoId.contains(':') ? 'series' : 'movie');
    }
    for (final id in data.swipe.votes.keys) {
      final c = data.swipe.cards[id];
      if (c != null) t.putIfAbsent(id, () => c['type'] == 'series' ? 'series' : 'movie');
    }
    return t;
  }

  /// Titres commencés ensemble puis laissés de côté.
  late final Set<String> abandoned = _abandoned();

  Set<String> _abandoned() {
    final seconds = <String, int>{};
    final last = <String, int>{};
    for (final s in data.segments) {
      if (s.metaId.isEmpty) continue;
      seconds[s.metaId] = (seconds[s.metaId] ?? 0) + s.seconds;
      last[s.metaId] = max(last[s.metaId] ?? 0, s.end);
    }
    final done = <String, List<EpisodeRec>>{};
    for (final e in data.episodes.values) {
      if (e.watchedTogetherAt == null) continue;
      (done[e.info.metaId] ??= []).add(e);
      last[e.info.metaId] = max(last[e.info.metaId] ?? 0, e.watchedTogetherAt!);
    }
    final out = <String>{};
    for (final id in seconds.keys) {
      if ((seconds[id] ?? 0) < GameConfig.abandonMinSeconds) continue;
      if (now - last[id]! < GameConfig.abandonDays * Duration.millisecondsPerDay) continue;
      final eps = done[id] ?? const <EpisodeRec>[];
      if (types[id] == 'series') {
        if (eps.any((e) => e.info.isFinale) || eps.length > GameConfig.abandonMaxEpisodes) continue;
      } else if (eps.isNotEmpty) {
        continue;
      }
      out.add(id);
    }
    return out;
  }

  /// Signal de [userId] pour chaque titre, de −2 à +2.
  Map<String, double> of(String userId) {
    final out = <String, double>{};
    void add(String id, double v) => out[id] = (out[id] ?? 0) + v;

    // Note moyenne de la personne sur le titre (tous les épisodes notés).
    final stars = <String, List<int>>{};
    for (final e in data.episodes.values) {
      final r = e.ratings[userId];
      if (r != null) (stars[e.info.metaId] ??= []).add(r.stars);
    }
    for (final s in stars.entries) {
      add(s.key, s.value.reduce((a, b) => a + b) / s.value.length - 3);
    }
    for (final v in data.swipe.votes.entries) {
      final c = v.value[userId]?.choice;
      final value = switch (c) {
        SwipeChoice.yes => GameConfig.signalYes,
        SwipeChoice.no => GameConfig.signalNo,
        SwipeChoice.love => GameConfig.signalLove,
        _ => null,
      };
      if (value != null) add(v.key, value);
    }
    for (final id in {
      for (final m in data.moments)
        if (m.userId == userId) m.metaId,
    }) {
      add(id, GameConfig.signalMoment);
    }
    for (final id in abandoned) {
      add(id, GameConfig.signalAbandon);
    }
    return {
      for (final e in out.entries)
        if (e.value != 0) e.key: e.value.clamp(-GameConfig.signalMax, GameConfig.signalMax).toDouble(),
    };
  }
}

/// Goûts d'une personne : un poids par élément (genre, réalisateur…).
class TasteProfile {
  TasteProfile(this.weights, [this.labels = const {}]);
  final Map<String, double> weights;

  /// Nom affichable de chaque élément (les clés sont en minuscules).
  final Map<String, String> labels;

  static final empty = TasteProfile(const {});

  static String key(String type, String value) => '$type:${value.toLowerCase()}';

  /// Poids = somme des signaux des titres où l'élément apparaît / (n + 2).
  static TasteProfile build(Map<String, double> signals, Map<String, TitleMeta> metas) {
    final sum = <String, double>{};
    final n = <String, int>{};
    final labels = <String, String>{};
    for (final s in signals.entries) {
      final m = metas[s.key];
      if (m == null) continue;
      for (final f in m.features.entries) {
        for (final v in f.value.toSet()) {
          final k = key(f.key, v);
          labels[k] = v;
          sum[k] = (sum[k] ?? 0) + s.value;
          n[k] = (n[k] ?? 0) + 1;
        }
      }
    }
    return TasteProfile({for (final k in sum.keys) k: sum[k]! / (n[k]! + GameConfig.tasteShrink)}, labels);
  }

  double weight(String type, String value) => weights[key(type, value)] ?? 0;

  static const _mult = {
    'g': GameConfig.tasteGenre,
    'd': GameConfig.tasteDirector,
    'a': GameConfig.tasteCast,
    'k': GameConfig.tasteKeyword,
  };

  /// Score d'un titre, de −2 à +2 : moyenne des poids de ses éléments par type,
  /// puis moyenne pondérée entre types. Les mots-clés très courants comptent
  /// moins ([rarity] : de 0 à 1).
  double score(TitleMeta m, {Map<String, double> rarity = const {}}) {
    var num = 0.0, den = 0.0;
    for (final f in m.features.entries) {
      if (f.value.isEmpty) continue;
      var s = 0.0, ws = 0.0;
      for (final v in f.value) {
        final w = f.key == 'k' ? (rarity[key('k', v)] ?? 1.0) : 1.0;
        s += w * weight(f.key, v);
        ws += w;
      }
      if (ws == 0) continue;
      num += _mult[f.key]! * s / ws;
      den += _mult[f.key]!;
    }
    return den == 0 ? 0 : num / den;
  }
}

double _coupleSignal(Map<String, Map<String, double>> signals, String id) {
  if (signals.isEmpty) return 0;
  var s = 0.0;
  for (final p in signals.values) {
    s += p[id] ?? 0;
  }
  return s / signals.length;
}

/// Titres que vous avez aimés tous les deux (signal moyen ≥ 0,5), les plus
/// aimés d'abord : ils servent de départ aux recommandations TMDB.
List<String> likedSeeds(Map<String, Map<String, double>> signals) {
  final ids = {for (final p in signals.values) ...p.keys};
  final liked = ids.where((id) => _coupleSignal(signals, id) >= GameConfig.tasteSeedMin).toList()
    ..sort((a, b) => _coupleSignal(signals, b).compareTo(_coupleSignal(signals, a)));
  return liked.take(GameConfig.swipeRecoSeeds).toList();
}

/// Un titre candidat pour le paquet.
class Candidate {
  Candidate(this.meta);

  /// Remplacée par la fiche TMDB quand on l'obtient.
  TitleMeta meta;

  /// Titres aimés qui le recommandent (identifiants).
  final recommendedBy = <String>{};

  /// Joueurs qui l'ont dans « Ma liste ».
  final inListOf = <String>{};
  bool popular = false;
}

/// Une carte classée, avec la phrase affichée en bas.
typedef RankedCard = ({TitleMeta meta, String reason, double score});

/// Classement du paquet pour le couple.
class CoupleTaste {
  CoupleTaste({required this.profiles, required this.signals, required this.names, required Iterable<TitleMeta> known})
    : rarity = _rarity(known);

  /// Profil de chaque joueur.
  final Map<String, TasteProfile> profiles;

  /// Signal de chaque joueur pour chaque titre.
  final Map<String, Map<String, double>> signals;

  /// Nom des titres aimés (pour « Parce que vous avez aimé X »).
  final Map<String, String> names;

  /// Rareté des mots-clés : 1 pour un mot-clé unique, moins s'il est partout.
  final Map<String, double> rarity;

  static Map<String, double> _rarity(Iterable<TitleMeta> metas) {
    final df = <String, int>{};
    var n = 0;
    for (final m in metas) {
      n++;
      for (final k in m.keywords.take(GameConfig.tasteTopKeywords).toSet()) {
        final key = TasteProfile.key('k', k);
        df[key] = (df[key] ?? 0) + 1;
      }
    }
    if (n < 2) return const {};
    final top = log(1 + n);
    return {for (final e in df.entries) e.key: log(1 + n / e.value) / top};
  }

  /// Signal moyen du couple pour un titre.
  double coupleSignal(String id) => _coupleSignal(signals, id);

  /// Titres qui servent de départ aux recommandations, les plus aimés d'abord.
  List<String> seeds() => likedSeeds(signals);

  /// Ce que vous aimez tous les deux : pour chaque type, les éléments dont le
  /// poids le plus faible des deux est le plus haut (positif).
  Map<String, List<String>> summary({int top = 3}) {
    if (profiles.isEmpty) return const {};
    final out = <String, List<String>>{};
    for (final (type, name) in [('g', 'genres'), ('d', 'directors'), ('a', 'cast')]) {
      final shared = <String, double>{};
      for (final k in profiles.values.first.weights.keys.where((k) => k.startsWith('$type:'))) {
        final w = profiles.values.map((p) => p.weights[k] ?? 0).reduce(min);
        if (w > 0) shared[k] = w;
      }
      final best = shared.keys.toList()..sort((a, b) => shared[b]!.compareTo(shared[a]!));
      final labels = [for (final k in best.take(top)) profiles.values.first.labels[k] ?? k.substring(2)];
      if (labels.isNotEmpty) out[name] = labels;
    }
    return out;
  }

  /// Score de chaque joueur pour un titre.
  Map<String, double> personal(TitleMeta m) => {
    for (final p in profiles.entries) p.key: p.value.score(m, rarity: rarity),
  };

  /// Score du couple : le moins enthousiaste des deux décide (pas de titre qui
  /// plaît à l'un et fait fuir l'autre), plus qualité, recommandations
  /// croisées et listes.
  double score(Candidate c) {
    final mine = personal(c.meta).values;
    var s = mine.isEmpty ? 0.0 : mine.reduce(min);
    final r = c.meta.rating;
    if (r != null && c.meta.votes >= GameConfig.qualityMinVotes) {
      s += ((r - GameConfig.qualityPivot) * GameConfig.qualityFactor).clamp(
        -GameConfig.qualityMax,
        GameConfig.qualityMax,
      );
    }
    if (c.recommendedBy.length > 1) {
      s += min(GameConfig.coRecoMax, GameConfig.coRecoBonus * (c.recommendedBy.length - 1));
    }
    s += GameConfig.listBonus * c.inListOf.length;
    return s;
  }

  /// Phrase sous la carte : pourquoi elle est là.
  String reason(Candidate c) {
    if (c.recommendedBy.isNotEmpty) {
      final best = c.recommendedBy.reduce((a, b) => coupleSignal(a) >= coupleSignal(b) ? a : b);
      final name = names[best];
      if (name != null && name.isNotEmpty) return 'Parce que vous avez aimé $name';
    }
    if (c.inListOf.isNotEmpty) return 'Dans vos listes';
    // Réalisateur ou acteur que vous aimez tous les deux.
    String? person;
    var best = GameConfig.reasonPersonMin;
    for (final (type, names) in [('d', c.meta.directors), ('a', c.meta.cast.take(GameConfig.tasteTopCast))]) {
      for (final n in names) {
        final w = profiles.values.isEmpty ? 0.0 : profiles.values.map((p) => p.weight(type, n)).reduce(min);
        if (w > best) {
          best = w;
          person = type == 'd' ? 'De $n' : 'Avec $n';
        }
      }
    }
    if (person != null) return person;
    return 'Populaire en ce moment';
  }

  /// Paquet commun : les meilleurs, avec 1 carte sur 5 tirée au hasard parmi
  /// les autres (pour découvrir autre chose que ce que vous aimez déjà), puis
  /// le reste dans l'ordre.
  List<RankedCard> rank(Iterable<Candidate> candidates, {Random? random}) {
    final scored = [for (final c in candidates) (c: c, s: score(c))]..sort((a, b) => b.s.compareTo(a.s));
    final top = scored.take(GameConfig.deckTop).toList();
    final rest = scored.skip(GameConfig.deckTop).toList();
    final explore = (rest.toList()..shuffle(random ?? Random())).take(GameConfig.deckExplore).toSet();
    final later = rest.where((x) => !explore.contains(x)).toList();
    final out = <RankedCard>[];
    final t = top.iterator, e = explore.iterator;
    var moreTop = t.moveNext(), moreExplore = e.moveNext();
    while (moreTop || moreExplore) {
      final slot = (out.length + 1) % GameConfig.deckExploreEvery == 0;
      if (moreExplore && (slot || !moreTop)) {
        out.add((meta: e.current.c.meta, reason: _exploreReason(e.current.c), score: e.current.s));
        moreExplore = e.moveNext();
      } else {
        out.add((meta: t.current.c.meta, reason: reason(t.current.c), score: t.current.s));
        moreTop = t.moveNext();
      }
    }
    for (final x in later) {
      out.add((meta: x.c.meta, reason: reason(x.c), score: x.s));
    }
    return out;
  }

  String _exploreReason(Candidate c) {
    final r = reason(c);
    return r == 'Populaire en ce moment' ? 'Pour changer un peu' : r;
  }
}
