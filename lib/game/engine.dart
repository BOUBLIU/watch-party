import 'dart:math' as math;

import 'config.dart';
import 'model.dart';
import 'swipe.dart';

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

  final GameData data;
  final int Function() now;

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

  static const _days = ['lundi', 'mardi', 'mercredi', 'jeudi', 'vendredi', 'samedi', 'dimanche'];

  /// Séances (lecture ensemble, coupée par une pause de plus de 30 min) puis
  /// soirées (séances espacées de moins de 2 h), triées dans le temps.
  List<({int start, int end})> _group(Iterable<({int start, int end})> spans, Duration gap) {
    final sorted = spans.toList()..sort((x, y) => x.start.compareTo(y.start));
    final out = <({int start, int end})>[];
    for (final s in sorted) {
      if (out.isNotEmpty && s.start - out.last.end < gap.inMilliseconds) {
        final last = out.removeLast();
        out.add((start: last.start, end: s.end > last.end ? s.end : last.end));
      } else {
        out.add(s);
      }
    }
    return out;
  }

  static double? _mean(Iterable<num> v) => v.isEmpty ? null : v.fold<double>(0, (t, x) => t + x) / v.length;
  static DateTime _day(int ms) {
    final d = DateTime.fromMillisecondsSinceEpoch(ms);
    return DateTime(d.year, d.month, d.day);
  }

  /// Toutes les stats, recalculées à partir des données enregistrées
  /// (aucun compteur tenu à part). [year] : bilan d'une année ;
  /// [metaId] : une seule série (carte de fin de série).
  Map<String, dynamic> stats({int? year, String? metaId}) {
    bool inScope(int at, String m) => _inYear(at, year) && (metaId == null || m == metaId);
    final together = data.episodes.values
        .where((e) => e.watchedTogetherAt != null && inScope(e.watchedTogetherAt!, e.info.metaId))
        .toList();
    final episodes = together.where((e) => e.info.isSeries).toList();
    final segs = data.segments.where((s) => inScope(s.start, s.metaId)).toList();
    final seconds = segs.fold(0, (t, s) => t + s.seconds);
    final finished = episodes.where((e) => e.info.isFinale).toList();
    final players = _couple;

    // ---------------------------------------------------------- Visionnage
    final sessions = _group(segs.map((s) => (start: s.start, end: s.end)), GameConfig.sessionGap);
    final evenings = _group(sessions, GameConfig.eveningGap);

    // Record de binge : le plus d'épisodes finis pendant une même soirée.
    Map<String, dynamic>? binge;
    const margin = 15 * 60 * 1000;
    for (final ev in evenings) {
      final n = episodes.where((e) => e.watchedTogetherAt! >= ev.start && e.watchedTogetherAt! <= ev.end + margin);
      if (n.isNotEmpty && (binge == null || n.length > (binge['episodes'] as int))) {
        binge = {'episodes': n.length, 'at': ev.start};
      }
    }

    // Semaines d'affilée avec au moins une séance (semaines du lundi au dimanche).
    DateTime monday(int ms) {
      final d = _day(ms);
      return DateTime(d.year, d.month, d.day - (d.weekday - 1));
    }

    final weeks = {for (final s in sessions) monday(s.start)}.toList()..sort();
    var record = 0, run = 0;
    for (var i = 0; i < weeks.length; i++) {
      final consecutive = i > 0 && weeks[i].difference(weeks[i - 1]).inHours.abs() < 24 * 7 + 2;
      run = consecutive ? run + 1 : 1;
      if (run > record) record = run;
    }
    // La série en cours compte tant que la dernière séance date de cette
    // semaine ou de la précédente.
    final thisWeek = monday(now());
    final current = weeks.isNotEmpty && thisWeek.difference(weeks.last).inDays <= 7 ? run : 0;

    // Soir préféré et heure moyenne de lancement (moyenne circulaire :
    // 23 h et 1 h donnent minuit, pas midi).
    final perDay = List.filled(7, 0);
    var sx = 0.0, sy = 0.0;
    for (final s in sessions) {
      final d = DateTime.fromMillisecondsSinceEpoch(s.start);
      perDay[d.weekday - 1]++;
      final angle = (d.hour * 60 + d.minute) / 1440 * 2 * math.pi;
      sx += math.cos(angle);
      sy += math.sin(angle);
    }
    String? favoriteDay;
    var favoriteCount = 0;
    for (var i = 0; i < 7; i++) {
      if (perDay[i] > favoriteCount) {
        favoriteCount = perDay[i];
        favoriteDay = _days[i];
      }
    }
    String? startTime;
    if (sessions.isNotEmpty) {
      var minutes = (math.atan2(sy, sx) / (2 * math.pi) * 1440).round();
      minutes = ((minutes % 1440) + 1440) % 1440;
      startTime = '${minutes ~/ 60}:${(minutes % 60).toString().padLeft(2, '0')}';
    }

    // Série la plus vite terminée : jours entre le premier et le dernier épisode.
    Map<String, dynamic>? fastest;
    for (final fin in finished) {
      final first = episodes
          .where((e) => e.info.metaId == fin.info.metaId)
          .map((e) => e.watchedTogetherAt!)
          .reduce(math.min);
      final days = _day(fin.watchedTogetherAt!).difference(_day(first)).inHours ~/ 24 + 1;
      if (fastest == null || days < (fastest['days'] as int)) {
        fastest = {'seriesName': fin.info.seriesName, 'days': days};
      }
    }

    // --------------------------------------------------------------- Notes
    // Seulement les notes révélées (les deux ont voté) : rien de secret ne fuit.
    final rated = together.where((e) => ratingsRevealed(e) && e.ratings.length >= 2).toList();
    double avgOf(EpisodeRec e) => _mean(e.ratings.values.map((r) => r.stars))!;
    int gapOf(EpisodeRec e) {
      final s = e.ratings.values.map((r) => r.stars);
      return s.reduce(math.max) - s.reduce(math.min);
    }

    final compatible = rated.where((e) => gapOf(e) <= GameConfig.compatibleGap).length;

    Map<String, dynamic>? disagreement;
    Map<String, dynamic>? best;
    for (final e in rated) {
      if (disagreement == null || gapOf(e) > (disagreement['gap'] as int)) {
        disagreement = {
          'title': e.info.title,
          'gap': gapOf(e),
          'ratings': {for (final r in e.ratings.entries) nameOf(r.key): r.value.stars},
        };
      }
      if (best == null || avgOf(e) > (best['average'] as double)) {
        best = {'title': e.info.title, 'key': e.key, 'average': avgOf(e)};
      }
    }

    // Classement des séries et série qui s'est effondrée.
    final bySeries = <String, List<EpisodeRec>>{};
    for (final e in rated.where((e) => e.info.isSeries)) {
      bySeries.putIfAbsent(e.info.metaId, () => []).add(e);
    }
    final ranking = [
      for (final list in bySeries.values)
        {'seriesName': list.first.info.seriesName, 'average': _mean(list.map(avgOf)), 'episodes': list.length},
    ]..sort((x, y) => (y['average'] as double).compareTo(x['average'] as double));
    Map<String, dynamic>? collapse;
    for (final list in bySeries.values.where((l) => l.length >= GameConfig.collapseMinEpisodes)) {
      list.sort((x, y) {
        final s = (x.info.season ?? 0).compareTo(y.info.season ?? 0);
        if (s != 0) return s;
        final ep = (x.info.episode ?? 0).compareTo(y.info.episode ?? 0);
        return ep != 0 ? ep : x.watchedTogetherAt!.compareTo(y.watchedTogetherAt!);
      });
      const w = GameConfig.collapseWindow;
      final first = _mean(list.take(w).map(avgOf))!;
      final last = _mean(list.skip(list.length - w).map(avgOf))!;
      if (first - last > 0 && (collapse == null || first - last > (collapse['drop'] as double))) {
        collapse = {'seriesName': list.first.info.seriesName, 'first': first, 'last': last, 'drop': first - last};
      }
    }

    // --------------------------------------------------------------- Paris
    final betsInScope = data.bets.where((b) => inScope(b.createdAt, b.metaId)).toList();
    final settledBets = data.bets
        .where((b) => b.settledAt != null && inScope(b.settledAt!, b.metaId) && b.verdict != Verdict.annule)
        .toList();

    Map<String, dynamic>? longshot;
    var maxOdds = 0;
    for (final b in settledBets) {
      for (final p in players) {
        if (_won(b, p) != true) continue;
        final w = b.wagers[p]!;
        final odds = oddsTenths(w.yes ? b.probability : 1 - b.probability);
        if (odds > maxOdds) {
          maxOdds = odds;
          longshot = {
            'text': b.text,
            'odds': odds / 10,
            'by': nameOf(p),
            'gain': payout(w.stake, odds),
            'seriesName': b.seriesName,
          };
        }
      }
    }

    // Série la plus imprévisible : le plus faible taux de mises gagnées.
    Map<String, dynamic>? unpredictable;
    final betsBySeries = <String, List<Bet>>{};
    for (final b in settledBets) {
      betsBySeries.putIfAbsent(b.metaId, () => []).add(b);
    }
    for (final list in betsBySeries.values.where((l) => l.length >= GameConfig.unpredictableMinBets)) {
      final results = [
        for (final b in list)
          for (final p in players) ?_won(b, p),
      ];
      if (results.isEmpty) continue;
      final rate = results.where((r) => r).length / results.length;
      if (unpredictable == null || rate < (unpredictable['winRate'] as double)) {
        unpredictable = {'seriesName': list.first.seriesName, 'winRate': rate, 'bets': list.length};
      }
    }

    // ------------------------------------------------------------ Boutique
    final vouchers = data.vouchers.where((v) => _inYear(v.createdAt, year) && metaId == null).toList();
    Map<String, dynamic>? mostBought;
    final bought = <String, int>{};
    for (final v in vouchers) {
      bought[v.title] = (bought[v.title] ?? 0) + 1;
    }
    for (final e in bought.entries) {
      if (mostBought == null || e.value > (mostBought['count'] as int)) {
        mostBought = {'title': e.key, 'count': e.value};
      }
    }

    // --------------------------------------------------------------- Pacte
    // Fidélité : épisodes des séries sous pacte vus ensemble sans joker ni
    // trahison, sur tous les épisodes de ces séries vus pendant le pacte.
    final pactKeys = <String>{}, soloKeys = <String>{};
    for (final pact in data.pacts.values.where((p) => p.activatedAt != null)) {
      if (metaId != null && pact.metaId != metaId) continue;
      final from = pact.activatedAt!, to = pact.endedAt ?? now();
      for (final e in episodes.where((e) => e.info.metaId == pact.metaId)) {
        if (e.watchedTogetherAt! >= from && e.watchedTogetherAt! <= to) pactKeys.add(e.key);
      }
      for (final ev in data.pactEvents.where((ev) => ev.metaId == pact.metaId && _inYear(ev.at, year))) {
        soloKeys.add(ev.episodeKey);
      }
    }
    final pactTotal = pactKeys.union(soloKeys).length;
    final faithful = pactKeys.difference(soloKeys).length;

    // ---------------------------------------------------------------- Swipe
    // Taux de match : sur les titres que vous avez votés tous les deux.
    final sw = data.swipe;
    final bothVoted = metaId != null
        ? 0
        : sw.votes.values
              .where((v) => players.every(v.containsKey) && _inYear(v.values.map((x) => x.at).reduce(math.max), year))
              .length;
    final swMatches = sw.matches.where((m) => _inYear(m.at, year) && (metaId == null || m.metaId == metaId)).toList();
    final watchedMatches = swMatches
        .where(
          (m) => data.episodes.values.any(
            (e) => e.info.metaId == m.metaId && e.watchedTogetherAt != null && e.watchedTogetherAt! >= m.at,
          ),
        )
        .length;

    // ---------------------------------------------------------- Par joueur
    final perPlayer = <String, Map<String, dynamic>>{};
    for (final p in players) {
      final ratings = together.map((e) => e.ratings[p]?.stars).whereType<int>().toList();
      final settled = settledBets.where((b) => _won(b, p) != null).toList();
      final wins = settled.where((b) => _won(b, p) == true).toList();
      final gains = data.ledger
          .where((e) => e.userId == p && e.reason.startsWith('Pari gagné') && _inYear(e.at, year))
          .where((e) => metaId == null || data.bets.any((b) => 'bet:${b.id}' == e.ref && b.metaId == metaId))
          .fold(0, (t, e) => t + e.amount);
      final stakes = [for (final b in betsInScope) ?b.wagers[p]?.stake];
      // Points gagnés / dépensés : chaque pari compte pour son résultat net
      // (une mise rendue n'est ni un gain ni une dépense).
      var earned = 0, spent = 0;
      final perBet = <String, int>{};
      for (final e in data.ledger.where((e) => e.userId == p && _inYear(e.at, year))) {
        if (e.reason == 'Solde de départ' || e.reason.startsWith('Fusion des profils')) continue;
        if (e.ref != null && e.ref!.startsWith('bet:')) {
          perBet[e.ref!] = (perBet[e.ref!] ?? 0) + e.amount;
        } else if (e.amount > 0) {
          earned += e.amount;
        } else {
          spent -= e.amount;
        }
      }
      for (final net in perBet.values) {
        if (net > 0) earned += net;
        if (net < 0) spent -= net;
      }
      final sold = vouchers.where((v) => v.sellerId == p).toList();
      final delays = [
        for (final v in sold)
          if (v.honoredAt != null) v.honoredAt! - v.createdAt,
      ];
      perPlayer[p] = {
        'name': nameOf(p),
        'averageRating': _mean(ratings),
        'ratings': ratings.length,
        'betsSettled': settled.length,
        'betsWon': wins.length,
        'winRate': settled.isEmpty ? null : wins.length / settled.length,
        'betGains': gains,
        'wagers': stakes.length,
        'averageStake': _mean(stakes),
        'pointsEarned': earned,
        'pointsSpent': spent,
        'purchases': vouchers.where((v) => v.buyerId == p).length,
        'vouchersHonored': sold.where((v) => v.honoredAt != null).length,
        'vouchersPending': sold.where((v) => v.status == VoucherStatus.pending).length,
        'honorDelayHours': delays.isEmpty ? null : _mean(delays)! / 3600000,
        'jokersUsed': data.pactEvents
            .where((e) => e.type == 'joker' && e.userId == p && inScope(e.at, e.metaId))
            .length,
        'swipeVotes': sw.votes.values.where((v) => v[p] != null && _inYear(v[p]!.at, year)).length,
        'swipeLoves': sw.votes.values.where((v) => v[p]?.choice == SwipeChoice.love && _inYear(v[p]!.at, year)).length,
        'betrayals': data.pactEvents
            .where((e) => e.type == 'betrayal' && e.userId == p && inScope(e.at, e.metaId))
            .length,
      };
    }

    // Meilleur parieur : meilleur taux de réussite, puis plus gros gains.
    String? bestBettor;
    for (final p in players) {
      final st = perPlayer[p]!;
      if ((st['betsSettled'] as int) == 0) continue;
      final cur = bestBettor == null ? null : perPlayer[bestBettor]!;
      if (cur == null ||
          (st['winRate'] as double) > (cur['winRate'] as double) ||
          (st['winRate'] == cur['winRate'] && (st['betGains'] as int) > (cur['betGains'] as int))) {
        bestBettor = p;
      }
    }

    return {
      'year': year,
      // Visionnage
      'hoursTogether': seconds / 3600,
      'episodesTogether': episodes.length,
      'moviesTogether': together.length - episodes.length,
      'seriesFinished': finished.length,
      'sessions': sessions.length,
      'bingeRecord': binge,
      'weekStreak': {'current': current, 'record': record},
      'favoriteDay': favoriteDay == null ? null : {'day': favoriteDay, 'sessions': favoriteCount},
      'averageStartTime': startTime,
      'fastestSeries': fastest,
      // Notes
      'ratedTogether': rated.length,
      'compatibility': rated.isEmpty
          ? null
          : {'rate': compatible / rated.length, 'agree': compatible, 'total': rated.length},
      'biggestDisagreement': disagreement,
      'bestEpisode': best,
      'seriesRanking': ranking,
      'collapse': collapse,
      // Paris
      'betsSettled': settledBets.length,
      'bestBettor': bestBettor == null ? null : nameOf(bestBettor),
      'longshot': longshot,
      'unpredictable': unpredictable,
      // Boutique
      'mostBought': mostBought,
      // Pacte
      'fidelity': pactTotal == 0 ? null : {'rate': faithful / pactTotal, 'together': faithful, 'total': pactTotal},
      // Swipe
      'swipe': {
        'bothVoted': bothVoted,
        'matches': swMatches.length,
        'matchRate': bothVoted == 0 ? null : swMatches.length / bothVoted,
        'watched': watchedMatches,
        'taste': sw.taste,
      },
      'players': perPlayer,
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
    final hidden = bet.status == BetStatus.open;
    final gains = data.ledger
        .where((e) => e.userId == me && e.ref == 'bet:${bet.id}' && e.reason.startsWith('Pari gagné'))
        .fold(0, (s, e) => s + e.amount);
    return {
      'id': bet.id,
      'text': bet.text,
      'authorId': bet.authorId,
      'authorName': bet.authorId == null ? null : nameOf(bet.authorId!),
      'byMe': bet.authorId == me,
      'probability': bet.probability,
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
      'verdict': bet.verdict?.wire,
      'explanation': bet.explanation,
      'decidedBy': bet.decidedBy,
      'gain': gains,
    };
  }

  // ------------------------------------------------------------- Vue

  Map<String, dynamic> _ratingView(EpisodeRec rec, String me, {Map<String, String>? posters}) {
    final revealed = ratingsRevealed(rec);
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
        for (final m in data.moments.where((m) => m.videoId == rec.key))
          {'author': nameOf(m.userId), 'mine': m.userId == me, 'position': m.position, 'note': ?m.note},
      ],
      'watchedTogetherAt': rec.watchedTogetherAt,
      'revealed': revealed,
      'bigDisagreement': bigDisagreement(rec),
      // Paris sur l'épisode suivant : encore possibles ? combien il m'en reste ?
      if (rec.info.nextLabel != null) 'nextLabel': rec.info.nextLabel,
      'canPropose': _betTargetProblem(rec) == null,
      'betsBlocked': ?_betTargetProblem(rec),
      'proposalsLeft': _proposalsLeft(rec, me),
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
    // Affiche d'une série : celle d'un de ses épisodes, sinon celle du pacte.
    final posters = <String, String>{
      for (final p in data.pacts.values)
        if (p.poster != null) p.metaId: p.poster!,
      for (final e in data.episodes.values)
        if (e.info.poster != null) e.info.metaId: e.info.poster!,
    };
    return {
      'me': me,
      'players': [
        for (final p in data.players.values) {'id': p.id, 'name': p.name, 'balance': balance(p.id)},
      ],
      'balance': balance(me),
      'ledger': [for (final e in myLedger) e.toJson()],
      // Tout ce que vous avez vu ensemble, du plus récent au plus ancien
      // (frise, notes, écran de fin d'épisode).
      'episodes': [for (final e in together.take(GameConfig.timelineSize)) _ratingView(e, me, posters: posters)],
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
      'swipe': swipe.view(me),
    };
  }
}
