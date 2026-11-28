# Watch Party

Une app **Windows et Android** pour regarder à deux des films et des séries via Stremio et TorBox, à distance, avec la lecture **synchronisée**.

- **Catalogue** : celui de Stremio (Cinemeta), avec la recherche, les films et les séries par saison et épisode.
- **Sources** : tes addons Stremio, comme l'addon TorBox ou Torrentio configuré avec TorBox. La lecture se fait en lien direct HTTPS, sans téléchargement de torrent sur l'appareil.
- **Lecteur** : basé sur libmpv. Il lit le MKV, le HEVC et le 4K, permet de choisir la piste audio et les sous-titres (intégrés ou en ligne via OpenSubtitles) et propose le plein écran.
- **Salon** : ton PC fait office de serveur. Ta copine entre l'adresse et le code du salon. Lecture, pause et avance rapide sont synchronisées. Les petits écarts sont rattrapés en douceur (vitesse ±5 %), les gros par un saut direct.
- **Chat et réactions** (❤️ 😂 😮…) qui flottent sur la vidéo.
- **Un seul compte TorBox suffit** : l'invité reçoit le lien de l'hôte. Si TorBox refuse la lecture depuis une autre IP, l'app passe automatiquement par le **relais du PC de l'hôte**.

## Installer

À chaque push, GitHub Actions construit les deux versions. Elles sont dans l'onglet **Releases** → **« Watch Party — dernière version »** :

| Appareil | Fichier | Installation |
|---|---|---|
| PC Windows | `watch-party-windows.zip` | Dézipper (par ex. dans `Documents\Watch Party`) puis lancer `watch_party.exe`. |
| Android | `watch-party.apk` | Ouvrir le fichier sur le téléphone et autoriser « Installer des applis inconnues ». |

> Au premier lancement d'un salon, **Windows demande d'autoriser l'accès réseau** : coche « Réseaux privés » **et** « Réseaux publics », puis Autoriser.
> Les APK sont signés avec une clé de développement : si une mise à jour refuse de s'installer, désinstalle d'abord l'ancienne version.

## 1. Ajouter ton addon TorBox (sur le PC de l'hôte)

1. Récupère l'URL de ton addon :
   - **Addon TorBox officiel** : sur le site de TorBox, ouvre la page de configuration Stremio et copie le lien d'installation.
   - **Torrentio + TorBox** : sur la page de configuration de Torrentio, choisis TorBox, colle ta clé API puis copie le lien.
   - **Depuis Stremio** : Addons → ton addon → bouton de partage, pour copier l'URL du manifeste.
2. Dans Watch Party → **Réglages** → *Addons Stremio* : colle l'URL (`https://…/manifest.json` ou `stremio://…`) puis **Ajouter**.

L'URL contient ta clé TorBox. Elle reste **uniquement sur ton appareil** et n'est jamais envoyée à l'invité : celui-ci reçoit seulement le lien de lecture du film.

## 2. Se connecter à distance : Tailscale (recommandé)

Tailscale crée un réseau privé chiffré entre vos deux appareils, sans rien configurer sur la box. C'est gratuit.

1. Crée un compte sur **tailscale.com** et installe Tailscale sur **ton PC**.
2. Ta copine installe **Tailscale** sur son téléphone ou son PC. Deux possibilités :
   - elle se connecte avec **ton** compte ;
   - avec son propre compte, tu lui **partages ton PC** : console Tailscale → *Machines* → ton PC → *Share*.
3. L'adresse Tailscale de ton PC commence par `100.` et s'affiche dans l'onglet **Salon** une fois le salon créé.

**Sans Tailscale**, tu peux rediriger le port **8642** (TCP) de ta box vers ton PC et donner ton IP publique. Cela ne fonctionne pas derrière un CGNAT, ce qui arrive avec certains opérateurs et en 4G.

## 3. Lancer une séance

**Toi, sur le PC :**
1. Onglet **Salon** → **Créer le salon**. Un code (ex. `K7P2QX`) et ton adresse Tailscale s'affichent.
2. Envoie-lui l'adresse et le code.

**Elle, sur son téléphone ou son PC :**
1. Onglet **Salon** → entre l'adresse (ex. `100.101.102.103`) et le code → **Rejoindre**.

**Ensuite :**
1. **Catalogue** → choisis un film ou un épisode → **Choisir une source** → touche une source (par ex. 1080p MULTI).
2. Le film s'ouvre **chez vous deux**. Chacun peut mettre en pause, reprendre ou avancer : l'autre suit.
3. Le badge en haut du lecteur indique l'état : **Synchro** (vert), *Rattrapage…* (orange) ou *Décalé* (rouge).

Raccourcis sur PC : `Espace` lecture/pause · `←` / `→` −10 s / +10 s · `F` ou double-clic plein écran · `Échap` sortie du plein écran.

### Si la vidéo ne se lance pas chez l'invité

Avec un seul compte TorBox, il arrive que TorBox refuse une 2ᵉ lecture depuis une autre IP. L'app bascule alors **automatiquement** sur le relais : le PC de l'hôte télécharge le film et le renvoie à l'invité.

Tu peux aussi forcer le relais : lecteur → icône sous-titres → **Lire via le PC de l'hôte**, ou dans Réglages. Le relais demande environ **8 à 15 Mb/s en upload** chez l'hôte pour du 1080p, et davantage pour la 4K.

## Développement

```bash
flutter pub get
flutter test            # tests de la synchro et du relais
flutter run -d windows  # ou : flutter run (téléphone Android branché)
```

Architecture :

| Fichier | Rôle |
|---|---|
| `lib/sync/sync_server.dart` | Serveur du salon (WebSocket `/ws` et relais `/stream`), intégré à l'app |
| `lib/sync/sync_client.dart` | Connexion au salon et estimation du décalage d'horloge |
| `lib/room_controller.dart` | Lecteur, application de l'état partagé, correction de dérive |
| `lib/services/addons.dart` | Protocole des addons Stremio (catalogue, métadonnées, sources, sous-titres) |
| `lib/ui/` | Écrans : Salon, Catalogue, détail et sources, Réglages, Lecteur |

Protocole (JSON sur WebSocket) : `hello` → `welcome{state, chat}`, puis `load` / `play` / `pause` / `seek` → `state` diffusé à tous. Il y a aussi `chat`, `reaction`, `status{buffering}` et `ping`/`pong` pour l'horloge. La position partagée vaut `position + (maintenant_serveur − updatedAt)` pendant la lecture.
