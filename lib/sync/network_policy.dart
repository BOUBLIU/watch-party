import 'dart:io';

/// Qui peut joindre le salon sur le PC de l'hôte.
///
/// Par défaut : cet appareil et Tailscale seulement. Le réseau local (box,
/// Wi-Fi de la maison) est un réglage à activer. Tout le reste (Wi-Fi public,
/// Internet) est refusé avant même de regarder le code du salon.
abstract final class NetworkPolicy {
  /// Réponse HTTP d'un refus pour cause de réseau. Pas 403 : l'invitée lit
  /// 403 comme « le code du salon a changé ».
  static const refusedStatus = 421;

  /// Tailscale : 100.64.0.0/10 et fd7a:115c:a1e0::/48.
  static bool isTailscale(InternetAddress address) {
    final b = _bytes(address);
    if (b.length == 4) return b[0] == 100 && b[1] >= 64 && b[1] < 128;
    return b.length == 16 &&
        b[0] == 0xfd &&
        b[1] == 0x7a &&
        b[2] == 0x11 &&
        b[3] == 0x5c &&
        b[4] == 0xa1 &&
        b[5] == 0xe0;
  }

  /// Réseau local : 10/8, 172.16/12, 192.168/16, 169.254/16 (IPv4) ;
  /// fe80::/10 et fc00::/7 hors Tailscale (IPv6).
  static bool isLocalNetwork(InternetAddress address) {
    final b = _bytes(address);
    if (b.length == 4) {
      return b[0] == 10 ||
          b[0] == 172 && b[1] >= 16 && b[1] < 32 ||
          b[0] == 192 && b[1] == 168 ||
          b[0] == 169 && b[1] == 254;
    }
    if (b.length != 16 || isTailscale(address)) return false;
    return b[0] == 0xfe && (b[1] & 0xc0) == 0x80 || (b[0] & 0xfe) == 0xfc;
  }

  /// [address] peut-il joindre le salon ?
  static bool allowed(InternetAddress address, {required bool localNetwork}) =>
      _bytesAreLoopback(address) || isTailscale(address) || localNetwork && isLocalNetwork(address);

  static bool _bytesAreLoopback(InternetAddress a) {
    final b = _bytes(a);
    if (b.length == 4) return b[0] == 127;
    return a.isLoopback;
  }

  /// Octets de l'adresse ; une adresse IPv4 écrite en IPv6 (::ffff:a.b.c.d)
  /// est ramenée à ses 4 octets IPv4.
  static List<int> _bytes(InternetAddress a) {
    final raw = a.rawAddress;
    if (raw.length == 16 && raw.take(10).every((x) => x == 0) && raw[10] == 0xff && raw[11] == 0xff) {
      return raw.sublist(12);
    }
    return raw;
  }
}
