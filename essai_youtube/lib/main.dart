import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:youtube/youtube.dart';

import 'barre_commandes.dart';
import 'ecran.dart';
import 'journal.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final dossier = (await getApplicationSupportDirectory()).path;
  final web = await Navigateur.creer('$dossier/navigateur');
  final journal = Journal(File('$dossier/journal.txt'));
  final suivi = Suivi(journal.noter);
  final lecteur = LecteurYoutube();
  final commandes = CommandesPage();
  runApp(
    MaterialApp(
      title: 'Essai YouTube',
      debugShowCheckedModeBanner: false,
      builder: (_, ecran) => SafeArea(child: ecran!),
      theme: ThemeData.dark(),
      home: web == null
          ? Scaffold(
              body: Center(
                child: Text(
                  Platform.isAndroid
                      ? 'Le navigateur de ce téléphone est trop ancien : mets à jour « Android System WebView » '
                            'dans le Play Store, puis relance.'
                      : 'Il manque « WebView2 Runtime » de Microsoft sur ce PC : installe-le, puis relance.',
                ),
              ),
            )
          : EcranEssai(
              depot: DepotFiltres(File('$dossier/filtres.js'), http.Client()),
              journal: journal,
              // « Retour » du téléphone : la page d'avant, sans quitter l'app.
              page: (filtres, demande) => PopScope(
                canPop: false,
                onPopInvokedWithResult: (parti, _) => parti ? null : commandes.retour(),
                child: Column(
                  children: [
                    Expanded(
                      child: PageYoutube(
                        // Nouveaux filtres : nouvelle vue, le script est fixé à la création.
                        key: ValueKey(filtres.commit),
                        navigateur: web,
                        filtres: filtres,
                        demande: demande,
                        suivi: suivi,
                        lecteur: lecteur,
                        commandes: commandes,
                      ),
                    ),
                    BarreCommandes(lecteur: lecteur),
                  ],
                ),
              ),
            ),
    ),
  );
}
