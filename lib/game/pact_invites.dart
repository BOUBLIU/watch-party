import 'views.dart';

/// Propositions de pacte faites par l'autre, à montrer chez soi dans une
/// fenêtre Accepter / Refuser / Plus tard, une fois chacune.
///
/// Lit la vue du jeu envoyée par le PC de l'hôte (aucune règle ici : c'est le
/// serveur qui valide la réponse).
class PactInvites {
  /// Propositions déjà montrées et fermées par un bouton.
  final _closed = <String>{};
  String? _showing;

  /// Une fenêtre de proposition est ouverte en ce moment.
  bool get showing => _showing != null;

  static String idOf(Map<String, dynamic> pact) => '${pact['metaId']}@${pact['createdAt']}';

  /// Propositions de l'autre qui attendent ma réponse.
  static List<Map<String, dynamic>> pending(Map<String, dynamic>? view) {
    if (view == null) return const [];
    final me = GameView(view).me;
    return [
      for (final p in (view['pacts'] as List? ?? const []))
        if (p is Map<String, dynamic> && p['status'] == 'proposed' && p['proposedBy'] != me) p,
    ];
  }

  /// La proposition sur la série [metaId], si elle attend encore ma réponse.
  static Map<String, dynamic>? pendingFor(Map<String, dynamic>? view, String metaId) {
    for (final p in pending(view)) {
      if (p['metaId'] == metaId) return p;
    }
    return null;
  }

  /// La proposition à montrer maintenant, ou null (aucune nouvelle, ou une
  /// fenêtre est déjà ouverte).
  Map<String, dynamic>? next(Map<String, dynamic>? view) {
    if (showing) return null;
    for (final p in pending(view)) {
      if (!_closed.contains(idOf(p))) return p;
    }
    return null;
  }

  void opened(Map<String, dynamic> pact) => _showing = idOf(pact);

  /// Fenêtre fermée par un de ses boutons : on ne la remontre pas toute seule
  /// (le bandeau et la fiche de la série permettent encore de répondre).
  void closed(Map<String, dynamic> pact) {
    _closed.add(idOf(pact));
    _showing = null;
  }

  /// La fenêtre n'a pas pu s'ouvrir : elle sera retentée à la prochaine vue.
  void failed() => _showing = null;
}
