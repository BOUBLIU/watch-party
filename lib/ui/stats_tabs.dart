import 'package:material_ui/material_ui.dart';

import '../models.dart';
import '../room_controller.dart';
import 'detail_page.dart';
import 'components.dart';
import 'theme.dart';
import 'together_page.dart' show formatDate;

String _hours(num h) => h >= 10
    ? '${h.round()} h'
    : (h >= 1 ? '${h.toStringAsFixed(1).replaceAll('.', ',')} h' : '${(h * 60).round()} min');
String _avg(Object? v) => v == null ? '–' : (v as num).toStringAsFixed(1).replaceAll('.', ',');
String _pct(Object? v) => v == null ? '–' : '${((v as num) * 100).round()} %';

class _Tile extends StatelessWidget {
  const _Tile(this.value, this.label, {this.wide = false});
  final String value;
  final String label;
  final bool wide;

  @override
  Widget build(BuildContext context) => Container(
    width: wide ? 340 : 160,
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(color: AppColors.surface, borderRadius: BorderRadius.circular(12)),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(value, style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w900)),
        const SizedBox(height: 4),
        Text(label, style: const TextStyle(color: AppColors.textDim, fontSize: 13)),
      ],
    ),
  );
}

/// Compteurs, recalculés par le serveur à partir des données enregistrées.
class StatsBlock extends StatelessWidget {
  const StatsBlock({super.key, required this.stats});
  final Map<String, dynamic> stats;

  @override
  Widget build(BuildContext context) {
    final players = (stats['players'] as Map).values.cast<Map>().toList();
    final dis = stats['biggestDisagreement'] as Map?;
    final best = stats['bestEpisode'] as Map?;
    final long = stats['longshot'] as Map?;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '${_hours(stats['hoursTogether'] as num)} de séries ensemble',
          style: const TextStyle(fontSize: 32, fontWeight: FontWeight.w900, color: AppColors.red),
        ),
        const SizedBox(height: 14),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            _Tile('${stats['episodesTogether']}', 'épisodes vus ensemble'),
            _Tile('${stats['seriesFinished']}', 'séries terminées'),
            for (final p in players) _Tile('${_avg(p['averageRating'])} ★', 'note moyenne de ${p['name']}'),
            if (best != null) _Tile('${_avg(best['average'])} ★', 'le mieux noté : ${best['title']}', wide: true),
            if (dis != null && (dis['gap'] as num) > 0)
              _Tile(
                (dis['ratings'] as Map).entries.map((e) => '${e.key} ${e.value}').join(' / '),
                'plus gros désaccord : ${dis['title']}',
                wide: true,
              ),
          ],
        ),
        const SizedBox(height: 22),
        const Text('Paris', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
        const SizedBox(height: 10),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            if (stats['bestBettor'] != null) _Tile('🏆 ${stats['bestBettor']}', 'meilleur parieur'),
            for (final p in players)
              _Tile('${_pct(p['winRate'])} · +${p['betGains']}', '${p['name']} : paris gagnés · gains'),
            if (long != null)
              _Tile(
                '×${_avg(long['odds'])} par ${long['by']}',
                'pari le plus improbable gagné : ${long['text']}',
                wide: true,
              ),
          ],
        ),
        const SizedBox(height: 22),
        const Text('Boutique et pacte', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
        const SizedBox(height: 10),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            for (final p in players) ...[
              _Tile('${p['purchases']} · ${p['vouchersHonored']}', '${p['name']} : achats · bons honorés'),
              _Tile('${p['jokersUsed']} · ${p['betrayals']}', '${p['name']} : jokers · trahisons'),
            ],
          ],
        ),
      ],
    );
  }
}

class StatsTab extends StatelessWidget {
  const StatsTab({super.key, required this.view});
  final Map<String, dynamic> view;

  @override
  Widget build(BuildContext context) {
    final year = view['yearStats'] as Map<String, dynamic>;
    final cards = (view['seriesCards'] as List).cast<Map>();
    final december = DateTime.now().month == 12;
    return ListView(
      padding: contentPadding(context),
      children: [
        // Bilan annuel en décembre, façon rétrospective.
        if (december && (year['episodesTogether'] as num) > 0) ...[
          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              gradient: const LinearGradient(colors: [Color(0xFF7A0A12), Color(0xFF2A0A40)]),
              borderRadius: BorderRadius.circular(16),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '✨ Votre année ${year['year']}',
                  style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w900),
                ),
                const SizedBox(height: 14),
                StatsBlock(stats: year),
              ],
            ),
          ),
          const SizedBox(height: 28),
          const Text('Depuis le début', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
          const SizedBox(height: 12),
        ],
        StatsBlock(stats: view['stats'] as Map<String, dynamic>),
        if (cards.isNotEmpty) ...[
          const SizedBox(height: 28),
          const Text('Séries terminées', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
          const SizedBox(height: 12),
          for (final c in cards) _SeriesCard(card: c),
        ],
      ],
    );
  }
}

class _SeriesCard extends StatelessWidget {
  const _SeriesCard({required this.card});
  final Map card;

  @override
  Widget build(BuildContext context) {
    final best = card['bestEpisode'] as Map?;
    final moments = (card['moments'] as List).cast<Map>();
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(color: AppColors.surface, borderRadius: BorderRadius.circular(14)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('🏁 ${card['seriesName']}', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900)),
          const SizedBox(height: 4),
          Text(
            'Du ${formatDate(card['start'] as int, time: false)} au ${formatDate(card['end'] as int, time: false)} · '
            '${card['episodes']} épisodes · ${_avg(card['averageRating'])} ★ de moyenne',
            style: const TextStyle(color: AppColors.textDim),
          ),
          if (best != null) Text('Meilleur épisode : ${best['title']} (${_avg(best['average'])} ★)'),
          if (card['bestBettor'] != null) Text('Meilleur parieur : ${card['bestBettor']} 🏆'),
          if (moments.isNotEmpty)
            Text(
              'Moments préférés : ${moments.map((m) => m['note'] ?? _time(m['position'] as num)).join(' · ')}',
              style: const TextStyle(color: AppColors.textDim),
            ),
        ],
      ),
    );
  }
}

String _time(num seconds) {
  final d = Duration(seconds: seconds.round());
  final h = d.inHours,
      m = d.inMinutes.remainder(60).toString().padLeft(2, '0'),
      s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
  return h > 0 ? '$h:$m:$s' : '$m:$s';
}

/// Fil de souvenirs + moments préférés (on peut y retourner d'un appui).
class MemoriesTab extends StatelessWidget {
  const MemoriesTab({super.key, required this.room, required this.view});
  final RoomController room;
  final Map<String, dynamic> view;

  @override
  Widget build(BuildContext context) {
    final memories = (view['memories'] as List).cast<Map>();
    final moments = (view['moments'] as List).cast<Map>();
    return ListView(
      padding: contentPadding(context),
      children: [
        if (moments.isNotEmpty) ...[
          const Text('Moments préférés', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
          const SizedBox(height: 4),
          const Text(
            'Pendant la lecture, le bouton ♡ marque un passage. Marqué par vous deux à 30 s près : moment partagé 💞',
            style: TextStyle(color: AppColors.textDim, fontSize: 13),
          ),
          const SizedBox(height: 8),
          for (final m in moments)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Text(m['shared'] == true ? '💞' : '♡', style: const TextStyle(fontSize: 24)),
              title: Text('${m['title']} · ${_time(m['position'] as num)}'),
              subtitle: Text('${m['author']}${m['note'] != null ? ' : « ${m['note']} »' : ''}'),
              trailing: const Icon(Icons.play_circle_outline),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => DetailPage(
                    room: room,
                    item: MetaItem(
                      id: m['metaId'] as String,
                      type: m['type'] as String? ?? 'series',
                      name: m['title'] as String,
                    ),
                    autoPlay: true,
                    startVideoId: m['videoId'] as String,
                    startAt: (m['position'] as num).toDouble(),
                  ),
                ),
              ),
            ),
          const SizedBox(height: 20),
        ],
        const Text('Votre histoire', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
        const SizedBox(height: 8),
        if (memories.isEmpty)
          const Text(
            'Vos premiers souvenirs apparaîtront ici : première séance, paliers d\'heures, séries terminées, gros paris gagnés…',
            style: TextStyle(color: AppColors.textDim),
          ),
        for (final m in memories)
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  width: 48,
                  child: Column(
                    children: [
                      Text(m['icon'] as String, style: const TextStyle(fontSize: 24)),
                      Expanded(child: Container(width: 2, color: AppColors.surfaceHigh)),
                    ],
                  ),
                ),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: 18),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(m['title'] as String, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
                        if (m['subtitle'] != null)
                          Text(m['subtitle'] as String, style: const TextStyle(color: AppColors.textDim)),
                        Text(
                          formatDate(m['at'] as int, time: false),
                          style: const TextStyle(color: AppColors.textDim, fontSize: 12),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
