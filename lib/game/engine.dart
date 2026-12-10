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

  /// Modification sans intérêt immédiat pour l'écran (temps passé ensemble) :
  /// seulement sauvegardée, plus tard.
  void Function() onQuietChange = () {};

  /// Événement ponctuel pour un joueur (ouvrir l'écran de fin d'épisode, toast…).
  void Function(String userId, Map<String, dynamic> event) onEvent = (_, _) {};

  String _id(String prefix) => '$prefix${++data.seq}';

  void _changed() => onChange();

  // ------------------------------------------------------------ Joueurs

  Player ensurePlayer(String id, String name) {
    final existing = data.players[id];
    if (existing != null) {
      if (name.isNotEmpty && existing.name != name) existing.name = name;
      _seedOffers(existing);
      _changed();
      return existing;
    }
    final p = Player(id: id, name: name.isEmpty ? 'Invité·e' : name, joinedAt: now());
    data.players[id] = p;
    _credit(id, GameConfig.startingBalance, 'Solde de départ');
    _seedOffers(p);
    _changed();
    return p;
  }

  /// Exemples d'offres proposés à la première ouverture (modifiables).
  void _seedOffers(Player p) {
    if (p.offersSeeded) return;
    p.offersSeeded = true;
    for (final (title, description, price) in GameConfig.defaultOffers) {
      data.offers.add(
        Offer(id: _id('o'), sellerId: p.id, title: title, description: description, price: price, createdAt: now()),
      );
    }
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

  // -------------------------------------------------------------- Paris

  /// Cote en dixièmes (40 = ×4,0) : arrondie à 0,1 et bornée entre 1,1 et 10.
  static int oddsTenths(double p) {
    final pp = p.clamp(0.0001, 0.9999);
    return (10 / pp).round().clamp((GameConfig.minOdds * 10).round(), (GameConfig.maxOdds * 10).round());
  }

  static double oddsYes(double p) => oddsTenths(p) / 10;
  static double oddsNo(double p) => oddsTenths(1 - p) / 10;

  /// Gain d'un pari gagné : mise × cote, arrondi à l'entier inférieur
  /// (calcul entier, sans erreur d'arrondi : 20 × 4,0 = 80, pas 79).
  static int payout(int stake, int oddsTenths) => (stake * oddsTenths) ~/ 10;

  Bet _bet(String id) => data.bets.firstWhere((b) => b.id == id, orElse: () => throw GameError('Pari introuvable.'));

  /// L'épisode suivant est lancé : ses paris se ferment (les choix sont révélés).
  void episodeLaunched(String key) {
    var changed = false;
    for (final bet in data.bets.where((b) => b.targetKey == key && b.status == BetStatus.open)) {
      bet.status = BetStatus.closed;
      bet.closedAt = now();
      changed = true;
    }
    if (changed) _changed();
  }

  /// L'épisode visé est terminé : on demande « Réalisé / Pas réalisé ».
  void _onEpisodeEndedForBets(String key, Set<String> events) {
    for (final bet in data.bets.where((b) => b.targetKey == key)) {
      if (bet.status == BetStatus.open) {
        bet.status = BetStatus.closed;
        bet.closedAt = now();
      }
      if (bet.status != BetStatus.closed || bet.awaitingResults) continue;
      if (bet.wagers.isEmpty) {
        // Personne n'a misé : rien à trancher.
        bet.status = BetStatus.settled;
        bet.decidedBy = 'sans mise';
        bet.settledAt = now();
        continue;
      }
      bet.awaitingResults = true;
      events.add('results');
    }
  }

  void _maybeGenerateBets(EpisodeRec rec) {
    final i = rec.info;
    if (rec.betsState != BetsState.none) return;
    // Pas de paris après le dernier épisode d'une série.
    if (!i.isSeries || i.isFinale || i.nextKey == null) {
      rec.betsState = BetsState.skipped;
      return;
    }
    rec.betsState = BetsState.generating;
    unawaited(_generate(rec, GameConfig.betsPerEpisode));
  }

  List<String> get _couple => (data.players.values.toList()..sort((x, y) => x.joinedAt.compareTo(y.joinedAt)))
      .map((p) => p.id)
      .take(2)
      .toList();

  /// Demande des paris à Claude. Une réponse mal formée : un nouvel essai,
  /// puis « Pas de paris pour cet épisode ». Ne bloque jamais le jeu.
  Future<int> _generate(EpisodeRec rec, int count) async {
    final ia = ai();
    List<ProposedBet>? proposed;
    String? failure;
    if (ia == null) {
      failure = 'Pas de paris pour cet épisode (clé Claude non configurée sur le PC de l\'hôte).';
    } else {
      final couple = _couple;
      PromptPlayer pp(int i) {
        final id = i < couple.length ? couple[i] : '';
        final r = rec.ratings[id];
        return PromptPlayer(i < couple.length ? nameOf(id) : '?', r?.stars, r?.comment);
      }

      final prompt = betsPrompt(
        title: rec.info.seriesName,
        season: rec.info.season ?? 1,
        episode: rec.info.episode ?? 1,
        a: pp(0),
        b: pp(1),
        history: [for (final b in data.bets.where((b) => b.metaId == rec.info.metaId)) b.text],
        count: count,
      );
      for (var attempt = 0; attempt < GameConfig.claudeAttempts && proposed == null; attempt++) {
        try {
          proposed = parseBets(await ia.complete(prompt, betsSchema));
        } catch (_) {}
      }
      if (proposed == null) failure = 'Pas de paris pour cet épisode.';
    }
    if (proposed == null) {
      if (rec.betsState == BetsState.generating) {
        rec.betsState = BetsState.failed;
        rec.betsMessage = failure;
      }
      _changed();
      return 0;
    }
    for (final p in proposed.take(count)) {
      data.bets.add(
        Bet(
          id: _id('b'),
          metaId: rec.info.metaId,
          seriesName: rec.info.seriesName,
          sourceKey: rec.key,
          targetKey: rec.info.nextKey!,
          targetLabel: rec.info.nextLabel,
          text: p.text,
          probability: p.probability,
          category: p.category,
          createdAt: now(),
        ),
      );
    }
    rec.betsState = BetsState.done;
    rec.betsMessage = null;
    _changed();
    return proposed.length;
  }

  /// Miser sur un pari ouvert. La mise est débitée tout de suite ; changer
  /// d'avis rend l'ancienne mise avant de prendre la nouvelle.
  void wager(String userId, String betId, {required bool yes, required int stake}) {
    _player(userId);
    final bet = _bet(betId);
    if (bet.status != BetStatus.open) {
      throw GameError('Les paris sont fermés : l\'épisode suivant a été lancé.');
    }
    if (stake < GameConfig.minStake || stake > GameConfig.maxStake) {
      throw GameError('La mise va de ${GameConfig.minStake} à ${GameConfig.maxStake} points.');
    }
    final previous = bet.wagers[userId];
    final available = balance(userId) + (previous?.stake ?? 0);
    if (stake > available) throw GameError('Mise supérieure à ton solde ($available points).');
    if (previous != null) _credit(userId, previous.stake, 'Mise reprise : ${bet.text}', ref: 'bet:${bet.id}');
    _debit(userId, stake, 'Mise : ${bet.text}', ref: 'bet:${bet.id}');
    bet.wagers[userId] = Wager(yes: yes, stake: stake, at: now());
    _changed();
  }

  int spoilerLeft(String sourceKey) =>
      GameConfig.spoilerReplacementsPerEpisode - (data.spoilerReplacements[sourceKey] ?? 0);

  /// « Spoiler ? » : retire le pari chez les deux, rend les mises et en demande
  /// un nouveau à Claude (2 remplacements maximum par épisode).
  Future<void> spoiler(String userId, String betId) async {
    _player(userId);
    final bet = _bet(betId);
    if (bet.status != BetStatus.open) throw GameError('Ce pari est déjà fermé.');
    if (spoilerLeft(bet.sourceKey) <= 0) throw GameError('Plus de remplacement possible pour cet épisode.');
    bet.status = BetStatus.replaced;
    data.spoilerReplacements[bet.sourceKey] = (data.spoilerReplacements[bet.sourceKey] ?? 0) + 1;
    for (final w in bet.wagers.entries) {
      _credit(w.key, w.value.stake, 'Pari retiré (spoiler) : mise rendue', ref: 'bet:${bet.id}');
    }
    notifyOthers(userId, '${nameOf(userId)} a retiré un pari qui risquait de spoiler.');
    _changed();
    final rec = data.episodes[bet.sourceKey];
    if (rec != null) await _generate(rec, 1);
  }

  /// Après l'épisode visé : chacun dit « Réalisé » ou « Pas réalisé ».
  void claim(String userId, String betId, {required bool realized}) {
    _player(userId);
    final bet = _bet(betId);
    if (!bet.awaitingResults || bet.status != BetStatus.closed || bet.verdict != null) {
      throw GameError('Ce pari n\'attend pas de résultat.');
    }
    if (bet.claims.containsKey(userId)) throw GameError('Tu as déjà répondu.');
    bet.claims[userId] = realized;
    final everyone = _couple;
    if (everyone.every(bet.claims.containsKey)) {
      final answers = everyone.map((u) => bet.claims[u]!).toSet();
      if (answers.length == 1) {
        _settle(bet, answers.single ? Verdict.realise : Verdict.pasRealise, by: 'accord');
      }
    }
    _changed();
  }

  /// Désaccord : chacun défend sa version en une phrase, puis Claude tranche.
  Future<void> argue(String userId, String betId, String text) async {
    _player(userId);
    final bet = _bet(betId);
    if (!bet.disputed) throw GameError('Pas de désaccord sur ce pari.');
    final t = text.trim();
    if (t.isEmpty) throw GameError('Écris une phrase pour défendre ta version.');
    if (t.length > GameConfig.commentMaxLength) {
      throw GameError('${GameConfig.commentMaxLength} caractères maximum.');
    }
    if (bet.arguments.containsKey(userId)) throw GameError('Tu as déjà donné ton argument.');
    bet.arguments[userId] = t;
    _changed();
    if (_couple.every(bet.arguments.containsKey) && !bet.arbitrating) {
      bet.arbitrating = true;
      _changed();
      await _arbitrate(bet);
    }
  }

  Future<void> _arbitrate(Bet bet) async {
    final ia = ai();
    final c = _couple;
    (String, String)? result;
    if (ia != null && c.length >= 2) {
      final src = data.episodes[bet.targetKey]?.info;
      final prompt = arbitragePrompt(
        title: bet.seriesName,
        bet: bet.text,
        season: src?.season ?? 0,
        episode: src?.episode ?? 0,
        nameA: nameOf(c[0]),
        realizedA: bet.claims[c[0]] ?? false,
        argumentA: bet.arguments[c[0]] ?? '',
        nameB: nameOf(c[1]),
        realizedB: bet.claims[c[1]] ?? false,
        argumentB: bet.arguments[c[1]] ?? '',
      );
      for (var attempt = 0; attempt < GameConfig.claudeAttempts && result == null; attempt++) {
        try {
          result = parseVerdict(await ia.complete(prompt, verdictSchema));
        } catch (_) {}
      }
    }
    bet.arbitrating = false;
    if (result == null) {
      _settle(
        bet,
        Verdict.annule,
        by: 'claude',
        explanation: 'L\'arbitre n\'a pas pu trancher : les mises sont rendues.',
      );
    } else {
      _settle(bet, Verdict.parse(result.$1)!, by: 'claude', explanation: result.$2);
    }
    _changed();
  }

  void _settle(Bet bet, Verdict verdict, {required String by, String? explanation}) {
    bet.verdict = verdict;
    bet.decidedBy = by;
    bet.explanation = explanation;
    bet.status = BetStatus.settled;
    bet.awaitingResults = false;
    bet.settledAt = now();
    for (final w in bet.wagers.entries) {
      if (verdict == Verdict.annule) {
        _credit(w.key, w.value.stake, 'Pari annulé : mise rendue', ref: 'bet:${bet.id}');
        continue;
      }
      final won = w.value.yes == (verdict == Verdict.realise);
      if (won) {
        final tenths = oddsTenths(w.value.yes ? bet.probability : 1 - bet.probability);
        _credit(w.key, payout(w.value.stake, tenths), 'Pari gagné : ${bet.text}', ref: 'bet:${bet.id}');
      }
    }
  }

  // ------------------------------------------------------------ Boutique

  Offer _offer(String id) =>
      data.offers.firstWhere((o) => o.id == id, orElse: () => throw GameError('Offre introuvable.'));
  Voucher _voucher(String id) =>
      data.vouchers.firstWhere((v) => v.id == id, orElse: () => throw GameError('Bon introuvable.'));

  static void _checkOffer(String title, int price, int? stock) {
    if (title.trim().isEmpty) throw GameError('Donne un titre à ton offre.');
    if (price < GameConfig.minOfferPrice || price > GameConfig.maxOfferPrice) {
      throw GameError('Le prix va de ${GameConfig.minOfferPrice} à ${GameConfig.maxOfferPrice} points.');
    }
    if (stock != null && stock < 0) throw GameError('Stock invalide.');
  }

  Offer createOffer(
    String sellerId, {
    required String title,
    String description = '',
    required int price,
    int? stock,
    bool active = true,
  }) {
    _player(sellerId);
    _checkOffer(title, price, stock);
    final o = Offer(
      id: _id('o'),
      sellerId: sellerId,
      title: title.trim(),
      description: description.trim(),
      price: price,
      stock: stock,
      active: active,
      createdAt: now(),
    );
    data.offers.add(o);
    _changed();
    return o;
  }

  void updateOffer(
    String sellerId,
    String offerId, {
    required String title,
    String description = '',
    required int price,
    int? stock,
    required bool active,
  }) {
    final o = _offer(offerId);
    if (o.sellerId != sellerId) throw GameError('Ce n\'est pas ton offre.');
    _checkOffer(title, price, stock);
    o
      ..title = title.trim()
      ..description = description.trim()
      ..price = price
      ..stock = stock
      ..active = active;
    _changed();
  }

  void deleteOffer(String sellerId, String offerId) {
    final o = _offer(offerId);
    if (o.sellerId != sellerId) throw GameError('Ce n\'est pas ton offre.');
    data.offers.remove(o);
    _changed();
  }

  /// Achat : vérifications et débit d'un seul tenant (pas d'attente entre les
  /// deux), donc deux achats simultanés du dernier article n'en débitent qu'un.
  Voucher buy(String buyerId, String offerId) {
    _player(buyerId);
    final o = _offer(offerId);
    if (o.sellerId == buyerId) throw GameError('Tu ne peux pas acheter tes propres offres.');
    if (!o.active) throw GameError('Cette offre n\'est plus en vente.');
    if (o.stock != null && o.stock! <= 0) throw GameError('Rupture de stock.');
    _debit(buyerId, o.price, 'Achat : ${o.title}', ref: 'offer:${o.id}');
    if (o.stock != null) o.stock = o.stock! - 1;
    final v = Voucher(
      id: _id('v'),
      offerId: o.id,
      title: o.title,
      buyerId: buyerId,
      sellerId: o.sellerId,
      price: o.price,
      createdAt: now(),
    );
    data.vouchers.add(v);
    notify(o.sellerId, '${nameOf(buyerId)} a acheté « ${o.title} » : un bon à honorer !');
    _changed();
    return v;
  }

  /// « Je réclame mon bon » : une relance par jour au plus.
  void remind(String buyerId, String voucherId) {
    final v = _voucher(voucherId);
    if (v.buyerId != buyerId) throw GameError('Ce bon n\'est pas à toi.');
    if (v.status != VoucherStatus.pending) throw GameError('Ce bon est déjà honoré.');
    final last = v.lastReminderAt;
    if (last != null && now() - last < GameConfig.voucherReminderInterval.inMilliseconds) {
      throw GameError('Tu as déjà relancé aujourd\'hui.');
    }
    v.lastReminderAt = now();
    notify(v.sellerId, '${nameOf(buyerId)} réclame son bon « ${v.title} » 👀');
    _changed();
  }

  void honor(String sellerId, String voucherId) {
    final v = _voucher(voucherId);
    if (v.sellerId != sellerId) throw GameError('C\'est à ${nameOf(v.sellerId)} d\'honorer ce bon.');
    if (v.status != VoucherStatus.pending) throw GameError('Ce bon est déjà honoré.');
    v.status = VoucherStatus.honored;
    v.honoredAt = now();
    notify(v.buyerId, '${nameOf(sellerId)} a honoré « ${v.title} ». Confirme pour le ranger dans vos souvenirs.');
    _changed();
  }

  /// L'acheteur confirme : le bon part dans les souvenirs et les points
  /// dépensés vont au vendeur (rendre service rapporte aussi).
  void confirm(String buyerId, String voucherId) {
    final v = _voucher(voucherId);
    if (v.buyerId != buyerId) throw GameError('Ce bon n\'est pas à toi.');
    if (v.status != VoucherStatus.honored) throw GameError('Le bon doit d\'abord être marqué « Honoré ».');
    v.status = VoucherStatus.confirmed;
    v.confirmedAt = now();
    _credit(v.sellerId, v.price, 'Bon honoré : ${v.title}', ref: 'voucher:${v.id}');
    notify(v.sellerId, '${nameOf(buyerId)} a confirmé « ${v.title} » : +${v.price} points pour toi.');
    _changed();
  }

  bool isLate(Voucher v) =>
      v.status == VoucherStatus.pending && now() - v.createdAt > GameConfig.voucherLateAfter.inMilliseconds;

  /// Joker solo : article de l'app (pas de l'autre), 100 points.
  Joker buyJoker(String userId) {
    _player(userId);
    _debit(userId, GameConfig.jokerPrice, 'Achat : joker solo');
    final j = Joker(id: _id('j'), ownerId: userId, boughtAt: now());
    data.jokers.add(j);
    _changed();
    return j;
  }

  int jokersLeft(String userId) => data.jokers.where((j) => j.ownerId == userId && j.usedAt == null).length;

  // -------------------------------------------------------------- Pacte

  Pact? _livePact(String metaId) {
    final p = data.pacts[metaId];
    return p == null || p.status == PactStatus.ended ? null : p;
  }

  static String _modeLabel(PactMode m) => m == PactMode.strict ? 'strict' : 'souple';

  /// L'un propose, l'autre accepte.
  void pactPropose(String userId, String metaId, String seriesName, PactMode mode) {
    _player(userId);
    if (_livePact(metaId) != null) throw GameError('Un pacte existe déjà pour cette série.');
    data.pacts[metaId] = Pact(metaId: metaId, seriesName: seriesName, mode: mode, proposedBy: userId, createdAt: now());
    notifyOthers(userId, '${nameOf(userId)} te propose un pacte « ensemble » (${_modeLabel(mode)}) sur $seriesName 🤝');
    _changed();
  }

  void pactAccept(String userId, String metaId) {
    final p = _livePact(metaId) ?? (throw GameError('Aucun pacte proposé.'));
    if (p.status != PactStatus.proposed) throw GameError('Ce pacte est déjà actif.');
    if (p.proposedBy == userId) throw GameError('C\'est à ${nameOf(othersOf(userId).firstOrNull ?? '')} d\'accepter.');
    p
      ..status = PactStatus.active
      ..acceptedBy = userId
      ..activatedAt = now();
    notify(p.proposedBy, '${nameOf(userId)} a accepté le pacte sur ${p.seriesName} 🤝');
    _changed();
  }

  /// Refuser une proposition, ou demander / accepter la fin d'un pacte actif
  /// (il faut l'accord des deux pour l'arrêter).
  void pactEnd(String userId, String metaId) {
    final p = _livePact(metaId) ?? (throw GameError('Aucun pacte.'));
    if (p.status == PactStatus.proposed || p.endRequestedBy != null && p.endRequestedBy != userId) {
      p
        ..status = PactStatus.ended
        ..endedAt = now();
      notifyOthers(userId, 'Le pacte sur ${p.seriesName} est terminé.');
    } else {
      p.endRequestedBy = userId;
      notifyOthers(userId, '${nameOf(userId)} propose de mettre fin au pacte sur ${p.seriesName}.');
    }
    _changed();
  }

  bool _jokerUsedFor(String userId, String key) =>
      data.pactEvents.any((e) => e.type == 'joker' && e.userId == userId && e.episodeKey == key);
  bool _betrayedFor(String userId, String key) =>
      data.pactEvents.any((e) => e.type == 'betrayal' && e.userId == userId && e.episodeKey == key);

  /// L'épisode est protégé pour ce joueur : pacte actif, pas encore vu à
  /// deux, et ni joker ni trahison déjà comptés pour cet épisode.
  bool isProtected(String userId, String metaId, String key) {
    final p = _livePact(metaId);
    if (p == null || p.status != PactStatus.active) return false;
    if (data.episodes[key]?.watchedTogetherAt != null) return false; // revoir seul : libre
    return !_jokerUsedFor(userId, key) && !_betrayedFor(userId, key);
  }

  Map<String, dynamic> pactCheck(String userId, String metaId, String key) {
    final p = _livePact(metaId);
    return {
      'protected': isProtected(userId, metaId, key),
      if (p != null) 'mode': p.mode.name,
      if (p != null) 'seriesName': p.seriesName,
      'jokers': jokersLeft(userId),
      'balance': balance(userId),
    };
  }

  /// Joker solo : regarder seul cet épisode sans trahison. Prévient l'autre.
  void useJoker(String userId, String metaId, String key, String episodeLabel) {
    _player(userId);
    if (!isProtected(userId, metaId, key)) return; // déjà autorisé : rien à dépenser
    final joker =
        data.jokers.where((j) => j.ownerId == userId && j.usedAt == null).firstOrNull ??
        (throw GameError('Tu n\'as pas de joker.'));
    joker
      ..usedAt = now()
      ..metaId = metaId
      ..episodeKey = key;
    data.pactEvents.add(PactEvent(type: 'joker', userId: userId, metaId: metaId, episodeKey: key, at: now()));
    final series = data.pacts[metaId]?.seriesName ?? '';
    notifyOthers(userId, '${nameOf(userId)} a utilisé un joker sur $series ($episodeLabel) 🃏');
    _changed();
  }

  /// Mode souple : regarder quand même. −30 points une seule fois par épisode,
  /// et l'autre est prévenu.
  int betray(String userId, String metaId, String key, String episodeLabel) {
    _player(userId);
    final p = _livePact(metaId);
    if (p == null || p.status != PactStatus.active) return 0;
    if (p.mode == PactMode.strict) throw GameError('Pacte strict : il faut un joker pour regarder seul.');
    if (!isProtected(userId, metaId, key)) return 0;
    final taken = _penalty(
      userId,
      GameConfig.betrayalPenalty,
      'Trahison du pacte : ${p.seriesName} ($episodeLabel)',
      ref: 'betray:$key',
    );
    data.pactEvents.add(PactEvent(type: 'betrayal', userId: userId, metaId: metaId, episodeKey: key, at: now()));
    notifyOthers(
      userId,
      '${nameOf(userId)} a regardé seul ${p.seriesName} ($episodeLabel) malgré le pacte 😤 (−$taken points)',
    );
    _changed();
    return taken;
  }

  // ------------------------------------------------- Stats et souvenirs

  /// Temps de lecture en séance avec les deux connectés (appelé par le serveur
  /// à intervalle régulier pendant la lecture).
  void recordTogether(int seconds, {required String metaId, required String videoId, required String title}) {
    if (seconds <= 0) return;
    final t = now();
    final last = data.segments.isEmpty ? null : data.segments.last;
    final gap = GameConfig.togetherTick.inMilliseconds * 2 + 1000;
    if (last != null && last.videoId == videoId && t - last.end <= gap) {
      last.end = t;
    } else {
      data.segments.add(Segment(start: t - seconds * 1000, end: t, metaId: metaId, videoId: videoId, title: title));
    }
    onQuietChange();
  }

  /// « Moment préféré » : position + note facultative.
  Moment addMoment(
    String userId, {
    required String videoId,
    required String metaId,
    required String type,
    required String title,
    required double position,
    String? note,
  }) {
    _player(userId);
    final n = note?.trim();
    if (n != null && n.length > GameConfig.commentMaxLength) {
      throw GameError('${GameConfig.commentMaxLength} caractères maximum.');
    }
    final m = Moment(
      id: _id('m'),
      userId: userId,
      videoId: videoId,
      metaId: metaId,
      type: type,
      title: title,
      position: position,
      note: (n == null || n.isEmpty) ? null : n,
      at: now(),
    );
    data.moments.add(m);
    if (_sharedWith(m) != null) notifyOthers(userId, 'Moment partagé ! Vous avez marqué le même passage de $title 💞');
    _changed();
    return m;
  }

  /// Autre joueur ayant marqué le même passage (à 30 s près).
  Moment? _sharedWith(Moment m) => data.moments
      .where(
        (o) =>
            o.userId != m.userId &&
            o.videoId == m.videoId &&
            (o.position - m.position).abs() <= GameConfig.sharedMomentWindow.inSeconds,
      )
      .firstOrNull;

  bool _inYear(int ms, int? year) => year == null || DateTime.fromMillisecondsSinceEpoch(ms).year == year;

  /// Gagné / perdu pour un joueur sur un pari réglé (null : pas misé ou annulé).
  bool? _won(Bet b, String userId) {
    final w = b.wagers[userId];
    if (w == null || b.verdict == null || b.verdict == Verdict.annule) return null;
    return w.yes == (b.verdict == Verdict.realise);
  }

  /// Toutes les stats, recalculées à partir des données enregistrées
  /// (aucun compteur tenu à part). [year] : bilan d'une année.
  Map<String, dynamic> stats({int? year, String? metaId}) {
    bool inScope(int at, String m) => _inYear(at, year) && (metaId == null || m == metaId);
    final together = data.episodes.values
        .where((e) => e.watchedTogetherAt != null && inScope(e.watchedTogetherAt!, e.info.metaId))
        .toList();
    final seconds = data.segments.where((s) => inScope(s.start, s.metaId)).fold(0, (t, s) => t + s.seconds);
    final finished = together.where((e) => e.info.isFinale).toList();
    final players = _couple;

    final perPlayer = <String, Map<String, dynamic>>{};
    for (final p in players) {
      final ratings = together.map((e) => e.ratings[p]?.stars).whereType<int>().toList();
      final settled = data.bets
          .where((b) => b.settledAt != null && inScope(b.settledAt!, b.metaId) && _won(b, p) != null)
          .toList();
      final wins = settled.where((b) => _won(b, p) == true).toList();
      final gains = data.ledger
          .where((e) => e.userId == p && e.reason.startsWith('Pari gagné') && _inYear(e.at, year))
          .where((e) => metaId == null || data.bets.any((b) => 'bet:${b.id}' == e.ref && b.metaId == metaId))
          .fold(0, (t, e) => t + e.amount);
      perPlayer[p] = {
        'name': nameOf(p),
        'averageRating': ratings.isEmpty ? null : ratings.reduce((x, y) => x + y) / ratings.length,
        'ratings': ratings.length,
        'betsSettled': settled.length,
        'betsWon': wins.length,
        'winRate': settled.isEmpty ? null : wins.length / settled.length,
        'betGains': gains,
        'purchases': data.vouchers.where((v) => v.buyerId == p && _inYear(v.createdAt, year)).length,
        'vouchersHonored': data.vouchers
            .where((v) => v.sellerId == p && v.confirmedAt != null && _inYear(v.confirmedAt!, year))
            .length,
        'jokersUsed': data.pactEvents
            .where((e) => e.type == 'joker' && e.userId == p && inScope(e.at, e.metaId))
            .length,
        'betrayals': data.pactEvents
            .where((e) => e.type == 'betrayal' && e.userId == p && inScope(e.at, e.metaId))
            .length,
      };
    }

    // Plus gros désaccord et épisode le mieux noté (notes révélées seulement).
    Map<String, dynamic>? disagreement;
    Map<String, dynamic>? best;
    var maxGap = -1;
    var bestAvg = -1.0;
    for (final e in together.where((e) => ratingsRevealed(e) && e.ratings.length >= 2)) {
      final s = e.ratings.values.map((r) => r.stars).toList();
      final gap = s.reduce((x, y) => x > y ? x : y) - s.reduce((x, y) => x < y ? x : y);
      if (gap > maxGap) {
        maxGap = gap;
        disagreement = {
          'title': e.info.title,
          'gap': gap,
          'ratings': {for (final r in e.ratings.entries) nameOf(r.key): r.value.stars},
        };
      }
      final avg = s.reduce((x, y) => x + y) / s.length;
      if (avg > bestAvg) {
        bestAvg = avg;
        best = {'title': e.info.title, 'key': e.key, 'average': avg};
      }
    }

    // Meilleur parieur : meilleur taux de réussite, puis plus gros gains.
    String? bestBettor;
    for (final p in players) {
      final st = perPlayer[p]!;
      if ((st['betsSettled'] as int) == 0) continue;
      if (bestBettor == null) {
        bestBettor = p;
        continue;
      }
      final cur = perPlayer[bestBettor]!;
      final better =
          (st['winRate'] as double) > (cur['winRate'] as double) ||
          (st['winRate'] == cur['winRate'] && (st['betGains'] as int) > (cur['betGains'] as int));
      if (better) bestBettor = p;
    }

    // Pari le plus improbable gagné (la plus grosse cote).
    Map<String, dynamic>? longshot;
    var maxOdds = 0;
    for (final b in data.bets.where((b) => b.settledAt != null && inScope(b.settledAt!, b.metaId))) {
      for (final p in players) {
        if (_won(b, p) != true) continue;
        final w = b.wagers[p]!;
        final odds = oddsTenths(w.yes ? b.probability : 1 - b.probability);
        if (odds > maxOdds) {
          maxOdds = odds;
          longshot = {'text': b.text, 'odds': odds / 10, 'by': nameOf(p), 'gain': payout(w.stake, odds)};
        }
      }
    }

    return {
      'year': year,
      'hoursTogether': seconds / 3600,
      'episodesTogether': together.length,
      'seriesFinished': finished.length,
      'players': perPlayer,
      'biggestDisagreement': maxGap >= 0 ? disagreement : null,
      'bestEpisode': best,
      'bestBettor': bestBettor == null ? null : nameOf(bestBettor),
      'longshot': longshot,
    };
  }

  /// Fil de souvenirs, créé automatiquement à partir des données.
  List<Map<String, dynamic>> memories({int? year}) {
    final out = <Map<String, dynamic>>[];
    void add(int at, String icon, String title, [String? subtitle]) {
      if (_inYear(at, year)) out.add({'at': at, 'icon': icon, 'title': title, 'subtitle': ?subtitle});
    }

    final segs = data.segments.toList()..sort((x, y) => x.start.compareTo(y.start));
    if (segs.isNotEmpty) add(segs.first.start, '🎬', 'Première séance ensemble', segs.first.title);
    // Paliers d'heures : 10 h, 50 h, 100 h, puis toutes les 100 h.
    var total = 0;
    var next = 0;
    int milestone(int i) => i < GameConfig.hourMilestones.length
        ? GameConfig.hourMilestones[i]
        : GameConfig.hourMilestones.last + GameConfig.hourMilestoneStep * (i - GameConfig.hourMilestones.length + 1);
    for (final s in segs) {
      final before = total;
      total += s.seconds;
      while (total >= milestone(next) * 3600) {
        final needed = milestone(next) * 3600 - before;
        add(s.start + needed * 1000, '⏱️', '${milestone(next)} h de séries ensemble');
        next++;
      }
    }
    for (final e in data.episodes.values.where((e) => e.info.isFinale && e.watchedTogetherAt != null)) {
      add(e.watchedTogetherAt!, '🏁', 'Série terminée : ${e.info.seriesName}');
    }
    for (final l in data.ledger.where(
      (l) => l.reason.startsWith('Pari gagné') && l.amount >= GameConfig.bigWinMemory,
    )) {
      add(l.at, '🎰', '${nameOf(l.userId)} gagne ${l.amount} points', l.reason.replaceFirst('Pari gagné : ', ''));
    }
    for (final v in data.vouchers.where((v) => v.confirmedAt != null)) {
      add(v.confirmedAt!, '🎟️', 'Bon honoré : ${v.title}', '${nameOf(v.sellerId)} pour ${nameOf(v.buyerId)}');
    }
    // Moments partagés : chaque paire (les deux ont marqué le même passage) une fois.
    final ms = data.moments;
    for (var i = 0; i < ms.length; i++) {
      for (var j = i + 1; j < ms.length; j++) {
        final x = ms[i], y = ms[j];
        if (x.userId == y.userId || x.videoId != y.videoId) continue;
        if ((x.position - y.position).abs() > GameConfig.sharedMomentWindow.inSeconds) continue;
        add(x.at > y.at ? x.at : y.at, '💞', 'Moment partagé : ${x.title}', x.note ?? y.note);
      }
    }
    out.sort((x, y) => (y['at'] as int).compareTo(x['at'] as int));
    return out;
  }

  /// Carte de fin de série, pour chaque série terminée ensemble.
  List<Map<String, dynamic>> seriesCards() {
    final out = <Map<String, dynamic>>[];
    for (final fin in data.episodes.values.where((e) => e.info.isFinale && e.watchedTogetherAt != null)) {
      final id = fin.info.metaId;
      final eps = data.episodes.values.where((e) => e.info.metaId == id && e.watchedTogetherAt != null).toList();
      final st = stats(metaId: id);
      final ratings = eps.expand((e) => e.ratings.values.map((r) => r.stars)).toList();
      out.add({
        'metaId': id,
        'seriesName': fin.info.seriesName,
        'start': eps.map((e) => e.watchedTogetherAt!).reduce((x, y) => x < y ? x : y),
        'end': fin.watchedTogetherAt,
        'episodes': eps.length,
        'averageRating': ratings.isEmpty ? null : ratings.reduce((x, y) => x + y) / ratings.length,
        'bestEpisode': st['bestEpisode'],
        'bestBettor': st['bestBettor'],
        'moments': [
          for (final m in data.moments.where((m) => m.metaId == id))
            {'title': m.title, 'position': m.position, 'note': m.note},
        ],
      });
    }
    out.sort((x, y) => (y['end'] as int).compareTo(x['end'] as int));
    return out;
  }

  Map<String, dynamic> _momentView(Moment m) => {
    ...m.toJson(),
    'author': nameOf(m.userId),
    'shared': _sharedWith(m) != null,
  };

  Map<String, dynamic> _voucherView(Voucher v) => {
    ...v.toJson(),
    'late': isLate(v),
    'buyerName': nameOf(v.buyerId),
    'sellerName': nameOf(v.sellerId),
    'canRemind':
        v.status == VoucherStatus.pending &&
        (v.lastReminderAt == null || now() - v.lastReminderAt! >= GameConfig.voucherReminderInterval.inMilliseconds),
  };

  Map<String, dynamic> _betView(Bet bet, String me) {
    final everyone = _couple;
    final allClaimed = everyone.every(bet.claims.containsKey);
    final allArgued = everyone.every(bet.arguments.containsKey);
    final hidden = bet.status == BetStatus.open;
    final gains = data.ledger
        .where((e) => e.userId == me && e.ref == 'bet:${bet.id}' && e.reason.startsWith('Pari gagné'))
        .fold(0, (s, e) => s + e.amount);
    return {
      'id': bet.id,
      'text': bet.text,
      'category': bet.category,
      'seriesName': bet.seriesName,
      'sourceKey': bet.sourceKey,
      'targetKey': bet.targetKey,
      'targetLabel': bet.targetLabel,
      'oddsYes': oddsYes(bet.probability),
      'oddsNo': oddsNo(bet.probability),
      'status': bet.status.name,
      'awaitingResults': bet.awaitingResults,
      'mine': bet.wagers[me]?.toJson(),
      // Les choix de l'autre restent secrets tant que le pari est ouvert.
      'others': {
        for (final w in bet.wagers.entries)
          if (w.key != me) w.key: hidden ? {'placed': true} : w.value.toJson(),
      },
      'myClaim': bet.claims[me],
      'otherClaims': {
        for (final c in bet.claims.entries)
          if (c.key != me) c.key: allClaimed ? c.value : 'answered',
      },
      'disputed': bet.disputed,
      'myArgument': bet.arguments[me],
      'otherArguments': {
        for (final c in bet.arguments.entries)
          if (c.key != me) c.key: allArgued || bet.verdict != null ? c.value : 'given',
      },
      'arbitrating': bet.arbitrating,
      'verdict': bet.verdict?.wire,
      'explanation': bet.explanation,
      'decidedBy': bet.decidedBy,
      'gain': gains,
      'spoilerLeft': spoilerLeft(bet.sourceKey),
    };
  }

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
      'shop': {
        // On ne voit en achat que les offres de l'autre.
        'forSale': [
          for (final o in data.offers.where((o) => o.sellerId != me && o.active))
            {...o.toJson(), 'sellerName': nameOf(o.sellerId)},
        ],
        'mine': [for (final o in data.offers.where((o) => o.sellerId == me)) o.toJson()],
        'bought': [for (final v in data.vouchers.where((v) => v.buyerId == me).toList().reversed) _voucherView(v)],
        'toHonor': [for (final v in data.vouchers.where((v) => v.sellerId == me).toList().reversed) _voucherView(v)],
        'jokers': jokersLeft(me),
        'jokerPrice': GameConfig.jokerPrice,
      },
      'pacts': [
        for (final p in data.pacts.values.where((p) => p.status != PactStatus.ended))
          {
            ...p.toJson(),
            // Pour vérifier sans réseau : épisodes que je peux regarder seul.
            'allowed': [
              for (final e in data.episodes.values.where(
                (e) => e.info.metaId == p.metaId && e.watchedTogetherAt != null,
              ))
                e.key,
              for (final e in data.pactEvents.where((e) => e.userId == me && e.metaId == p.metaId)) e.episodeKey,
            ],
          },
      ],
      'stats': stats(),
      'yearStats': stats(year: DateTime.fromMillisecondsSinceEpoch(now()).year),
      'memories': memories(),
      'seriesCards': seriesCards(),
      'moments': [for (final m in data.moments.reversed.take(100)) _momentView(m)],
      'bets': [
        for (final bet in data.bets.where((b) => b.status != BetStatus.replaced).toList().reversed.take(80))
          _betView(bet, me),
      ],
      'notices': [for (final n in data.notices.where((n) => n.toUserId == me).toList().reversed.take(50)) n.toJson()],
    };
  }
}
