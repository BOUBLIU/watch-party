import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:watch_party/ui/player/player_controls.dart';

Widget wrap(Widget child) => MaterialApp(
  home: Scaffold(body: Center(child: child)),
);

void main() {
  testWidgets('carte « Épisode suivant » : compte, titre, Maintenant et Annuler', (tester) async {
    var now = 0, cancel = 0;
    await tester.pumpWidget(
      wrap(
        NextEpisodeCard(
          secondsLeft: 7,
          progress: 0.3,
          label: 'S1:É2 · Retour',
          onNow: () => now++,
          onCancel: () => cancel++,
        ),
      ),
    );
    expect(find.text('Épisode suivant dans 7 s'), findsOneWidget);
    expect(find.text('S1:É2 · Retour'), findsOneWidget);
    await tester.tap(find.text('Maintenant'));
    await tester.tap(find.text('Annuler'));
    expect((now, cancel), (1, 1));
  });

  testWidgets('carte pendant le lancement : boutons désactivés', (tester) async {
    var taps = 0;
    await tester.pumpWidget(
      wrap(NextEpisodeCard(secondsLeft: 0, progress: 1, launching: true, onNow: () => taps++, onCancel: () => taps++)),
    );
    expect(find.text('Lancement…'), findsOneWidget);
    await tester.tap(find.text('Maintenant'));
    await tester.tap(find.text('Annuler'));
    expect(taps, 0);
  });

  testWidgets('décalage : pas de 0,1 et 0,5 s, et retour à 0 en touchant la valeur', (tester) async {
    var value = 0.3;
    late StateSetter set;
    await tester.pumpWidget(
      wrap(
        StatefulBuilder(
          builder: (context, setState) {
            set = setState;
            return SizedBox(
              width: 700,
              child: DelayStepper(
                icon: Icons.subtitles,
                title: 'Décalage des sous-titres',
                help: '',
                value: value,
                onChanged: (v) => set(() => value = double.parse(v.toStringAsFixed(2))),
              ),
            );
          },
        ),
      ),
    );
    expect(find.text('+0,30 s'), findsOneWidget);
    await tester.tap(find.byTooltip('+0,5 s'));
    await tester.pump();
    expect(value, 0.8);
    await tester.tap(find.byTooltip('−0,1 s'));
    await tester.pump();
    expect(find.text('+0,70 s'), findsOneWidget);
    await tester.tap(find.text('+0,70 s'));
    await tester.pump();
    expect(value, 0);
    expect(find.text('0 s'), findsOneWidget);
    expect(DelayStepper.format(-1.25), '−1,25 s');
  });

  testWidgets('carte en attente (pause, ou quelqu\'un note) : pas de compte affiché', (tester) async {
    await tester.pumpWidget(
      wrap(NextEpisodeCard(secondsLeft: 6, progress: 0.4, paused: true, onNow: () {}, onCancel: () {})),
    );
    expect(find.text('Épisode suivant · en attente'), findsOneWidget);
    expect(find.text('Maintenant'), findsOneWidget);
  });
}
