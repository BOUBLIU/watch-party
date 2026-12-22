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
/// - Windows : la fenêtre de Choupiflix devient petite, toujours au premier
///   plan, en bas à droite de l'écran ; le bouton « Agrandir » la remet comme avant.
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
    } catch (_) {}
  }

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
    if (Platform.isWindows && active.value) {
      try {
        _WindowsPip.exit();
      } catch (e) {
        Diag.log('Sortie de l\'image dans l\'image : $e');
      }
      active.value = false;
    }
  }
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

/// Fenêtre Windows de Choupiflix, rapetissée et gardée au premier plan.
class _WindowsPip {
  static const _hwndTopmost = -1, _hwndNoTopmost = -2;
  static const _swpShowWindow = 0x0040, _swRestore = 9, _swMaximize = 3, _spiGetWorkArea = 0x0030;

  static ({int left, int top, int right, int bottom, bool maximized})? _saved;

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

  static bool enter(int ratioW, int ratioH) {
    final hwnd = _window();
    if (hwnd == 0) return false;
    final r = calloc<_Rect>();
    try {
      final maximized = _isZoomed(hwnd) != 0;
      if (maximized) _showWindow(hwnd, _swRestore);
      _getWindowRect(hwnd, r);
      _saved ??= (left: r.ref.left, top: r.ref.top, right: r.ref.right, bottom: r.ref.bottom, maximized: maximized);
      _workArea(_spiGetWorkArea, 0, r, 0);
      final scale = _getDpi(hwnd) / 96.0;
      final w = (480 * scale).round();
      final ratio = ratioW > 0 && ratioH > 0 ? ratioW / ratioH : 16 / 9;
      // Hauteur de la vidéo + barre de titre.
      final h = (w / ratio + 32 * scale).round();
      final margin = (16 * scale).round();
      return _setWindowPos(
            hwnd,
            _hwndTopmost,
            r.ref.right - w - margin,
            r.ref.bottom - h - margin,
            w,
            h,
            _swpShowWindow,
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
    if (s == null) {
      _setWindowPos(hwnd, _hwndNoTopmost, 0, 0, 0, 0, 0x0001 | 0x0002 | _swpShowWindow);
      return;
    }
    _setWindowPos(hwnd, _hwndNoTopmost, s.left, s.top, s.right - s.left, s.bottom - s.top, _swpShowWindow);
    if (s.maximized) _showWindow(hwnd, _swMaximize);
  }
}
