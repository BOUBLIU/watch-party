import 'engine.dart';
import 'model.dart';

/// Traduit les demandes des apps (`{action, data}`) en appels au moteur.
/// Toute vérification (solde, mise, stock, délais…) est faite ici, côté serveur.
class GameApi {
  GameApi(this.engine);
  final GameEngine engine;

  static String _str(Map d, String k) {
    final v = d[k];
    if (v is! String || v.isEmpty) throw GameError('Paramètre manquant : $k');
    return v;
  }

  static int _int(Map d, String k) {
    final v = d[k];
    if (v is! num) throw GameError('Paramètre manquant : $k');
    return v.toInt();
  }

  /// [together] : nombre de joueurs connectés >= 2 au moment de la demande.
  Future<Object?> handle(String userId, String action, Map data, {required bool together}) async {
    final e = engine;
    switch (action) {
      case 'episodeEnd':
        final info = EpisodeInfo.fromJson((data['episode'] as Map).cast<String, dynamic>());
        e.episodeEnded(userId, info, together: together);
        return null;
      case 'rate':
        e.rate(userId, _str(data, 'key'), _int(data, 'stars'), data['comment'] as String?);
        return null;
      case 'noticesRead':
        e.markNoticesRead(userId);
        return null;
      default:
        throw GameError('Action inconnue : $action');
    }
  }
}
