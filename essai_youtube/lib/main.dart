import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import 'barre_commandes.dart';
import 'ecran.dart';
import 'filtres.dart';
import 'journal.dart';
import 'lecteur_youtube.dart';
import 'suivi.dart';
import 'vue_web.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final dossier = (await getApplicationSupportDirectory()).path;
  final web = await environnement('$dossier/navigateur');
  final journal = Journal(File('$dossier/journal.txt'));
  final suivi = Suivi(journal.noter);
  final lecteur = LecteurYoutube();
  runApp(
    MaterialApp(
      title: 'Essai YouTube',
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark(),
      home: web == null
          ? const Scaffold(
              body: Center(
                child: Text('Il manque « WebView2 Runtime » de Microsoft sur ce PC : installe-le, puis relance.'),
              ),
            )
          : EcranEssai(
              depot: DepotFiltres(File('$dossier/filtres.js'), http.Client()),
              journal: journal,
              page: (filtres, demande) => Column(
                children: [
                  Expanded(
                    child: PageYoutube(
                      // Nouveaux filtres : nouvelle vue, le script est fixé à la création.
                      key: ValueKey(filtres.commit),
                      environnement: web,
                      filtres: filtres,
                      demande: demande,
                      suivi: suivi,
                      lecteur: lecteur,
                    ),
                  ),
                  BarreCommandes(lecteur: lecteur),
                ],
              ),
            ),
    ),
  );
}
