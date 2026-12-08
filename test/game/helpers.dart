import 'package:watch_party/game/claude.dart';
import 'package:watch_party/game/engine.dart';
import 'package:watch_party/game/model.dart';

/// Horloge contrôlée par le test.
class FakeClock {
  int t = DateTime(2026, 12, 8, 20).millisecondsSinceEpoch;
  int call() => t;
  void advance(Duration d) => t += d.inMilliseconds;
}

/// Fausse IA : renvoie les réponses préparées, dans l'ordre.
class FakeAI implements GameAI {
  FakeAI(this.answers);
  final List<String> answers;
  final prompts = <String>[];

  @override
  Future<String> complete(String prompt, Map<String, dynamic> schema) async {
    prompts.add(prompt);
    if (answers.isEmpty) throw StateError('plus de réponse');
    return answers.removeAt(0);
  }
}

const a = 'userA';
const b = 'userB';

EpisodeInfo ep(int n, {String? next, bool finale = false}) => EpisodeInfo(
  key: 'tt1:1:$n',
  metaId: 'tt1',
  seriesName: 'Pride',
  title: 'Pride · S1:É$n',
  season: 1,
  episode: n,
  nextKey: finale ? null : (next ?? 'tt1:1:${n + 1}'),
  nextLabel: finale ? null : 'S1:É${n + 1}',
  isFinale: finale,
);

GameEngine newGame(FakeClock clock, {GameAI? ai}) {
  final g = GameEngine(clock: clock.call, ai: () => ai);
  g.ensurePlayer(a, 'Boub');
  g.ensurePlayer(b, 'Léa');
  return g;
}

Map<String, dynamic> episodeView(GameEngine g, String user, String key) =>
    (g.view(user)['episodes'] as List).cast<Map<String, dynamic>>().firstWhere((e) => e['key'] == key);
