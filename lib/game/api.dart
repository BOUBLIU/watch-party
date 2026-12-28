import 'dart:async';

import 'config.dart';
import 'engine.dart';
import 'model.dart';
import 'swipe.dart';

/// Traduit les demandes des apps (`{action, data}`) en appels au moteur.
/// Toute vérification (solde, mise, stock, délais…) est faite ici, côté serveur.
class GameApi {
  GameApi(this.engine, {this.swipeSources});
  final GameEngine engine;

  /// Catalogue et recommandations pour le paquet de cartes (réseau de l'hôte).
  final SwipeSources? swipeSources;

  static String _str(Map<dynamic, dynamic> d, String k) {
    final v = d[k];
    if (v is! String || v.isEmpty) throw GameError('Paramètre manquant : $k');
    return v;
  }

  static int _int(Map<dynamic, dynamic> d, String k) {
    final v = d[k];
    if (v is! num) throw GameError('Paramètre manquant : $k');
    return v.toInt();
  }

  /// [together] : nombre de joueurs connectés >= 2 au moment de la demande.
  Future<Object?> handle(String userId, String action, Map<dynamic, dynamic> data, {required bool together}) async {
    final e = engine;
    switch (action) {
      case 'episodeEnd':
        final info = EpisodeInfo.fromJson((data['episode'] as Map).cast<String, dynamic>());
        e.episodeEnded(userId, info, together: together);
        return null;
      case 'rate':
        e.rate(userId, _str(data, 'key'), _int(data, 'stars'), data['comment'] as String?);
        return null;
      case 'wager':
        e.wager(userId, _str(data, 'betId'), yes: data['yes'] == true, stake: _int(data, 'stake'));
        return null;
      case 'proposeBet':
        final p = data['probability'];
        if (p is! num) throw GameError('Paramètre manquant : probability');
        e.proposeBet(userId, _str(data, 'key'), (data['text'] as String?) ?? '', p.toDouble());
        return null;
      case 'deleteBet':
        e.deleteBet(userId, _str(data, 'betId'));
        return null;
      case 'claim':
        e.claim(userId, _str(data, 'betId'), realized: data['realized'] == true);
        return null;
      case 'annulBet':
        e.annulBet(userId, _str(data, 'betId'));
        return null;
      case 'offerCreate':
        e.createOffer(
          userId,
          title: _str(data, 'title'),
          description: (data['description'] as String?) ?? '',
          price: _int(data, 'price'),
          stock: (data['stock'] as num?)?.toInt(),
          active: data['active'] != false,
        );
        return null;
      case 'offerUpdate':
        e.updateOffer(
          userId,
          _str(data, 'offerId'),
          title: _str(data, 'title'),
          description: (data['description'] as String?) ?? '',
          price: _int(data, 'price'),
          stock: (data['stock'] as num?)?.toInt(),
          active: data['active'] != false,
        );
        return null;
      case 'offerDelete':
        e.deleteOffer(userId, _str(data, 'offerId'));
        return null;
      case 'buy':
        e.buy(userId, _str(data, 'offerId'));
        return null;
      case 'remind':
        e.remind(userId, _str(data, 'voucherId'));
        return null;
      case 'honor':
        e.honor(userId, _str(data, 'voucherId'));
        return null;
      case 'confirm':
        e.confirm(userId, _str(data, 'voucherId'));
        return null;
      case 'buyJoker':
        e.buyJoker(userId);
        return null;
      case 'pactPropose':
        e.pactPropose(
          userId,
          _str(data, 'metaId'),
          _str(data, 'seriesName'),
          data['mode'] == 'soft' ? PactMode.soft : PactMode.strict,
          poster: data['poster'] as String?,
        );
        return null;
      case 'pactAccept':
        e.pactAccept(userId, _str(data, 'metaId'));
        return null;
      case 'pactEnd':
        e.pactEnd(userId, _str(data, 'metaId'));
        return null;
      case 'pactCheck':
        return e.pactCheck(userId, _str(data, 'metaId'), _str(data, 'key'));
      case 'useJoker':
        e.useJoker(userId, _str(data, 'metaId'), _str(data, 'key'), (data['label'] as String?) ?? '');
        return null;
      case 'betray':
        return e.betray(userId, _str(data, 'metaId'), _str(data, 'key'), (data['label'] as String?) ?? '');
      case 'moment':
        e.addMoment(
          userId,
          videoId: _str(data, 'videoId'),
          metaId: _str(data, 'metaId'),
          type: (data['metaType'] as String?) ?? 'series',
          title: _str(data, 'title'),
          position: (data['position'] as num?)?.toDouble() ?? 0,
          note: data['note'] as String?,
        );
        return null;
      case 'mergePlayer':
        e.mergePlayer(userId, _str(data, 'from'), _str(data, 'into'));
        return null;
      case 'swipeDeck':
        final filters = SwipeFilters.fromJson(data['filters']);
        final src = swipeSources;
        if (src != null && e.swipe.runningLow(userId, filters)) {
          // Quelqu'un attend : version rapide d'abord, le paquet complet se
          // prépare ensuite en fond.
          await e.swipe.refill(src, genre: filters.genre, quick: true);
          unawaited(e.swipe.refill(src, genre: filters.genre));
        } else if (src != null && e.swipe.needsRefill()) {
          unawaited(e.swipe.refill(src));
        }
        final limit = ((data['limit'] as num?)?.toInt() ?? GameConfig.swipeDeckSize).clamp(
          1,
          GameConfig.swipeOfflineDeck,
        );
        return {'cards': e.swipe.deckFor(userId, filters, limit: limit)};
      case 'swipeVote':
        final choice = SwipeChoice.parse(data['choice']);
        if (choice == null) throw GameError('Paramètre manquant : choice');
        return e.swipe.vote(userId, _str(data, 'metaId'), choice);
      case 'swipeVoteBatch':
        return e.swipe.voteBatch(userId, (data['votes'] as List?) ?? const []);
      case 'swipeLikes':
        return {'likes': e.swipe.likes(userId)};
      case 'swipeUndo':
        e.swipe.undo(userId, _str(data, 'metaId'));
        return null;
      case 'swipeList':
        e.swipe.setList(userId, (data['items'] as List?) ?? const []);
        return null;
      case 'swipeSeen':
        e.swipe.markSeen(userId);
        return null;
      case 'swipeDismiss':
        e.swipe.dismiss(userId, _str(data, 'metaId'));
        return null;
      case 'noticesRead':
        e.markNoticesRead(userId);
        return null;
      default:
        throw GameError('Action inconnue : $action');
    }
  }
}
