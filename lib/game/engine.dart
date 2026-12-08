import 'dart:async';

import 'claude.dart';
import 'config.dart';
import 'model.dart';

/// Action refusée par le serveur (message montré tel quel à l'utilisateur).
class GameError implements Exception {
  GameError(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Règles du jeu. Tourne uniquement sur le serveur du salon (PC de l'hôte).
///
/// Les méthodes sont synchrones entre la vérification et l'écriture : deux
/// demandes simultanées sont traitées l'une après l'autre (un seul fil
/// d'exécution), donc jamais deux débits pour le dernier article en stock.
class GameEngine {
  GameEngine({GameData? data, int Function()? clock, GameAI? Function()? ai})
    : data = data ?? GameData(),
      now = clock ?? (() => DateTime.now().millisecondsSinceEpoch),
      ai = ai ?? (() => null);

  final GameData data;
  final int Function() now;

  /// IA pour les paris et l'arbitrage (null : pas de clé Claude configurée).
  final GameAI? Function() ai;

  /// Appelé après chaque modification (sauvegarde + envoi aux apps).
  void Function() onChange = () {};

  /// Événement ponctuel pour un joueur (ouvrir l'écran de fin d'épisode, toast…).
  void Function(String userId, Map<String, dynamic> event) onEvent = (_, _) {};

  String _id(String prefix) => '$prefix${++data.seq}';

  void _changed() => onChange();

  // ------------------------------------------------------------ Joueurs

  Player ensurePlayer(String id, String name) {
    final existing = data.players[id];
    if (existing != null) {
      if (name.isNotEmpty && existing.name != name) {
        existing.name = name;
        _changed();
      }
      return existing;
    }
    final p = Player(id: id, name: name.isEmpty ? 'Invité·e' : name, joinedAt: now());
    data.players[id] = p;
    _credit(id, GameConfig.startingBalance, 'Solde de départ');
    _changed();
    return p;
  }

  String nameOf(String id) => data.players[id]?.name ?? '?';

  List<String> othersOf(String id) => data.players.keys.where((k) => k != id).toList();

  Player _player(String id) => data.players[id] ?? (throw GameError('Joueur inconnu'));

  void notify(String to, String text) {
    data.notices.add(Notice(id: _id('n'), toUserId: to, text: text, at: now()));
    if (data.notices.length > 300) data.notices.removeAt(0);
    onEvent(to, {'kind': 'notice', 'text': text});
  }

  void notifyOthers(String from, String text) {
    for (final o in othersOf(from)) {
      notify(o, text);
    }
  }

  void markNoticesRead(String userId) {
    for (final n in data.notices.where((n) => n.toUserId == userId && !n.read)) {
      n.read = true;
    }
    _changed();
  }

  // -------------------------------------------------------------- Points

  /// Solde = somme des mouvements (aucun compteur tenu à part).
  int balance(String userId) => data.ledger.where((e) => e.userId == userId).fold(0, (s, e) => s + e.amount);

  void _credit(String userId, int amount, String reason, {String? ref}) {
    if (amount <= 0) return;
    data.ledger.add(LedgerEntry(id: _id('l'), userId: userId, amount: amount, reason: reason, at: now(), ref: ref));
  }

  /// Débit strict : refusé si le solde ne suffit pas.
  void _debit(String userId, int amount, String reason, {String? ref}) {
    if (amount <= 0) return;
    if (balance(userId) < amount) throw GameError('Solde insuffisant (${balance(userId)} points).');
    data.ledger.add(LedgerEntry(id: _id('l'), userId: userId, amount: -amount, reason: reason, at: now(), ref: ref));
  }

  /// Pénalité : retire au plus ce qu'il reste, le solde ne passe jamais sous zéro.
  int _penalty(String userId, int amount, String reason, {String? ref}) {
    final take = amount.clamp(0, balance(userId));
    if (take > 0) {
      data.ledger.add(LedgerEntry(id: _id('l'), userId: userId, amount: -take, reason: reason, at: now(), ref: ref));
    }
    return take;
  }

  bool _rewarded(String userId, String reasonPrefix, String ref) =>
      data.ledger.any((e) => e.userId == userId && e.ref == ref && e.reason.startsWith(reasonPrefix));

  // ------------------------------------------------------ Fin d'épisode

  /// Un épisode atteint 90 %. [together] : les deux joueurs étaient connectés.
  EpisodeRec episodeEnded(String userId, EpisodeInfo info, {required bool together}) {
    _player(userId);
    final rec = data.episodes.putIfAbsent(info.key, () => EpisodeRec(info));
    rec.info = info;
    final events = <String>{};
    if (together && rec.watchedTogetherAt == null) {
      rec.watchedTogetherAt = now();
      for (final p in data.players.keys) {
        _credit(p, GameConfig.episodeTogetherReward, 'Épisode vu ensemble : ${info.title}', ref: 'ep:${info.key}');
      }
      events.add('rate');
    }
    _onEpisodeEndedForBets(info.key, events);
    _changed();
    if (events.isNotEmpty) {
      for (final p in together ? data.players.keys : [userId]) {
        onEvent(p, {'kind': 'episodeEnd', 'key': info.key, 'title': info.title, 'steps': events.toList()});
      }
    }
    return rec;
  }

  // -------------------------------------------------------------- Notes

  void rate(String userId, String key, int stars, String? comment) {
    _player(userId);
    final rec = data.episodes[key] ?? (throw GameError('Épisode inconnu'));
    if (rec.watchedTogetherAt == null) throw GameError('On note les épisodes vus ensemble.');
    if (stars < 1 || stars > GameConfig.ratingMax) throw GameError('La note va de 1 à ${GameConfig.ratingMax}.');
    final c = comment?.trim();
    if (c != null && c.length > GameConfig.commentMaxLength) {
      throw GameError('Commentaire trop long (${GameConfig.commentMaxLength} caractères maximum).');
    }
    if (rec.ratings.containsKey(userId)) throw GameError('Tu as déjà noté cet épisode.');
    rec.ratings[userId] = Rating(stars: stars, comment: (c == null || c.isEmpty) ? null : c, at: now());
    if (!_rewarded(userId, 'Note', 'rate:$key')) {
      _credit(userId, GameConfig.ratingReward, 'Note : ${rec.info.title}', ref: 'rate:$key');
    }
    if (_allRated(rec)) _maybeGenerateBets(rec);
    _changed();
  }

  bool _allRated(EpisodeRec rec) => data.players.keys.every(rec.ratings.containsKey);

  /// Les notes sont révélées en même temps, quand tout le monde a voté.
  bool ratingsRevealed(EpisodeRec rec) => _allRated(rec);

  /// Écart de 3 points ou plus entre les deux notes.
  bool bigDisagreement(EpisodeRec rec) {
    if (!ratingsRevealed(rec) || rec.ratings.length < 2) return false;
    final s = rec.ratings.values.map((r) => r.stars).toList();
    return (s.reduce((a, b) => a > b ? a : b) - s.reduce((a, b) => a < b ? a : b)) >= GameConfig.bigDisagreement;
  }

  /// À appeler régulièrement : génère les paris si la seconde note se fait
  /// attendre depuis plus de 10 minutes.
  void tick() {
    for (final rec in data.episodes.values) {
      if (rec.betsState != BetsState.none || rec.ratings.isEmpty || _allRated(rec)) continue;
      final first = rec.ratings.values.map((r) => r.at).reduce((a, b) => a < b ? a : b);
      if (now() - first >= GameConfig.secondRatingTimeout.inMilliseconds) _maybeGenerateBets(rec);
    }
  }

  // --------------------------------------------- Paris (fonctionnalité 3)

  void _onEpisodeEndedForBets(String key, Set<String> events) {}

  void _maybeGenerateBets(EpisodeRec rec) {}

  // ------------------------------------------------------------- Vue

  Map<String, dynamic> _ratingView(EpisodeRec rec, String me) {
    final revealed = ratingsRevealed(rec);
    return {
      'key': rec.key,
      'title': rec.info.title,
      'seriesName': rec.info.seriesName,
      'metaId': rec.info.metaId,
      'watchedTogetherAt': rec.watchedTogetherAt,
      'revealed': revealed,
      'bigDisagreement': bigDisagreement(rec),
      'betsState': rec.betsState.name,
      if (rec.betsMessage != null) 'betsMessage': rec.betsMessage,
      'mine': rec.ratings[me]?.toJson(),
      // La note de l'autre reste cachée tant que tout le monde n'a pas voté.
      'others': {
        for (final e in rec.ratings.entries)
          if (e.key != me) e.key: revealed ? e.value.toJson() : {'voted': true},
      },
    };
  }

  /// Ce que voit un joueur (les secrets de l'autre sont masqués).
  Map<String, dynamic> view(String me) {
    final together = data.episodes.values.where((e) => e.watchedTogetherAt != null).toList()
      ..sort((a, b) => b.watchedTogetherAt!.compareTo(a.watchedTogetherAt!));
    final myLedger = data.ledger.where((e) => e.userId == me).toList().reversed.take(300);
    return {
      'me': me,
      'players': [
        for (final p in data.players.values) {'id': p.id, 'name': p.name, 'balance': balance(p.id)},
      ],
      'balance': balance(me),
      'ledger': [for (final e in myLedger) e.toJson()],
      'episodes': [for (final e in together.take(60)) _ratingView(e, me)],
      'notices': [for (final n in data.notices.where((n) => n.toUserId == me).toList().reversed.take(50)) n.toJson()],
    };
  }
}
