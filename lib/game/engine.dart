import 'dart:math' as math;

import 'config.dart';
import 'model.dart';
import 'swipe.dart';

part 'engine_stats.dart';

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
  GameEngine({GameData? data, int Function()? clock})
    : data = data ?? GameData(),
      now = clock ?? (() => DateTime.now().millisecondsSinceEpoch);

  GameData data;
  final int Function() now;

  /// Remplace toutes les données (import d'une sauvegarde).
  void restore(GameData d) {
    data = d;
    _changed();
  }

  /// Appelé après chaque modification (sauvegarde + envoi aux apps).
  void Function() onChange = () {};

  /// Modification sans intérêt immédiat pour l'écran (temps passé ensemble) :
  /// seulement sauvegardée, plus tard.
  void Function() onQuietChange = () {};

  /// Événement ponctuel pour un joueur (ouvrir l'écran de fin d'épisode, toast…).
  void Function(String userId, Map<String, dynamic> event) onEvent = (_, _) {};

  /// Mode swipe (votes, matchs, paquet de cartes).
  late final swipe = SwipeRules(this);

  String _id(String prefix) => '$prefix${++data.seq}';

  void _changed() => onChange();

  // ------------------------------------------------------------ Joueurs

  /// Profil du joueur, créé au premier passage. Renvoie null si vous êtes
  /// déjà deux : un appareil de plus doit reprendre l'un des deux profils.
  Player? ensurePlayer(String id, String name) {
    final existing = data.players[id];
    if (existing != null) {
      if (name.isNotEmpty && existing.name != name) existing.name = name;
      _seedOffers(existing);
      _changed();
      return existing;
    }
    if (data.players.length >= GameConfig.players) return null;
    final p = Player(id: id, name: name.isEmpty ? 'Invité·e' : name, joinedAt: now());
    data.players[id] = p;
    _credit(id, GameConfig.startingBalance, 'Solde de départ');
    _seedOffers(p);
    _changed();
    return p;
  }

  /// Fusionne un profil en trop (ex. créé par une tablette) dans l'un des deux
  /// vrais profils : ses points, notes, paris, achats et moments sont repris.
  void mergePlayer(String requesterId, String fromId, String intoId) {
    _player(requesterId);
    final from = _player(fromId);
    _player(intoId);
    if (fromId == intoId) throw GameError('Choisis deux profils différents.');
    if (fromId == requesterId) throw GameError('Fusionne depuis l\'appareil du profil que tu gardes.');
    // Points : tout est repris, sauf son solde de départ.
    final moved = <LedgerEntry>[];
    data.ledger.removeWhere((e) {
      if (e.userId != fromId) return false;
      if (e.reason != 'Solde de départ') {
        moved.add(LedgerEntry(id: e.id, userId: intoId, amount: e.amount, reason: e.reason, at: e.at, ref: e.ref));
      }
      return true;
    });
    data.ledger.addAll(moved);
    data.ledger.sort((x, y) => x.at.compareTo(y.at));
    for (final rec in data.episodes.values) {
      final r = rec.ratings.remove(fromId);
      if (r != null) rec.ratings.putIfAbsent(intoId, () => r);
    }
    for (final bet in data.bets) {
      final w = bet.wagers.remove(fromId);
      if (w != null) {
        if (bet.wagers.containsKey(intoId)) {
          _credit(intoId, w.stake, 'Fusion des profils : mise rendue', ref: 'bet:${bet.id}');
        } else {
          bet.wagers[intoId] = w;
        }
      }
      final c = bet.claims.remove(fromId);
      if (c != null) bet.claims.putIfAbsent(intoId, () => c);
      if (bet.authorId == fromId) bet.authorId = intoId;
    }
    data.offers.removeWhere((o) => o.sellerId == fromId);
    for (final v in data.vouchers.toList()) {
      final buyer = v.buyerId == fromId ? intoId : v.buyerId;
      final seller = v.sellerId == fromId ? intoId : v.sellerId;
      if (buyer == seller) {
        // Achat à soi-même après fusion : annulé, points rendus s'il n'était pas confirmé.
        if (v.status != VoucherStatus.confirmed) _credit(intoId, v.price, 'Fusion des profils : achat annulé');
        data.vouchers.remove(v);
        continue;
      }
      v
        ..buyerId = buyer
        ..sellerId = seller;
    }
    for (final j in data.jokers.where((j) => j.ownerId == fromId)) {
      j.ownerId = intoId;
    }
    for (final p in data.pacts.values) {
      if (p.proposedBy == fromId) p.proposedBy = intoId;
      if (p.acceptedBy == fromId) p.acceptedBy = intoId;
      if (p.endRequestedBy == fromId) p.endRequestedBy = intoId;
      // Pacte « accepté » par le même profil : il redevient une proposition.
      if (p.acceptedBy != null && p.acceptedBy == p.proposedBy) {
        p
          ..status = PactStatus.proposed
          ..acceptedBy = null
          ..activatedAt = null;
      }
    }
    for (final e in data.pactEvents.where((e) => e.userId == fromId).toList()) {
      data.pactEvents[data.pactEvents.indexOf(e)] = PactEvent(
        type: e.type,
        userId: intoId,
        metaId: e.metaId,
        episodeKey: e.episodeKey,
        at: e.at,
      );
    }
    data.notices.removeWhere((n) => n.toUserId == fromId);
    for (final m in data.moments.where((m) => m.userId == fromId).toList()) {
      data.moments[data.moments.indexOf(m)] = Moment(
        id: m.id,
        userId: intoId,
        videoId: m.videoId,
        metaId: m.metaId,
        type: m.type,
        title: m.title,
        position: m.position,
        note: m.note,
        at: m.at,
      );
    }
    data.players.remove(from.id);
    _changed();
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

  /// L'autre joueur du couple.
  List<String> othersOf(String id) => _couple.where((k) => k != id).toList();

  Player _player(String id) => data.players[id] ?? (throw GameError('Joueur inconnu'));

  /// [pact] : la série d'une proposition de pacte, pour que l'appareil
  /// puisse ouvrir la fenêtre Accepter / Refuser depuis le bandeau.
  void notify(String to, String text, {String? pact}) {
    data.notices.add(Notice(id: _id('n'), toUserId: to, text: text, at: now()));
    if (data.notices.length > 300) data.notices.removeAt(0);
    onEvent(to, {'kind': 'notice', 'text': text, 'pact': ?pact});
  }

  void notifyOthers(String from, String text, {String? pact}) {
    for (final o in othersOf(from)) {
      notify(o, text, pact: pact);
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
    // Garde l'affiche connue si la nouvelle annonce n'en a pas.
    rec.info = info.poster == null && rec.info.poster != null ? info.withPoster(rec.info.poster) : info;
    final events = <String>{};
    if (together && rec.watchedTogetherAt == null) {
      rec.watchedTogetherAt = now();
      for (final p in _couple) {
        _credit(p, GameConfig.episodeTogetherReward, 'Épisode vu ensemble : ${info.title}', ref: 'ep:${info.key}');
      }
      events.add('rate');
    }
    _onEpisodeEndedForBets(info.key, events);
    _changed();
    if (events.isNotEmpty) {
      for (final p in together ? _couple : [userId]) {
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
    _changed();
  }

  bool _allRated(EpisodeRec rec) => _couple.every(rec.ratings.containsKey);

  /// Les notes sont révélées en même temps, quand tout le monde a voté.
  bool ratingsRevealed(EpisodeRec rec) => _allRated(rec);

  /// Écart de 3 points ou plus entre les deux notes.
  bool bigDisagreement(EpisodeRec rec) {
    if (!ratingsRevealed(rec) || rec.ratings.length < 2) return false;
    final s = rec.ratings.values.map((r) => r.stars).toList();
    return (s.reduce((a, b) => a > b ? a : b) - s.reduce((a, b) => a < b ? a : b)) >= GameConfig.bigDisagreement;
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
    data.launched.remove(key);
    data.launched[key] = now();
    while (data.launched.length > GameConfig.launchedMemory) {
      data.launched.remove(data.launched.keys.first);
    }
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

  List<String> get _couple => (data.players.values.toList()..sort((x, y) => x.joinedAt.compareTo(y.joinedAt)))
      .map((p) => p.id)
      .take(2)
      .toList();

  /// Peut-on encore écrire des paris sur l'épisode qui suit [rec] ?
  String? _betTargetProblem(EpisodeRec rec) {
    final i = rec.info;
    if (rec.watchedTogetherAt == null) return 'On parie sur les épisodes vus ensemble.';
    if (!i.isSeries || i.isFinale || i.nextKey == null) return 'Pas d\'épisode suivant sur lequel parier.';
    if (data.launched.containsKey(i.nextKey) || data.episodes.containsKey(i.nextKey)) {
      return 'L\'épisode suivant a déjà été lancé : trop tard pour parier.';
    }
    return null;
  }

  int _proposalsLeft(EpisodeRec rec, String userId) =>
      GameConfig.betsPerPersonPerEpisode -
      data.bets.where((b) => b.sourceKey == rec.key && b.authorId == userId).length;

  /// Fin d'épisode : chacun écrit ses paris sur l'épisode suivant et choisit
  /// à quel point c'est probable (ce qui fixe les cotes).
  Bet proposeBet(String userId, String sourceKey, String text, double probability) {
    _player(userId);
    final rec = data.episodes[sourceKey] ?? (throw GameError('Épisode inconnu.'));
    final problem = _betTargetProblem(rec);
    if (problem != null) throw GameError(problem);
    final t = text.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (t.length < GameConfig.betMinLength) throw GameError('Écris ce qui va se passer dans l\'épisode suivant.');
    if (t.length > GameConfig.betMaxLength) {
      throw GameError('Pari trop long (${GameConfig.betMaxLength} caractères maximum).');
    }
    if (!GameConfig.betLikelihoods.any((l) => l.$1 == probability)) {
      throw GameError('Choisis à quel point c\'est probable.');
    }
    if (_proposalsLeft(rec, userId) <= 0) {
      throw GameError('${GameConfig.betsPerPersonPerEpisode} paris maximum par épisode.');
    }
    final bet = Bet(
      id: _id('b'),
      metaId: rec.info.metaId,
      seriesName: rec.info.seriesName,
      sourceKey: rec.key,
      targetKey: rec.info.nextKey!,
      targetLabel: rec.info.nextLabel,
      text: t,
      probability: probability,
      createdAt: now(),
      authorId: userId,
    );
    data.bets.add(bet);
    notifyOthers(
      userId,
      '${nameOf(userId)} propose un pari sur ${rec.info.nextLabel ?? 'l\'épisode suivant'} : « $t »',
    );
    _changed();
    return bet;
  }

  /// L'auteur retire son pari tant qu'il est ouvert : les mises sont rendues.
  void deleteBet(String userId, String betId) {
    _player(userId);
    final bet = _bet(betId);
    if (bet.authorId != userId) throw GameError('Seul l\'auteur peut retirer ce pari.');
    if (bet.status != BetStatus.open) throw GameError('Ce pari est fermé : l\'épisode a été lancé.');
    for (final w in bet.wagers.entries) {
      _credit(w.key, w.value.stake, 'Pari retiré : mise rendue', ref: 'bet:${bet.id}');
      if (w.key != userId) notify(w.key, '${nameOf(userId)} a retiré le pari « ${bet.text} » : ta mise est rendue.');
    }
    data.bets.remove(bet);
    _changed();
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

  /// Après l'épisode visé : chacun dit « Réalisé » ou « Pas réalisé ».
  void claim(String userId, String betId, {required bool realized}) {
    _player(userId);
    final bet = _bet(betId);
    if (!bet.awaitingResults || bet.status != BetStatus.closed || bet.verdict != null) {
      throw GameError('Ce pari n\'attend pas de résultat.');
    }
    // On peut changer d'avis tant que vous n'êtes pas d'accord.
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

  /// Désaccord : l'un de vous peut annuler le pari (mises rendues).
  void annulBet(String userId, String betId) {
    _player(userId);
    final bet = _bet(betId);
    if (!bet.disputed) throw GameError('Vous n\'êtes pas en désaccord sur ce pari.');
    _settle(
      bet,
      Verdict.annule,
      by: 'désaccord',
      explanation: 'Pas d\'accord : pari annulé par ${nameOf(userId)}, mises rendues.',
    );
    notifyOthers(userId, '${nameOf(userId)} a annulé le pari « ${bet.text} » (désaccord) : mises rendues.');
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
  void pactPropose(String userId, String metaId, String seriesName, PactMode mode, {String? poster}) {
    _player(userId);
    if (_livePact(metaId) != null) throw GameError('Un pacte existe déjà pour cette série.');
    final img = poster != null && poster.startsWith('http') && poster.length <= 1000 ? poster : null;
    data.pacts[metaId] = Pact(
      metaId: metaId,
      seriesName: seriesName,
      mode: mode,
      proposedBy: userId,
      createdAt: now(),
      poster: img,
    );
    notifyOthers(
      userId,
      '${nameOf(userId)} te propose un pacte « ensemble » (${_modeLabel(mode)}) sur $seriesName 🤝',
      pact: metaId,
    );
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
      final wasProposed = p.status == PactStatus.proposed;
      p
        ..status = PactStatus.ended
        ..endedAt = now();
      notifyOthers(
        userId,
        !wasProposed
            ? 'Le pacte sur ${p.seriesName} est terminé.'
            : p.proposedBy == userId
            ? '${nameOf(userId)} a retiré sa proposition de pacte sur ${p.seriesName}.'
            : '${nameOf(userId)} a refusé le pacte sur ${p.seriesName}.',
      );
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

  // ------------------------------------------------------------- Vue

  Map<String, dynamic> _ratingView(
    EpisodeRec rec,
    String me, {
    Map<String, String>? posters,
    Map<String, List<Moment>>? moments,
    Map<String, int>? myProposals,
  }) {
    final revealed = ratingsRevealed(rec);
    final problem = _betTargetProblem(rec);
    final poster = rec.info.poster ?? posters?[rec.info.metaId];
    return {
      'key': rec.key,
      'title': rec.info.title,
      'seriesName': rec.info.seriesName,
      'metaId': rec.info.metaId,
      'isSeries': rec.info.isSeries,
      'season': ?rec.info.season,
      'episode': ?rec.info.episode,
      'poster': ?poster,
      // Moments préférés notés pendant cet épisode (frise).
      'moments': [
        for (final m
            in moments == null ? data.moments.where((m) => m.videoId == rec.key) : moments[rec.key] ?? const <Moment>[])
          {'author': nameOf(m.userId), 'mine': m.userId == me, 'position': m.position, 'note': ?m.note},
      ],
      'watchedTogetherAt': rec.watchedTogetherAt,
      'revealed': revealed,
      'bigDisagreement': bigDisagreement(rec),
      // Paris sur l'épisode suivant : encore possibles ? combien il m'en reste ?
      if (rec.info.nextLabel != null) 'nextLabel': rec.info.nextLabel,
      'canPropose': problem == null,
      'betsBlocked': ?problem,
      'proposalsLeft': myProposals == null
          ? _proposalsLeft(rec, me)
          : GameConfig.betsPerPersonPerEpisode - (myProposals[rec.key] ?? 0),
      'mine': rec.ratings[me]?.toJson(),
      // La note de l'autre reste cachée tant que tout le monde n'a pas voté.
      'others': {
        for (final e in rec.ratings.entries)
          if (e.key != me) e.key: revealed ? e.value.toJson() : {'voted': true},
      },
    };
  }

  /// Ce que voit un joueur (les secrets de l'autre sont masqués).
  Map<String, dynamic> view(String me) => _view(me, _SharedView(this));

  /// Vues de plusieurs joueurs d'un coup (une par joueur, même s'il a
  /// plusieurs appareils) : la partie commune à tous (stats, souvenirs,
  /// cartes de série) n'est calculée qu'une fois.
  Map<String, Map<String, dynamic>> views(Iterable<String> users) {
    final shared = _SharedView(this);
    return {for (final u in users.toSet()) u: _view(u, shared)};
  }

  Map<String, dynamic> _view(String me, _SharedView shared) {
    final myLedger = data.ledger.where((e) => e.userId == me).toList().reversed.take(300);
    final myProposals = <String, int>{};
    for (final b in data.bets) {
      if (b.authorId == me) myProposals[b.sourceKey] = (myProposals[b.sourceKey] ?? 0) + 1;
    }
    final betGains = _betGains(me);
    return {
      'me': me,
      'players': [
        for (final p in data.players.values) {'id': p.id, 'name': p.name, 'balance': balance(p.id)},
      ],
      'balance': balance(me),
      'ledger': [for (final e in myLedger) e.toJson()],
      // Tout ce que vous avez vu ensemble, du plus récent au plus ancien
      // (frise, notes, écran de fin d'épisode).
      'episodes': [
        for (final e in shared.timeline)
          _ratingView(e, me, posters: shared.posters, moments: shared.moments, myProposals: myProposals),
      ],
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
      'stats': shared.stats,
      'yearStats': shared.yearStats,
      'memories': shared.memories,
      'seriesCards': shared.seriesCards,
      'moments': shared.momentViews,
      'bets': [
        for (final bet in data.bets.where((b) => b.status != BetStatus.replaced).toList().reversed.take(80))
          _betView(bet, me, betGains),
      ],
      'notices': [for (final n in data.notices.where((n) => n.toUserId == me).toList().reversed.take(50)) n.toJson()],
      'swipe': swipe.view(me),
    };
  }
}

/// Partie de la vue du jeu identique pour tous les joueurs : calculée une
/// seule fois quand le salon envoie la vue à chaque appareil.
class _SharedView {
  _SharedView(GameEngine g) {
    final together = g.data.episodes.values.where((e) => e.watchedTogetherAt != null).toList()
      ..sort((a, b) => b.watchedTogetherAt!.compareTo(a.watchedTogetherAt!));
    timeline = together.take(GameConfig.timelineSize).toList();
    // Affiche d'une série : celle d'un de ses épisodes, sinon celle du pacte.
    posters = {
      for (final p in g.data.pacts.values)
        if (p.poster != null) p.metaId: p.poster!,
      for (final e in g.data.episodes.values)
        if (e.info.poster != null) e.info.metaId: e.info.poster!,
    };
    moments = _momentsByVideo(g.data.moments);
    stats = g.stats();
    yearStats = g.stats(year: DateTime.fromMillisecondsSinceEpoch(g.now()).year);
    memories = g.memories();
    seriesCards = g.seriesCards();
    momentViews = [for (final m in g.data.moments.reversed.take(100)) g._momentView(m, moments)];
  }

  late final List<EpisodeRec> timeline;
  late final Map<String, String> posters;
  late final Map<String, List<Moment>> moments;
  late final Map<String, dynamic> stats, yearStats;
  late final List<Map<String, dynamic>> memories, seriesCards, momentViews;
}
