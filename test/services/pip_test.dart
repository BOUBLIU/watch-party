import 'package:flutter_test/flutter_test.dart';
import 'package:watch_party/services/pip.dart';

void main() {
  const start = PipRect(1000, 600, 400, 225); // 16:9
  PipRect resize(int dx, int dy, int h, int v) =>
      pipResize(start, dx: dx, dy: dy, h: h, v: v, ratio: 16 / 9, minWidth: 220, maxWidth: 1920, maxHeight: 1040);

  test('coin haut-gauche : le coin bas-droit ne bouge pas, le format est gardé', () {
    final r = resize(-160, -10, -1, -1);
    expect(r.width, 560);
    expect(r.height, 315);
    expect(r.left + r.width, 1400);
    expect(r.top + r.height, 825);
  });

  test('bord droit : le bord gauche reste, hauteur suivant le format, centrée', () {
    final r = resize(80, 0, 1, 0);
    expect((r.left, r.width, r.height), (1000, 480, 270));
    expect(r.top + r.height / 2, closeTo(600 + 225 / 2, 1));
  });

  test('bord bas : la largeur suit la hauteur', () {
    final r = resize(0, 45, 0, 1);
    expect((r.top, r.width, r.height), (600, 480, 270));
  });

  test('ni plus petite que le minimum, ni plus grande que l\'écran', () {
    expect(resize(-1000, 0, 1, 0).width, 220);
    final big = resize(5000, 0, 1, 0);
    expect(big.height, lessThanOrEqualTo(1040));
    expect(big.width, lessThanOrEqualTo(1920));
  });

  test('déplacement', () {
    expect(start.shift(-30, 12), const PipRect(970, 612, 400, 225));
  });
}
