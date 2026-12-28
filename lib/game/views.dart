/// Lecture typée de la vue du jeu (`GameEngine.view`), telle que les écrans la
/// reçoivent : directement sur le PC de l'hôte, en JSON chez l'invitée.
///
/// Des « extension types » : aucune copie, juste des noms et des types sur la
/// même Map. Une clé manquante donne une valeur vide au lieu d'un plantage ;
/// `test/game/views_test.dart` vérifie que le moteur fournit bien chaque clé.
library;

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
