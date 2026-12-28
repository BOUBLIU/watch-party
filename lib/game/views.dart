/// Lecture typée de la vue du jeu (`GameEngine.view`), telle que les écrans la
/// reçoivent : directement sur le PC de l'hôte, en JSON chez l'invitée.
///
/// Des « extension types » : aucune copie, juste des noms et des types sur la
/// même Map. Une clé manquante donne une valeur vide au lieu d'un plantage ;
/// `test/game/views_test.dart` vérifie que le moteur fournit bien chaque clé.
library;

int _int(Object? v) => (v as num?)?.toInt() ?? 0;
String _str(Object? v) => v as String? ?? '';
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
