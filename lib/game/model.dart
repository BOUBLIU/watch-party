/// Données du jeu (notes, points, paris, boutique, pacte, souvenirs).
///
/// Tout est enregistré sur le PC de l'hôte (le serveur du salon), qui est la
/// seule source de vérité. Aucun compteur n'est tenu à part : soldes, stats et
/// souvenirs sont recalculés à partir de ces enregistrements.
library;

int _i(Object? v, [int d = 0]) => (v as num?)?.toInt() ?? d;
double _d(Object? v, [double d = 0]) => (v as num?)?.toDouble() ?? d;
String? _s(Object? v) => v is String ? v : null;
Map<String, dynamic> _m(Object? v) => v is Map ? v.cast<String, dynamic>() : <String, dynamic>{};
List<Map<String, dynamic>> _l(Object? v) =>
    v is List ? v.whereType<Map<dynamic, dynamic>>().map((e) => e.cast<String, dynamic>()).toList() : [];

class Player {
  Player({required this.id, required this.name, required this.joinedAt, this.offersSeeded = false});
  final String id;
  String name;
  final int joinedAt;

  /// Les offres d'exemple ont déjà été proposées (à la première ouverture).
  bool offersSeeded;

  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'joinedAt': joinedAt, 'offersSeeded': offersSeeded};
  static Player fromJson(Map<String, dynamic> j) => Player(
    id: j['id'] as String,
    name: (j['name'] as String?) ?? '?',
    joinedAt: _i(j['joinedAt']),
    offersSeeded: j['offersSeeded'] == true,
  );
}

/// Mouvement de points. Le solde d'un joueur est la somme de ses mouvements.
class LedgerEntry {
  LedgerEntry({
    required this.id,
    required this.userId,
    required this.amount,
    required this.reason,
    required this.at,
    this.ref,
  });
  final String id;
  final String userId;
  final int amount;
  final String reason;
  final int at;

  /// Objet concerné (pari, bon, épisode…), pour les stats.
  final String? ref;

  Map<String, dynamic> toJson() => {
    'id': id,
    'userId': userId,
    'amount': amount,
    'reason': reason,
    'at': at,
    if (ref != null) 'ref': ref,
  };
  static LedgerEntry fromJson(Map<String, dynamic> j) => LedgerEntry(
    id: j['id'] as String,
    userId: j['userId'] as String,
    amount: _i(j['amount']),
    reason: (j['reason'] as String?) ?? '',
    at: _i(j['at']),
    ref: _s(j['ref']),
  );
}

class Rating {
  Rating({required this.stars, required this.at, this.comment});
  final int stars;
  final String? comment;
  final int at;

  Map<String, dynamic> toJson() => {'stars': stars, 'at': at, if (comment != null) 'comment': comment};
  static Rating fromJson(Map<String, dynamic> j) =>
      Rating(stars: _i(j['stars']), at: _i(j['at']), comment: _s(j['comment']));
}

/// Infos d'un épisode, envoyées par l'app quand il se termine.
class EpisodeInfo {
  EpisodeInfo({
    required this.key,
    required this.metaId,
    required this.seriesName,
    required this.title,
    this.season,
    this.episode,
    this.nextKey,
    this.nextLabel,
    this.isFinale = false,
    this.isSeries = true,
    this.poster,
  });

  /// Identifiant Stremio de la vidéo (ex. `tt0944947:1:3`).
  final String key;
  final String metaId;
  final String seriesName;
  final String title;
  final int? season;
  final int? episode;

  /// Épisode suivant (le premier de la saison suivante après une fin de saison),
  /// null après le dernier épisode de la série.
  final String? nextKey;
  final String? nextLabel;
  final bool isFinale;
  final bool isSeries;

  /// Affiche (frise, pop-up).
  final String? poster;

  EpisodeInfo withPoster(String? p) => EpisodeInfo(
    key: key,
    metaId: metaId,
    seriesName: seriesName,
    title: title,
    season: season,
    episode: episode,
    nextKey: nextKey,
    nextLabel: nextLabel,
    isFinale: isFinale,
    isSeries: isSeries,
    poster: p,
  );

  Map<String, dynamic> toJson() => {
    'key': key,
    'metaId': metaId,
    'seriesName': seriesName,
    'title': title,
    if (season != null) 'season': season,
    if (episode != null) 'episode': episode,
    if (nextKey != null) 'nextKey': nextKey,
    if (nextLabel != null) 'nextLabel': nextLabel,
    'isFinale': isFinale,
    'isSeries': isSeries,
    if (poster != null) 'poster': poster,
  };
  static EpisodeInfo fromJson(Map<String, dynamic> j) => EpisodeInfo(
    key: j['key'] as String,
    metaId: (j['metaId'] as String?) ?? (j['key'] as String).split(':').first,
    seriesName: (j['seriesName'] as String?) ?? '',
    title: (j['title'] as String?) ?? '',
    season: (j['season'] as num?)?.toInt(),
    episode: (j['episode'] as num?)?.toInt(),
    nextKey: _s(j['nextKey']),
    nextLabel: _s(j['nextLabel']),
    isFinale: j['isFinale'] == true,
    isSeries: j['isSeries'] != false,
    poster: _s(j['poster']),
  );
}

class EpisodeRec {
  EpisodeRec(this.info);
  EpisodeInfo info;

  /// Fin de l'épisode vue à deux (90 % lus avec les deux connectés).
  int? watchedTogetherAt;
  final ratings = <String, Rating>{};

  String get key => info.key;

  Map<String, dynamic> toJson() => {
    'info': info.toJson(),
    if (watchedTogetherAt != null) 'watchedTogetherAt': watchedTogetherAt,
    'ratings': ratings.map((k, v) => MapEntry(k, v.toJson())),
  };
  static EpisodeRec fromJson(Map<String, dynamic> j) {
    final e = EpisodeRec(EpisodeInfo.fromJson(_m(j['info'])))
      ..watchedTogetherAt = (j['watchedTogetherAt'] as num?)?.toInt();
    _m(j['ratings']).forEach((k, v) => e.ratings[k] = Rating.fromJson(_m(v)));
    return e;
  }
}

class Wager {
  Wager({required this.yes, required this.stake, required this.at});
  final bool yes;
  final int stake;
  final int at;
  Map<String, dynamic> toJson() => {'yes': yes, 'stake': stake, 'at': at};
  static Wager fromJson(Map<String, dynamic> j) => Wager(yes: j['yes'] == true, stake: _i(j['stake']), at: _i(j['at']));
}

/// open → closed (épisode suivant lancé) → settled. (replaced : ancien pari retiré.)
enum BetStatus { open, closed, settled, replaced }

enum Verdict {
  realise('realise'),
  pasRealise('pas_realise'),
  annule('annule');

  const Verdict(this.wire);

  /// Valeur stockée (`realise`, `pas_realise`, `annule`).
  final String wire;
  static Verdict? parse(Object? v) => Verdict.values.where((x) => x.wire == v).firstOrNull;
}

class Bet {
  Bet({
    required this.id,
    required this.metaId,
    required this.seriesName,
    required this.sourceKey,
    required this.targetKey,
    required this.text,
    required this.probability,
    required this.createdAt,
    this.targetLabel,
    this.authorId,
  });
  final String id;

  /// Joueur qui a écrit le pari.
  String? authorId;
  final String metaId;
  final String seriesName;
  final String sourceKey;
  final String targetKey;
  final String? targetLabel;
  final String text;
  final double probability;
  final int createdAt;
  BetStatus status = BetStatus.open;
  int? closedAt;

  /// L'épisode visé est terminé : on attend « Réalisé / Pas réalisé ».
  bool awaitingResults = false;
  final wagers = <String, Wager>{};
  final claims = <String, bool>{};
  Verdict? verdict;
  String? explanation;

  /// `accord` (les deux d'accord), `désaccord` (annulé) ou `sans mise`.
  String? decidedBy;
  int? settledAt;

  bool get disputed =>
      status == BetStatus.closed && claims.length >= 2 && claims.values.toSet().length > 1 && verdict == null;

  Map<String, dynamic> toJson() => {
    'id': id,
    'metaId': metaId,
    'seriesName': seriesName,
    'sourceKey': sourceKey,
    'targetKey': targetKey,
    if (targetLabel != null) 'targetLabel': targetLabel,
    'text': text,
    if (authorId != null) 'authorId': authorId,
    'probability': probability,
    'createdAt': createdAt,
    'status': status.name,
    if (closedAt != null) 'closedAt': closedAt,
    'awaitingResults': awaitingResults,
    'wagers': wagers.map((k, v) => MapEntry(k, v.toJson())),
    'claims': claims,
    if (verdict != null) 'verdict': verdict!.wire,
    if (explanation != null) 'explanation': explanation,
    if (decidedBy != null) 'decidedBy': decidedBy,
    if (settledAt != null) 'settledAt': settledAt,
  };

  static Bet fromJson(Map<String, dynamic> j) {
    final b =
        Bet(
            id: j['id'] as String,
            metaId: (j['metaId'] as String?) ?? '',
            seriesName: (j['seriesName'] as String?) ?? '',
            sourceKey: (j['sourceKey'] as String?) ?? '',
            targetKey: (j['targetKey'] as String?) ?? '',
            targetLabel: _s(j['targetLabel']),
            text: (j['text'] as String?) ?? '',
            authorId: _s(j['authorId']),
            probability: _d(j['probability'], 0.5),
            createdAt: _i(j['createdAt']),
          )
          ..status = BetStatus.values.firstWhere((s) => s.name == j['status'], orElse: () => BetStatus.open)
          ..closedAt = (j['closedAt'] as num?)?.toInt()
          ..awaitingResults = j['awaitingResults'] == true
          ..verdict = Verdict.parse(j['verdict'])
          ..explanation = _s(j['explanation'])
          ..decidedBy = _s(j['decidedBy'])
          ..settledAt = (j['settledAt'] as num?)?.toInt();
    _m(j['wagers']).forEach((k, v) => b.wagers[k] = Wager.fromJson(_m(v)));
    _m(j['claims']).forEach((k, v) => b.claims[k] = v == true);
    return b;
  }
}

class Offer {
  Offer({
    required this.id,
    required this.sellerId,
    required this.title,
    required this.description,
    required this.price,
    required this.createdAt,
    this.stock,
    this.active = true,
  });
  final String id;
  final String sellerId;
  String title;
  String description;
  int price;

  /// null = illimité.
  int? stock;
  bool active;
  final int createdAt;

  Map<String, dynamic> toJson() => {
    'id': id,
    'sellerId': sellerId,
    'title': title,
    'description': description,
    'price': price,
    'stock': stock,
    'active': active,
    'createdAt': createdAt,
  };
  static Offer fromJson(Map<String, dynamic> j) => Offer(
    id: j['id'] as String,
    sellerId: j['sellerId'] as String,
    title: (j['title'] as String?) ?? '',
    description: (j['description'] as String?) ?? '',
    price: _i(j['price']),
    stock: (j['stock'] as num?)?.toInt(),
    active: j['active'] != false,
    createdAt: _i(j['createdAt']),
  );
}

enum VoucherStatus { pending, honored, confirmed }

class Voucher {
  Voucher({
    required this.id,
    required this.offerId,
    required this.title,
    required this.buyerId,
    required this.sellerId,
    required this.price,
    required this.createdAt,
  });
  final String id;
  final String offerId;
  final String title;
  String buyerId;
  String sellerId;
  final int price;
  final int createdAt;
  VoucherStatus status = VoucherStatus.pending;
  int? honoredAt;
  int? confirmedAt;
  int? lastReminderAt;

  Map<String, dynamic> toJson() => {
    'id': id,
    'offerId': offerId,
    'title': title,
    'buyerId': buyerId,
    'sellerId': sellerId,
    'price': price,
    'createdAt': createdAt,
    'status': status.name,
    if (honoredAt != null) 'honoredAt': honoredAt,
    if (confirmedAt != null) 'confirmedAt': confirmedAt,
    if (lastReminderAt != null) 'lastReminderAt': lastReminderAt,
  };
  static Voucher fromJson(Map<String, dynamic> j) =>
      Voucher(
          id: j['id'] as String,
          offerId: (j['offerId'] as String?) ?? '',
          title: (j['title'] as String?) ?? '',
          buyerId: j['buyerId'] as String,
          sellerId: j['sellerId'] as String,
          price: _i(j['price']),
          createdAt: _i(j['createdAt']),
        )
        ..status = VoucherStatus.values.firstWhere((s) => s.name == j['status'], orElse: () => VoucherStatus.pending)
        ..honoredAt = (j['honoredAt'] as num?)?.toInt()
        ..confirmedAt = (j['confirmedAt'] as num?)?.toInt()
        ..lastReminderAt = (j['lastReminderAt'] as num?)?.toInt();
}

class Joker {
  Joker({required this.id, required this.ownerId, required this.boughtAt});
  final String id;
  String ownerId;
  final int boughtAt;
  int? usedAt;
  String? metaId;
  String? episodeKey;

  Map<String, dynamic> toJson() => {
    'id': id,
    'ownerId': ownerId,
    'boughtAt': boughtAt,
    if (usedAt != null) 'usedAt': usedAt,
    if (metaId != null) 'metaId': metaId,
    if (episodeKey != null) 'episodeKey': episodeKey,
  };
  static Joker fromJson(Map<String, dynamic> j) =>
      Joker(id: j['id'] as String, ownerId: j['ownerId'] as String, boughtAt: _i(j['boughtAt']))
        ..usedAt = (j['usedAt'] as num?)?.toInt()
        ..metaId = _s(j['metaId'])
        ..episodeKey = _s(j['episodeKey']);
}

enum PactMode { strict, soft }

enum PactStatus { proposed, active, ended }

class Pact {
  Pact({
    required this.metaId,
    required this.seriesName,
    required this.mode,
    required this.proposedBy,
    required this.createdAt,
    this.poster,
  });
  final String metaId;
  final String seriesName;

  /// Affiche de la série (montrée dans la pop-up de proposition).
  final String? poster;
  final PactMode mode;
  String proposedBy;
  final int createdAt;
  PactStatus status = PactStatus.proposed;
  String? acceptedBy;

  /// Fin demandée par l'un : il faut l'accord de l'autre pour l'arrêter.
  String? endRequestedBy;
  int? activatedAt;
  int? endedAt;

  Map<String, dynamic> toJson() => {
    'metaId': metaId,
    'seriesName': seriesName,
    if (poster != null) 'poster': poster,
    'mode': mode.name,
    'proposedBy': proposedBy,
    'createdAt': createdAt,
    'status': status.name,
    if (acceptedBy != null) 'acceptedBy': acceptedBy,
    if (endRequestedBy != null) 'endRequestedBy': endRequestedBy,
    if (activatedAt != null) 'activatedAt': activatedAt,
    if (endedAt != null) 'endedAt': endedAt,
  };
  static Pact fromJson(Map<String, dynamic> j) =>
      Pact(
          metaId: j['metaId'] as String,
          seriesName: (j['seriesName'] as String?) ?? '',
          poster: _s(j['poster']),
          mode: j['mode'] == 'soft' ? PactMode.soft : PactMode.strict,
          proposedBy: j['proposedBy'] as String,
          createdAt: _i(j['createdAt']),
        )
        ..status = PactStatus.values.firstWhere((s) => s.name == j['status'], orElse: () => PactStatus.proposed)
        ..acceptedBy = _s(j['acceptedBy'])
        ..endRequestedBy = _s(j['endRequestedBy'])
        ..activatedAt = (j['activatedAt'] as num?)?.toInt()
        ..endedAt = (j['endedAt'] as num?)?.toInt();
}

/// Joker utilisé ou trahison du pacte.
class PactEvent {
  PactEvent({
    required this.type,
    required this.userId,
    required this.metaId,
    required this.episodeKey,
    required this.at,
  });

  /// `joker` ou `betrayal`.
  final String type;
  final String userId;
  final String metaId;
  final String episodeKey;
  final int at;

  Map<String, dynamic> toJson() => {
    'type': type,
    'userId': userId,
    'metaId': metaId,
    'episodeKey': episodeKey,
    'at': at,
  };
  static PactEvent fromJson(Map<String, dynamic> j) => PactEvent(
    type: j['type'] as String,
    userId: j['userId'] as String,
    metaId: (j['metaId'] as String?) ?? '',
    episodeKey: (j['episodeKey'] as String?) ?? '',
    at: _i(j['at']),
  );
}

class Notice {
  Notice({required this.id, required this.toUserId, required this.text, required this.at});
  final String id;
  final String toUserId;
  final String text;
  final int at;
  bool read = false;

  Map<String, dynamic> toJson() => {'id': id, 'toUserId': toUserId, 'text': text, 'at': at, 'read': read};
  static Notice fromJson(Map<String, dynamic> j) => Notice(
    id: j['id'] as String,
    toUserId: j['toUserId'] as String,
    text: (j['text'] as String?) ?? '',
    at: _i(j['at']),
  )..read = j['read'] == true;
}

/// Temps de lecture en séance avec les deux connectés.
class Segment {
  Segment({required this.start, required this.end, required this.metaId, required this.videoId, required this.title});
  final int start;
  int end;
  final String metaId;
  final String videoId;
  final String title;

  int get seconds => ((end - start) / 1000).round();

  Map<String, dynamic> toJson() => {'start': start, 'end': end, 'metaId': metaId, 'videoId': videoId, 'title': title};
  static Segment fromJson(Map<String, dynamic> j) => Segment(
    start: _i(j['start']),
    end: _i(j['end']),
    metaId: (j['metaId'] as String?) ?? '',
    videoId: (j['videoId'] as String?) ?? '',
    title: (j['title'] as String?) ?? '',
  );
}

// --------------------------------------------------------------- Swipe

enum SwipeChoice {
  no,
  yes,
  love,

  /// Déjà vu : ne revient jamais pour ce joueur.
  seen;

  bool get positive => this == yes || this == love;
  static SwipeChoice? parse(Object? v) => SwipeChoice.values.where((c) => c.name == v).firstOrNull;
}

class SwipeVote {
  SwipeVote(this.choice, this.at);
  final SwipeChoice choice;
  final int at;

  Map<String, dynamic> toJson() => {'choice': choice.name, 'at': at};
  static SwipeVote? fromJson(Map<String, dynamic> j) {
    final c = SwipeChoice.parse(j['choice']);
    return c == null ? null : SwipeVote(c, _i(j['at']));
  }
}

/// Vous avez dit Oui (ou Coup de cœur) tous les deux.
class SwipeMatch {
  SwipeMatch({required this.metaId, required this.at, this.dismissed = false, Set<String>? seenBy})
    : seenBy = seenBy ?? {};
  final String metaId;
  final int at;

  /// Retiré de la rangée « Vos matchs ».
  bool dismissed;

  /// Joueurs qui ont déjà vu l'annonce du match.
  final Set<String> seenBy;

  Map<String, dynamic> toJson() => {'metaId': metaId, 'at': at, 'dismissed': dismissed, 'seenBy': seenBy.toList()};
  static SwipeMatch fromJson(Map<String, dynamic> j) => SwipeMatch(
    metaId: j['metaId'] as String,
    at: _i(j['at']),
    dismissed: j['dismissed'] == true,
    seenBy: {for (final u in (j['seenBy'] as List? ?? const [])) '$u'},
  );
}

/// Tout le mode swipe. Les votes sont gardés pour toujours : ils nourriront
/// les recommandations.
class SwipeData {
  /// Fiche de chaque titre proposé (id, type, nom, affiche, genres, durée…).
  final cards = <String, Map<String, dynamic>>{};

  /// Ordre commun des cartes, le même pour vous deux.
  final deck = <String>[];
  int deckBuiltAt = 0;

  /// metaId → joueur → vote. Jamais envoyé à l'autre joueur.
  final votes = <String, Map<String, SwipeVote>>{};
  final matches = <SwipeMatch>[];

  /// « Ma liste » de chaque joueur, envoyée par ses appareils.
  final lists = <String, List<Map<String, dynamic>>>{};

  /// Ce que vous aimez tous les deux (genres, réalisateurs, acteurs), calculé
  /// par l'algo à chaque nouveau paquet. Affiché dans les stats.
  Map<String, List<String>> taste = {};

  Map<String, dynamic> toJson() => {
    'taste': taste,
    'cards': cards,
    'deck': deck,
    'deckBuiltAt': deckBuiltAt,
    'votes': {
      for (final e in votes.entries) e.key: {for (final v in e.value.entries) v.key: v.value.toJson()},
    },
    'matches': matches.map((m) => m.toJson()).toList(),
    'lists': lists,
  };

  static SwipeData fromJson(Map<String, dynamic> j) {
    final d = SwipeData()..deckBuiltAt = _i(j['deckBuiltAt']);
    _m(j['cards']).forEach((k, v) {
      if (v is Map) d.cards[k] = v.cast<String, dynamic>();
    });
    d.deck.addAll([for (final id in (j['deck'] as List? ?? const [])) '$id']);
    _m(j['votes']).forEach((meta, byUser) {
      final m = <String, SwipeVote>{};
      _m(byUser).forEach((u, v) {
        final vote = SwipeVote.fromJson(_m(v));
        if (vote != null) m[u] = vote;
      });
      if (m.isNotEmpty) d.votes[meta] = m;
    });
    d.matches.addAll(_l(j['matches']).map(SwipeMatch.fromJson));
    _m(j['lists']).forEach((u, l) => d.lists[u] = _l(l));
    _m(j['taste']).forEach((k, v) {
      if (v is List) d.taste[k] = [for (final s in v) '$s'];
    });
    return d;
  }
}

/// « Moment préféré » marqué pendant la lecture.
class Moment {
  Moment({
    required this.id,
    required this.userId,
    required this.videoId,
    required this.metaId,
    required this.type,
    required this.title,
    required this.position,
    required this.at,
    this.note,
  });
  final String id;
  final String userId;
  final String videoId;
  final String metaId;

  /// `movie` ou `series`, pour pouvoir y retourner.
  final String type;
  final String title;

  /// Secondes.
  final double position;
  final String? note;
  final int at;

  Map<String, dynamic> toJson() => {
    'id': id,
    'userId': userId,
    'videoId': videoId,
    'metaId': metaId,
    'type': type,
    'title': title,
    'position': position,
    if (note != null) 'note': note,
    'at': at,
  };
  static Moment fromJson(Map<String, dynamic> j) => Moment(
    id: j['id'] as String,
    userId: j['userId'] as String,
    videoId: (j['videoId'] as String?) ?? '',
    metaId: (j['metaId'] as String?) ?? '',
    type: (j['type'] as String?) ?? 'series',
    title: (j['title'] as String?) ?? '',
    position: _d(j['position']),
    note: _s(j['note']),
    at: _i(j['at']),
  );
}

/// L'ensemble des données enregistrées.
class GameData {
  final players = <String, Player>{};
  final ledger = <LedgerEntry>[];
  final episodes = <String, EpisodeRec>{};
  final bets = <Bet>[];

  /// Vidéos lancées dans le salon (clé → date) : plus de pari sur un épisode
  /// déjà commencé.
  final launched = <String, int>{};
  final offers = <Offer>[];
  final vouchers = <Voucher>[];
  final jokers = <Joker>[];
  final pacts = <String, Pact>{};
  final pactEvents = <PactEvent>[];
  final notices = <Notice>[];
  final segments = <Segment>[];
  final moments = <Moment>[];
  SwipeData swipe = SwipeData();
  int seq = 0;

  Map<String, dynamic> toJson() => {
    'version': 1,
    'seq': seq,
    'players': players.values.map((p) => p.toJson()).toList(),
    'ledger': ledger.map((e) => e.toJson()).toList(),
    'episodes': episodes.values.map((e) => e.toJson()).toList(),
    'bets': bets.map((b) => b.toJson()).toList(),
    'launched': launched,
    'offers': offers.map((o) => o.toJson()).toList(),
    'vouchers': vouchers.map((v) => v.toJson()).toList(),
    'jokers': jokers.map((j) => j.toJson()).toList(),
    'pacts': pacts.values.map((p) => p.toJson()).toList(),
    'pactEvents': pactEvents.map((e) => e.toJson()).toList(),
    'notices': notices.map((n) => n.toJson()).toList(),
    'segments': segments.map((s) => s.toJson()).toList(),
    'moments': moments.map((m) => m.toJson()).toList(),
    'swipe': swipe.toJson(),
  };

  static GameData fromJson(Map<String, dynamic> j) {
    final d = GameData()..seq = _i(j['seq']);
    for (final p in _l(j['players'])) {
      final player = Player.fromJson(p);
      d.players[player.id] = player;
    }
    d.ledger.addAll(_l(j['ledger']).map(LedgerEntry.fromJson));
    for (final e in _l(j['episodes'])) {
      final rec = EpisodeRec.fromJson(e);
      d.episodes[rec.key] = rec;
    }
    d.bets.addAll(_l(j['bets']).map(Bet.fromJson));
    _m(j['launched']).forEach((k, v) => d.launched[k] = _i(v));
    d.offers.addAll(_l(j['offers']).map(Offer.fromJson));
    d.vouchers.addAll(_l(j['vouchers']).map(Voucher.fromJson));
    d.jokers.addAll(_l(j['jokers']).map(Joker.fromJson));
    for (final p in _l(j['pacts'])) {
      final pact = Pact.fromJson(p);
      d.pacts[pact.metaId] = pact;
    }
    d.pactEvents.addAll(_l(j['pactEvents']).map(PactEvent.fromJson));
    d.notices.addAll(_l(j['notices']).map(Notice.fromJson));
    d.segments.addAll(_l(j['segments']).map(Segment.fromJson));
    d.moments.addAll(_l(j['moments']).map(Moment.fromJson));
    d.swipe = SwipeData.fromJson(_m(j['swipe']));
    return d;
  }
}
