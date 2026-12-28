/// Lecture typée de la vue du jeu (`GameEngine.view`), telle que les écrans la
/// reçoivent : directement sur le PC de l'hôte, en JSON chez l'invitée.
///
/// Des « extension types » : aucune copie, juste des noms et des types sur la
/// même Map. Une clé manquante donne une valeur vide au lieu d'un plantage ;
/// `test/game/views_test.dart` vérifie que le moteur fournit bien chaque clé.
library;

import 'model.dart' show BetStatus, Verdict;

int _int(Object? v) => (v as num?)?.toInt() ?? 0;
int? _intOrNull(Object? v) => (v as num?)?.toInt();
String _str(Object? v) => v as String? ?? '';
String? _strOrNull(Object? v) => v is String && v.isNotEmpty ? v : null;
List<Map<dynamic, dynamic>> _maps(Object? v) => v is List ? v.whereType<Map<dynamic, dynamic>>().toList() : const [];

/// Toute la vue d'un joueur.
extension type const GameView(Map<dynamic, dynamic> json) {
  /// Identifiant du joueur qui regarde cette vue.
  String get me => _str(json['me']);

  /// Mon solde de points.
  int get balance => _int(json['balance']);

  List<PlayerView> get players => [for (final p in _maps(json['players'])) PlayerView(p)];

  /// L'autre joueur (le jeu se joue à deux), s'il existe déjà.
  PlayerView? get partner => players.where((p) => p.id != me).firstOrNull;

  /// Prénom du joueur [id], ou null s'il n'est pas (encore) dans la vue.
  String? nameOf(String? id) => players.where((p) => p.id == id).firstOrNull?.name;

  /// Mes mouvements de points, du plus récent au plus ancien.
  List<LedgerView> get ledger => [for (final e in _maps(json['ledger'])) LedgerView(e)];

  /// Ce que vous avez regardé ensemble, du plus récent au plus ancien.
  List<EpisodeView> get episodes => [for (final e in _maps(json['episodes'])) EpisodeView(e)];

  /// L'épisode (ou le film) [key], s'il a été vu ensemble.
  EpisodeView? episode(String key) => episodes.where((e) => e.key == key).firstOrNull;

  /// Les paris, du plus récent au plus ancien (sans les paris remplacés).
  List<BetView> get bets => [for (final b in _maps(json['bets'])) BetView(b)];

  /// Mes notifications, de la plus récente à la plus ancienne.
  List<NoticeView> get notices => [for (final n in _maps(json['notices'])) NoticeView(n)];
}

extension type const PlayerView(Map<dynamic, dynamic> json) {
  String get id => _str(json['id']);
  String get name => _str(json['name']);
  int get balance => _int(json['balance']);
}

/// Un mouvement de points (voir `LedgerEntry`).
extension type const LedgerView(Map<dynamic, dynamic> json) {
  int get amount => _int(json['amount']);
  String get reason => _str(json['reason']);
  int get at => _int(json['at']);
}

/// Une notification (voir `Notice`).
extension type const NoticeView(Map<dynamic, dynamic> json) {
  String get text => _str(json['text']);
  int get at => _int(json['at']);
  bool get read => json['read'] == true;
}

/// Un épisode ou un film vu ensemble (voir `GameEngine._ratingView`).
extension type const EpisodeView(Map<dynamic, dynamic> json) {
  String get key => _str(json['key']);
  String get title => _str(json['title']);
  String? get seriesName => _strOrNull(json['seriesName']);
  String? get metaId => _strOrNull(json['metaId']);

  /// Faux pour un film.
  bool get isSeries => json['isSeries'] != false;
  int? get season => _intOrNull(json['season']);
  int? get episode => _intOrNull(json['episode']);
  String? get poster => _strOrNull(json['poster']);
  int get watchedTogetherAt => _int(json['watchedTogetherAt']);

  /// Les deux ont noté : les notes de l'autre sont visibles.
  bool get revealed => json['revealed'] == true;
  bool get bigDisagreement => json['bigDisagreement'] == true;

  /// Moments préférés notés pendant cet épisode.
  List<MomentLine> get moments => [for (final m in _maps(json['moments'])) MomentLine(m)];

  /// Ma note, si j'ai noté.
  RatingView? get mine => json['mine'] is Map ? RatingView(json['mine'] as Map<dynamic, dynamic>) : null;

  /// Notes des autres, par joueur. Cachées (sans étoiles) tant que tout le
  /// monde n'a pas noté.
  Map<String, RatingView> get others => {
    if (json['others'] case final Map<dynamic, dynamic> o)
      for (final e in o.entries)
        if (e.value is Map) '${e.key}': RatingView(e.value as Map<dynamic, dynamic>),
  };

  /// Épisode suivant, sur lequel on parie (« S1:É3 »).
  String? get nextLabel => _strOrNull(json['nextLabel']);
  bool get canPropose => json['canPropose'] == true;

  /// Pourquoi on ne peut pas parier sur la suite, s'il y a une raison.
  String? get betsBlocked => _strOrNull(json['betsBlocked']);
  int get proposalsLeft => _int(json['proposalsLeft']);
}

/// Une note sur 5. Sans étoiles : l'autre a noté, mais c'est encore caché.
extension type const RatingView(Map<dynamic, dynamic> json) {
  int? get stars => _intOrNull(json['stars']);
  String? get comment => _strOrNull(json['comment']);
}

/// Un moment préféré, tel que la frise l'affiche.
extension type const MomentLine(Map<dynamic, dynamic> json) {
  String get author => _str(json['author']);
  bool get mine => json['mine'] == true;

  /// Position dans la vidéo, en secondes.
  double get position => (json['position'] as num?)?.toDouble() ?? 0;
  String? get note => _strOrNull(json['note']);
}

/// Un pari, vu par un joueur (voir `GameStats._betView`).
extension type const BetView(Map<dynamic, dynamic> json) {
  String get id => _str(json['id']);
  String get text => _str(json['text']);

  /// Prénom de l'auteur (null : ancien pari sans auteur).
  String? get authorName => _strOrNull(json['authorName']);
  bool get byMe => json['byMe'] == true;

  /// Probabilité choisie par l'auteur (0 à 1), si connue.
  double? get probability => (json['probability'] as num?)?.toDouble();

  /// Épisode où le pari a été écrit, et celui sur lequel il porte.
  String get sourceKey => _str(json['sourceKey']);
  String get targetKey => _str(json['targetKey']);
  String? get targetLabel => _strOrNull(json['targetLabel']);
  double get oddsYes => (json['oddsYes'] as num?)?.toDouble() ?? 1;
  double get oddsNo => (json['oddsNo'] as num?)?.toDouble() ?? 1;

  /// Inconnu (autre version de l'app) : traité comme fermé.
  BetStatus get status => BetStatus.values.where((s) => s.name == json['status']).firstOrNull ?? BetStatus.closed;

  /// L'épisode visé est fini : chacun dit si c'est arrivé.
  bool get awaitingResults => json['awaitingResults'] == true;

  /// Ma mise, si j'ai parié.
  WagerView? get mine => json['mine'] is Map ? WagerView(json['mine'] as Map<dynamic, dynamic>) : null;

  /// Mises des autres, par joueur : cachées (seulement « a parié ») tant que
  /// le pari est ouvert.
  Map<String, WagerView> get others => {
    if (json['others'] case final Map<dynamic, dynamic> o)
      for (final e in o.entries)
        if (e.value is Map) '${e.key}': WagerView(e.value as Map<dynamic, dynamic>),
  };

  /// Ma réponse « réalisé ? », si j'ai répondu.
  bool? get myClaim => json['myClaim'] as bool?;

  /// Réponses des autres : true / false, ou null « a répondu » (cachée tant
  /// que tout le monde n'a pas répondu).
  Map<String, bool?> get otherClaims => {
    if (json['otherClaims'] case final Map<dynamic, dynamic> o)
      for (final e in o.entries) '${e.key}': e.value is bool ? e.value as bool : null,
  };

  /// Réponses différentes : à discuter, ou pari annulé.
  bool get disputed => json['disputed'] == true;
  Verdict? get verdict => Verdict.parse(json['verdict']);
  String? get explanation => _strOrNull(json['explanation']);

  /// Comment le pari a été tranché (« sans mise » : personne n'avait parié).
  String? get decidedBy => _strOrNull(json['decidedBy']);

  /// Mes gains sur ce pari.
  int get gain => _int(json['gain']);
}

/// Une mise. Sans `yes` ni `stake` : l'autre a parié, mais c'est encore caché.
extension type const WagerView(Map<dynamic, dynamic> json) {
  bool? get yes => json['yes'] as bool?;
  int get stake => _int(json['stake']);
}
