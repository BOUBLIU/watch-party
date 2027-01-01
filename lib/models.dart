/// Modèles partagés entre l'app, le serveur de synchronisation et les addons.
library;

/// Ce qui est en cours de lecture dans le salon.
class MediaInfo {
  MediaInfo({
    required this.title,
    required this.url,
    this.poster,
    this.metaType,
    this.metaId,
    this.videoId,
    this.httpHeaders,
    this.name,
    this.background,
    this.episodeLabel,
    this.season,
    this.episode,
    this.nextVideoId,
    this.nextLabel,
    this.isFinale = false,
    this.origin,
  });

  /// Une vidéo YouTube : rien que son identifiant (et son titre). Chaque
  /// appareil ouvre la page lui-même, il n'y a ni lien à chercher ni relais.
  factory MediaInfo.youtube(String id, {String? title}) {
    final t = (title ?? '').replaceAll(RegExp(r'\s+'), ' ').trim();
    return MediaInfo(
      title: t.isEmpty ? 'Vidéo YouTube' : String.fromCharCodes(t.runes.take(200)),
      url: '$youtubeScheme$id',
      metaType: 'youtube',
    );
  }

  static const youtubeScheme = 'youtube:';
  static final _youtubeUrl = RegExp('^$youtubeScheme([A-Za-z0-9_-]{11})\$');

  /// Identifiant de la vidéo YouTube, `null` pour un film ou une série.
  String? get youtubeId => _youtubeUrl.firstMatch(url)?.group(1);

  /// Titre affiché (ex. « Dune — S01E02 »).
  final String title;

  /// Lien direct de lecture (lien TorBox renvoyé par l'addon).
  final String url;
  final String? poster;

  /// `movie` ou `series`, utilisé pour chercher des sous-titres.
  final String? metaType;
  final String? metaId;

  /// Identifiant Stremio de la vidéo (ex. `tt0944947:1:2` pour une série).
  final String? videoId;

  /// En-têtes HTTP exigés par certaines sources (`behaviorHints.proxyHeaders`).
  final Map<String, String>? httpHeaders;

  /// Nom du film ou de la série (sans l'épisode), image de fond, et
  /// libellé de l'épisode (ex. « S1:E2 · Le Départ ») pour « Reprendre ».
  final String? name;
  final String? background;
  final String? episodeLabel;

  /// Pour les séries : saison / épisode, épisode suivant (le premier de la
  /// saison suivante après une fin de saison), et dernier épisode de la série.
  final int? season;
  final int? episode;
  final String? nextVideoId;
  final String? nextLabel;
  final bool isFinale;

  /// La source telle qu'elle apparaît dans la liste des sources de cet
  /// appareil (lien de l'addon sur le PC de l'hôte, référence chez l'invité·e),
  /// alors que [url] est le lien final réellement lu. Sert à reconnaître la
  /// source qui vient de lâcher pour ne pas la reprendre.
  final String? origin;

  /// Lien qui identifie la source dans la liste des sources.
  String get sourceKey => origin ?? url;

  /// Même vidéo, lue depuis une autre source.
  MediaInfo withSource(String url, Map<String, String>? headers, {String? origin}) => MediaInfo(
    title: title,
    url: url,
    poster: poster,
    metaType: metaType,
    metaId: metaId,
    videoId: videoId,
    httpHeaders: headers,
    name: name,
    background: background,
    episodeLabel: episodeLabel,
    season: season,
    episode: episode,
    nextVideoId: nextVideoId,
    nextLabel: nextLabel,
    isFinale: isFinale,
    origin: origin,
  );

  Map<String, dynamic> toJson() => {
    'title': title,
    'url': url,
    if (poster != null) 'poster': poster,
    if (metaType != null) 'metaType': metaType,
    if (metaId != null) 'metaId': metaId,
    if (videoId != null) 'videoId': videoId,
    if (httpHeaders != null) 'httpHeaders': httpHeaders,
    if (name != null) 'name': name,
    if (background != null) 'background': background,
    if (episodeLabel != null) 'episodeLabel': episodeLabel,
    if (season != null) 'season': season,
    if (episode != null) 'episode': episode,
    if (nextVideoId != null) 'nextVideoId': nextVideoId,
    if (nextLabel != null) 'nextLabel': nextLabel,
    if (isFinale) 'isFinale': true,
    if (origin != null) 'origin': origin,
  };

  static MediaInfo? fromJson(Object? json) {
    if (json is! Map) return null;
    final url = json['url'];
    if (url is! String || url.isEmpty) return null;
    final headers = json['httpHeaders'];
    return MediaInfo(
      title: (json['title'] as String?) ?? 'Vidéo',
      url: url,
      poster: json['poster'] as String?,
      metaType: json['metaType'] as String?,
      metaId: json['metaId'] as String?,
      videoId: json['videoId'] as String?,
      httpHeaders: headers is Map ? headers.map((k, v) => MapEntry(k.toString(), v.toString())) : null,
      name: json['name'] as String?,
      background: json['background'] as String?,
      episodeLabel: json['episodeLabel'] as String?,
      season: (json['season'] as num?)?.toInt(),
      episode: (json['episode'] as num?)?.toInt(),
      nextVideoId: json['nextVideoId'] as String?,
      nextLabel: json['nextLabel'] as String?,
      isFinale: json['isFinale'] == true,
      origin: json['origin'] as String?,
    );
  }
}

/// État de lecture partagé, tel que le serveur le diffuse.
///
/// La position réelle à l'instant `t` (horloge serveur, ms) vaut
/// `position + (t - updatedAt) / 1000` si `playing`, sinon `position`.
class PlaybackState {
  PlaybackState({
    this.media,
    this.playing = false,
    this.position = 0,
    this.updatedAt = 0,
    this.version = 0,
    this.by,
    this.waitingFor,
    this.pausedBy,
  });

  final MediaInfo? media;
  final bool playing;

  /// Position en secondes au moment `updatedAt`.
  final double position;

  /// Horodatage serveur (ms depuis epoch) de la dernière modification.
  final int updatedAt;

  /// Incrémenté à chaque changement de média : permet de savoir s'il faut recharger.
  final int version;

  /// Nom de la personne à l'origine du dernier changement.
  final String? by;

  /// Pause automatique : le salon attend que cette personne ait fini de charger.
  final String? waitingFor;

  /// Qui a mis en pause (pause manuelle uniquement).
  final String? pausedBy;

  double positionAt(int serverNowMs) {
    if (!playing) return position;
    final elapsed = (serverNowMs - updatedAt) / 1000.0;
    return position + (elapsed < 0 ? 0 : elapsed);
  }

  Map<String, dynamic> toJson() => {
    'media': media?.toJson(),
    'playing': playing,
    'position': position,
    'updatedAt': updatedAt,
    'version': version,
    if (by != null) 'by': by,
    if (waitingFor != null) 'waitingFor': waitingFor,
    if (pausedBy != null) 'pausedBy': pausedBy,
  };

  static PlaybackState fromJson(Object? json) {
    if (json is! Map) return PlaybackState();
    return PlaybackState(
      media: MediaInfo.fromJson(json['media']),
      playing: json['playing'] == true,
      position: (json['position'] as num?)?.toDouble() ?? 0,
      updatedAt: (json['updatedAt'] as num?)?.toInt() ?? 0,
      version: (json['version'] as num?)?.toInt() ?? 0,
      by: json['by'] as String?,
      waitingFor: json['waitingFor'] as String?,
      pausedBy: json['pausedBy'] as String?,
    );
  }
}

class Member {
  Member({required this.id, required this.name, this.buffering = false, this.host = false});
  final String id;
  final String name;
  final bool buffering;
  final bool host;

  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'buffering': buffering, 'host': host};

  static Member fromJson(Map<dynamic, dynamic> json) => Member(
    id: json['id'].toString(),
    name: (json['name'] as String?) ?? '?',
    buffering: json['buffering'] == true,
    host: json['host'] == true,
  );
}

class ChatMessage {
  ChatMessage({required this.from, required this.text, required this.at, this.system = false});
  final String from;
  final String text;
  final int at;
  final bool system;

  Map<String, dynamic> toJson() => {'from': from, 'text': text, 'at': at, 'system': system};

  static ChatMessage fromJson(Map<dynamic, dynamic> json) => ChatMessage(
    from: (json['from'] as String?) ?? '?',
    text: (json['text'] as String?) ?? '',
    at: (json['at'] as num?)?.toInt() ?? 0,
    system: json['system'] == true,
  );
}

// ---------------------------------------------------------------------------
// Stremio

/// Élément d'un catalogue Stremio (film ou série).
class MetaItem {
  MetaItem({
    required this.id,
    required this.type,
    required this.name,
    this.poster,
    this.background,
    this.logo,
    this.description,
    this.releaseInfo,
    this.imdbRating,
    this.runtime,
    this.genres = const [],
    this.videos = const [],
  });

  final String id;
  final String type;
  final String name;
  final String? poster;
  final String? background;
  final String? logo;
  final String? description;
  final String? releaseInfo;
  final String? imdbRating;

  /// Durée telle que donnée par le catalogue (« 148 min »).
  final String? runtime;
  final List<String> genres;
  final List<MetaVideo> videos;

  static MetaItem? fromJson(Object? json) {
    if (json is! Map) return null;
    final id = json['id'] ?? json['imdb_id'];
    final name = json['name'];
    if (id == null || name == null) return null;
    final videos = json['videos'];
    return MetaItem(
      id: id.toString(),
      type: (json['type'] as String?) ?? 'movie',
      name: name.toString(),
      poster: json['poster'] as String?,
      background: json['background'] as String?,
      logo: json['logo'] as String?,
      description: json['description'] as String?,
      releaseInfo: json['releaseInfo']?.toString(),
      imdbRating: json['imdbRating']?.toString(),
      runtime: json['runtime']?.toString(),
      genres: (json['genres'] as List?)?.map((e) => e.toString()).toList() ?? const [],
      videos: videos is List ? videos.map(MetaVideo.fromJson).whereType<MetaVideo>().toList() : const [],
    );
  }
}

/// Épisode d'une série.
class MetaVideo {
  MetaVideo({required this.id, required this.season, required this.episode, this.title, this.thumbnail, this.overview});

  final String id;
  final int season;
  final int episode;
  final String? title;
  final String? thumbnail;
  final String? overview;

  static MetaVideo? fromJson(Object? json) {
    if (json is! Map || json['id'] == null) return null;
    return MetaVideo(
      id: json['id'].toString(),
      season: (json['season'] as num?)?.toInt() ?? 0,
      episode: (json['episode'] as num?)?.toInt() ?? (json['number'] as num?)?.toInt() ?? 0,
      title: (json['name'] ?? json['title'])?.toString(),
      thumbnail: json['thumbnail'] as String?,
      overview: (json['overview'] ?? json['description'])?.toString(),
    );
  }
}

/// Source de lecture renvoyée par un addon (`/stream/...`).
class StreamSource {
  StreamSource({
    required this.addonName,
    required this.name,
    required this.description,
    this.url,
    this.infoHash,
    this.httpHeaders,
  });

  final String addonName;
  final String name;
  final String description;

  /// Lien HTTP(S) direct, lisible. Absent pour un torrent brut.
  final String? url;
  final String? infoHash;
  final Map<String, String>? httpHeaders;

  bool get playable => url != null;

  /// Au format des addons Stremio (relu par [fromJson]).
  Map<String, dynamic> toJson() => {
    'name': name,
    'description': description,
    'url': ?url,
    'infoHash': ?infoHash,
    if (httpHeaders != null)
      'behaviorHints': {
        'proxyHeaders': {'request': httpHeaders},
      },
  };

  static StreamSource? fromJson(String addonName, Object? json) {
    if (json is! Map) return null;
    final url = json['url'];
    final infoHash = json['infoHash'];
    if (url == null && infoHash == null) return null;
    Map<String, String>? headers;
    final hints = json['behaviorHints'];
    if (hints is Map) {
      final proxy = hints['proxyHeaders'];
      if (proxy is Map && proxy['request'] is Map) {
        headers = (proxy['request'] as Map).map((k, v) => MapEntry(k.toString(), v.toString()));
      }
    }
    return StreamSource(
      addonName: addonName,
      name: (json['name'] ?? addonName).toString(),
      description: (json['description'] ?? json['title'] ?? '').toString().trim(),
      // « choupiflix-src:… » : source vue depuis l'autre appareil (lien caché par l'hôte).
      url: url is String && (url.startsWith('http') || url.startsWith('choupiflix-src:')) ? url : null,
      infoHash: infoHash?.toString(),
      httpHeaders: headers,
    );
  }
}

/// Sous-titre proposé par un addon (`/subtitles/...`).
class SubtitleSource {
  SubtitleSource({required this.url, required this.lang, required this.addonName});
  final String url;
  final String lang;
  final String addonName;
}
