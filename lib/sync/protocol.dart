/// Version du protocole du salon (les messages échangés entre appareils).
///
/// À augmenter à la main, uniquement quand un message change de forme : deux
/// appareils de versions différentes refusent alors de se connecter et
/// proposent la mise à jour, au lieu de se comprendre de travers.
// 2 : liens sans clé TorBox (références, relais obligatoire), message
//     `ready` et démarrage quand tout le monde a ouvert la vidéo.
// 3 : vidéos YouTube (`youtube:<identifiant>`), qu'une version d'avant
//     ouvrirait dans le lecteur de films.
const protocolVersion = 3;
