import 'dart:async';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

/// Couleur dominante d'une image (pixels RGBA) : la teinte vive la plus
/// présente. Une affiche en noir et blanc donne sa couleur moyenne.
Color? dominantColor(Uint8List rgba) {
  const bins = 24;
  final weight = List<double>.filled(bins, 0);
  final sums = List.generate(bins, (_) => [0.0, 0.0, 0.0]);
  var avgR = 0.0, avgG = 0.0, avgB = 0.0;
  var n = 0;
  for (var i = 0; i + 3 < rgba.length; i += 4) {
    if (rgba[i + 3] < 128) continue;
    final r = rgba[i], g = rgba[i + 1], b = rgba[i + 2];
    avgR += r;
    avgG += g;
    avgB += b;
    n++;
    final hsv = HSVColor.fromColor(Color.fromARGB(255, r, g, b));
    // Gris, noirs et blancs ne disent rien de l'ambiance de l'affiche.
    if (hsv.saturation < 0.25 || hsv.value < 0.2) continue;
    final bin = (hsv.hue / 360 * bins).floor() % bins;
    final w = hsv.saturation * hsv.value;
    weight[bin] += w;
    sums[bin][0] += r * w;
    sums[bin][1] += g * w;
    sums[bin][2] += b * w;
  }
  if (n == 0) return null;
  var best = 0;
  for (var i = 1; i < bins; i++) {
    if (weight[i] > weight[best]) best = i;
  }
  // Moins de 5 % de pixels colorés : affiche quasi monochrome.
  if (weight[best] < n * 0.05 * 0.5) {
    return Color.fromARGB(255, (avgR / n).round(), (avgG / n).round(), (avgB / n).round());
  }
  final w = weight[best];
  return Color.fromARGB(
    255,
    (sums[best][0] / w).round().clamp(0, 255),
    (sums[best][1] / w).round().clamp(0, 255),
    (sums[best][2] / w).round().clamp(0, 255),
  );
}

/// Fond de page tiré de la couleur dominante : assez sombre pour que le texte
/// blanc reste lisible (contraste ≥ 7:1), assez saturé pour qu'on la reconnaisse.
Color backgroundTint(Color c) {
  final hsl = HSLColor.fromColor(c);
  return hsl.withSaturation(min(hsl.saturation, 0.65)).withLightness(0.2).toColor();
}

final _cache = <String, Future<Color?>>{};

/// Couleur dominante d'une affiche (calculée une fois par adresse, sur une
/// miniature de 40 × 60 pixels : quasi instantané).
Future<Color?> posterColor(String? url) {
  if (url == null || url.isEmpty) return Future.value();
  return _cache.putIfAbsent(url, () => _load(url).catchError((_) => null));
}

Future<Color?> _load(String url) async {
  final provider = ResizeImage(NetworkImage(url), width: 40, height: 60);
  final done = Completer<ui.Image>();
  final stream = provider.resolve(ImageConfiguration.empty);
  late final ImageStreamListener listener;
  listener = ImageStreamListener(
    (info, _) {
      if (!done.isCompleted) done.complete(info.image.clone());
      info.dispose();
      stream.removeListener(listener);
    },
    onError: (e, s) {
      if (!done.isCompleted) done.completeError(e, s);
      stream.removeListener(listener);
    },
  );
  stream.addListener(listener);
  final image = await done.future.timeout(const Duration(seconds: 15));
  try {
    final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    return data == null ? null : dominantColor(data.buffer.asUint8List());
  } finally {
    image.dispose();
  }
}
