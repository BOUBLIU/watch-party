import 'package:flutter_test/flutter_test.dart';
import 'package:watch_party/game/model.dart' show SwipeChoice;
import 'package:watch_party/game/swipe.dart' show SwipeFilters;
import 'package:watch_party/services/swipe_offline.dart';

void main() {
  late Map<String, String> store;
  var user = 'u1';
  SwipeOffline make() => SwipeOffline(read: (k) => store[k], write: (k, v) => store[k] = v, user: () => user);

  Map<String, dynamic> card(String id, {String type = 'movie'}) => {
    'id': id,
    'type': type,
    'name': 'T$id',
    'reason': 'r',
  };

  setUp(() {
    store = {};
    user = 'u1';
  });

  test('paquet gardé, votes en file, envoyés puis retirés', () {
    final o = make()..saveDeck([card('tt1'), card('tt2', type: 'series'), card('tt3')]);
    o.enqueue(card('tt1'), SwipeChoice.love, 10);
    o.enqueue(card('tt2'), SwipeChoice.no, 11);
    expect(o.cards(const SwipeFilters()).map((c) => c['id']), ['tt3']);
    // Relu depuis le disque (app relancée).
    final again = make();
    expect(again.queue.map((v) => v['metaId']), ['tt1', 'tt2']);
    expect(again.queue.first['card'], {'type': 'movie', 'name': 'Ttt1'}, reason: 'sans id ni raison');
    final sending = again.queue;
    again.enqueue(card('tt3'), SwipeChoice.yes, 12);
    again.sent(sending);
    expect(again.queue.map((v) => v['metaId']), ['tt3'], reason: 'le vote arrivé pendant l\'envoi reste');
  });

  test('envoi : un vote annulé puis refait pendant l\'envoi n\'est pas perdu', () {
    final o = make()..saveDeck([card('tt1'), card('tt2')]);
    o.enqueue(card('tt1'), SwipeChoice.yes, 10);
    o.enqueue(card('tt2'), SwipeChoice.no, 11);
    final sending = o.queue;
    // Pendant l'envoi : tt1 annulé puis revoté autrement.
    o.unqueue('tt1');
    o.enqueue(card('tt1'), SwipeChoice.love, 13);
    o.sent(sending);
    expect(o.queue.map((v) => '${v['metaId']}:${v['choice']}'), ['tt1:love']);
  });

  test('filtres appliqués hors ligne', () {
    final o = make()..saveDeck([card('tt1'), card('tt2', type: 'series')]);
    expect(o.cards(const SwipeFilters(type: 'series')).map((c) => c['id']), ['tt2']);
  });

  test('annuler un vote hors ligne', () {
    final o = make()..saveDeck([card('tt1')]);
    o.enqueue(card('tt1'), SwipeChoice.yes, 1);
    expect(o.unqueue('tt1'), isTrue);
    expect(o.cards(const SwipeFilters()), hasLength(1));
    expect(o.unqueue('tt1'), isFalse);
  });

  test('mes likes : en attente d\'abord, sans doublon', () {
    final o = make()
      ..saveLikes([
        {'id': 'tt5', 'name': 'Cinq'},
        {'id': 'tt1', 'name': 'Un'},
      ]);
    o.enqueue(card('tt1'), SwipeChoice.love, 3);
    o.enqueue(card('tt2'), SwipeChoice.no, 4);
    final likes = o.likes;
    expect(likes.map((l) => l['id']), ['tt1', 'tt5']);
    expect(likes.first['pending'], isTrue);
    expect(likes.first['love'], isTrue);
  });

  test('chaque joueur a son propre paquet', () {
    final o = make()..saveDeck([card('tt1')]);
    user = 'u2';
    expect(o.hasDeck, isFalse);
    user = 'u1';
    expect(o.hasDeck, isTrue);
  });
}
