import 'package:flutter_test/flutter_test.dart';
import 'package:youtube/src/filtres.dart';
import 'package:youtube/src/masquage.dart';

import 'faux_ubol.dart';

void main() {
  test('garde les règles de YouTube, pas celles des autres sites', () {
    final liste = fausseListe(
      ['.www', '.domaine', '.partout', '.entite', '.mobile', '.ailleurs'],
      {
        'www.youtube.com': [0],
        'youtube.com': [1],
        '*': [2],
        'youtube.*': [3],
        'm.youtube.com': [4],
        'exemple.fr': [5],
      },
    );
    expect(reglesMasquage([liste]), ['.www', '.domaine', '.partout', '.entite']);
  });

  test('sur un téléphone : aussi les règles de la version mobile', () {
    final liste = fausseListe(
      ['.www', '.mobile', '.entite', '.ailleurs'],
      {
        'www.youtube.com': [0],
        'm.youtube.com': [1],
        'm.youtube.*': [2],
        'exemple.fr': [3],
      },
    );
    expect(reglesMasquage([liste]), ['.www']);
    expect(reglesMasquage([liste], mobile: true), ['.www', '.mobile', '.entite']);
  });

  test('une exception d\'une liste vaut pour toutes', () {
    // -1 : exception sur la règle 0 (comme uBlock : l'inverse binaire).
    final exception = fausseListe(
      ['#player-ads', '.a'],
      {
        'youtube.com': [-1, 1],
      },
    );
    final regle = fausseListe(
      ['#player-ads', '.b'],
      {
        'youtube.com': [0, 1],
      },
    );
    expect(reglesMasquage([exception, regle]), ['.a', '.b']);
  });

  test('ignore les règles qui demandent plus que du CSS', () {
    final liste = fausseListe(
      ['{"selector":".x","tasks":[["has-text","Ad"]]}', '.a'],
      {
        'youtube.com': [0, 1],
      },
    );
    expect(reglesMasquage([liste]), ['.a']);
  });

  test('refuse une liste illisible, ou sans rien pour YouTube', () {
    expect(() => reglesMasquage(['<html>']), throwsA(isA<FiltresInvalides>()));
    expect(() => reglesMasquage(['{"selectors":3}']), throwsA(isA<FiltresInvalides>()));
    expect(
      () => reglesMasquage([
        fausseListe(
          ['.a'],
          {
            'exemple.fr': [0],
          },
        ),
      ]),
      throwsA(isA<FiltresInvalides>()),
    );
  });
}
