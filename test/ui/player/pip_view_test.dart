import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:watch_party/ui/player/pip_view.dart';

/// Comme la page du lecteur : la petite fenêtre ou le lecteur complet, selon
/// [pip].
Widget host(ValueNotifier<bool> pip, {List<(int, int)>? resized, List<String>? calls}) => MaterialApp(
  home: ValueListenableBuilder<bool>(
    valueListenable: pip,
    builder: (context, on, _) => on
        ? PipFrame(
            video: const ColoredBox(color: Colors.black),
            controls: const Center(child: Text('commandes')),
            onExpand: () {
              calls?.add('agrandir');
              pip.value = false;
            },
            onDragMove: () => calls?.add('déplacer'),
            onDragResize: (h, v) => resized?.add((h, v)),
          )
        : const Scaffold(body: Text('lecteur complet')),
  ),
);

void main() {
  testWidgets('commandes seulement au survol', (tester) async {
    final pip = ValueNotifier(true);
    await tester.pumpWidget(host(pip));
    expect(find.text('commandes'), findsNothing);

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(400, 300));
    await tester.pump();
    expect(find.text('commandes'), findsOneWidget);

    await mouse.moveTo(const Offset(-50, -50));
    await tester.pump();
    expect(find.text('commandes'), findsNothing);
    await mouse.removePointer();
  });

  testWidgets('après « Agrandir », la petite fenêtre suivante repart sans les commandes', (tester) async {
    final pip = ValueNotifier(true);
    final calls = <String>[];
    await tester.pumpWidget(host(pip, calls: calls));

    // La souris est sur la petite fenêtre : les commandes s'affichent.
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(400, 300));
    await tester.pump();
    expect(find.text('commandes'), findsOneWidget);

    // « Agrandir » : la petite fenêtre disparaît sous la souris, sans que
    // Flutter signale la sortie.
    await tester.tap(find.byTooltip('Agrandir (double-clic)'), kind: PointerDeviceKind.mouse);
    await tester.pump();
    expect(calls, ['agrandir']);
    expect(find.text('lecteur complet'), findsOneWidget);

    // La souris part ailleurs (la petite fenêtre suivante s'ouvre en bas à
    // droite, loin d'elle).
    await mouse.removePointer();
    await tester.pump();

    pip.value = true;
    await tester.pump();
    expect(find.text('commandes'), findsNothing);
  });

  testWidgets('bords et coins : agrandir dans la bonne direction', (tester) async {
    final pip = ValueNotifier(true);
    final resized = <(int, int)>[];
    await tester.pumpWidget(host(pip, resized: resized));
    final size = tester.getSize(find.byType(PipFrame));

    Future<void> dragFrom(Offset at) async {
      final g = await tester.startGesture(at, kind: PointerDeviceKind.mouse);
      await g.moveBy(const Offset(20, 20));
      await g.up();
      await tester.pump();
    }

    await dragFrom(Offset(size.width - 2, size.height / 2)); // bord droit
    await dragFrom(const Offset(3, 3)); // coin haut gauche
    await dragFrom(Offset(size.width / 2, size.height - 2)); // bord bas
    expect(resized, [(1, 0), (-1, -1), (0, 1)]);
  });

  testWidgets('glisser au milieu déplace, double-clic agrandit', (tester) async {
    final pip = ValueNotifier(true);
    final calls = <String>[];
    await tester.pumpWidget(host(pip, calls: calls));
    final center = tester.getCenter(find.byType(PipFrame)) + const Offset(0, 80);

    final g = await tester.startGesture(center, kind: PointerDeviceKind.mouse);
    await g.moveBy(const Offset(30, 0));
    await g.up();
    await tester.pump(const Duration(milliseconds: 500));
    expect(calls, ['déplacer']);

    await tester.tapAt(center);
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tapAt(center);
    await tester.pumpAndSettle();
    expect(calls, ['déplacer', 'agrandir']);
  });
}
