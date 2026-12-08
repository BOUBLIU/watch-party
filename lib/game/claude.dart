import 'dart:convert';

import 'package:http/http.dart' as http;

import 'config.dart';

/// Ce dont le jeu a besoin d'une IA : une réponse texte (JSON) à un prompt.
/// En test, on la remplace par une fausse IA.
abstract class GameAI {
  Future<String> complete(String prompt, Map<String, dynamic> schema);
}

/// Appel à l'API Claude, fait UNIQUEMENT par le serveur du salon (le PC de
/// l'hôte) : la clé API ne quitte jamais ce PC, l'app de l'invité·e n'appelle
/// jamais l'API. Pas de SDK officiel en Dart : requête HTTP directe.
class ClaudeAI implements GameAI {
  ClaudeAI({required this.apiKey, required this.model, http.Client? client}) : _http = client ?? http.Client();

  final String apiKey;
  final String model;
  final http.Client _http;

  /// Modifiable à la compilation, pour les tests uniquement.
  static const endpoint = String.fromEnvironment('CLAUDE_API', defaultValue: 'https://api.anthropic.com/v1/messages');

  @override
  Future<String> complete(String prompt, Map<String, dynamic> schema) async {
    final res = await _http
        .post(
          Uri.parse(endpoint),
          headers: {'content-type': 'application/json', 'x-api-key': apiKey, 'anthropic-version': '2026-10-21'},
          body: jsonEncode({
            'model': model,
            'max_tokens': GameConfig.claudeMaxTokens,
            // Réponse forcée au format JSON du schéma (sorties structurées).
            'output_config': {
              'effort': 'low',
              'format': {'type': 'json_schema', 'schema': schema},
            },
            'messages': [
              {'role': 'user', 'content': prompt},
            ],
          }),
        )
        .timeout(GameConfig.claudeTimeout);
    if (res.statusCode != 200) {
      throw ClaudeError('API Claude : HTTP ${res.statusCode} ${_errorMessage(res.body)}');
    }
    final json = jsonDecode(utf8.decode(res.bodyBytes));
    if (json is! Map) throw ClaudeError('Réponse inattendue');
    if (json['stop_reason'] == 'refusal') throw ClaudeError('Claude a refusé la demande');
    final content = json['content'];
    final text = content is List
        ? content.whereType<Map>().where((b) => b['type'] == 'text').map((b) => b['text']).join()
        : '';
    if (text.trim().isEmpty) throw ClaudeError('Réponse vide');
    return text;
  }

  static String _errorMessage(String body) {
    try {
      final j = jsonDecode(body);
      return (j is Map && j['error'] is Map ? j['error']['message'] : '')?.toString() ?? '';
    } catch (_) {
      return '';
    }
  }
}

class ClaudeError implements Exception {
  ClaudeError(this.message);
  final String message;
  @override
  String toString() => message;
}

// ---------------------------------------------------------------- Prompts

class PromptPlayer {
  PromptPlayer(this.name, this.stars, this.comment);
  final String name;
  final int? stars;
  final String? comment;
}

String betsPrompt({
  required String title,
  required int season,
  required int episode,
  required PromptPlayer a,
  required PromptPlayer b,
  required List<String> history,
  required int count,
}) {
  String note(PromptPlayer p) => p.stars == null ? 'pas noté' : '${p.stars}';
  final comments = [
    for (final p in [a, b])
      if (p.comment != null && p.comment!.trim().isNotEmpty) '${p.name} : « ${p.comment!.trim()} »',
  ];
  return '''Tu génères des paris amusants pour un couple qui regarde une série ensemble.
Série : $title. Ils viennent de finir la saison $season, épisode $episode.
Leurs notes : ${a.name} ${note(a)}/5, ${b.name} ${note(b)}/5.
Leurs commentaires : ${comments.isEmpty ? 'aucun' : comments.join(' ; ')}
Paris déjà proposés pour cette série : ${history.isEmpty ? 'aucun' : history.map((h) => '« $h »').join(' ; ')}

Règles :
- Propose $count paris sur ce qui pourrait arriver dans l'épisode suivant.
- Appuie-toi uniquement sur ce qui a été montré jusqu'à cet épisode.
- Si tu connais la suite de la série, ne t'en sers pas : aucun pari ne doit
  révéler un événement futur ni nommer un personnage pas encore apparu.
- Chaque pari doit pouvoir être tranché par oui ou non après l'épisode suivant.
- Varie les types : personnage, relation, rebondissement, détail léger ou drôle.
- Donne pour chacun une probabilité entre 0.05 et 0.95.

Réponds uniquement avec ce JSON, sans texte autour :
{"paris": [{"texte": "...", "probabilite": 0.3, "categorie": "rebondissement"}]}''';
}

String arbitragePrompt({
  required String title,
  required String bet,
  required int season,
  required int episode,
  required String nameA,
  required bool realizedA,
  required String argumentA,
  required String nameB,
  required bool realizedB,
  required String argumentB,
}) {
  String version(bool r) => r ? 'réalisé' : 'pas réalisé';
  return '''Tu es l'arbitre d'un pari entre deux personnes qui regardent $title.
Pari : "$bet" (saison $season, épisode $episode).
$nameA dit : ${version(realizedA)}. Son argument : "$argumentA"
$nameB dit : ${version(realizedB)}. Son argument : "$argumentB"
Tranche avec bienveillance et un peu d'humour.

Réponds uniquement avec ce JSON, sans texte autour :
{"verdict": "realise" | "pas_realise" | "annule", "explication": "une phrase"}''';
}

const betsSchema = {
  'type': 'object',
  'properties': {
    'paris': {
      'type': 'array',
      'items': {
        'type': 'object',
        'properties': {
          'texte': {'type': 'string'},
          'probabilite': {'type': 'number'},
          'categorie': {'type': 'string'},
        },
        'required': ['texte', 'probabilite', 'categorie'],
        'additionalProperties': false,
      },
    },
  },
  'required': ['paris'],
  'additionalProperties': false,
};

const verdictSchema = {
  'type': 'object',
  'properties': {
    'verdict': {
      'type': 'string',
      'enum': ['realise', 'pas_realise', 'annule'],
    },
    'explication': {'type': 'string'},
  },
  'required': ['verdict', 'explication'],
  'additionalProperties': false,
};

class ProposedBet {
  ProposedBet(this.text, this.probability, this.category);
  final String text;
  final double probability;
  final String category;
}

/// Lit la réponse de Claude. Lève [FormatException] si ce n'est pas le JSON attendu.
List<ProposedBet> parseBets(String raw) {
  final json = jsonDecode(_stripFences(raw));
  final list = json is Map ? json['paris'] : null;
  if (list is! List || list.isEmpty) throw const FormatException('Pas de liste « paris »');
  final out = <ProposedBet>[];
  for (final p in list) {
    if (p is! Map) throw const FormatException('Pari mal formé');
    final text = p['texte'];
    final prob = p['probabilite'];
    if (text is! String || text.trim().isEmpty || prob is! num) throw const FormatException('Pari incomplet');
    out.add(
      ProposedBet(
        text.trim(),
        prob.toDouble().clamp(GameConfig.minProbability, GameConfig.maxProbability),
        (p['categorie'] is String ? p['categorie'] as String : 'divers').trim(),
      ),
    );
  }
  return out;
}

(String, String) parseVerdict(String raw) {
  final json = jsonDecode(_stripFences(raw));
  if (json is! Map) throw const FormatException('Verdict mal formé');
  final v = json['verdict'];
  final e = json['explication'];
  if (v is! String || !const ['realise', 'pas_realise', 'annule'].contains(v) || e is! String) {
    throw const FormatException('Verdict incomplet');
  }
  return (v, e.trim());
}

/// Tolère un bloc ```json … ``` autour de la réponse.
String _stripFences(String raw) {
  final t = raw.trim();
  final m = RegExp(r'^```(?:json)?\s*([\s\S]*?)\s*```$').firstMatch(t);
  return m != null ? m.group(1)! : t;
}
