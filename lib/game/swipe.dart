import 'dart:math';

import 'config.dart';
import 'engine.dart';
import 'model.dart';
import 'taste.dart';

/// Nombre de fiches qu'on peut encore télécharger pendant une reconstruction.
class FetchBudget {
  FetchBudget(this.left);
  int left;

  bool take() {
    if (left <= 0) return false;
    left--;
    return true;
  }
}

/// D'où viennent les cartes et les fiches. Réseau, donc uniquement sur
/// l'hôte ; remplacé par une fausse source dans les tests.
abstract class SwipeSources {
  /// Titres populaires (catalogue Stremio), éventuellement d'un genre.
  Future<List<Map<String, dynamic>>> popular(String type, {String? genre});

  /// Fiches détaillées (TMDB) des titres demandés, dans l'ordre de priorité :
  /// depuis le cache, sinon téléchargées tant que [budget] le permet. Les
  /// titres sans fiche sont absents du résultat.
  Future<Map<String, TitleMeta>> metas(List<SignalTitle> titles, FetchBudget budget);

  /// Titres recommandés par TMDB à partir d'une fiche.
  Future<List<TitleMeta>> recommendations(TitleMeta seed, FetchBudget budget, {int limit});
}

/// Filtres d'un joueur. Chacun a les siens : un match ne dépend que des votes,
/// pas de l'ordre ni du filtre avec lequel chacun a vu la carte.
class SwipeFilters {
  const SwipeFilters({this.type, this.genre, this.maxMinutes});

  /// `movie`, `series` ou null pour les deux.
  final String? type;

  /// Genre au format du catalogue (`Comedy`, `Horror`…).
  final String? genre;
  final int? maxMinutes;

  static SwipeFilters fromJson(Object? j) {
    if (j is! Map) return const SwipeFilters();
    final type = j['type'];
    final genre = j['genre'];
    return SwipeFilters(
      type: type == 'movie' || type == 'series' ? type as String : null,
      genre: genre is String && genre.isNotEmpty ? genre : null,
      maxMinutes: (j['maxMinutes'] as num?)?.toInt(),
    );
  }

  bool accepts(Map<String, dynamic> card) {
    if (type != null && card['type'] != type) return false;
    if (genre != null && !((card['genres'] as List?) ?? const []).contains(genre)) return false;
    final runtime = (card['runtime'] as num?)?.toInt();
    // Durée inconnue : la carte reste (mieux vaut une carte de trop qu'un paquet vide).
    if (maxMinutes != null && runtime != null && runtime > maxMinutes!) return false;
    return true;
  }
}

/// Règles du mode swipe, sur le PC de l'hôte.
///
/// Les votes sont secrets, comme les notes à l'aveugle : un appareil ne reçoit
/// jamais les votes de l'autre, seulement les matchs.
class SwipeRules {
  SwipeRules(this.engine);
  final GameEngine engine;

  SwipeData get _s => engine.data.swipe;
  int get _now => engine.now();
  Future<void>? _refilling;

  String? _other(String me) => engine.data.players.keys.where((id) => id != me).firstOrNull;

  Set<String> _watchedTogether() => {
    for (final e in engine.data.episodes.values)
      if (e.watchedTogetherAt != null) e.info.metaId,
  };

  Set<String> _matched() => {for (final m in _s.matches) m.metaId};

  /// Mon vote empêche-t-il la carte de revenir ?
  bool _blocks(SwipeVote? v) {
    if (v == null) return false;
    if (v.choice != SwipeChoice.no) return true;
    return _now - v.at < GameConfig.swipeRefuseDays * Duration.millisecondsPerDay;
  }

  // ------------------------------------------------------------- Paquet

  /// Cartes que [me] peut encore voter, dans l'ordre commun, puis les titres
  /// likés par l'autre glissés discrètement parmi les premières.
  List<Map<String, dynamic>> deckFor(String me, SwipeFilters filters, {int limit = GameConfig.swipeDeckSize}) {
    final watched = _watchedTogether();
    final matched = _matched();
    bool open(String id) {
      final card = _s.cards[id];
      return card != null &&
          !watched.contains(id) &&
          !matched.contains(id) &&
          !_blocks(_s.votes[id]?[me]) &&
          filters.accepts(card);
    }

    final other = _other(me);
    final pending = <String>[
      if (other != null)
        for (final e
            in (_s.votes.entries.where((e) => (e.value[other]?.choice.positive ?? false) && open(e.key)).toList()
              ..sort((x, y) => x.value[other]!.at.compareTo(y.value[other]!.at))))
          e.key,
    ];
    final common = _s.deck.where((id) => open(id) && !pending.contains(id)).toList();
    final out = <String>[];
    // Position de départ variable : la 1re carte ne trahit jamais un like.
    final shift = (_now ~/ 1000) % GameConfig.swipePendingEvery;
    var p = 0, c = 0;
    while (out.length < limit && (p < pending.length || c < common.length)) {
      final i = out.length;
      final slot = i < GameConfig.swipePendingWindow && i % GameConfig.swipePendingEvery == shift;
      if (p < pending.length && (slot || c >= common.length)) {
        out.add(pending[p++]);
      } else if (c < common.length) {
        out.add(common[c++]);
      } else {
        out.add(pending[p++]);
      }
    }
    return [
      for (final id in out) {...?_s.cards[id], 'id': id},
    ];
  }

  /// Faut-il reclasser le paquet ? (vide, vieux de plus de 12 h, ou beaucoup
  /// de nouveaux votes depuis).
  bool needsRefill() =>
      _s.deck.isEmpty ||
      _now - _s.deckBuiltAt > GameConfig.swipePoolTtl.inMilliseconds ||
      _s.votes.values.expand((v) => v.values).where((v) => v.at > _s.deckBuiltAt).length >=
          GameConfig.swipeRebuildVotes;

  /// Presque plus de cartes à voter pour [me] avec ses filtres.
  bool runningLow(String me, SwipeFilters filters) =>
      deckFor(me, filters, limit: GameConfig.swipePoolLow).length < GameConfig.swipePoolLow;

  /// Reconstruit et classe le paquet commun avec l'algo de goût.
  /// [quick] : peu de téléchargements (quelqu'un attend devant un paquet vide).
  Future<void> refill(SwipeSources sources, {String? genre, bool quick = false, Random? random}) =>
      _refilling ??= _refill(sources, genre, quick, random).whenComplete(() => _refilling = null);

  /// Garde l'affiche et le fond de [fallback] quand [m] n'en a pas.
  static TitleMeta _withArt(TitleMeta m, TitleMeta fallback) {
    if ((m.poster != null || fallback.poster == null) && (m.background != null || fallback.background == null)) {
      return m;
    }
    return TitleMeta.fromJson({
      ...m.toJson(),
      'poster': ?(m.poster ?? fallback.poster),
      'background': ?(m.background ?? fallback.background),
    });
  }

  static Future<T> _safe<T>(Future<T> Function() f, T fallback) async {
    try {
      return await f();
    } catch (_) {
      return fallback;
    }
  }

  Future<void> _refill(SwipeSources sources, String? genre, bool quick, Random? random) async {
    final data = engine.data;
    final budget = FetchBudget(quick ? GameConfig.swipeMetaBudgetQuick : GameConfig.swipeMetaBudget);
    final players = data.players.keys.toList();
    final sig = Signals(data, _now);
    final signals = {for (final p in players) p: sig.of(p)};

    // 1. Fiches des titres qui en disent le plus sur vos goûts (signal fort d'abord).
    final strength = <String, double>{};
    for (final s in signals.values) {
      for (final e in s.entries) {
        strength[e.key] = max(strength[e.key] ?? 0, e.value.abs());
      }
    }
    final known = strength.keys.where(sig.types.containsKey).toList()
      ..sort((a, b) => strength[b]!.compareTo(strength[a]!));
    final metas = await _safe(
      () => sources.metas([for (final id in known) (id: id, type: sig.types[id]!)], budget),
      <String, TitleMeta>{},
    );
    // Sans fiche TMDB, la carte du swipe donne au moins les genres.
    for (final id in known) {
      final c = _s.cards[id];
      if (!metas.containsKey(id) && c != null) metas[id] = TitleMeta.fromCard(id, c);
    }
    final names = {
      for (final e in data.episodes.values) e.info.metaId: e.info.seriesName,
      for (final m in metas.values) m.id: m.name,
    };

    // 2. Candidats : recommandations de vos titres préférés, vos listes,
    // les titres populaires et ce qui restait du paquet.
    final watched = _watchedTogether();
    final matched = _matched();
    bool eligible(String id) =>
        id.startsWith('tt') &&
        !watched.contains(id) &&
        !matched.contains(id) &&
        !players.every((p) => _s.votes[id]?.containsKey(p) ?? false);
    final cands = <String, Candidate>{};
    Candidate? add(TitleMeta m) => eligible(m.id) ? cands.putIfAbsent(m.id, () => Candidate(m)) : null;

    final seeds = likedSeeds(signals);
    final recos = await Future.wait([
      for (final id in seeds)
        if (metas[id]?.detailed ?? false)
          _safe(
            () => sources.recommendations(metas[id]!, budget, limit: GameConfig.swipeRecosPerSeed),
            const <TitleMeta>[],
          ),
    ]);
    final detailedSeeds = seeds.where((id) => metas[id]?.detailed ?? false).toList();
    for (var i = 0; i < recos.length; i++) {
      for (final m in recos[i]) {
        add(m)?.recommendedBy.add(detailedSeeds[i]);
      }
    }

    for (final l in _s.lists.entries) {
      for (final item in l.value) {
        final id = item['id'] as String;
        final c = add(TitleMeta.fromCard(id, item));
        if (c == null) continue;
        c.meta = _withArt(c.meta, TitleMeta.fromCard(id, item));
        c.inListOf.add(l.key);
      }
    }
    final (movies, series) = await (
      _safe(() => sources.popular('movie', genre: genre), const <Map<String, dynamic>>[]),
      _safe(() => sources.popular('series', genre: genre), const <Map<String, dynamic>>[]),
    ).wait;
    for (var i = 0; i < movies.length || i < series.length; i++) {
      for (final c in [if (i < movies.length) movies[i], if (i < series.length) series[i]]) {
        final id = c['id'];
        if (id is! String) continue;
        final cand = add(TitleMeta.fromCard(id, c));
        if (cand == null) continue;
        cand.meta = _withArt(cand.meta, TitleMeta.fromCard(id, c));
        cand.popular = true;
      }
    }
    for (final id in _s.deck) {
      final c = _s.cards[id];
      if (c != null && !cands.containsKey(id)) add(TitleMeta.fromCard(id, c));
    }

    // Fiches TMDB pour les candidats qui n'ont que leur carte (cache d'abord).
    final bare = [
      for (final c in cands.values)
        if (!c.meta.detailed) (id: c.meta.id, type: c.meta.type),
    ];
    final upgraded = await _safe(() => sources.metas(bare, budget), <String, TitleMeta>{});
    for (final m in upgraded.values) {
      final c = cands[m.id];
      // Garde l'affiche du catalogue si TMDB n'en a pas.
      if (c != null) c.meta = _withArt(m, c.meta);
    }
    if (cands.isEmpty) return;

    // 3. Classement pour le couple.
    final taste = CoupleTaste(
      profiles: {for (final p in signals.entries) p.key: TasteProfile.build(p.value, metas)},
      signals: signals,
      names: names,
      known: [...metas.values, for (final c in cands.values) c.meta],
    );
    final ranked = taste.rank(cands.values, random: random).take(GameConfig.swipeDeckSize * 8).toList();
    _s.taste = taste.summary();

    final keep = {
      for (final r in ranked) r.meta.id,
      ..._s.votes.keys,
      ...matched,
      for (final l in _s.lists.values)
        for (final i in l) i['id'] as String,
    };
    _s.cards.removeWhere((id, _) => !keep.contains(id));
    for (final r in ranked) {
      _s.cards[r.meta.id] = {...r.meta.card(), 'reason': r.reason};
    }
    _s.deck
      ..clear()
      ..addAll(ranked.map((r) => r.meta.id));
    if (genre == null) _s.deckBuiltAt = _now;
    engine.onQuietChange();
  }

  // -------------------------------------------------------------- Votes

  /// Enregistre un vote. Renvoie `{'match': true}` quand vous êtes d'accord.
  Map<String, dynamic> vote(String me, String metaId, SwipeChoice choice) {
    if (!engine.data.players.containsKey(me)) throw GameError('Joueur inconnu.');
    if (!_s.cards.containsKey(metaId)) throw GameError('Titre inconnu.');
    final match = _record(me, metaId, choice, _now);
    // Un vote seul ne change rien à l'écran de l'autre : sauvegardé plus tard.
    match ? engine.onChange() : engine.onQuietChange();
    return {'match': match};
  }

  bool _record(String me, String metaId, SwipeChoice choice, int at) {
    (_s.votes[metaId] ??= {})[me] = SwipeVote(choice, at);
    final other = _other(me);
    final theirs = other == null ? null : _s.votes[metaId]?[other];
    if (!choice.positive || !(theirs?.choice.positive ?? false) || _matched().contains(metaId)) return false;
    final m = SwipeMatch(metaId: metaId, at: _now);
    _s.matches.add(m);
    for (final p in [me, ?other]) {
      engine.onEvent(p, {'kind': 'swipeMatch', 'match': _matchView(m, p)});
    }
    return true;
  }

  /// Votes faits hors ligne (l'appareil n'était pas connecté au PC de l'hôte),
  /// envoyés d'un coup à la reconnexion. Chaque vote apporte sa carte : le
  /// paquet a pu être reconstruit entre-temps. L'autre est prévenu·e qu'il y a
  /// des cartes à rattraper, sans savoir lesquelles ni comment elles ont été votées.
  Map<String, dynamic> voteBatch(String me, List<Object?> votes) {
    if (!engine.data.players.containsKey(me)) throw GameError('Joueur inconnu.');
    var count = 0, matches = 0;
    final oldest = _now - GameConfig.swipeOfflineMaxDays * Duration.millisecondsPerDay;
    for (final v in votes.whereType<Map<dynamic, dynamic>>().take(GameConfig.swipeOfflineMax)) {
      final id = v['metaId'];
      final choice = SwipeChoice.parse(v['choice']);
      if (id is! String || !id.startsWith('tt') || choice == null) continue;
      if (!_s.cards.containsKey(id)) {
        final card = _cleanCard(v['card']);
        if (card == null) continue;
        _s.cards[id] = card;
      }
      final at = ((v['at'] as num?)?.toInt() ?? _now).clamp(oldest, _now);
      // Déjà voté depuis (en ligne, plus récent) : on garde le plus récent.
      final previous = _s.votes[id]?[me];
      if (previous != null && previous.at > at) continue;
      if (_record(me, id, choice, at)) matches++;
      count++;
    }
    if (count > 0) {
      for (final o in engine.othersOf(me)) {
        engine.notify(
          o,
          '${engine.nameOf(me)} a swipé $count titre${count > 1 ? 's' : ''} hors ligne : à ton tour dans l\'onglet Swipe !',
        );
      }
    }
    matches > 0 ? engine.onChange() : engine.onQuietChange();
    return {'count': count, 'matches': matches};
  }

  /// Carte envoyée par un appareil : seuls les champs connus, bornés.
  static Map<String, dynamic>? _cleanCard(Object? c) {
    if (c is! Map || c['name'] is! String) return null;
    String? str(String k, [int max = 300]) {
      final v = c[k];
      return v is String && v.isNotEmpty ? (v.length > max ? v.substring(0, max) : v) : null;
    }

    return {
      'type': c['type'] == 'series' ? 'series' : 'movie',
      'name': str('name', 200),
      'poster': ?str('poster'),
      'background': ?str('background'),
      'description': ?str('description', 1200),
      if (c['year'] is num) 'year': (c['year'] as num).toInt(),
      if (c['runtime'] is num) 'runtime': (c['runtime'] as num).toInt(),
      if (c['rating'] is num) 'rating': (c['rating'] as num).toDouble(),
      if (c['genres'] is List)
        'genres': [
          for (final g in (c['genres'] as List).take(6))
            if (g is String) g,
        ],
    };
  }

  /// Mes « oui » et « coup de cœur », du plus récent au plus ancien. Les votes
  /// restent secrets : chacun ne voit que les siens.
  List<Map<String, dynamic>> likes(String me) {
    final matched = _matched();
    final watched = _watchedTogether();
    final mine =
        _s.votes.entries.where((e) => (e.value[me]?.choice.positive ?? false) && _s.cards.containsKey(e.key)).toList()
          ..sort((a, b) => b.value[me]!.at.compareTo(a.value[me]!.at));
    return [
      for (final e in mine.take(GameConfig.swipeLikesMax))
        {
          ...?_s.cards[e.key],
          'id': e.key,
          'love': e.value[me]!.choice == SwipeChoice.love,
          'at': e.value[me]!.at,
          if (matched.contains(e.key)) 'match': true,
          if (watched.contains(e.key)) 'watched': true,
        }..remove('reason'),
    ];
  }

  /// Annule mon dernier vote sur ce titre, tant qu'il n'a pas fait de match.
  void undo(String me, String metaId) {
    if (_matched().contains(metaId)) throw GameError('C\'est déjà un match : impossible d\'annuler.');
    if (_s.votes[metaId]?.remove(me) == null) throw GameError('Aucun vote à annuler.');
    if (_s.votes[metaId]!.isEmpty) _s.votes.remove(metaId);
    engine.onQuietChange();
  }

  /// « Ma liste » d'un appareil : elle alimente le paquet.
  void setList(String me, List<Object?> items) {
    _s.lists[me] = [
      for (final i in items.whereType<Map<dynamic, dynamic>>().take(200))
        if (i['id'] is String && i['name'] is String)
          {
            'id': i['id'],
            'type': i['type'] == 'series' ? 'series' : 'movie',
            'name': i['name'],
            if (i['poster'] is String) 'poster': i['poster'],
          },
    ];
    engine.onQuietChange();
  }

  void markSeen(String me) {
    var changed = false;
    for (final m in _s.matches) {
      changed |= m.seenBy.add(me);
    }
    if (changed) engine.onChange();
  }

  void dismiss(String me, String metaId) {
    final m = _s.matches.where((m) => m.metaId == metaId).firstOrNull;
    if (m == null) throw GameError('Match introuvable.');
    m.dismissed = true;
    engine.onChange();
  }

  // ---------------------------------------------------------------- Vue

  Map<String, dynamic> _matchView(SwipeMatch m, String me) =>
      {...?_s.cards[m.metaId], 'id': m.metaId, 'at': m.at, 'new': !m.seenBy.contains(me)}..remove('reason');

  Map<String, dynamic> view(String me) {
    final watched = _watchedTogether();
    final active = _s.matches.where((m) => !m.dismissed && !watched.contains(m.metaId)).toList().reversed;
    return {
      'matches': [for (final m in active) _matchView(m, me)],
      'newMatches': active.where((m) => !m.seenBy.contains(me)).length,
      'matchCount': _s.matches.length,
      'myVotes': _s.votes.values.where((v) => v.containsKey(me)).length,
    };
  }
}
