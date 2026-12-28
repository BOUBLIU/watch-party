import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:watch_party/game/engine.dart';
import 'package:watch_party/ui/common/components.dart';
import 'package:watch_party/ui/game/pact_ui.dart';

const pact = {'metaId': 'tt1', 'seriesName': 'Harry Potter', 'mode': 'strict', 'proposedBy': 'uA'};

void main() {
  final nav = GlobalKey<NavigatorState>();
  Widget app() => MaterialApp(
    navigatorKey: nav,
    home: const Scaffold(body: Text('Accueil')),
  );

  testWidgets('la fenêtre s\'ouvre même si rien d\'autre ne bouge à l\'écran', (t) async {
    await t.pumpWidget(app());
    await t.pumpAndSettle();
    // Comme une vue du jeu reçue par le réseau, hors de toute image en cours.
    afterNextFrame(() => showDialog<void>(context: nav.currentContext!, builder: (_) => const Text('Pacte')));
    await t.pump();
    await t.pump();
    expect(find.text('Pacte'), findsOneWidget);
  });

  Future<Future<PactAnswer?>> open(WidgetTester t, Future<void> Function(bool) answer) async {
    await t.pumpWidget(app());
    final result = showPactInvite(nav.currentContext!, pact: pact, from: 'Boub', answer: answer);
    await t.pumpAndSettle();
    return result;
  }

  testWidgets('un clic à côté ou Échap ne ferme pas la proposition', (t) async {
    await open(t, (_) async {});
    expect(find.text('🤝 Boub te propose un pacte « ensemble »'), findsOneWidget);
    await t.tapAt(const Offset(5, 5));
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    expect(find.text('🤝 Boub te propose un pacte « ensemble »'), findsOneWidget);
  });

  testWidgets('Accepter envoie la réponse ; Plus tard ferme sans répondre', (t) async {
    final sent = <bool>[];
    var result = await open(t, (accept) async => sent.add(accept));
    await t.tap(find.text('Accepter'));
    await t.pumpAndSettle();
    expect(sent, [true]);
    expect(await result, PactAnswer.accept);

    result = await open(t, (accept) async => sent.add(accept));
    await t.tap(find.text('Plus tard'));
    await t.pumpAndSettle();
    expect(sent, [true]);
    expect(await result, PactAnswer.later);
    expect(find.text('Accepter'), findsNothing);
  });

  testWidgets('réponse refusée par le serveur : le message s\'affiche, la fenêtre reste', (t) async {
    await open(t, (_) async => throw GameError('Aucun pacte proposé.'));
    await t.tap(find.text('Refuser'));
    await t.pumpAndSettle();
    expect(find.text('⚠ Aucun pacte proposé.'), findsOneWidget);
    expect(find.text('Accepter'), findsOneWidget);
  });
}
