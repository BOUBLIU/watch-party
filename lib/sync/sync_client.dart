import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'protocol.dart';

/// Connexion WebSocket au serveur du salon, avec estimation du décalage
/// d'horloge (pour que tout le monde calcule la même position).
class SyncClient {
  SyncClient({required this.host, required this.port, required this.code});

  final String host;
  final int port;
  final String code;

  WebSocket? _socket;
  Timer? _pingTimer;

  /// Mesures d'horloge rapides du départ : annulées à la fermeture.
  final _startPings = <Timer>[];

  /// Fermeture demandée : plus rien n'est envoyé, même si la connexion
  /// n'a pas encore fini de se fermer.
  var _closing = false;
  final _messages = StreamController<Map<String, dynamic>>.broadcast();
  final _closed = Completer<void>();

  /// Décalage estimé : `horloge serveur ≈ horloge locale + offset`.
  int clockOffsetMs = 0;
  int _bestRtt = 1 << 30;

  Stream<Map<String, dynamic>> get messages => _messages.stream;
  Future<void> get done => _closed.future;
  bool get connected => _socket?.readyState == WebSocket.open;

  Uri get wsUri => Uri(scheme: 'ws', host: host, port: port, path: '/ws', queryParameters: {'code': code});

  Uri get relayUri => Uri(scheme: 'http', host: host, port: port, path: '/stream', queryParameters: {'code': code});

  /// Relais X-Ray du PC de l'hôte (TMDB via sa clé).
  Uri get tmdbRelay => Uri(scheme: 'http', host: host, port: port, path: '/tmdb', queryParameters: {'code': code});

  int serverNow() => DateTime.now().millisecondsSinceEpoch + clockOffsetMs;

  Future<void> connect({required String name, bool isHost = false, String? userId}) async {
    final socket = await WebSocket.connect(wsUri.toString()).timeout(const Duration(seconds: 8));
    socket.pingInterval = const Duration(seconds: 10);
    _socket = socket;
    socket.listen(
      (data) {
        if (data is! String) return;
        try {
          final msg = jsonDecode(data);
          if (msg is! Map<String, dynamic>) return;
          if (msg['type'] == 'pong') {
            _onPong(msg);
          } else {
            _messages.add(msg);
          }
        } catch (_) {
          // Message illisible (autre version de l'app) : ignoré.
        }
      },
      onDone: _finish,
      onError: (_) => _finish(),
      cancelOnError: true,
    );
    send({'type': 'hello', 'protocol': protocolVersion, 'name': name, 'host': isHost, 'userId': ?userId});
    // Quelques mesures rapides au départ, puis une toutes les 5 s.
    for (var i = 0; i < 5; i++) {
      _startPings.add(Timer(Duration(milliseconds: 150 * i), _ping));
    }
    _pingTimer = Timer.periodic(const Duration(seconds: 5), (_) => _ping());
  }

  void _ping() => send({'type': 'ping', 't0': DateTime.now().millisecondsSinceEpoch});

  void _onPong(Map<dynamic, dynamic> msg) {
    final t0 = (msg['t0'] as num?)?.toInt();
    final server = (msg['server'] as num?)?.toInt();
    if (t0 == null || server == null) return;
    final t1 = DateTime.now().millisecondsSinceEpoch;
    final rtt = t1 - t0;
    // On garde la mesure faite avec le plus petit aller-retour (la plus fiable),
    // en laissant la référence vieillir pour suivre une dérive éventuelle.
    _bestRtt += 5;
    if (rtt <= _bestRtt) {
      _bestRtt = rtt;
      clockOffsetMs = server - (t0 + rtt ~/ 2);
    }
  }

  void send(Map<String, dynamic> msg) {
    final s = _socket;
    if (s != null && !_closing && s.readyState == WebSocket.open) s.add(jsonEncode(msg));
  }

  void _finish() {
    _pingTimer?.cancel();
    for (final t in _startPings) {
      t.cancel();
    }
    if (!_closed.isCompleted) _closed.complete();
  }

  Future<void> close() async {
    _closing = true;
    _pingTimer?.cancel();
    for (final t in _startPings) {
      t.cancel();
    }
    await _socket?.close();
    _finish();
    await _messages.close();
  }
}
