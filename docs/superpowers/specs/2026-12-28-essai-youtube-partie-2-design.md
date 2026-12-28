# Essai YouTube (partie 2) : commander la vidéo

Suite de [la partie 1](2026-12-28-essai-youtube-design.md), dans la même app d'essai. But : prouver que la synchro
de Choupiflix peut piloter une page YouTube, avant d'y toucher (partie 3).

- **Commandes** : lecture, pause, avance, vitesse, sur l'élément vidéo de la page.
- **État** : la page envoie quatre fois par seconde, et à chaque changement, position, durée, lecture, chargement,
  vitesse et identifiant, avec l'heure de la mesure.
- **Position** : estimée entre deux envois (`position + temps écoulé × vitesse`). Sans nouvelles depuis 3 s pendant
  la lecture : l'estimation s'arrête et la vidéo compte comme en chargement.
- **Interface** : `LecteurYoutube` remplit le contrat `SyncPlayer` de Choupiflix, tel quel.
- **Lecture automatique** permise sans clic.
- **Pub = chargement.** La position de la vidéo reste figée (celle de la page est celle de la pub). Pause, avance et
  vitesse sont ignorées : le salon met tout le monde en pause pour attendre, et une pub en pause ne finirait jamais.
- **Messages** : seulement ceux prévus, de `https://www.youtube.com`, cadre principal, valeurs vérifiées une à une.
- **Écran** : une barre de commandes, avec l'écart d'estimation mesuré.

Hors sujet : le salon, les directs (durée infinie), l'enchaînement automatique vers une autre vidéo (partie 3).

## Approches

| Approche | Pour | Contre |
|---|---|---|
| **Élément vidéo (choisie, demandée)** | Vitesse au 0,5 % près, comme la synchro l'exige | Il faut reconnaître les pubs soi-même |
| Fonctions du lecteur YouTube | Gère ses propres pubs | Vitesses par paliers, peut changer sans prévenir |
