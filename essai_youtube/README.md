# Essai YouTube

App d'essai Windows et Android : la page YouTube normale, avec les filtres uBlock. Elle sert à savoir si ça tient
avant de l'ajouter à Choupiflix (fait : elle sert encore à isoler une panne). Conception :
[docs/superpowers/specs/2026-12-28-essai-youtube-design.md](../docs/superpowers/specs/2026-12-28-essai-youtube-design.md).

Le code YouTube est dans `packages/youtube`, partagé avec l'onglet de Choupiflix. Ici : seulement l'écran d'essai,
le journal et les commandes.

## S'en servir

1. Sur GitHub, onglet **Actions** → **Essai YouTube** → dernier passage réussi → télécharger `essai-youtube-windows`.
2. Dézipper, lancer `essai_youtube.exe`, coller un lien YouTube, **Ouvrir**.
3. Répondre une fois à l'écran des cookies : la réponse est gardée.

En haut à droite : le bilan (vidéos, pubs, échecs), la mise à jour des filtres et le dossier du journal.
Avant de compter une panne, essayer « Mettre à jour les filtres » : YouTube change souvent, uBlock suit.

### Sur un téléphone Android

Télécharger `essai-youtube-android`, dézipper, ouvrir l'APK sur le téléphone. C'est une app à part : Choupiflix n'est
pas touché. La page est la version mobile de YouTube (`m.youtube.com`). L'icône du journal l'affiche dans l'app.

Différence avec Windows : Android n'offre pas de vrai « monde isolé ». Tous les filtres d'uBlock tournent donc dans la
page elle-même. Il faut un « Android System WebView » à jour, sinon l'app refuse d'ouvrir YouTube.

## Commander la vidéo

La barre du bas pilote la page depuis l'app, comme le fera le salon : lecture, pause, avance, vitesse. À droite :
ce que fait la vidéo, son identifiant, et l'**écart**, c'est-à-dire de combien l'app se trompe au plus sur la
position (hors démarrage). La synchro de Choupiflix vise 40 ms : le signaler s'il reste au-dessus.

## Journal

`journal.txt`, sur ce PC seulement. Une ligne par événement : `date | type | vidéo | détail`.

- `video` : une vidéo a été ouverte.
- `pub` : une pub est passée.
- `echec` : la vidéo n'était pas prête au bout de 20 s, ou YouTube a affiché une erreur (écrite à la fin).

## Filtres

Les trois fichiers d'[uBOL-home](https://github.com/uBlockOrigin/uBOL-home) sont sous licence GPL : l'app les
télécharge au premier lancement, ils ne doivent jamais être ajoutés à ce dépôt.
