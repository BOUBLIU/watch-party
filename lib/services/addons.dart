import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../models.dart';
import 'diag.dart';
import 'secret_links.dart';

/// Addon Stremio installé : une URL de manifeste et ce qu'il sait faire.
class Addon {
  Addon({required this.baseUrl, required this.name, required this.resources, required this.types});

  /// URL de base, sans `/manifest.json` (ex. `https://stremio.torbox.app/<clé>`).
  final String baseUrl;
  final String name;
  final Set<String> resources;
  final Set<String> types;

  bool supports(String resource, String type) =>
      resources.contains(resource) && (types.isEmpty || types.contains(type));
}

/// Client minimal du protocole des addons Stremio.
/// Doc : https://github.com/Stremio/stremio-addon-sdk/blob/master/docs/protocol.md
class AddonService {
  AddonService({http.Client? client, DateTime Function()? now})
    : _http = client ?? http.Client(),
      _now = now ?? DateTime.now;

  /// Catalogue Stremio officiel (modifiable à la compilation, pour les tests).
  static const cinemeta = String.fromEnvironment('CINEMETA', defaultValue: 'https://v3-cinemeta.strem.io');
  final http.Client _http;
  final DateTime Function() _now;

  /// Manifestes déjà lus (ou en cours de lecture) : une seule requête par addon.
  final _manifests = <String, Future<Addon>>{};

  /// Cache mémoire des catalogues et fiches (30 min) : changer d'onglet ou
  /// revenir sur une fiche est instantané et ne refait pas de requête. Une
  /// requête en cours est partagée ; un échec n'est pas gardé.
  final _cache = <String, (DateTime, Future<Object?>)>{};
  static const _cacheTtl = Duration(minutes: 30);

  Future<Object?> _getCached(String url) {
    final hit = _cache[url];
    if (hit != null && _now().difference(hit.$1) < _cacheTtl) return hit.$2;
    final f = _get(url);
    _cache[url] = (_now(), f);
    _forgetOnError(f, () {
      if (identical(_cache[url]?.$2, f)) _cache.remove(url);
    });
    return f;
  }

  /// Retire une requête ratée du cache (l'erreur reste rendue à qui l'attend).
  static void _forgetOnError(Future<Object?> f, void Function() forget) =>
      unawaited(f.then<void>((_) {}, onError: (Object _) => forget()));

  /// Transforme ce que l'utilisateur colle (lien `stremio://`, URL avec ou sans
  /// `/manifest.json`) en URL de base.
  static String normalize(String input) {
    var url = input.trim();
    // Lien d'installation Stremio Web : https://web.stremio.com/#/addons?addon=<URL encodée>
    final embedded = RegExp(r'[?&#]addon=([^&#\s]+)').firstMatch(url);
    if (embedded != null) {
      url = _decode(embedded.group(1)!);
    } else if (RegExp(r'%3A%2F%2F', caseSensitive: false).hasMatch(url)) {
      // URL entièrement encodée (https%3A%2F%2F…)
      url = _decode(url);
    }
    // Garde seulement la partie qui commence par le protocole.
    final start = RegExp(r'(https?|stremio)://').firstMatch(url);
    if (start != null) url = url.substring(start.start);
    if (url.startsWith('stremio://')) url = 'https://${url.substring(10)}';
    if (!url.contains('://')) url = 'https://$url';
    if (url.endsWith('/manifest.json')) {
      url = url.substring(0, url.length - '/manifest.json'.length);
    }
    while (url.endsWith('/')) {
      url = url.substring(0, url.length - 1);
    }
    return url;
  }

  static String _decode(String s) {
    try {
      return Uri.decodeComponent(s);
    } catch (_) {
      return s;
    }
  }

  Future<Object?> _get(String url) async {
    final res = await _http.get(Uri.parse(url)).timeout(const Duration(seconds: 25));
    if (res.statusCode != 200) {
      throw Exception('HTTP ${res.statusCode}');
    }
    final body = utf8.decode(res.bodyBytes);
    if (body.trimLeft().startsWith('<')) {
      throw Exception(
        'ce lien mène à une page web, pas à un addon. '
        'Copie le lien du bouton « Install » (stremio://…/manifest.json).',
      );
    }
    return jsonDecode(body);
  }

  Future<Addon> manifest(String input) {
    final base = normalize(input);
    final cached = _manifests[base];
    if (cached != null) return cached;
    final f = _fetchManifest(base);
    _manifests[base] = f;
    _forgetOnError(f, () {
      if (identical(_manifests[base], f)) _manifests.remove(base);
    });
    return f;
  }

  /// Lit à l'avance le manifeste de chaque addon (au démarrage) : la première
  /// recherche de sources fait alors un aller-retour réseau au lieu de deux.
  Future<void> warmUp(List<String> addonUrls) =>
      Future.wait(addonUrls.map((u) => manifest(u).then<void>((_) {}, onError: (Object _) {}))).then((_) {});

  Future<Addon> _fetchManifest(String base) async {
    final json = await _get('$base/manifest.json');
    if (json is! Map) throw Exception('Manifeste invalide');
    final resources = <String>{};
    for (final r in (json['resources'] as List? ?? const [])) {
      if (r is String) resources.add(r);
      if (r is Map && r['name'] is String) resources.add(r['name'] as String);
    }
    final addon = Addon(
      baseUrl: base,
      name: (json['name'] as String?) ?? base,
      resources: resources,
      types: {for (final t in (json['types'] as List? ?? const [])) t.toString()},
    );
    return addon;
  }

  // ------------------------------------------------------------ Catalogue

  Future<List<MetaItem>> catalog(String type, {String id = 'top', String? search, String? genre}) async {
    final extras = <String>[
      if (search != null && search.isNotEmpty) 'search=${Uri.encodeComponent(search)}',
      if (genre != null) 'genre=${Uri.encodeComponent(genre)}',
    ];
    final extra = extras.isEmpty ? '' : '/${extras.join('&')}';
    final json = await _getCached('$cinemeta/catalog/$type/$id$extra.json');
    final metas = json is Map ? json['metas'] : null;
    if (metas is! List) return const [];
    return metas.map(MetaItem.fromJson).whereType<MetaItem>().toList();
  }

  Future<MetaItem?> meta(String type, String id) async {
    final json = await _getCached('$cinemeta/meta/$type/$id.json');
    return json is Map ? MetaItem.fromJson(json['meta']) : null;
  }

  // -------------------------------------------------------------- Sources

  /// Sources déjà cherchées, gardées [streamCacheTtl] : la fiche les cherche
  /// dès son ouverture, et « Lecture » les trouve prêtes. Une recherche en
  /// cours est partagée (fiche, bouton, autre appareil du salon).
  final _streamCache = <String, (DateTime, Future<StreamResults>)>{};
  static const streamCacheTtl = Duration(minutes: 10);

  /// Interroge tous les addons en parallèle. Les erreurs d'un addon
  /// n'empêchent pas d'afficher les résultats des autres. [fresh] : ignore les
  /// sources gardées (une source vient de lâcher, il faut une liste à jour).
  Future<StreamResults> streams(List<String> addonUrls, String type, String videoId, {bool fresh = false}) {
    final key = '$type|$videoId|${addonUrls.join(' ')}';
    final now = _now();
    _streamCache.removeWhere((_, v) => now.difference(v.$1) >= streamCacheTtl);
    final hit = _streamCache[key];
    if (!fresh && hit != null) return hit.$2;
    final f = _searchStreams(addonUrls, type, videoId);
    _streamCache[key] = (now, f);
    // Rien trouvé (addon en panne, réseau coupé) : on recherchera la prochaine fois.
    unawaited(
      f.then((r) {
        if (r.streams.isEmpty && identical(_streamCache[key]?.$2, f)) _streamCache.remove(key);
      }),
    );
    return f;
  }

  Future<StreamResults> _searchStreams(List<String> addonUrls, String type, String videoId) async {
    final errors = <String>[];
    final timings = <String>[];
    final start = _now();
    final lists = await Future.wait(
      addonUrls.map((url) async {
        final t0 = _now();
        try {
          final addon = await manifest(url);
          if (!addon.supports('stream', type)) return <StreamSource>[];
          final json = await _get('${addon.baseUrl}/stream/$type/${Uri.encodeComponent(videoId)}.json');
          final list = json is Map ? json['streams'] : null;
          timings.add('${_label(addon)} ${_seconds(_now().difference(t0))}');
          if (list is! List) return <StreamSource>[];
          return list.map((s) => StreamSource.fromJson(addon.name, s)).whereType<StreamSource>().toList();
        } catch (e) {
          errors.add('${normalize(url).split('/').skip(2).first} : $e');
          return <StreamSource>[];
        }
      }),
    );
    final all = lists.expand((l) => l).toList();
    // Les sources lisibles d'abord, dans l'ordre des addons.
    all.sort((a, b) => (b.playable ? 1 : 0) - (a.playable ? 1 : 0));
    // Mesure lisible dans le journal : quel addon fait attendre (noms seulement, aucun lien).
    Diag.log(
      LinkSecrets.redact('Sources : ${all.length} en ${_seconds(_now().difference(start))} (${timings.join(' · ')})'),
    );
    return StreamResults(all, errors);
  }

  /// Nom d'addon pour le journal : jamais son lien (il contient la clé).
  static String _label(Addon a) => a.name == a.baseUrl ? Uri.parse(a.baseUrl).host : a.name;

  static String _seconds(Duration d) => '${(d.inMilliseconds / 1000).toStringAsFixed(1).replaceAll('.', ',')} s';

  /// Sous-titres en ligne : addons installés + OpenSubtitles (gratuit, sans compte).
  Future<List<SubtitleSource>> subtitles(List<String> addonUrls, String type, String videoId) async {
    final urls = {...addonUrls.map(normalize), 'https://opensubtitles-v3.strem.io'};
    final lists = await Future.wait(
      urls.map((url) async {
        try {
          final addon = await manifest(url);
          if (!addon.resources.contains('subtitles')) return <SubtitleSource>[];
          final json = await _get('${addon.baseUrl}/subtitles/$type/${Uri.encodeComponent(videoId)}.json');
          final list = json is Map ? json['subtitles'] : null;
          if (list is! List) return <SubtitleSource>[];
          return [
            for (final s in list)
              if (s is Map && s['url'] is String)
                SubtitleSource(url: s['url'] as String, lang: (s['lang'] ?? '?').toString(), addonName: addon.name),
          ];
        } catch (_) {
          return <SubtitleSource>[];
        }
      }),
    );
    final all = lists.expand((l) => l).toList();
    int rank(String lang) => switch (lang) {
      'fre' || 'fra' || 'fr' => 0,
      'eng' || 'en' => 1,
      _ => 2,
    };
    all.sort((a, b) => rank(a.lang).compareTo(rank(b.lang)));
    return all;
  }
}

class StreamResults {
  StreamResults(this.streams, this.errors);
  final List<StreamSource> streams;
  final List<String> errors;
}
