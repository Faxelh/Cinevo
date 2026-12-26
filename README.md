<p align="center"><img src="ios/Resources/Assets.xcassets/AppCinevo.imageset/AppCinevo.png" width="108" alt="Icône de Cinevo"></p>

# Cinevo 🎬

**Cinevo** télécharge vos vidéos et vos sons, les range et les lit, sur **iPhone, Android et Windows**. Un lien partagé ou le navigateur intégré suffit, et tout se retrouve dans une bibliothèque avec un vrai lecteur.

Gratuit, sans publicité, sans compte à créer. En français, anglais, espagnol, allemand et russe.

| Appareil | Fichier | Installation |
|---|---|---|
| 🍎 iPhone | `Cinevo.ipa` | [Avec SideStore](#-iphone-ios-16-ou-plus) |
| 🤖 Android et Google TV | `Cinevo.apk` | [Directement sur le téléphone](#-android-7-ou-plus-téléphone-tablette-et-google-tv) |
| 💻 Windows 10 et 11 | `Cinevo-Setup.exe` | [Avec l'installateur](#-windows-10-ou-11-64-bits) |

Tous les fichiers sont dans les [**Releases**](https://github.com/Faxelh/Cinevo/releases).

## ✨ Fonctionnalités

### ⬇️ Télécharger

- Un lien de YouTube, TikTok, Facebook, Instagram, X, Dailymotion, SoundCloud et bien d'autres sites : vidéo ou son, qualité au choix, sans filigrane quand le site le permet
- Playlists entières, plusieurs liens d'un coup, plusieurs téléchargements en même temps, pause et reprise
- **Navigateur intégré** avec bouton de téléchargement, navigation privée et commandes pour les reels : suivant, précédent, enchaînement automatique, publicités ignorées
- Recherche en ligne depuis l'app

### 🎬 Regarder

- Gestes de lecture : avancer, reculer, vitesse, luminosité et volume, image dans l'image, reprise là où vous vous étiez arrêté
- **Sous-titres** : fichiers SRT et VTT, deux langues à la fois, réglage du décalage, styles tout faits, mode apprentissage ; création automatique sur iPhone et Android
- Passer l'intro et le récapitulatif, enchaîner les épisodes d'une série

### 🎵 Écouter

- Lecteur audio avec égaliseur, paroles, file d'attente et minuterie
- **Reconnaître un morceau** : Cinevo écoute quelques secondes et retrouve le titre dans votre bibliothèque, même sans Internet. S'il n'y est pas, il passe la main à la reconnaissance de l'iPhone ou à la recherche musicale de Google

### 📚 Ranger

- Vidéos, sons et photos au même endroit : favoris, playlists, dossiers, recherche, sélection multiple
- **Coffre** protégé par Face ID, empreinte ou code
- Transfert par Wi-Fi entre le téléphone et l'ordinateur, sans câble ni compte

### 🛠️ Outils

- Retirer un filigrane : Cinevo trouve le logo tout seul, même s'il change de coin, et montre l'image avant et après.
- Compresser une ou plusieurs vidéos, par qualité ou sous une taille à ne pas dépasser.
- Couper un extrait, extraire le son, incruster des sous-titres. L'original n'est jamais modifié.
- Mon espace : profil, historique de lecture, notes sur vos vidéos, statistiques et carte à partager. Sans compte, tout reste sur l'appareil.

### 👥 Cinevo Pro

- Un compte **facultatif** : ajoutez vos amis par leur @pseudo, partagez vos avis, bloquez ou signalez. Sans compte, tout marche pareil et rien ne part.
- Vos fichiers, vos liens et le Coffre ne sont jamais envoyés.

### 🔄 Toujours à jour

- Le moteur de téléchargement se met à jour **tout seul, chaque jour**, sans réinstaller l'app : il est essayé par GitHub, vérifié par son empreinte, et l'ancien revient si le nouveau ne s'ouvre pas.
- Chaque matin, une veille cherche les failles connues des composants : le [dernier compte rendu](veille/rapport.json) est public.

Certaines fonctions dépendent de l'appareil : l'historique des nouveautés, dans l'app, précise à chaque fois lequel est concerné.

## 📲 Installation

Cinevo n'est ni sur l'App Store, ni sur le Play Store, ni sur le Microsoft Store : on l'installe soi-même. Les mises à jour suivantes se proposent toutes seules dans l'application.

### 🤖 Android (7 ou plus, téléphone, tablette et Google TV)

1. Sur le téléphone, ouvrez les [**Releases**](https://github.com/Faxelh/Cinevo/releases) et téléchargez **`Cinevo.apk`** depuis la version `android-…` la plus récente.
2. Ouvrez le fichier. Si Android le demande, activez **Autoriser depuis cette source**, puis revenez en arrière.
3. Touchez **Installer**. Si Play Protect affiche un avertissement, choisissez **Installer quand même** : l'app n'est pas sur le Play Store, Google ne la connaît donc pas.

### 🍎 iPhone (iOS 16 ou plus)

**Le plus simple : SideStore**, qui installe Cinevo, le met à jour et le renouvelle sans ordinateur. Dans SideStore, ouvrez **Sources**, touchez **+** et collez cette adresse :

```
https://github.com/Faxelh/Cinevo/releases/download/ios-source/source.json
```

Installez ensuite Cinevo depuis **Browse**. Vous n'avez pas encore SideStore ? Suivez le [guide d'installation](docs/INSTALLATION-SIDESTORE.md) : il faut un PC Windows une seule fois.

<details>
<summary>Autre méthode : Sideloadly, avec un ordinateur</summary>

1. Téléchargez **`Cinevo.ipa`** depuis la version `ios-…` la plus récente des [Releases](https://github.com/Faxelh/Cinevo/releases).
2. Installez [Sideloadly](https://sideloadly.io/) sur l'ordinateur. Sous Windows, installez aussi iTunes et iCloud depuis le site d'Apple, pas depuis le Microsoft Store.
3. Branchez l'iPhone et touchez **Se fier**.
4. Glissez le fichier `.ipa` dans Sideloadly, saisissez votre identifiant Apple, puis cliquez sur **Start**.
5. Sur l'iPhone : **Réglages › Général › VPN et gestion de l'appareil**, touchez votre identifiant, puis **Faire confiance**.
6. Activez **Réglages › Confidentialité et sécurité › Mode développeur**, puis redémarrez l'iPhone.

</details>

> Avec un identifiant Apple gratuit, une app installée soi-même expire au bout de **7 jours**. SideStore la renouvelle tout seul ; avec Sideloadly, il faut la réinstaller.

### 💻 Windows (10 ou 11, 64 bits)

1. Téléchargez **`Cinevo-Setup.exe`** depuis la version `windows-…` la plus récente des [Releases](https://github.com/Faxelh/Cinevo/releases).
2. Lancez-le : aucun droit d'administrateur n'est demandé.
3. Si Windows affiche « Windows a protégé votre ordinateur », cliquez sur **Informations complémentaires**, puis **Exécuter quand même** : l'installateur n'est pas signé.

## 🔢 Versions

Les numéros suivent la forme **année.mois.numéro** : `26.12.344` est la mise à jour n° 344 de décembre 2026. Le numéro installé s'affiche dans **Réglages**.

- Ce qui change pour vous : **Réglages › Historique des nouveautés**, dans l'application.
- Le journal technique : [`HISTORIQUE.json`](HISTORIQUE.json).

## 📁 Structure du dépôt

```
├── ios/                Application iPhone (Swift, SwiftUI)
├── android/            Application Android (Kotlin, Jetpack Compose)
├── windows/            Application Windows (Python, Qt)
├── src/faxel/          Moteur commun : téléchargements et bibliothèque (Python, yt-dlp)
├── tests/              Tests du moteur
├── supabase/           Base de données des comptes Cinevo Pro
├── scripts/            Veille quotidienne (sécurité, mise à jour du moteur) et source SideStore
├── moteur.json         Version du moteur que les apps reçoivent toutes seules
├── docs/               Guide SideStore
├── .github/workflows/  Compilation et publication automatiques
└── HISTORIQUE.json     Journal technique
```

Chaque modification envoyée sur `main` est compilée par GitHub Actions, puis publiée dans les Releases. Aucun Mac n'est nécessaire.

## ⚖️ Utilisation

Cinevo sert à garder vos propres contenus, ceux du domaine public et ceux que vous avez le droit de télécharger. Respectez le droit d'auteur et les conditions des sites. L'application ne contourne aucune protection (DRM).

## 🚀 Mes autres projets

| Projet | Description | Appareils |
|---|---|---|
| 📺 [**Fremote**](https://github.com/Faxelh/fremote) | Télécommande Google TV / Android TV, avec clavier et envoi de vidéos vers la télé | iPhone · Android |
| 🎶 [**Music**](https://github.com/Faxelh/Music) | Lecteur de musique : bibliothèque, égaliseur, paroles, playlists et mix automatiques | iPhone · Android |
| 💻 [**Nyx Downloader**](https://github.com/Faxelh/Nyx-Downloader-3.0.0) | Téléchargement de vidéos et de sons, avec convertisseur MP3 et MP4 | Windows |

## 👤 Auteur

Créé par **Faxel Kwadio** ([@Faxelh](https://github.com/Faxelh)), développeur autodidacte : je crée des applications utiles pour mon quotidien et celui des autres.

Un problème, une idée ? **Réglages › Évaluer l'application**, ou une [issue](https://github.com/Faxelh/Cinevo/issues).
