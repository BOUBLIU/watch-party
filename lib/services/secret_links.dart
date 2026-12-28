import 'dart:async';
import 'dart:io';
import 'dart:math';

/// Liens de lecture qui contiennent la clé TorBox (ou d'un autre service).
///
/// Torrentio met la clé dans chaque lien de lecture :
/// `https://torrentio.strem.fun/resolve/torbox/<clé>/<hash>/…`. Ces liens ne
/// doivent jamais quitter le PC de l'hôte : l'hôte suit la redirection et ne
/// partage que le lien final (celui du serveur de téléchargement), qui ne
/// contient plus la clé. Si ce n'est pas possible, l'autre appareil passe par
/// le relais du PC de l'hôte.
class LinkSecrets {
  LinkSecrets._();

  /// Préfixe d'un lien remplacé par une référence (liste des sources envoyée
  /// à l'invité·e). Seul le serveur du salon sait à quoi elle correspond.
  static const refScheme = 'choupiflix-src';

  /// Lien « passe par le relais de l'hôte » : le lien final n'a pas pu être
  /// obtenu sans clé.
  static const relayOnly = 'choupiflix-relay:';

  static final _uuid = RegExp(r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$');
  static final _long = RegExp(r'^(?=[A-Za-z0-9]*[0-9])(?=[A-Za-z0-9]*[A-Za-z])[A-Za-z0-9]{32,}$');
  static final _hash = RegExp(r'^[0-9a-fA-F]{40}$');
  static final _configKey = RegExp(
    r'(torbox|realdebrid|alldebrid|premiumize|debridlink|offcloud|easydebrid|putio|apikey|api_key|key|token)=([^|/&?#\s]+)',
    caseSensitive: false,
  );
  static const _secretParams = {'key', 'apikey', 'api_key', 'token', 'access_token', 'auth', 'password'};

  /// Ressemble à une clé : UUID (TorBox) ou longue chaîne (Real-Debrid…).
  /// Un hash de torrent (40 caractères hexadécimaux) n'est pas secret.
  static bool _keyLike(String s) => _uuid.hasMatch(s) || (_long.hasMatch(s) && !_hash.hasMatch(s));

  /// Morceaux secrets d'un lien (clés, jetons).
  static Set<String> secretsIn(String url) {
    final out = <String>{};
    final uri = Uri.tryParse(url);
    if (uri == null) return out;
    final segs = uri.pathSegments;
    for (var i = 0; i < segs.length; i++) {
      // pathSegments est déjà décodé : le redécoder plantait sur un « % » seul
      // (« 100% … .mkv »).
      final s = segs[i];
      // …/resolve/<service>/<clé>/…
      if (i >= 2 && segs[i - 2] == 'resolve' && s.isNotEmpty) out.add(s);
      if (_keyLike(s)) out.add(s);
      for (final m in _configKey.allMatches(s)) {
        out.add(m.group(2)!);
      }
    }
    uri.queryParameters.forEach((k, v) {
      if (v.isNotEmpty && (_secretParams.contains(k.toLowerCase()) || _keyLike(v))) out.add(v);
    });
    return out;
  }

  /// Le lien contient-il une clé à ne pas partager ?
  static bool hasSecret(String url, [Map<String, String>? headers]) =>
      (headers != null && headers.isNotEmpty) || secretsIn(url).isNotEmpty;

  /// [finalUrl] (après redirection) peut-il être donné à l'autre appareil ?
  /// Oui s'il ne contient plus aucun morceau secret du lien d'origine.
  static bool shareable(String finalUrl, String originalUrl, [Map<String, String>? headers]) {
    if (headers != null && headers.isNotEmpty) return false;
    final uri = Uri.tryParse(finalUrl);
    if (uri == null || !(uri.scheme == 'http' || uri.scheme == 'https')) return false;
    if (uri.pathSegments.contains('resolve')) return false;
    final decoded = _decodedOrRaw(finalUrl);
    return !secretsIn(originalUrl).any(decoded.contains);
  }

  /// [url] décodé ; tel quel s'il contient un « % » qui n'encode rien.
  static String _decodedOrRaw(String url) {
    try {
      return Uri.decodeFull(url);
    } on ArgumentError {
      return url;
    }
  }

  static final _resolvePath = RegExp(r'(/resolve/[^/\s]+/)[^/\s]+');
  static final _uuidAnywhere = RegExp(r'[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}');
  static final _param = RegExp(
    r'([?&](?:key|apikey|api_key|token|access_token|auth|password)=)[^&\s]+',
    caseSensitive: false,
  );
  static final _longAnywhere = RegExp(r'(?<![A-Za-z0-9])[A-Za-z0-9]{32,}(?![A-Za-z0-9])');

  /// Masque les clés dans un texte (journal de diagnostic).
  static String redact(String text) {
    if (text.isEmpty) return text;
    var t = text.replaceAllMapped(_resolvePath, (m) => '${m.group(1)}•••');
    t = t.replaceAllMapped(_configKey, (m) => '${m.group(1)}=•••');
    t = t.replaceAllMapped(_param, (m) => '${m.group(1)}•••');
    t = t.replaceAll(_uuidAnywhere, '•••');
    t = t.replaceAllMapped(_longAnywhere, (m) => _keyLike(m.group(0)!) ? '•••' : m.group(0)!);
    return t;
  }

  /// Suit les redirections de [url] sans télécharger la vidéo et renvoie le
  /// lien final.
  static Future<String> follow(
    String url, {
    Map<String, String>? headers,
    Duration timeout = const Duration(seconds: 30),
    int maxHops = 6,
    HttpClient? client,
  }) async {
    final http = client ?? (HttpClient()..connectionTimeout = const Duration(seconds: 15));
    try {
      return await _follow(http, url, headers, maxHops).timeout(timeout);
    } finally {
      if (client == null) http.close(force: true);
    }
  }

  static Future<String> _follow(HttpClient http, String url, Map<String, String>? headers, int maxHops) async {
    var current = Uri.parse(url);
    for (var hop = 0; hop <= maxHops; hop++) {
      final req = await http.getUrl(current);
      req.followRedirects = false;
      headers?.forEach(req.headers.set);
      // Un seul octet suffit : on ne veut que la réponse, pas la vidéo.
      req.headers.set(HttpHeaders.rangeHeader, 'bytes=0-0');
      final res = await req.close();
      final location = res.headers.value(HttpHeaders.locationHeader);
      // On n'attend jamais le contenu (ce serait télécharger le film).
      unawaited(res.listen(null).cancel());
      if (res.isRedirect && location != null) {
        current = current.resolve(location);
        continue;
      }
      if (res.statusCode >= 400) throw HttpException('HTTP ${res.statusCode}', uri: current);
      return current.toString();
    }
    throw const HttpException('trop de redirections');
  }
}

/// Liens cachés derrière une référence, gardés en mémoire sur le PC de l'hôte.
class HiddenLinks {
  HiddenLinks({this.max = 3000, Random? random}) : _random = random ?? Random.secure();

  final int max;
  final Random _random;
  final _links = <String, ({String url, Map<String, String>? headers})>{};
  final _ids = <String, String>{};

  String _id() => List.generate(16, (_) => _random.nextInt(36).toRadixString(36)).join();

  /// Référence opaque pour [url] (même référence pour le même lien).
  String hide(String url, Map<String, String>? headers) {
    final known = _ids[url];
    if (known != null) return '${LinkSecrets.refScheme}:$known';
    final id = _id();
    _links[id] = (url: url, headers: headers);
    _ids[url] = id;
    while (_links.length > max) {
      final oldest = _links.keys.first;
      _ids.remove(_links.remove(oldest)!.url);
    }
    return '${LinkSecrets.refScheme}:$id';
  }

  static bool isRef(String url) => url.startsWith('${LinkSecrets.refScheme}:');

  /// Lien d'origine d'une référence (null si inconnue : l'hôte a redémarré).
  ({String url, Map<String, String>? headers})? reveal(String ref) {
    if (!isRef(ref)) return null;
    return _links[ref.substring(LinkSecrets.refScheme.length + 1)];
  }
}
