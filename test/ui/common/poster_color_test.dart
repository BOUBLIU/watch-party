import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:watch_party/ui/common/poster_color.dart';

Uint8List _image(List<(int, int, int, int)> parts) {
  final out = <int>[];
  for (final (r, g, b, count) in parts) {
    for (var i = 0; i < count; i++) {
      out.addAll([r, g, b, 255]);
    }
  }
  return Uint8List.fromList(out);
}

void main() {
  test('affiche surtout rouge sur fond noir : rouge', () {
    final c = dominantColor(_image([(0, 0, 0, 600), (200, 20, 30, 300), (20, 40, 200, 100)]))!;
    final hsv = HSVColor.fromColor(c);
    expect(hsv.hue < 15 || hsv.hue > 345, isTrue, reason: 'teinte ${hsv.hue}');
  });

  test('affiche en noir et blanc : sa couleur moyenne', () {
    final c = dominantColor(_image([(100, 100, 100, 50), (200, 200, 200, 50)]))!;
    expect((c.r * 255).round(), 150);
    expect((c.g * 255).round(), 150);
  });

  test('image vide : rien', () {
    expect(dominantColor(Uint8List(0)), isNull);
  });

  test('le fond reste sombre (texte blanc lisible) et garde la teinte', () {
    final bg = backgroundTint(const Color(0xFFFFD000));
    final hsl = HSLColor.fromColor(bg);
    expect(hsl.lightness, closeTo(0.2, 0.01));
    expect(hsl.hue, closeTo(HSLColor.fromColor(const Color(0xFFFFD000)).hue, 1));
    expect(bg.computeLuminance(), lessThan(0.1));
  });
}
