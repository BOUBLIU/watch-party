import 'dart:math';

/// Code du salon : 6 caractères faciles à lire (sans 0/O ni 1/I).
String generateCode() {
  const chars = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
  final r = Random.secure();
  return List.generate(6, (_) => chars[r.nextInt(chars.length)]).join();
}
