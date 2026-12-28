import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../game/config.dart';
import '../game/model.dart' show SwipeChoice;
import '../game/swipe.dart' show SwipeFilters;

/// Swipe sans être connecté au PC de l'hôte : on garde sur l'appareil le
/// dernier paquet reçu et les votes faits entre-temps, envoyés d'un coup à la
/// prochaine connexion. Les matchs sont calculés à ce moment-là, sur l'hôte.
class SwipeOffline extends ChangeNotifier {
  SwipeOffline({required this.read, required this.write, required this.user});

  final String? Function(String key) read;
  final void Function(String key, String value) write;

  /// Joueur de cet appareil (chacun son paquet, y compris en mode test).
  final String Function() user;

  String? _loadedFor;
  var _deck = <Map<String, dynamic>>[];
  var _queue = <Map<String, dynamic>>[];
  var _likes = <Map<String, dynamic>>[];

  String get _key => 'swipeOffline.${user()}';

  void _ensure() {
    final u = user();
    if (_loadedFor == u) return;
    _loadedFor = u;
    _deck = [];
    _queue = [];
    _likes = [];
    try {
      final j = jsonDecode(read(_key) ?? '{}') as Map;
      List<Map<String, dynamic>> list(String k) => [
        for (final c in (j[k] as List? ?? const []))
          if (c is Map) c.cast<String, dynamic>(),
      ];
      _deck = list('deck');
      _queue = list('queue');
      _likes = list('likes');
    } catch (_) {
      // Cache abîmé : on repart d'un paquet vide, refait au prochain swipe en salon.
    }
  }

  void _save() {
    write(_key, jsonEncode({'deck': _deck, 'queue': _queue, 'likes': _likes}));
    notifyListeners();
  }

  Set<String> get _queuedIds => {for (final v in _queue) v['metaId'] as String};

  /// Votes en attente d'envoi (dans l'ordre).
  List<Map<String, dynamic>> get queue {
    _ensure();
    return List.unmodifiable(_queue);
  }

  bool get hasDeck {
    _ensure();
    return _deck.isNotEmpty;
  }

  bool isQueued(String id) {
    _ensure();
    return _queuedIds.contains(id);
  }

  /// Cartes encore à voter hors ligne, avec les filtres de l'appareil.
  List<Map<String, dynamic>> cards(SwipeFilters filters) {
    _ensure();
    final queued = _queuedIds;
    return [
      for (final c in _deck)
        if (!queued.contains(c['id']) && filters.accepts(c)) c,
    ];
  }

  /// Nouveau paquet reçu de l'hôte.
  void saveDeck(List<Map<String, dynamic>> cards) {
    _ensure();
    _deck = cards.take(GameConfig.swipeOfflineDeck).toList();
    _save();
  }

  /// Voté en ligne : la carte ne doit plus revenir hors ligne.
  void markVoted(String id) {
    _ensure();
    final before = _deck.length;
    _deck.removeWhere((c) => c['id'] == id);
    if (_deck.length != before) _save();
  }

  void enqueue(Map<String, dynamic> card, SwipeChoice choice, int at) {
    _ensure();
    final id = card['id'] as String;
    _queue
      ..removeWhere((v) => v['metaId'] == id)
      ..add({
        'metaId': id,
        'choice': choice.name,
        'at': at,
        'card': {...card}..removeWhere((k, _) => k == 'id' || k == 'reason'),
      });
    if (_queue.length > GameConfig.swipeOfflineMax) _queue.removeAt(0);
    _save();
  }

  /// Annule un vote pas encore envoyé.
  bool unqueue(String id) {
    _ensure();
    final before = _queue.length;
    _queue.removeWhere((v) => v['metaId'] == id);
    if (_queue.length == before) return false;
    _save();
    return true;
  }

  /// Ces votes ont été reçus par l'hôte.
  void sent(List<Map<String, dynamic>> votes) {
    _ensure();
    // Par identité (film + moment du vote) : un vote fait pendant l'envoi,
    // ou un vote annulé entre-temps, n'est jamais perdu ni compté deux fois.
    final done = {for (final v in votes) '${v['metaId']}@${v['at']}'};
    _queue.removeWhere((v) => done.contains('${v['metaId']}@${v['at']}'));
    final queued = _queuedIds;
    _deck.removeWhere((c) => queued.contains(c['id']));
    _save();
  }

  void saveLikes(List<Map<String, dynamic>> likes) {
    _ensure();
    _likes = likes.take(GameConfig.swipeLikesMax).toList();
    _save();
  }

  /// Mes likes : ceux pas encore envoyés d'abord (`pending`), puis la
  /// dernière liste reçue de l'hôte.
  List<Map<String, dynamic>> get likes {
    _ensure();
    final pending = [
      for (final v in _queue.reversed)
        if (SwipeChoice.parse(v['choice'])?.positive ?? false)
          {
            ...(v['card'] as Map).cast<String, dynamic>(),
            'id': v['metaId'],
            'love': v['choice'] == 'love',
            'at': v['at'],
            'pending': true,
          },
    ];
    final queued = _queuedIds;
    return [
      ...pending,
      for (final l in _likes)
        if (!queued.contains(l['id'])) l,
    ];
  }
}
