# Choupiflix 🍿

Une app **Windows et Android** pour regarder à deux des films et des séries via Stremio et TorBox, à distance, avec la lecture **synchronisée**.

- **Catalogue** : celui de Stremio (Cinemeta), avec la recherche, les films et les séries par saison et épisode.
- **Sources** : tes addons Stremio, comme l'addon TorBox ou Torrentio configuré avec TorBox. La lecture se fait en lien direct HTTPS, sans téléchargement de torrent sur l'appareil.
- **Lecteur** : basé sur libmpv. Il lit le MKV, le HEVC et le 4K, permet de choisir la piste audio et les sous-titres (intégrés ou en ligne via OpenSubtitles), de décaler les sous-titres et le son, et propose le plein écran et l'**image dans l'image** (petite fenêtre, sur PC et Android).
- **Salon** : ton PC fait office de serveur ; ta copine le rejoint avec une invitation à coller une seule fois. Le film démarre quand vous l'avez ouvert tous les deux ; lecture, pause et avance rapide sont synchronisées. Les petits écarts sont rattrapés en douceur (vitesse ±5 %), les gros par un saut direct.
- **Séries** : épisode suivant préparé à l'avance, compte à rebours de 10 s à la fin (pour vous deux).
- **Chat et réactions** (❤️ 😂 😮…) qui flottent sur la vidéo.
- **Reprendre** là où vous vous êtes arrêtés, **Ma liste**, et un accueil façon plateforme de streaming, aux couleurs du logo (bleu nuit, terracotta, crème).
- **Lecture en un clic** : la meilleure source est choisie automatiquement.
- **Aucune manipulation à chaque séance** : code fixe, salon ouvert et rejoint automatiquement.
- **Jeu à deux** (onglet « Nous ») : notes à l'aveugle, points, paris, boutique, pacte, stats et souvenirs ; **Swipe** pour choisir quoi regarder.
- **Un seul compte TorBox suffit** : le PC de l'hôte suit le lien de lecture et ne partage que le lien final du fichier, **sans ta clé TorBox**. Si ce n'est pas possible, ou si TorBox refuse la lecture depuis une autre IP, l'invité·e passe par le **relais du PC de l'hôte**.

**Sommaire** : [Installer](#installer) · [Mises à jour](#mises-à-jour) · [1. Addon TorBox](#1-ajouter-ton-addon-torbox-sur-le-pc-de-lhôte) · [2. Tailscale](#2-se-connecter-à-distance--tailscale) · [3. Première fois](#3-première-fois-une-seule-fois) · [4. Trouver quoi regarder](#4-trouver-quoi-regarder) · [5. Regarder ensemble](#5-regarder-ensemble) · [6. Le lecteur](#6-le-lecteur) · [7. Le jeu](#7-le-jeu-onglet--nous-) · [8. Swipe](#8-swipe--choisir-quoi-regarder-onglet--swipe-) · [9. X-Ray](#9-x-ray-à-la-pause-et-dans-le-swipe) · [10. Réglages](#10-réglages) · [Si quelque chose ne va pas](#si-quelque-chose-ne-va-pas) · [Pour développer](#pour-développer)

## Installer

Les deux versions sont dans l'onglet **Releases** → **« Choupiflix — dernière version »** (publiées automatiquement à chaque nouvelle version de la branche `main`) :

| Appareil | Fichier | Installation |
|---|---|---|
| PC Windows | `choupiflix-windows.zip` | Dézipper (par ex. dans `Documents\Choupiflix`) puis lancer `Choupiflix.exe`. |
| Android | `choupiflix.apk` | Ouvrir le fichier sur le téléphone et autoriser « Installer des applis inconnues ». |

> Au premier lancement d'un salon, **Windows demande d'autoriser l'accès réseau** : coche « Réseaux privés » **et** « Réseaux publics », puis Autoriser. Windows range parfois la connexion Tailscale parmi les réseaux publics ; Choupiflix, lui, refuse tout appareil qui ne passe pas par Tailscale (sauf le réseau de la maison si tu l'autorises, voir Réglages → Avancé).
> **Ensuite, plus besoin de revenir ici** : Choupiflix se met à jour tout seul (voir « Mises à jour » plus bas).

## Mises à jour

Toutes les 3 heures, Choupiflix regarde s'il existe une nouvelle version. Si oui, une fenêtre **« Quoi de neuf »** liste les changements depuis ta version :

- **Mettre à jour** : le fichier est téléchargé puis vérifié (taille et empreinte SHA-256).
  - **Android** : l'installeur du système s'ouvre, il suffit de confirmer. La première fois, Android demande d'autoriser « Installer des applis inconnues » pour Choupiflix.
  - **Windows** : Choupiflix se ferme, remplace ses fichiers et redémarre tout seul (moins d'une minute). Si la copie échoue, l'ancienne version est remise en place. Le journal est dans `%TEMP%\choupiflix-update.log` (détails : [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md#mises-à-jour-windows)).
- **Plus tard** : cette version ne sera plus proposée en fenêtre, mais reste disponible dans **Réglages → Mise à jour**.

Sur Windows, Choupiflix ne s'ouvre qu'**une seule fois** : relancer l'app ramène la fenêtre déjà ouverte au premier plan.

La fenêtre n'apparaît **jamais pendant une vidéo**. Sur le PC de l'hôte, elle prévient que l'invité·e sera déconnecté·e le temps du redémarrage (puis se reconnectera tout·e seul·e). Tes données (points, notes, réglages, « Reprendre ») ne sont pas touchées.

Si les deux appareils n'ont pas la même version du salon, ils refusent de se connecter et un **bandeau orange** dit lequel doit se mettre à jour.

> **Android, une seule fois** : les anciennes versions étaient signées avec une clé jetable. Pour passer à la clé de Choupiflix, il faut désinstaller l'app puis installer la nouvelle version (l'app te le dit). Les points et le jeu sont sur le PC et ne sont pas perdus ; l'invitation est à recoller.

## 1. Ajouter ton addon TorBox (sur le PC de l'hôte)

1. Récupère l'URL de ton addon :
   - **Torrentio + TorBox** (recommandé) : sur torrentio.strem.fun/configure, choisis TorBox, colle ta clé API, puis copie le lien du bouton « Install » (ou de la page Stremio Web qui s'ouvre).
   - **Depuis Stremio** : Addons → ton addon → bouton de partage, pour copier l'URL du manifeste.
2. Dans Choupiflix → **Réglages** → *Addons Stremio* : colle l'URL (`https://…/manifest.json` ou `stremio://…`) puis **Ajouter**.

L'URL contient ta clé TorBox, et Torrentio la met aussi dans **chaque lien de lecture** (`/resolve/torbox/<clé>/…`). Elle reste **uniquement sur le PC de l'hôte** :

- la liste des sources envoyée à l'invité·e contient des références, pas les liens ;
- au lancement, le PC de l'hôte suit la redirection et ne partage que le lien final du fichier (sans la clé) ; sinon l'invité·e lit via le relais ;
- le journal de diagnostic masque les clés (`/resolve/torbox/•••/`), on peut le copier et l'envoyer sans risque.

**L'invité·e n'a pas besoin d'addon** : quand le salon est ouvert, c'est le PC de l'hôte qui cherche les sources pour elle (avec ton addon). Son propre addon ne sert que si elle regarde seule, sans salon.

### Tout est gardé sur le PC de l'hôte

L'appareil de l'invité·e stocke et calcule le moins possible :

- **Sources** cherchées par le PC de l'hôte (voir plus haut).
- **« Reprendre » et « Ma liste »** : une copie est sauvegardée sur le PC de l'hôte (`choupiflix-sauvegarde-….json`) à chaque changement. Si son appareil est réinitialisé ou l'app réinstallée, tout revient à la connexion suivante. Elle garde une petite copie locale pour regarder hors connexion.
- **Journal de diagnostic** : envoyé tout seul au PC de l'hôte quand le salon est ouvert. Réglages → Diagnostic → **Copier le journal de …** sur le PC de l'hôte, sans rien lui demander.
- Jeu, votes du swipe, fiches TMDB, X-Ray : déjà calculés et gardés sur le PC de l'hôte.

### Sauvegardes du jeu

Tout votre historique (points, notes, paris, frise…) est dans `choupiflix-jeu.json`, sur le PC de l'hôte.

- **Une copie datée par jour** dans le dossier `choupiflix-jeu-sauvegardes/`, à côté (les 7 derniers jours sont gardés).
- **Fichier abîmé** : il est mis de côté sous un nom daté (jamais écrasé), la dernière copie lisible est rechargée et un message te le dit.
- Réglages → **Sauvegardes du jeu** : **Exporter l'historique** (dans Téléchargements) ou **Revenir à une sauvegarde** (l'historique actuel est d'abord gardé à côté).
- Le **mode test** a son propre fichier et ne fait aucune copie : il ne touche jamais à ces sauvegardes.

## 2. Se connecter à distance : Tailscale

Tailscale crée un réseau privé chiffré entre vos deux appareils, sans rien configurer sur la box. C'est gratuit.

1. Crée un compte sur **tailscale.com** et installe Tailscale sur **ton PC**.
2. Ta copine installe **Tailscale** sur son téléphone ou son PC. Deux possibilités :
   - elle se connecte avec **ton** compte ;
   - avec son propre compte, tu lui **partages ton PC** : console Tailscale → *Machines* → ton PC → *Share*.
3. L'adresse Tailscale de ton PC commence par `100.` et s'affiche dans l'onglet **Salon** une fois le salon créé.

Sur PC, **Choupiflix lance et connecte Tailscale tout seul** à l'ouverture (désactivable dans Réglages → Tailscale). Il faut seulement l'avoir installé et s'être connecté une fois à son compte.

**Utilise toujours Tailscale.** Le salon refuse d'ailleurs les appareils qui n'y passent pas : seul le réseau de la maison peut être autorisé en plus (Réglages → Avancé → **Accepter le réseau local**). N'ouvre pas le port du salon sur ta box (redirection de port) : le salon n'est pas chiffré et n'est protégé que par un code de 6 caractères. Tailscale chiffre la connexion et ne laisse entrer que vos appareils.

## 3. Première fois (une seule fois)

1. **Sur le PC** : au premier lancement, entre ton prénom et choisis **« J'accueille la séance »**.
2. Ouvre **Regarder ensemble** (la pastille en haut à droite) → **Copier l'invitation**, et envoie le message à ton invité·e.
3. **Sur son appareil** : prénom → **« Je rejoins quelqu'un »** → **Coller l'invitation reçue**.

C'est tout. Ensuite il n'y a **plus rien à faire** :

- le code du salon **ne change jamais** ;
- le PC **ouvre le salon tout seul** au lancement de l'app ;
- l'invité·e **se connecte toute seule** dès que le PC est en ligne, et **se reconnecte** en cas de coupure.

## 4. Trouver quoi regarder

### Accueil

En haut de l'écran : **Accueil**, **Films**, **Séries**, **Ma liste**, **Swipe** et **Nous**, la loupe (**Recherche**), ton solde de points (🪙), la pastille du salon (*Salon ouvert*, *Avec …*, *Connexion…*) et les **Réglages**.

L'accueil met en avant un titre (avec **Lecture** et **Plus d'infos**), puis des rangées :

- **Reprendre** : ce que vous avez commencé, avec le temps restant (« Reste 42 min ») ; pour une série terminée d'épisode, c'est l'**épisode suivant** qui est proposé. Le menu d'une carte permet de la **retirer de « Reprendre »** (annulable avec Ctrl+Z).
- **Vos matchs 💞** : les titres que vous avez aimés tous les deux dans le Swipe.
- **Ma liste**, **Films tendances**, **Séries tendances**, **Les mieux notés**, puis des rangées par genre (Comédies, Frissons, Science-fiction, Séries policières…).

### Films, Séries et Ma liste

- **Films** et **Séries** : les titres populaires, avec des **filtres par genre** (Action, Comédie, Drame, Horreur, Policier, Romance, Science-fiction, Thriller, Animation, Documentaire, Famille…).
- **Ma liste** : tout ce que vous avez mis de côté.
- **Recherche** (la loupe) : tape au moins 2 lettres ; films et séries ensemble.

### La fiche d'un film ou d'une série

- Le fond prend la **couleur dominante de l'affiche** ; la ligne d'infos donne l'année, les genres et la **durée** (par épisode et nombre de saisons pour une série).
- **Lecture** (ou **Reprendre S1:É3** là où vous en étiez), **Recommencer** pour repartir du début, **Ajouter à Ma liste** / **Retirer de Ma liste**.
- **Sources** : pour choisir la version à la main (voir plus bas).
- **Pacte** (séries) : voir « Le jeu ».
- **Séries** : les épisodes sont rangés par **saison** (pastilles), avec les épisodes déjà vus marqués et les **bonus** à part. Un clic sur un épisode le lance ; son bouton **Sources** permet de choisir sa version. Sur PC, les épisodes sont **à droite** des infos.
- En salon, la fiche rappelle que la vidéo **se lancera aussi chez l'autre**.

### Le choix de la source

Un appui sur **Lecture** choisit tout seul la meilleure source, dans cet ordre : **déjà prête chez TorBox** (démarre tout de suite), pas de version « caméra », **en français** (VF, TRUEFRENCH, MULTI) si tu l'as demandé, puis la **qualité** choisie dans les Réglages (1080p, 4K ou 720p).

La fenêtre **Sources** montre tout ce que ton addon propose :

- pour chaque source : la qualité, la langue, **Instantanée** ou **À télécharger**, la taille et le nom exact du fichier ; **Recommandée** marque celle que l'app aurait choisie, **Peut être illisible** prévient d'un format à risque ;
- pour une série : sur PC, les saisons et les épisodes à gauche et les sources de l'épisode choisi à droite ; sur téléphone, saisons et épisodes en pastilles ;
- **Même version** : la version choisie (même équipe de publication) passe en priorité pour les épisodes suivants de la série.

## 5. Regarder ensemble

### Le salon

La pastille en haut à droite ouvre **Regarder ensemble** :

- **Sur le PC de l'hôte** : **Ouvrir le salon** / **Fermer le salon**, l'**adresse Tailscale** du PC (avec un bouton **Installer Tailscale** s'il manque), le **code du salon** (il ne change jamais) et **Copier l'invitation**.
- **Sur l'appareil de l'invité·e** : **Coller l'invitation** (une seule fois), puis **Rejoindre** ; ensuite la connexion est automatique, et **Réessayer** relance tout de suite si le PC vient de s'allumer. On peut aussi saisir l'adresse à la main.
- **Dans le salon** : qui est là, ce qui a été lancé et par qui. **Quitter le salon** pour regarder seul·e.

### Une séance

1. Choisis un film ou un épisode, puis **Lecture** : la vidéo s'ouvre **chez vous deux**.
2. Elle **démarre toute seule dès que vous l'avez ouverte tous les deux** (pas de clic en plus). Si l'un appuie sur Lecture pendant que l'autre charge encore, le salon l'attend. Au bout de 45 s (20 s en cours de film), il part sans celui qui charge encore, mais **jamais si personne n'est prêt**.
3. Chacun peut mettre en pause, reprendre ou avancer : l'autre suit. Les petits écarts sont rattrapés en douceur (vitesse ±5 %), les gros par un saut.
4. Si quelqu'un charge en pleine lecture (connexion lente), **tout le monde s'arrête au même endroit** et repart ensemble.
5. Le badge en haut du lecteur indique l'état : **Synchro** (vert, avec le nombre de personnes), *Attente de… / Rattrapage…* (orange) ou *Décalé* (rouge).
6. En pause, « **Mis en pause par …** » s'affiche en grand au-dessus du bouton lecture (« Toi » si c'est toi).
7. **Fin d'épisode** : « Épisode suivant dans 10 s » avec **Maintenant** et **Annuler**, pour vous deux. Le compte s'arrête en pause et tant que l'un de vous a l'écran « Noter » ouvert. La source du suivant est cherchée à l'avance, dans la même version, pour un lancement quasi immédiat. Un bouton **Épisode suivant** apparaît aussi vers la fin.
8. **Quitter le lecteur** pendant la lecture met le salon en pause : vous restez au même endroit.

**Reprendre un autre jour** : la position est enregistrée toutes les 10 secondes. La rangée **Reprendre** de l'accueil relance le film au bon endroit, ou l'épisode suivant d'une série.

### Discussion et réactions

- **Discussion** (bulle en haut du lecteur, avec le nombre de messages non lus) : à droite de la vidéo sur PC, par-dessus sur téléphone. Les arrivées, départs et lancements s'y affichent aussi.
- **Réactions** ❤️ 😂 😮 😢 🔥 👏 : elles **flottent sur la vidéo** chez vous deux.

## 6. Le lecteur

- **Barre de progression** : le temps sous la souris au survol (et sous le doigt quand on glisse), et la partie déjà chargée.
- **Reculer / avancer de 10 s**, **lecture/pause**, **volume** (gardé d'une fois à l'autre, avec coupure du son).
- **Plein écran** : bouton, `F` ou double-clic sur PC ; automatique sur téléphone.
- **♡ Moment préféré** (en salon) : marque l'instant ; si vous le marquez tous les deux à moins de 30 s d'écart, c'est un **moment partagé**. Ils apparaissent dans la frise et les souvenirs.
- **Noter** : voir « Le jeu ».
- **X-Ray** à la pause : voir plus bas.

### Pistes et réglages (icône sous-titres)

- **Audio** : choix de la piste (langue, format).
- **Sous-titres** : ceux du fichier, **Désactivés**, ou **Sous-titres en ligne (OpenSubtitles…)** proposés par tes addons. Les sous-titres en image (PGS de Blu-ray) sont signalés « en image ».
- **Décalage des sous-titres** et **décalage du son** : par 0,1 s ou 0,5 s ; un appui sur la valeur remet à 0. Remis à zéro à chaque nouvelle vidéo.
- **Taille des sous-titres** (gardée d'une fois à l'autre).
- **Lire via le PC de l'hôte** (invité·e) : passe par le relais si le lien direct ne marche pas chez toi.

### Image dans l'image (petite fenêtre)

- **Sur PC**, avec le bouton du lecteur, comme dans Firefox : la vidéo seule, dans une petite fenêtre sans barre, au premier plan, en bas à droite.
  - On la **fait glisser** pour la déplacer et on **tire un bord ou un coin** pour l'agrandir (le format de la vidéo est gardé).
  - Au survol : **reculer de 10 s**, lecture/pause, **avancer de 10 s**, la progression et **Agrandir** (ou double-clic) pour revenir.
  - Les raccourcis clavier marchent aussi dans la petite fenêtre.
- **Sur Android** : en quittant l'app pendant la lecture (bouton Accueil), ou avec le bouton du lecteur. La petite fenêtre a **reculer de 10 s**, lecture/pause et **avancer de 10 s**.
- **Écran verrouillé (Android)** : les commandes de lecture (reculer, lecture/pause, avancer, épisode suivant) apparaissent sur l'écran verrouillé et dans les notifications. Android 13 et plus demande l'autorisation une fois.

### Raccourcis clavier

- Lecteur (PC) : `Espace` ou `K` lecture/pause · `←` / `→` −10 s / +10 s · `F` ou double-clic plein écran · `Échap` sortie du plein écran.
- Partout dans l'app : `Tab` / `Maj+Tab` passe d'un élément à l'autre (un anneau blanc montre où l'on est), `Entrée` ou `Espace` ouvre. `Ctrl+Z` annule la dernière action réversible (ajout ou retrait de « Ma liste », retrait de « Reprendre », suppression d'un addon, dernier vote du Swipe), comme le bouton **Annuler** du message qui s'affiche en bas. Les actions qu'on ne peut pas annuler demandent d'abord une confirmation.

## 7. Le jeu (onglet « Nous »)

Le jeu se joue **à deux**. Un appareil en plus (une tablette…) demande « Qui utilise cet appareil ? » et reprend le profil choisi. Si un 3ᵉ profil existe déjà, un bandeau dans « Nous » permet de le rattacher au bon joueur (**Corriger**).

- **Frise** : tout ce que vous avez regardé ensemble jusqu'au bout (épisodes et films), avec l'affiche, la date, la note et le commentaire de chacun, et vos moments préférés.
- **Note à l'aveugle** : en pause vers la fin d'un épisode ou d'un film vu ensemble (90 %), un bouton **Noter** apparaît à droite au-dessus de la barre de lecture. Chacun note sur 5 (+ commentaire). La note de l'autre reste cachée jusqu'à ce que vous ayez voté tous les deux ; badge « Gros désaccord » à 3 points d'écart.
- **Points** : 100 au départ, +10 chacun par épisode vu ensemble jusqu'au bout, +5 pour avoir noté. Un appui sur ton solde (🪙 en haut de l'écran) montre les deux soldes et tout l'historique.
- **Paris** : à la fin d'un épisode, chacun **écrit ses paris** sur l'épisode suivant (3 max) et choisit à quel point c'est probable (de « Peu probable » ×6,7 à « Très probable » ×1,2). Mise 5-50 ; les choix restent secrets jusqu'au lancement de l'épisode suivant. L'auteur peut retirer son pari tant qu'il est ouvert. À la fin de l'épisode visé : « Réalisé » ou « Pas réalisé » ; en cas de désaccord, on en discute, on peut changer sa réponse, ou annuler le pari (mises rendues). Aucune IA, aucun coût.
- **Boutique** : chacun vend des faveurs à l'autre (massage, choisir la prochaine série…), de 10 à 500 points, avec un stock limité ou illimité ; **Mes offres** pour les créer, modifier ou supprimer. Un achat crée un **bon** : l'acheteur peut le réclamer (**Je réclame mon bon**, une relance par jour au plus), il passe « En retard » après 7 jours, et les points vont au vendeur une fois le bon **honoré et confirmé** (il rejoint alors vos souvenirs). **Joker solo** : 100 points, pour regarder seul·e un épisode sous pacte strict.
- **Pacte « ensemble »** (bouton 🤝 sur la fiche d'une série) : vous promettez de regarder les nouveaux épisodes à deux. **Strict** : impossible de lancer seul·e un épisode pas encore vu ensemble, sauf avec un joker. **Souple** : possible, mais l'autre est prévenu·e et cette « trahison » coûte 30 points. Revoir seul·e un épisode déjà vu ensemble reste libre. L'autre reçoit une pop-up avec l'affiche de la série pour **Accepter**, **Refuser** ou répondre **Plus tard** (seuls ces boutons la ferment) ; le bandeau « … te propose un pacte » a aussi un bouton **Répondre**, et la fiche de la série permet de répondre à tout moment. On peut annuler sa proposition, et proposer d'y mettre fin plus tard.
- **Stats** : rangées en 6 sections, « depuis le début » ou « cette année » (ouvert sur l'année en décembre) :
  - **Visionnage** : temps de lecture ensemble, épisodes vus, séries terminées, record de binge, semaines d'affilée, soir préféré, heure moyenne, série la plus vite terminée ;
  - **Notes** : compatibilité, note moyenne, plus gros désaccord, épisode le mieux noté, série qui s'est effondrée ;
  - **Paris** : « Madame Irma » (paris gagnés), le plus téméraire (mise moyenne), plus grosse cote gagnée, série la plus imprévisible ;
  - **Boutique** : points gagnés et dépensés, bons à honorer, délai moyen, article le plus acheté ;
  - **Pacte** : taux de fidélité, jokers et trahisons ;
  - **Swipe** : taux de match, matchs regardés, votes et coups de cœur, « Vos goûts à deux ».
  Plus le **classement des séries**. Une séance regroupe les lectures à moins de 30 min d'écart ; une soirée, les séances à moins de 2 h.
- **Souvenirs** : « Votre histoire » (première séance, paliers de 10, 50, 100 heures ensemble puis toutes les 100 heures…), cartes des **séries terminées** (meilleur épisode, meilleur parieur, moments préférés) et moments préférés.
- **Notifications** (dans « Nous ») : ce qui s'est passé de votre côté du jeu (pari proposé ou retiré, pacte proposé ou accepté, bon acheté, réclamé ou honoré, joker utilisé, moment partagé, swipes hors ligne…), avec le nombre de non lues.
- **Historique des points** : chaque gain et chaque dépense, le solde étant leur somme.

Rien à configurer. Toutes les données du jeu sont gardées sur le PC de l'hôte (`choupiflix-jeu.json`), et toutes les valeurs (points, cotes, limites…) sont réglables dans `lib/game/config.dart`.

## 8. Swipe : choisir quoi regarder (onglet « Swipe »)

Chacun de son côté, on fait défiler des cartes de films et de séries : **← Non**, **→ Oui**, **↑ Coup de cœur**, **↓ Déjà vu** (au clavier, en glissant la carte ou avec les boutons ; Ctrl+Z annule). Un clic sur la carte ouvre le X-Ray (résumé, distribution).

Sur PC (fenêtre assez large), la **fiche X-Ray de la carte du dessus est affichée à droite** : résumé, durée, note, sortie, genres et distribution, pour savoir ce qu'on swipe. Le fond prend la **couleur dominante de l'affiche** et change à chaque carte. Sur téléphone, un appui sur la carte ouvre le X-Ray.

- **Les votes sont secrets** : ils restent sur le PC de l'hôte, l'autre ne les voit jamais.
- **Match 💞** quand vous dites oui (ou coup de cœur) tous les deux : une pop-up chez vous deux, avec « Regarder maintenant » ou « Plus tard » (le titre va dans la rangée « Vos matchs » de l'Accueil). Les matchs arrivés pendant votre absence s'annoncent à l'ouverture.
- **Les cartes sont classées selon vos goûts à deux** (voir la fin de cette section). Ce que vous avez déjà vu ensemble, déjà matché ou déjà refusé (pendant 60 jours) disparaît. Les titres que l'autre a aimés se glissent dans vos 10 premières cartes, pour matcher plus vite.
- **Filtres** (à chacun les siens) : films ou séries, genre, moins de 2 h.
- **Mes likes** : la liste de tes Oui et Coups de cœur (toi seul·e la vois), avec « Match » quand l'autre a dit oui aussi.
- **Swiper sans connexion** : l'appareil garde les 80 prochaines cartes. Sans salon (PC de l'hôte éteint, pas de réseau…), on continue à swiper ; les votes partent tout seuls à la connexion suivante, les matchs s'annoncent à ce moment-là et l'autre reçoit « … a swipé N titres hors ligne : à ton tour ! » (sans savoir lesquels ni comment).
- **Stats → Swipe** : taux de match, matchs regardés, votes de chacun, et « Vos goûts à deux ».

Les cartes sont choisies sur le PC de l'hôte selon vos goûts à tous les deux (notes, votes, listes, fiches TMDB) : le détail est dans [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md#swipe--lalgo-des-cartes).

## 9. X-Ray (à la pause et dans le Swipe)

Quand on met pause, un panneau **X-Ray** glisse en haut à gauche : résumé de l'épisode ou du film, réalisateur (ou créateurs d'une série), note TMDB et IMDb, durée, sortie, genres, et les **acteurs avec leur personnage** (« Voir les N acteurs » pour la liste complète, invités de l'épisode compris). Un clic sur un acteur ouvre sa fiche : photo, date et lieu de naissance, biographie, **films connus** qu'on peut ouvrir directement. Il se masque à la reprise.

Il faut une **clé TMDB gratuite**, seulement sur le PC de l'hôte : themoviedb.org → Paramètres → API, puis Choupiflix → Réglages → X-Ray → coller la clé → **Vérifier**. L'invité·e profite du X-Ray sans rien configurer (les infos passent par le PC de l'hôte, la clé ne quitte pas son PC). Désactivable dans Réglages → X-Ray.

## 10. Réglages

- **Profil** : ton prénom.
- **Regarder ensemble** : le rôle de l'appareil (**J'accueille**, **Je rejoins** ou **Seul·e**) ; sur le PC de l'hôte, **Ouvrir le salon au lancement** et le **code du salon** (**Changer** oblige à renvoyer l'invitation) ; chez l'invité·e, **Rejoindre automatiquement** et **Lire via le PC de l'hôte**.
- **Tailscale** (PC) : **Lancer Tailscale automatiquement** à l'ouverture.
- **X-Ray** : **Afficher le X-Ray à la pause**, et la **clé TMDB** (**Vérifier**), seulement sur le PC de l'hôte.
- **Lecture** : **qualité choisie automatiquement** (1080p recommandé, 4K si disponible, 720p pour une connexion lente) et **Privilégier le français**.
- **Addons Stremio** : la liste de tes addons (clés masquées), **Ajouter** une URL, retirer un addon (annulable).
- **Vidéo** (PC) : **décodage vidéo** — Compatible (recommandé), Direct (plus léger) ou Logiciel (dernier recours si l'app se ferme à l'ouverture d'un film). Prend effet au prochain lancement.
- **Lancement** : **Animation au lancement** (les deux choupis sous leur plaid, 3 s, un clic la passe) et **Avec le son**.
- **Sauvegardes du jeu** : **Exporter l'historique** et **Revenir à une sauvegarde…** (voir plus haut).
- **Mode test** : voir juste en dessous.
- **Mise à jour** : la version installée, **Rechercher une mise à jour**.
- **Diagnostic** : **Copier le journal**, l'effacer ; sur le PC de l'hôte, **Copier le journal de …** pour celui de l'invité·e.
- **Avancé** : **port du salon** (8642 par défaut) et, sur le PC de l'hôte, **Accepter le réseau local** (désactivé : seuls les appareils passant par Tailscale entrent).

### Mode test (essayer sans toucher à vos vraies données)

Réglages → **Mode test** → *Activer le mode test*. L'appareil ouvre un salon d'essai rien qu'à lui, avec ses propres points, notes, paris, pactes, « Reprendre » et « Ma liste ». Les vraies données ne sont ni lues ni modifiées, et le vrai salon est mis de côté le temps des essais (sur le PC de l'hôte, l'invité·e est déconnecté·e jusqu'à la sortie du mode test).

- Un **partenaire test** est toujours considéré comme présent : tout compte comme « vu ensemble ».
- Le bandeau jaune en haut de l'écran rappelle qui tu joues : **Jouer le partenaire** pour accepter un pacte, noter à sa place ou répondre à ses paris, puis **Redevenir moi**.
- **Effacer les données de test** (dans Réglages) repart de zéro, sans jamais toucher à vos vraies sauvegardes. **Quitter** retrouve le vrai salon et toutes vos données.
- Pour le X-Ray en mode test sur une tablette, colle aussi une clé TMDB dans Réglages → X-Ray (dans le vrai salon, celle de l'hôte suffit).

## Si quelque chose ne va pas

### L'invité·e n'arrive pas à rejoindre le salon

L'app réessaie toute seule toutes les 8 secondes et dit ce qui bloque :

- **« Ton Tailscale n'est pas connecté »** : sur son PC, Choupiflix relance Tailscale tout seul (au plus une fois par minute) si « Lancer Tailscale automatiquement » est coché. S'il demande de se reconnecter au compte, ouvrir Tailscale près de l'horloge.
- **« Cet appareil ne trouve pas le PC de l'hôte »** : sur une tablette ou un téléphone, ouvrir l'app Tailscale et vérifier qu'elle est connectée.
- **« Le PC de l'hôte n'est pas connecté à Tailscale »** : le PC de l'hôte est éteint, en veille, ou Tailscale y est fermé.
- **« Le PC de l'hôte refuse cet appareil : la connexion ne passe pas par Tailscale »** : l'invitation contient une adresse de la maison (`192.168.…`) au lieu de l'adresse Tailscale (`100.…`). Ouvrir Tailscale, puis recoller une invitation copiée sur le PC de l'hôte. Ou, sur le PC de l'hôte : Réglages → Avancé → **Accepter le réseau local**.
- **« Le PC de l'hôte répond, mais pas le salon sur le port … »** : Choupiflix est fermé sur le PC de l'hôte, ou le port du salon a changé (Réglages → Avancé). Dans ce cas : **Copier l'invitation** sur le PC de l'hôte, puis **Coller l'invitation** chez l'invité·e.

Le journal note à chaque fois l'adresse et le port essayés, et ce que disait Tailscale.

### La vidéo ne se lance pas chez l'invité·e

Avec un seul compte TorBox, il arrive que TorBox refuse une 2ᵉ lecture depuis une autre IP. L'app bascule alors **automatiquement** sur le relais : le PC de l'hôte télécharge le film et le renvoie à l'invité.

Tu peux aussi forcer le relais : lecteur → icône sous-titres → **Lire via le PC de l'hôte**, ou dans Réglages. Le relais demande environ **8 à 15 Mb/s en upload** chez l'hôte pour du 1080p, et davantage pour la 4K.

### Ce que le lecteur corrige tout seul

- **Son illisible** (TrueHD de certains Blu-ray) : passage tout seul à une autre piste audio, dans la même langue si possible.
- **Sous-titres en image** (PGS de Blu-ray, non gérés par le lecteur) : passage à d'autres sous-titres dans la même langue, sinon désactivés. Ils sont signalés « en image » dans la liste des pistes.
- **Casque ou enceinte changé** (Windows) : le son est rechargé au lieu de couper.
- **Lien qui ne répond pas** (serveur TorBox lent) : deux nouvelles tentatives au même endroit, puis passage automatique à la source suivante (même version si possible), au même endroit, pour vous deux. Aussi pour une vidéo bloquée en chargement 90 s ou coupée en route. Au plus 3 changements par vidéo. Un lien qui ne donne rien en 25 s est abandonné tout de suite (relais pour l'invité·e, autre source pour l'hôte).
- **Reconnexion au salon** (Wi-Fi qui saute) : la vidéo n'est plus rechargée depuis le début, on se recale juste ; le salon attend celle qui recharge.

### Sous-titres décalés

Fréquent avec les sous-titres en ligne : lecteur → icône sous-titres → **Décalage des sous-titres** (« + » s'ils arrivent trop tôt, « − » trop tard). Le son se règle de la même façon.

### Envoyer le journal

Réglages → **Diagnostic** → **Copier le journal**, puis colle-le dans un message. Les clés y sont masquées, il peut être envoyé sans risque. Sur le PC de l'hôte, **Copier le journal de …** récupère aussi celui de l'invité·e, sans rien lui demander.

## Pour développer

Installation des outils, publication, rangement du code et fonctionnement technique : [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md). Règles de travail : [CLAUDE.md](CLAUDE.md).
