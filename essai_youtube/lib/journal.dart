import 'dart:io';

import 'package:flutter/foundation.dart';

/// Ce que l'essai a donné jusqu'ici.
class Bilan {
  const Bilan({this.videos = 0, this.pubs = 0, this.echecs = 0});
  final int videos;
  final int pubs;
  final int echecs;

  Bilan _avec(String type) => Bilan(
    videos: videos + (type == 'video' ? 1 : 0),
    pubs: pubs + (type == 'pub' ? 1 : 0),
    echecs: echecs + (type == 'echec' ? 1 : 0),
  );
}

/// Journal de l'essai, gardé sur cet appareil et envoyé nulle part.
/// Une ligne par événement : `date | type | vidéo | détail`.
class Journal {
  Journal(this.fichier, {DateTime Function()? maintenant}) : _maintenant = maintenant ?? DateTime.now {
    if (!fichier.existsSync()) return;
    for (final ligne in fichier.readAsLinesSync()) {
      final morceaux = ligne.split(' | ');
      if (morceaux.length > 1) bilan.value = bilan.value._avec(morceaux[1]);
    }
  }

  final File fichier;
  final DateTime Function() _maintenant;
  final bilan = ValueNotifier(const Bilan());

  void noter(String type, String id, [String? detail]) {
    final date = _maintenant().toString().substring(0, 19);
    fichier.parent.createSync(recursive: true);
    fichier.writeAsStringSync('${[date, type, id, ?detail].join(' | ')}\n', mode: FileMode.append, flush: true);
    bilan.value = bilan.value._avec(type);
  }
}
