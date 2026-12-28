# Essai YouTube (partie 1) : conception

## But

Savoir si YouTube sans pub tient dans une app Flutter Windows, avant de l'ajouter à Choupiflix.
L'app sert 2 ou 3 semaines ; on continue seulement si elle casse rarement.

## Ce qu'elle fait

- Projet Flutter à part, dans `essai_youtube/`, sur une branche jamais fusionnée dans `main`.
- On colle un lien YouTube ; la page normale `www.youtube.com/watch` s'ouvre.
- Au premier lancement, l'app télécharge `scriptlet-begin.js`, `ublock-filters.js` et `scriptlet-end.js`
  depuis une même version d'uBOL-home, vérifie que leur identifiant est identique, et les assemble dans cet ordre.
- Le script est injecté au début du document, dans la page elle-même (pas dans un monde isolé).
- Les données de la vue web sont gardées : l'écran des cookies n'apparaît qu'une fois.
- Un journal local note les pubs vues et les vidéos qui ne démarrent pas.
- GitHub Actions compile l'app et fournit un zip.

## Contraintes

- Les fichiers uBlock (GPL) ne sont jamais dans le dépôt public, ni dans le zip.
- L'app d'essai n'est jamais publiée comme mise à jour de Choupiflix.
- Textes et commentaires en français.

## Hors sujet

Commander la vidéo, la synchro, Android, la mise à jour quotidienne des fichiers (parties 2 et 3).

## Approches

| Approche | Pour | Contre |
|---|---|---|
| **Dossier dans watch-party (choisie)** | Rien à configurer | Le dossier vit à côté de Choupiflix |
| Dépôt privé séparé | Projets bien séparés | À créer et à configurer |
| Directement dans Choupiflix | Un seul code | Risque pour l'app avant de savoir si ça tient |

## Laissé à la réalisation

Mise en page de l'écran, format du journal, choix du point d'attache de la version uBOL.
