import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:watch_party/game/model.dart';
import 'package:watch_party/game/pact_invites.dart';

import 'helpers.dart';

void main() {
  late FakeClock clock;
  setUp(() => clock = FakeClock());

  /// Vue telle que l'appareil la reçoit du PC de l'hôte (passée par le JSON).
  Map<String, dynamic> wire(Map<String, dynamic> view) => jsonDecode(jsonEncode(view)) as Map<String, dynamic>;

  test('la proposition de l\'autre s\'ouvre une fois, pas la mienne ni un pacte actif', () {
    final g = newGame(clock);
    final invites = PactInvites();
    g.pactPropose(a, 'tt1', 'Harry Potter', PactMode.strict);

    expect(PactInvites.pending(wire(g.view(a))), isEmpty); // c'est moi qui propose
    final p = invites.next(wire(g.view(b)))!;
    expect(p['seriesName'], 'Harry Potter');

    invites.opened(p);
    expect(invites.next(wire(g.view(b))), isNull); // fenêtre déjà ouverte
    invites.closed(p);
    expect(invites.next(wire(g.view(b))), isNull); // pas remontrée toute seule…
    expect(PactInvites.pendingFor(wire(g.view(b)), 'tt1'), isNotNull); // … mais le bandeau peut la rouvrir

    g.pactAccept(b, 'tt1');
    expect(PactInvites.pending(wire(g.view(b))), isEmpty);
    expect(PactInvites.pendingFor(wire(g.view(b)), 'tt1'), isNull);
  });

  test('fenêtre pas ouverte : retentée à la vue suivante', () {
    final g = newGame(clock);
    final invites = PactInvites();
    g.pactPropose(a, 'tt1', 'Harry Potter', PactMode.soft);
    final p = invites.next(wire(g.view(b)))!;
    invites.opened(p);
    invites.failed();
    expect(invites.next(wire(g.view(b))), isNotNull);
  });

  test('une nouvelle proposition après un refus s\'ouvre à nouveau', () {
    final g = newGame(clock);
    final invites = PactInvites();
    g.pactPropose(a, 'tt1', 'Harry Potter', PactMode.strict);
    final first = invites.next(wire(g.view(b)))!;
    invites
      ..opened(first)
      ..closed(first);
    g.pactEnd(b, 'tt1');
    clock.advance(const Duration(minutes: 1));
    g.pactPropose(a, 'tt1', 'Harry Potter', PactMode.soft);
    expect(invites.next(wire(g.view(b)))?['mode'], 'soft');
  });

  test('le bandeau de la proposition dit de quelle série il s\'agit (bouton Répondre)', () {
    final g = newGame(clock);
    final events = <(String, Map<String, dynamic>)>[];
    g.onEvent = (u, e) => events.add((u, e));
    g.pactPropose(a, 'tt1', 'Harry Potter', PactMode.strict);
    expect(events.single.$1, b);
    expect(events.single.$2['pact'], 'tt1');
    g.pactEnd(b, 'tt1');
    expect(events.last.$2.containsKey('pact'), isFalse); // les autres messages n'ont pas de bouton
  });
}
