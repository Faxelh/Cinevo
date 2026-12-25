# Cinevo pour Windows

La même app que Cinevo iPhone, sur PC : même moteur de téléchargement (yt-dlp), même bibliothèque,
mêmes traductions.

## Installer

1. Sur GitHub, ouvrez **Actions › Cinevo – Windows** et lancez le workflow (ou poussez une modification
   dans `windows/`).
2. Récupérez **Cinevo-Setup.exe** dans les « Releases » (version `windows-N`) ou dans les artefacts.
3. Lancez-le : aucune demande d'administrateur. Cinevo s'installe dans votre dossier utilisateur,
   avec un raccourci dans le menu Démarrer (et sur le Bureau si vous le cochez).

Windows SmartScreen peut afficher « Windows a protégé votre ordinateur » (application non signée) :
cliquez sur **Informations complémentaires › Exécuter quand même**.

Les mises à jour suivantes s'installent depuis **Réglages › Mises à jour**.

## Ce qu'elle contient

- **Accueil** : lien rapide, téléchargements en cours, ajouts récents, chiffres de la bibliothèque.
- **Télécharger** : lien, vidéo ou son, qualité (jusqu'à 8K), file d'attente (pause, reprise, annulation,
  nouvel essai), plusieurs liens d'un coup, recherche en ligne, reconnaissance d'un morceau (micro ou vidéo).
- **Bibliothèque** : vidéos, sons, favoris, playlists, Coffre protégé par un code ; recherche, tri,
  clic droit (favori, playlist, Coffre, Explorateur, supprimer).
- **Lecteur vidéo** : plein écran, vitesse, volume, reprise là où vous vous étiez arrêté, vidéo
  suivante, sous-titres (.srt/.vtt, accents corrigés), deuxième langue, décalage, taille, mode
  apprentissage, raccourcis (Espace, ←/→, ↑/↓, F, M, N, P, Échap).
- **Lecteur audio** : barre en bas, file d'attente, aléatoire, répétition.
- **Navigateur** (Chromium) : sites favoris, connexions gardées et partagées avec le moteur,
  bouton Télécharger (la vidéo visible), bouton magique des reels (suivant, précédent, enchaînement
  automatique) sur Facebook, Instagram et YouTube Shorts.
- **Outils** : compresser, couper un extrait, extraire le son, flouter un filigrane, incruster des sous-titres.
- **Mes appareils** : un QR code relie le téléphone et le PC, sur le même Wi-Fi.
- **Films libres** : films du domaine public, à regarder ou à télécharger.
- **Réglages** : dossier, qualité, téléchargements simultanés, thème clair/sombre/système, couleur,
  langue (français, anglais, espagnol, allemand, russe), sauvegarde et restauration.

## Développer

```
pip install "pyside6>=6.7" yt-dlp yt-dlp-ejs requests numpy
python windows/Cinevo.pyw
```
