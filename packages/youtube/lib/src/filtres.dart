import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

/// Les filtres n'ont pas pu être téléchargés, ou ne vont pas ensemble.
class FiltresInvalides implements Exception {
  FiltresInvalides(this.raison);
  final String raison;
  @override
  String toString() => raison;
}

/// Le script uBlock prêt à injecter, et le commit d'uBOL-home d'où il vient.
class Filtres {
  Filtres(this.commit, this.script);
  final String commit;
  final String script;
}

/// Chaque fichier d'uBOL se termine par `})("identifiant");`. Les trois
/// partagent le même : c'est par lui que le début passe ses fonctions à la suite.
final _identifiant = RegExp(r'\}\)\("([0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12})"\);');

String _unSeulIdentifiant(String fichier) {
  final trouves = _identifiant.allMatches(fichier).toList();
  if (trouves.length != 1) throw FiltresInvalides('Fichier de filtres incomplet ou inattendu.');
  return trouves.single[1]!;
}

/// Assemble les trois fichiers, dans l'ordre où uBOL les charge.
String assembler(String debut, String filtres, String fin) {
  if ([debut, filtres, fin].map(_unSeulIdentifiant).toSet().length != 1) {
    throw FiltresInvalides('Les trois fichiers de filtres ne viennent pas de la même version.');
  }
  return '$debut\n$filtres\n$fin';
}

/// Télécharge les filtres et les garde sur cet appareil, avec la version d'avant.
///
/// Ces fichiers sont sous licence GPL : ils ne sont ni dans le dépôt ni dans le
/// zip, chaque appareil les prend chez uBlock.
class DepotFiltres {
  DepotFiltres(this._fichier, this._client);
  final File _fichier;
  final http.Client _client;

  /// La version d'avant, pour y revenir si YouTube marche moins bien avec la nouvelle.
  File get _precedents => File('${_fichier.path}.precedents');

  /// La version dont on est revenu : la mise à jour automatique ne la remet pas.
  File get _ecartes => File('${_fichier.path}.ecartes');

  static final _dernierCommit = Uri.https('api.github.com', '/repos/uBlockOrigin/uBOL-home/commits/main');
  static const _dossier = 'chromium/rulesets/scripting/scriptlet/main';
  static const _entete = '// uBOL-home ';
  static const _intervalle = Duration(days: 1);
  static final _commit = RegExp(r'^[0-9a-f]{40}$');

  /// Les filtres gardés (à défaut, ceux d'avant), ou `null` s'il n'y en a pas (ou s'ils sont abîmés).
  Future<Filtres?> lire() async => await _lire(_fichier) ?? await _lire(_precedents);

  Future<Filtres?> _lire(File fichier) async {
    if (!await fichier.exists()) return null;
    final String contenu;
    try {
      contenu = await fichier.readAsString();
    } on FileSystemException {
      return null; // Illisible (texte abîmé, fichier bloqué) : on les retéléchargera.
    }
    final finLigne = contenu.indexOf('\n');
    if (!contenu.startsWith(_entete) || finLigne < 0) return null;
    final commit = contenu.substring(_entete.length, finLigne);
    final script = contenu.substring(finLigne + 1);
    final ids = _identifiant.allMatches(script).map((m) => m[1]).toList();
    if (!_commit.hasMatch(commit) || ids.length != 3 || ids.toSet().length != 1) return null;
    return Filtres(commit, script);
  }

  /// Écrit à côté puis renommé : jamais de fichier à moitié écrit.
  Future<void> _ecrire(File fichier, Filtres f) async {
    final neuf = File('${fichier.path}.neuf');
    await neuf.writeAsString('$_entete${f.commit}\n${f.script}', flush: true);
    await neuf.rename(fichier.path);
  }

  /// Vrai si la dernière vérification date de plus d'un jour.
  Future<bool> aVerifier() async =>
      !await _fichier.exists() || DateTime.now().difference(await _fichier.lastModified()) > _intervalle;

  Future<bool> peutRevenir() async => await _lire(_precedents) != null;

  /// Reprend la version d'avant et écarte l'actuelle. `null` s'il n'y en a pas.
  Future<Filtres?> revenir() async {
    final avant = await _lire(_precedents);
    if (avant == null) return null;
    final actuels = await _lire(_fichier);
    if (actuels != null) await _ecrire(_ecartes, actuels);
    await _precedents.rename(_fichier.path);
    return avant;
  }

  /// Prend la dernière version et rend celle à utiliser. En cas d'échec, les filtres gardés ne bougent pas.
  /// Une version écartée n'est reprise que si [memeEcartes].
  Future<Filtres> telecharger({bool memeEcartes = false}) async {
    try {
      // D'abord le commit, puis les trois fichiers de CE commit : une
      // publication pendant le téléchargement ne peut pas mélanger deux versions.
      final commit = (await _obtenir(_dernierCommit, {'Accept': 'application/vnd.github.sha'})).trim();
      if (!_commit.hasMatch(commit)) throw FiltresInvalides('Réponse inattendue de GitHub.');
      final [debut, filtres, fin] = await Future.wait([
        for (final nom in ['scriptlet-begin.js', 'ublock-filters.js', 'scriptlet-end.js'])
          _obtenir(Uri.https('raw.githubusercontent.com', '/uBlockOrigin/uBOL-home/$commit/$_dossier/$nom')),
      ]);
      final neufs = Filtres(commit, assembler(debut, filtres, fin));
      await _fichier.parent.create(recursive: true);
      final actuels = await _lire(_fichier);
      if (actuels != null && !memeEcartes && (await _lire(_ecartes))?.script == neufs.script) {
        await _fichier.setLastModified(DateTime.now()); // Vérifié : prochain essai demain.
        return actuels;
      }
      // Le même contenu republié ne doit pas chasser la vraie version d'avant.
      if (actuels != null && actuels.script != neufs.script) await _ecrire(_precedents, actuels);
      await _ecrire(_fichier, neufs);
      if (await _ecartes.exists()) await _ecartes.delete();
      return neufs;
    } on FiltresInvalides {
      rethrow;
    } on Exception catch (e) {
      throw FiltresInvalides('Téléchargement des filtres impossible : $e');
    }
  }

  Future<String> _obtenir(Uri adresse, [Map<String, String>? entetes]) async {
    final r = await _client.get(adresse, headers: entetes).timeout(const Duration(seconds: 30));
    if (r.statusCode != 200) {
      throw FiltresInvalides('Téléchargement des filtres impossible (${adresse.host} : ${r.statusCode}).');
    }
    return utf8.decode(r.bodyBytes);
  }
}
