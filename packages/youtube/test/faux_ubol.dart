import 'dart:convert';

const idA = '11111111-1111-1111-1111-111111111111';

/// Un faux script uBlock : même forme que les vrais, qui finissent tous par
/// l'identifiant partagé.
String fauxScript(String nom, [String id = idA]) => '(function($nom){/* $nom — é */})("$id");\n\nvoid 0;\n';

/// Une fausse liste d'éléments à masquer, rangée comme celles d'uBlock : pour
/// chaque site, des numéros de règles (négatif : une exception).
String fausseListe(List<String> regles, Map<String, List<int>> sites) => jsonEncode({
  'selectors': regles,
  'selectorLists': [for (final numeros in sites.values) numeros.join(',')],
  'selectorListRefs': [for (var i = 0; i < sites.length; i++) i],
  'hostnames': sites.keys.toList(),
});

/// Ce que renvoie uBlock pour le fichier [chemin].
String fauxFichier(String chemin, {String marque = ''}) {
  if (chemin.endsWith('.json')) {
    return fausseListe(
      ['.pub$marque'],
      {
        'youtube.com': [0],
      },
    );
  }
  final morceaux = chemin.split('/');
  final monde = morceaux[morceaux.length - 2];
  return fauxScript('${monde}_${morceaux.last.replaceAll(RegExp('[^a-z]'), '')}$marque');
}
