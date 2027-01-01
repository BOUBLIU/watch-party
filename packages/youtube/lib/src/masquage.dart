import 'dart:convert';

import 'filtres.dart';

/// Les noms sous lesquels uBlock range les règles qui valent pour www.youtube.com.
const _sites = ['www.youtube.com', 'youtube.com', 'com', '*', 'www.youtube.*', 'youtube.*'];

/// Et en plus pour m.youtube.com, la version des téléphones.
const _sitesMobiles = ['m.youtube.com', 'm.youtube.*'];

/// Les éléments de YouTube à masquer (cartes sponsorisées, bandeaux) d'après
/// les [listes] d'uBlock, exceptions retirées.
///
/// Les règles qui demandent plus que du CSS (chercher un texte…) sont laissées
/// de côté : pour YouTube, il n'y en a que pour les télés.
List<String> reglesMasquage(List<String> listes, {bool mobile = false}) {
  final regles = <String>{}, exceptions = <String>{};
  try {
    for (final liste in listes) {
      final {
        'selectors': List selecteurs,
        'selectorLists': List groupes,
        'selectorListRefs': List renvois,
        'hostnames': List sites,
      } = jsonDecode(liste) as Map<String, dynamic>;
      for (final site in [..._sites, if (mobile) ..._sitesMobiles]) {
        final i = sites.indexOf(site);
        if (i < 0) continue;
        for (final n in (jsonDecode('[${groupes[renvois[i] as int]}]') as List).cast<int>()) {
          n >= 0 ? regles.add(selecteurs[n] as String) : exceptions.add(selecteurs[~n] as String);
        }
      }
    }
  } catch (e) {
    // Quoi que ce soit d'inattendu (type, numéro hors liste) : le format a changé.
    throw FiltresInvalides('Liste d\'éléments à masquer illisible ($e).');
  }
  final gardees = regles.difference(exceptions).where((r) => !r.startsWith('{')).toList();
  if (gardees.isEmpty) throw FiltresInvalides('Plus aucun élément de YouTube à masquer dans les listes.');
  return gardees;
}

/// Le script qui masque ces éléments. Une règle refusée par le navigateur n'empêche pas les autres.
String scriptMasquage(List<String> regles) =>
    '''
(() => {
  const feuille = new CSSStyleSheet();
  for (const regle of ${jsonEncode(regles)}) {
    try { feuille.insertRule(regle + '{display:none!important}'); } catch { /* règle inconnue ici */ }
  }
  document.adoptedStyleSheets = [...document.adoptedStyleSheets, feuille];
})();''';
