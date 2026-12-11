/// Version du protocole du salon (les messages échangés entre appareils).
///
/// À augmenter à la main, uniquement quand un message change de forme : deux
/// appareils de versions différentes refusent alors de se connecter et
/// proposent la mise à jour, au lieu de se comprendre de travers.
const protocolVersion = 1;
