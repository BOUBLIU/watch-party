import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:youtube/youtube.dart';

import 'journal.dart';

/// L'unique écran : une barre pour coller un lien, et la page YouTube dessous.
class EcranEssai extends StatefulWidget {
  const EcranEssai({super.key, required this.depot, required this.journal, required this.page});
  final DepotFiltres depot;
  final Journal journal;

  /// Construit la page YouTube (remplacée par un texte dans les tests).
  final Widget Function(Filtres filtres, Demande demande) page;

  @override
  State<EcranEssai> createState() => _EcranEssaiState();
}

class _EcranEssaiState extends State<EcranEssai> {
  final _lien = TextEditingController();
  Filtres? _filtres;
  Demande? _demande;
  String? _erreurFiltres;
  String? _erreurLien;
  bool _chargement = false;

  @override
  void initState() {
    super.initState();
    _chargerFiltres();
  }

  @override
  void dispose() {
    _lien.dispose();
    super.dispose();
  }

  Future<void> _chargerFiltres({bool nouveaux = false}) async {
    if (_chargement) return;
    setState(() {
      _chargement = true;
      _erreurFiltres = null;
    });
    Filtres? filtres;
    String? erreur;
    try {
      filtres = (nouveaux ? null : await widget.depot.lire()) ?? await widget.depot.telecharger();
    } on FiltresInvalides catch (e) {
      erreur = e.raison;
    }
    if (!mounted) return;
    setState(() {
      _chargement = false;
      _filtres = filtres ?? _filtres;
      _erreurFiltres = erreur;
    });
  }

  void _ouvrir() {
    final id = idVideo(_lien.text);
    setState(() {
      _erreurLien = id == null ? 'Ce lien n\'est pas une vidéo YouTube.' : null;
      if (id != null) _demande = (id: id, numero: (_demande?.numero ?? 0) + 1);
    });
  }

  /// Un téléphone n'a pas de dossier à ouvrir : le journal s'affiche ici, à copier au besoin.
  Future<void> _voirJournal() async {
    final fichier = widget.journal.fichier;
    final texte = fichier.existsSync() ? fichier.readAsStringSync() : 'Rien pour l\'instant.';
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Journal'),
        content: SingleChildScrollView(reverse: true, child: SelectableText(texte)),
        actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Fermer'))],
      ),
    );
  }

  static String _compte(int n, String mot) => '$n $mot${n > 1 ? 's' : ''}';

  @override
  Widget build(BuildContext context) {
    final filtres = _filtres, demande = _demande;
    final android = defaultTargetPlatform == TargetPlatform.android;
    final lien = Row(
      children: [
        Expanded(
          child: TextField(
            controller: _lien,
            onSubmitted: (_) => _ouvrir(),
            decoration: InputDecoration(
              hintText: 'Colle un lien YouTube',
              errorText: _erreurLien,
              isDense: true,
              border: const OutlineInputBorder(),
            ),
          ),
        ),
        const SizedBox(width: 8),
        FilledButton(onPressed: _ouvrir, child: const Text('Ouvrir')),
      ],
    );
    final bilan = ValueListenableBuilder(
      valueListenable: widget.journal.bilan,
      builder: (_, b, _) =>
          Text([_compte(b.videos, 'vidéo'), _compte(b.pubs, 'pub'), _compte(b.echecs, 'échec')].join(' · ')),
    );
    final boutons = [
      IconButton(
        tooltip: 'Mettre à jour les filtres',
        onPressed: _chargement ? null : () => _chargerFiltres(nouveaux: true),
        icon: const Icon(Icons.refresh),
      ),
      if (android)
        IconButton(tooltip: 'Voir le journal', onPressed: _voirJournal, icon: const Icon(Icons.article_outlined))
      else
        IconButton(
          tooltip: 'Ouvrir le dossier du journal',
          onPressed: () => Process.run('explorer', [widget.journal.fichier.parent.path]),
          icon: const Icon(Icons.folder_open),
        ),
    ];
    return Scaffold(
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(8),
            child: android
                ? Column(
                    children: [
                      lien,
                      Row(
                        children: [
                          Expanded(child: bilan),
                          ...boutons,
                        ],
                      ),
                    ],
                  )
                : Row(
                    children: [
                      Expanded(child: lien),
                      const SizedBox(width: 16),
                      bilan,
                      ...boutons,
                    ],
                  ),
          ),
          if (_erreurFiltres case final erreur?)
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
              child: Row(
                children: [
                  Expanded(child: Text(erreur)),
                  TextButton(
                    onPressed: () => _chargerFiltres(nouveaux: _filtres != null),
                    child: const Text('Réessayer'),
                  ),
                ],
              ),
            ),
          Expanded(
            child: switch ((filtres, demande)) {
              (final f?, final d?) => widget.page(f, d),
              (null, _) when _chargement => const Center(child: Text('Téléchargement des filtres…')),
              _ => const SizedBox.shrink(),
            },
          ),
        ],
      ),
    );
  }
}
