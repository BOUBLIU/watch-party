import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:youtube/youtube.dart';

import '../../services/diag.dart';
import '../common/components.dart';
import '../common/theme.dart';

/// Onglet YouTube (Windows), pour regarder seul·e.
///
/// Seul fichier de l'app qui connaît le paquet `youtube` (vérifié par
/// `test/rules/youtube_test.dart`). Rien de YouTube ne démarre avant que cet
/// onglet soit affiché, et le quitter ferme la page.
class YoutubeTab extends StatefulWidget {
  const YoutubeTab({super.key, required this.filmOpen, required this.testMode, this.newClient = http.Client.new});

  /// Le lecteur de Choupiflix est ouvert : YouTube reste en pause.
  final ValueListenable<bool> filmOpen;

  /// Le mode test a ses propres données (cookies, filtres).
  final bool testMode;

  /// Remplacé dans les tests.
  final http.Client Function() newClient;

  @override
  State<YoutubeTab> createState() => _YoutubeTabState();
}

class _YoutubeTabState extends State<YoutubeTab> {
  static const _channel = MethodChannel('choupiflix/youtube');

  late final _session = SessionYoutube(
    dossier: _folder,
    client: widget.newClient(),
    demarrerMoteur: () => _channel.invokeMethod('start'),
    noter: (message) => Diag.log('YouTube : $message'),
  );
  final _page = CommandesPage();

  /// Vidéo affichée, pour la rouvrir quand la page est recréée (filtres changés).
  String? _videoId;

  /// Ce que la page ouvre à sa création. Fixé jusqu'à la suivante : le changer
  /// en route rechargerait la vidéo en cours.
  Demande _request = (id: null, numero: -1);

  @override
  void initState() {
    super.initState();
    unawaited(_session.ouvrir());
  }

  @override
  void dispose() {
    _session.dispose();
    super.dispose();
  }

  Future<Directory> _folder() async {
    final dir = await getApplicationSupportDirectory();
    return Directory('${dir.path}/${widget.testMode ? 'youtube-test' : 'youtube'}').create(recursive: true);
  }

  /// La page a planté : le prochain essai repart de l'accueil.
  void _onFailure(String reason) {
    _videoId = null;
    _session.signalerPanne(reason);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _session,
    builder: (context, _) {
      final browser = _session.navigateur, filters = _session.filtres, failure = _session.panne;
      if (failure != null) {
        return EmptyState(
          icon: Icons.smart_display_outlined,
          title: 'YouTube indisponible',
          message: failure,
          action: FilledButton(
            onPressed: _session.occupee ? null : () => unawaited(_session.ouvrir()),
            child: const Text('Réessayer'),
          ),
        );
      }
      if (!_session.prete || browser == null || filters == null) {
        return const Center(child: CircularProgressIndicator());
      }
      if (_request.numero != _session.version) _request = (id: _videoId, numero: _session.version);
      return Column(
        children: [
          _toolbar(),
          if (_session.avis case final notice?) _notice(notice),
          Expanded(
            child: PageYoutube(
              // Nouveaux filtres : nouvelle page, ils sont fixés à sa création.
              key: ValueKey(_session.version),
              navigateur: browser,
              filtres: filters,
              demande: _request,
              commandes: _page,
              suspendu: widget.filmOpen,
              onAdresse: (url) => _videoId = idVideo('$url'),
              onPanne: _onFailure,
            ),
          ),
        ],
      );
    },
  );

  Widget _toolbar() {
    final busy = _session.occupee;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: Space.sm),
      child: Row(
        children: [
          IconButton(tooltip: 'Page précédente', onPressed: _page.retour, icon: const Icon(Icons.arrow_back)),
          IconButton(tooltip: 'Accueil YouTube', onPressed: _page.accueil, icon: const Icon(Icons.home_outlined)),
          IconButton(tooltip: 'Recharger la page', onPressed: _page.recharger, icon: const Icon(Icons.refresh)),
          const Spacer(),
          Flexible(
            child: TextButton(
              onPressed: busy ? null : () => unawaited(_session.mettreAJour()),
              child: const Text('Mettre à jour les filtres', overflow: TextOverflow.ellipsis),
            ),
          ),
          Flexible(
            child: TextButton(
              onPressed: busy || !_session.peutRevenir ? null : () => unawaited(_session.revenir()),
              child: const Text('Filtres précédents', overflow: TextOverflow.ellipsis),
            ),
          ),
        ],
      ),
    );
  }

  Widget _notice(String text) => Padding(
    padding: const EdgeInsets.fromLTRB(Space.lg, 0, Space.sm, Space.xs),
    child: Row(
      children: [
        Expanded(
          child: Text(text, style: const TextStyle(color: AppColors.textDim)),
        ),
        IconButton(tooltip: 'Fermer', onPressed: _session.fermerAvis, icon: const Icon(Icons.close, size: 18)),
      ],
    ),
  );
}
