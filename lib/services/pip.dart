import 'dart:async';
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'diag.dart';

/// Image dans l'image : la vidéo continue dans une petite fenêtre, par-dessus
/// les autres applications.
/// - Android : fenêtre du système (en quittant l'app pendant la lecture, ou
///   avec le bouton du lecteur) ;
/// - Windows : comme dans Firefox, la fenêtre de Choupiflix devient une petite
///   vidéo sans barre de titre, toujours au premier plan, en bas à droite. On la
///   déplace en la faisant glisser, on l'agrandit par les bords (le format de la
///   vidéo est gardé) ; « Agrandir » ou un double-clic la remet comme avant.
class Pip {
  Pip._();

  static const _channel = MethodChannel('choupiflix/pip');

  /// Vrai pendant l'image dans l'image (le lecteur n'affiche alors que la vidéo).
  static final active = ValueNotifier<bool>(false);

  static bool _wired = false;
  static bool? _androidSupported;

  static void _wire() {
    if (_wired || !Platform.isAndroid) return;
    _wired = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'changed') active.value = call.arguments == true;
    });
  }

  /// L'appareil sait faire l'image dans l'image.
  static Future<bool> supported() async {
    if (Platform.isWindows) return true;
    if (!Platform.isAndroid) return false;
    _wire();
    try {
      return _androidSupported ??= await _channel.invokeMethod<bool>('supported') ?? false;
    } catch (_) {
      return _androidSupported = false;
    }
  }

  /// Android : passer tout seul en image dans l'image quand on quitte l'app
  /// (bouton Accueil) pendant la lecture. [width]×[height] : format de la vidéo.
  static Future<void> setAutoEnter(bool allowed, {int width = 16, int height = 9}) async {
    if (!Platform.isAndroid) return;
    _wire();
    try {
      await _channel.invokeMethod('setAllowed', {'allowed': allowed, 'width': width, 'height': height});
    } catch (e) {
      // Appelé toutes les 30 s pendant la lecture : on ne le note qu'une fois.
      if (!_autoEnterFailed) Diag.log('Image dans l\'image automatique impossible : $e');
      _autoEnterFailed = true;
    }
  }

  static bool _autoEnterFailed = false;

  static Future<void> enter({int width = 16, int height = 9}) async {
    try {
      if (Platform.isAndroid) {
        _wire();
        await _channel.invokeMethod('setAllowed', {'allowed': true, 'width': width, 'height': height});
        await _channel.invokeMethod<bool>('enter');
      } else if (Platform.isWindows) {
        if (_WindowsPip.enter(width, height)) active.value = true;
      }
    } catch (e) {
      Diag.log('Image dans l\'image impossible : $e');
    }
  }

  /// Windows : remet la fenêtre comme avant. (Android : le système s'en charge.)
  static Future<void> exit() async {
    _drag?.cancel();
    _drag = null;
    if (Platform.isWindows && active.value) {
      try {
        _WindowsPip.exit();
      } catch (e) {
        Diag.log('Sortie de l\'image dans l\'image : $e');
      }
      active.value = false;
    }
  }

  // ----------------------------------------- Windows : déplacer et agrandir

  static Timer? _drag;

  /// Fait glisser la petite fenêtre (bouton gauche de la souris enfoncé).
  /// Suit la souris de l'écran tant que le bouton est enfoncé : rien ne se perd
  /// si la souris sort de la fenêtre.
  static void dragMove() => _follow((start, dx, dy) => start.shift(dx, dy));

  /// Agrandit ou rétrécit par un bord ou un coin : [h] −1 gauche, 1 droite,
  /// 0 aucun ; [v] −1 haut, 1 bas, 0 aucun. Le format de la vidéo est gardé.
  static void dragResize(int h, int v) => _follow(
    (start, dx, dy) => pipResize(
      start,
      dx: dx,
      dy: dy,
      h: h,
      v: v,
      ratio: _WindowsPip.ratio,
      minWidth: _WindowsPip.minWidth(),
      maxWidth: _WindowsPip.workArea().width,
      maxHeight: _WindowsPip.workArea().height,
    ),
  );

  static void _follow(PipRect Function(PipRect start, int dx, int dy) place) {
    if (!Platform.isWindows || !active.value) return;
    _drag?.cancel();
    final start = _WindowsPip.bounds();
    final c0 = _WindowsPip.cursor();
    if (start == null) return;
    var last = start;
    _drag = Timer.periodic(const Duration(milliseconds: 15), (t) {
      if (!active.value || !_WindowsPip.leftButtonDown()) {
        t.cancel();
        if (identical(_drag, t)) _drag = null;
        return;
      }
      final c = _WindowsPip.cursor();
      final next = place(start, c.x - c0.x, c.y - c0.y);
      if (next != last) {
        last = next;
        _WindowsPip.place(next);
      }
    });
  }
}

/// Position et taille d'une fenêtre, en pixels de l'écran.
@immutable
class PipRect {
  const PipRect(this.left, this.top, this.width, this.height);
  final int left, top, width, height;

  PipRect shift(int dx, int dy) => PipRect(left + dx, top + dy, width, height);

  @override
  bool operator ==(Object other) =>
      other is PipRect && other.left == left && other.top == top && other.width == width && other.height == height;

  @override
  int get hashCode => Object.hash(left, top, width, height);

  @override
  String toString() => 'PipRect($left, $top, ${width}x$height)';
}

/// Nouvelle taille de la petite fenêtre quand on tire un bord ou un coin
/// ([h], [v] : voir [Pip.dragResize]) de [dx], [dy] pixels. Le format [ratio]
/// (largeur / hauteur) est gardé, le côté opposé ne bouge pas (pour un bord
/// seul, la fenêtre reste centrée sur l'autre axe).
PipRect pipResize(
  PipRect start, {
  required int dx,
  required int dy,
  required int h,
  required int v,
  required double ratio,
  required int minWidth,
  required int maxWidth,
  required int maxHeight,
}) {
  final fromX = start.width + h * dx;
  final fromY = (start.height + v * dy) * ratio;
  double w;
  if (h == 0) {
    w = fromY;
  } else if (v == 0) {
    w = fromX.toDouble();
  } else {
    // Coin : le mouvement le plus grand l'emporte.
    w = (fromX - start.width).abs() >= (fromY - start.width).abs() ? fromX.toDouble() : fromY;
  }
  final upper = [maxWidth.toDouble(), maxHeight * ratio].reduce((a, b) => a < b ? a : b);
  w = w.clamp(minWidth.toDouble(), upper < minWidth ? minWidth.toDouble() : upper);
  final width = w.round();
  final height = (w / ratio).round();
  final right = start.left + start.width, bottom = start.top + start.height;
  final left = switch (h) {
    -1 => right - width,
    1 => start.left,
    _ => start.left + (start.width - width) ~/ 2,
  };
  final top = switch (v) {
    -1 => bottom - height,
    1 => start.top,
    _ => start.top + (start.height - height) ~/ 2,
  };
  return PipRect(left, top, width, height);
}

final class _Rect extends Struct {
  @Int32()
  external int left;
  @Int32()
  external int top;
  @Int32()
  external int right;
  @Int32()
  external int bottom;
}

final class _Point extends Struct {
  @Int32()
  external int x;
  @Int32()
  external int y;
}

/// Fenêtre Windows de Choupiflix, rapetissée, sans barre de titre et gardée au
/// premier plan. Tout ce qui est changé est noté et remis à la sortie.
class _WindowsPip {
  static const _hwndTopmost = -1, _hwndNoTopmost = -2;
  static const _swpNoSize = 0x0001, _swpNoMove = 0x0002, _swpNoActivate = 0x0010;
  static const _swpFrameChanged = 0x0020, _swpShowWindow = 0x0040;
  static const _swRestore = 9, _swMaximize = 3, _spiGetWorkArea = 0x0030, _gwlStyle = -16;
  static const _wsCaption = 0x00C00000, _wsThickFrame = 0x00040000;
  static const _dwmCornerPreference = 33, _cornerDefault = 0, _cornerRound = 2;

  static ({int left, int top, int right, int bottom, bool maximized, int style})? _saved;

  /// Format de la vidéo (largeur / hauteur).
  static double ratio = 16 / 9;

  static final _u32 = DynamicLibrary.open('user32.dll');
  static final _findWindow = _u32
      .lookupFunction<IntPtr Function(Pointer<Utf16>, Pointer<Utf16>), int Function(Pointer<Utf16>, Pointer<Utf16>)>(
        'FindWindowW',
      );
  static final _getWindowRect = _u32
      .lookupFunction<Int32 Function(IntPtr, Pointer<_Rect>), int Function(int, Pointer<_Rect>)>('GetWindowRect');
  static final _setWindowPos = _u32
      .lookupFunction<
        Int32 Function(IntPtr, IntPtr, Int32, Int32, Int32, Int32, Uint32),
        int Function(int, int, int, int, int, int, int)
      >('SetWindowPos');
  static final _showWindow = _u32.lookupFunction<Int32 Function(IntPtr, Int32), int Function(int, int)>('ShowWindow');
  static final _isZoomed = _u32.lookupFunction<Int32 Function(IntPtr), int Function(int)>('IsZoomed');
  static final _getDpi = _u32.lookupFunction<Uint32 Function(IntPtr), int Function(int)>('GetDpiForWindow');
  static final _workArea = _u32
      .lookupFunction<
        Int32 Function(Uint32, Uint32, Pointer<_Rect>, Uint32),
        int Function(int, int, Pointer<_Rect>, int)
      >('SystemParametersInfoW');
  static final _getStyle = _u32.lookupFunction<IntPtr Function(IntPtr, Int32), int Function(int, int)>(
    'GetWindowLongPtrW',
  );
  static final _setStyle = _u32.lookupFunction<IntPtr Function(IntPtr, Int32, IntPtr), int Function(int, int, int)>(
    'SetWindowLongPtrW',
  );
  static final _getCursorPos = _u32.lookupFunction<Int32 Function(Pointer<_Point>), int Function(Pointer<_Point>)>(
    'GetCursorPos',
  );
  static final _keyState = _u32.lookupFunction<Int16 Function(Int32), int Function(int)>('GetAsyncKeyState');
  static final _getSystemMetrics = _u32.lookupFunction<Int32 Function(Int32), int Function(int)>('GetSystemMetrics');

  static int _window() {
    final cls = 'FLUTTER_RUNNER_WIN32_WINDOW'.toNativeUtf16();
    final title = 'Choupiflix'.toNativeUtf16();
    try {
      return _findWindow(cls, title);
    } finally {
      calloc.free(cls);
      calloc.free(title);
    }
  }

  /// Coins arrondis sous Windows 11 (sans effet sous Windows 10).
  static void _corners(int hwnd, int preference) {
    try {
      final dwm = DynamicLibrary.open('dwmapi.dll');
      final set = dwm
          .lookupFunction<
            Int32 Function(IntPtr, Uint32, Pointer<Int32>, Uint32),
            int Function(int, int, Pointer<Int32>, int)
          >('DwmSetWindowAttribute');
      final v = calloc<Int32>()..value = preference;
      try {
        set(hwnd, _dwmCornerPreference, v, 4);
      } finally {
        calloc.free(v);
      }
    } catch (e) {
      // Seulement l'arrondi des coins : la petite fenêtre marche sans.
      Diag.log('Coins arrondis de la petite fenêtre impossibles : $e');
    }
  }

  static double _scale(int hwnd) {
    final dpi = _getDpi(hwnd);
    return dpi > 0 ? dpi / 96.0 : 1;
  }

  static int minWidth() {
    final hwnd = _window();
    return (220 * (hwnd == 0 ? 1 : _scale(hwnd))).round();
  }

  /// Zone utilisable de l'écran principal (sans la barre des tâches).
  static ({int left, int top, int width, int height}) workArea() {
    final r = calloc<_Rect>();
    try {
      if (_workArea(_spiGetWorkArea, 0, r, 0) == 0) {
        return (left: 0, top: 0, width: _getSystemMetrics(0), height: _getSystemMetrics(1));
      }
      return (left: r.ref.left, top: r.ref.top, width: r.ref.right - r.ref.left, height: r.ref.bottom - r.ref.top);
    } finally {
      calloc.free(r);
    }
  }

  static PipRect? bounds() {
    final hwnd = _window();
    if (hwnd == 0) return null;
    final r = calloc<_Rect>();
    try {
      if (_getWindowRect(hwnd, r) == 0) return null;
      return PipRect(r.ref.left, r.ref.top, r.ref.right - r.ref.left, r.ref.bottom - r.ref.top);
    } finally {
      calloc.free(r);
    }
  }

  static ({int x, int y}) cursor() {
    final p = calloc<_Point>();
    try {
      _getCursorPos(p);
      return (x: p.ref.x, y: p.ref.y);
    } finally {
      calloc.free(p);
    }
  }

  /// Bouton gauche (physique) de la souris enfoncé.
  static bool leftButtonDown() => _keyState(0x01) & 0x8000 != 0;

  static void place(PipRect r) {
    final hwnd = _window();
    if (hwnd == 0) return;
    _setWindowPos(hwnd, _hwndTopmost, r.left, r.top, r.width, r.height, _swpNoActivate | _swpShowWindow);
  }

  static bool enter(int ratioW, int ratioH) {
    final hwnd = _window();
    if (hwnd == 0) return false;
    final r = calloc<_Rect>();
    try {
      final maximized = _isZoomed(hwnd) != 0;
      if (maximized) _showWindow(hwnd, _swRestore);
      _getWindowRect(hwnd, r);
      final style = _getStyle(hwnd, _gwlStyle);
      _saved ??= (
        left: r.ref.left,
        top: r.ref.top,
        right: r.ref.right,
        bottom: r.ref.bottom,
        maximized: maximized,
        style: style,
      );
      ratio = ratioW > 0 && ratioH > 0 ? (ratioW / ratioH).clamp(0.5, 2.6) : 16 / 9;
      // Sans barre de titre ni bord : la fenêtre n'est plus que la vidéo.
      _setStyle(hwnd, _gwlStyle, style & ~(_wsCaption | _wsThickFrame));
      _corners(hwnd, _cornerRound);
      final area = workArea();
      final scale = _scale(hwnd);
      final w = (400 * scale).round().clamp(minWidth(), area.width);
      final h = (w / ratio).round();
      final margin = (16 * scale).round();
      return _setWindowPos(
            hwnd,
            _hwndTopmost,
            area.left + area.width - w - margin,
            area.top + area.height - h - margin,
            w,
            h,
            _swpFrameChanged | _swpShowWindow,
          ) !=
          0;
    } finally {
      calloc.free(r);
    }
  }

  static void exit() {
    final hwnd = _window();
    final s = _saved;
    _saved = null;
    if (hwnd == 0) return;
    _corners(hwnd, _cornerDefault);
    if (s == null) {
      _setWindowPos(hwnd, _hwndNoTopmost, 0, 0, 0, 0, _swpNoSize | _swpNoMove | _swpShowWindow);
      return;
    }
    _setStyle(hwnd, _gwlStyle, s.style);
    _setWindowPos(
      hwnd,
      _hwndNoTopmost,
      s.left,
      s.top,
      s.right - s.left,
      s.bottom - s.top,
      _swpFrameChanged | _swpShowWindow,
    );
    if (s.maximized) _showWindow(hwnd, _swMaximize);
  }
}
