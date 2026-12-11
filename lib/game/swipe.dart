import 'config.dart';
import 'engine.dart';
import 'model.dart';

/// D'où viennent les cartes. Réseau, donc uniquement sur l'hôte ; remplacé
/// par une fausse source dans les tests.
abstract class SwipeSources {
  /// Titres populaires (catalogue Stremio), éventuellement d'un genre.
  Future<List<Map<String, dynamic>>> popular(String type, {String? genre});

  /// Titres recommandés à partir d'un titre que vous avez regardé.
  Future<List<Map<String, dynamic>>> recommendations(String metaId, String type);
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

  /// Faut-il aller chercher de nouvelles cartes avant de répondre ?
  bool needsRefill(String me, SwipeFilters filters) =>
      _s.deck.isEmpty ||
      _now - _s.deckBuiltAt > GameConfig.swipePoolTtl.inMilliseconds ||
      deckFor(me, filters, limit: GameConfig.swipePoolLow).length < GameConfig.swipePoolLow;

  /// Reconstruit l'ordre commun : vos listes, puis les recommandations de vos
  /// derniers titres vus ensemble, puis les titres populaires.
  Future<void> refill(SwipeSources sources, {String? genre}) =>
      _refilling ??= _refill(sources, genre).whenComplete(() => _refilling = null);

  Future<void> _refill(SwipeSources sources, String? genre) async {
    final order = <String>[];
    final fresh = <String, Map<String, dynamic>>{};
    void add(Map<String, dynamic> card, String reason) {
      final id = card['id'];
      if (id is! String || !id.startsWith('tt') || fresh.containsKey(id)) return;
      fresh[id] = {...card, 'reason': reason}..remove('id');
      order.add(id);
    }

    for (final list in _s.lists.values) {
      for (final item in list) {
        add(item, 'Dans vos listes');
      }
    }

    // Derniers titres vus ensemble (un par série).
    final seeds = <String, ({String type, String name})>{};
    final recent = engine.data.episodes.values.where((e) => e.watchedTogetherAt != null).toList()
      ..sort((a, b) => b.watchedTogetherAt!.compareTo(a.watchedTogetherAt!));
    for (final e in recent) {
      if (seeds.length >= GameConfig.swipeRecoSeeds) break;
      seeds.putIfAbsent(e.info.metaId, () => (type: e.info.isSeries ? 'series' : 'movie', name: e.info.seriesName));
    }
    final recos = await Future.wait(
      seeds.entries.map((s) async {
        try {
          return (await sources.recommendations(s.key, s.value.type)).take(GameConfig.swipeRecosPerSeed).toList();
        } catch (_) {
          return const <Map<String, dynamic>>[];
        }
      }),
    );
    // Une reco de chaque titre à tour de rôle, pour varier.
    final names = seeds.values.map((s) => s.name).toList();
    for (var round = 0; round < GameConfig.swipeRecosPerSeed; round++) {
      for (var i = 0; i < recos.length; i++) {
        if (round < recos[i].length) add(recos[i][round], 'Parce que vous avez regardé ${names[i]}');
      }
    }

    Future<List<Map<String, dynamic>>> safe(String type) async {
      try {
        return await sources.popular(type, genre: genre);
      } catch (_) {
        return const [];
      }
    }

    final (movies, series) = await (safe('movie'), safe('series')).wait;
    for (var i = 0; i < movies.length || i < series.length; i++) {
      if (i < movies.length) add(movies[i], 'Populaire en ce moment');
      if (i < series.length) add(series[i], 'Populaire en ce moment');
    }

    if (order.isEmpty) return;
    _s.cards.addAll(fresh);
    final rest = _s.deck.where((id) => !fresh.containsKey(id));
    final deck = [...order, ...rest].take(GameConfig.swipeDeckSize * 8).toList();
    _s.deck
      ..clear()
      ..addAll(deck);
    if (genre == null) _s.deckBuiltAt = _now;
    engine.onQuietChange();
  }

  // -------------------------------------------------------------- Votes

  /// Enregistre un vote. Renvoie `{'match': true}` quand vous êtes d'accord.
  Map<String, dynamic> vote(String me, String metaId, SwipeChoice choice) {
    if (!engine.data.players.containsKey(me)) throw GameError('Joueur inconnu.');
    if (!_s.cards.containsKey(metaId)) throw GameError('Titre inconnu.');
    (_s.votes[metaId] ??= {})[me] = SwipeVote(choice, _now);
    final other = _other(me);
    final theirs = other == null ? null : _s.votes[metaId]?[other];
    if (choice.positive && (theirs?.choice.positive ?? false) && !_matched().contains(metaId)) {
      final m = SwipeMatch(metaId: metaId, at: _now);
      _s.matches.add(m);
      for (final p in [me, ?other]) {
        engine.onEvent(p, {'kind': 'swipeMatch', 'match': _matchView(m, p)});
      }
      engine.onChange();
      return {'match': true};
    }
    // Un vote seul ne change rien à l'écran de l'autre : sauvegardé plus tard.
    engine.onQuietChange();
    return {'match': false};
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
      for (final i in items.whereType<Map>().take(200))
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
