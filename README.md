# Vibe Player

Lecteur de musique Android **local-first** développé en Flutter : bibliothèque
100 % locale (Drift/SQLite), ambiances visuelles plein écran (« Vibes » : shaders GLSL,
nébuleuse, photos et vidéos de fond) et interface pensée pour les dalles OLED.

Fonctions, écrans et architecture détaillée :
[`documentation_master_vibe_player.md`](documentation_master_vibe_player.md).

---

## Version iPhone (ce dossier : `Vibe iPhone`)

Déclinaison iOS du même code Flutter (v1.7.0+4020, synchronisée avec Vibe Android 1.7.0+4020), le
dossier `Vibe` (Android) restant intact. Toutes les divergences passent par `AppPlatform.isIOS`
(`lib/core/platform/app_platform.dart`) : sur Android, ce code se comporte exactement comme Vibe.

- Découpage du code en 7 parties et adaptations iOS de chacune :
  [`docs/PARTIES.md`](docs/PARTIES.md).
- Compiler / exécuter sur simulateur ou iPhone, recette iOS et points à vérifier :
  [`docs/IOS_BUILD.md`](docs/IOS_BUILD.md).
- `flutter analyze` : **0 issue** ; `flutter test` : **1 964 / 1 964 verts**.
- **La 1.7.0 n'a pas encore été compilée pour iPhone** : il faut un Mac avec Xcode. La dernière
  version compilée est la 1.4.0+4016.
- Le dossier `ios/` est versionné ici (voir `.gitignore`) ; `android/` est ignoré ici et versionné
  dans le dépôt Vibe (Android).

---

## État — v1.7.0

| Élément | Valeur |
| :--- | :--- |
| Version (`pubspec.yaml`) | `1.7.0+4020` |
| Schéma de base Drift | **23** ; copie automatique de la base avant chaque migration (`database_backup.dart`) |
| `flutter analyze` | **0 issue** |
| Tests | **1 964 / 1 964 verts** |
| Formatage | `dart format --line-length 120` sur les fichiers touchés |
| Android | `minSdk 24`, `targetSdk 36`, `compileSdk 37` |
| Binaire de référence | `build/app/outputs/flutter-apk/app-arm64-v8a-release.apk` |

### Branding Android

- Libellé : `android:label="Vibe"` (Manifest) ; titre de tâche `MaterialApp.title = 'Vibe'`.
- Icône adaptative `mipmap-anydpi-v26/ic_launcher.xml` + `ic_launcher_round.xml` :
  fond vectoriel noir pur `#000000` plein cadre 108×108 dp, 5 barres néon `#6A0DAD`
  dans la zone de sécurité de 66 dp, calque `<monochrome>` pour les icônes à thème.
- Icône des notifications : `drawable/ic_stat_vibe`. Elle est appelée par son nom depuis Dart :
  `res/raw/keep.xml` empêche la version release de la retirer.
- Le dossier `android/` est **ignoré dans ce dépôt** : Manifest, icônes et code natif Android sont
  versionnés dans le dépôt Vibe (Android).

### Identifiants à ne jamais renommer

- Nom de base SQLite `playlist_app` (`AppDatabase._openConnection`) : le changer perdrait
  la bibliothèque existante des utilisateurs.
- Identifiant d'application `com.vibeplayer.app` (Android `applicationId`/`namespace`,
  iOS `PRODUCT_BUNDLE_IDENTIFIER`, depuis 1.4.0+4016 ; avant : `com.example.playlist_app`)
  et canal de notification `com.vibeplayer.app.channel.audio` : les changer casserait la
  mise à jour en place.
- Valeurs de `VibePreset` stockées en base (`neon` = « Behind the window », `oled` = « Space »,
  `newOled` = « OLED ») : rétrocompatibilité des playlists et des fichiers `.json` existants.
- Clés du fichier `.json` d'une playlist : il s'échange entre utilisateurs de versions différentes.

### Plugins locaux (`packages/`)

| Plugin | Rôle |
| :--- | :--- |
| `vibe_power` | Écran maintenu allumé en mode Focus, état du mode économie d'énergie, ouverture d'une page dans le navigateur |
| `vibe_media` | Vidéo de fond : choix dans la galerie sans copie ni autorisation, puis conversion en un clip léger (AndroidX Media3 Transformer) ; sur iPhone, la conversion passe par FFmpeg (`video_export.dart`) |

`vibe_media` reprend la version de Media3 embarquée par `video_player_android` (1.9.2) : monter
les deux ensemble, sinon Gradle mélange deux versions de la même bibliothèque.

## Commandes

```bash
flutter pub get
dart run build_runner build --delete-conflicting-outputs
flutter analyze
flutter test --concurrency=6
flutter build apk --release --split-per-abi
```

Les fichiers générés (`*.g.dart`) sont **gitignorés** : un clone neuf doit lancer
`build_runner` avant toute compilation, et après chaque modification d'une table Drift.

Un seul `flutter test` à la fois dans ce dossier : deux lancements simultanés se disputent
`build/unit_test_assets` et `sqlite3.dll`, et finissent bloqués.

---

## Conventions du projet

- **Qualité** : `flutter analyze` à 0 issue et suite de tests entièrement verte avant tout commit ;
  un gain de performance se mesure, sinon le code ne change pas.
- **Gestes** : appui simple = lire (playlist, artiste, titre) ; appui long = modifier (page
  d'édition, actions d'un titre). Exception : listes réordonnables, où l'appui long sert au
  glisser-déposer.
- **Retour** : chemin réellement parcouru, jusqu'au Lecteur, qui est la racine
  (`lib/core/navigation/`).
- **Une ligne de titre, partout la même** : `TrackRow` (pochette, titre, artiste · album). Mêmes
  règles pour les listes longues (`FastScrollbar`), la recherche dans une liste
  (`ListSearchField`, dès 12 titres) et les états vides ou en erreur (`StateMessage`).
- **Mode Focus** : jamais déclenché sans interaction sur le Lecteur ; annulé dès que le Lecteur
  n'est plus au premier plan ; écran maintenu allumé pendant le Focus, sauf en économie
  d'énergie (`FocusKeepScreenOnController`).
- **Playlists importées** : un titre sans fichier local est une ligne de `playlist_missing_tracks`
  (grisée, à sa position, jamais lue), dégrisée par `TrackRepository.upsertTrack` dès qu'un
  fichier correspondant entre en bibliothèque.
- **Vibes** : elles couvrent tout l'écran, derrière la barre d'onglets ; couleurs des boutons et
  des textes calculées pour rester lisibles sur chacune (`vibe_readability.dart`, contraste
  4,5:1) ; trois flashs par seconde au plus.
- **Réseau** : rien ne part sans action de l'utilisateur, sauf l'enrichissement automatique qu'il
  peut couper. Les adresses d'images en ligne ne servent qu'à la recherche : la bibliothèque
  n'affiche que des fichiers locaux.
- **Erreurs** : `recordError(lieu, erreur, pile)` les note dans le journal local (Paramètres ›
  « Journal des erreurs »), sans titre ni nom de fichier. Aucun `print` dans `lib/`.
- **Photos et vidéos** : toujours par `pickPhoto` et `pickVideo` (`lib/core/media/`), qui recadrent
  et allègent ; jamais une copie de l'original.

---

## Journal v1.7.0

**Playlists et artistes** — Carrousels de playlists (Espace) et d'artistes (Découverte) créés,
nommés et rangés par l'utilisateur ; playlists d'artiste dans l'ordre de parution ; titres
masqués dans une seule playlist ; page d'édition par appui long, avec la page de l'artiste à
côté.

**Navigation** — Retour sur la page précédente jusqu'au Lecteur, mini-lecteur sur toutes les
pages utiles, barre de défilement à saisir, recherche dans les listes, même ligne de titre
partout.

**Import / Export** — Fichiers `.json`, `.spotdl`, `.csv`, `.m3u`, `.m3u8` et `.txt` ; export CSV
pour Tune My Music, par lots de 500 titres. L'import par lien Spotify est retiré.

**Vibes** — « Behind the window » détecte les couleurs vives de l'image (quatre animations, pluie
au choix) ; Minimaliste et Glassmorphism retirées ; page Vibe avec aperçus animés ; vibes en
plein écran, derrière la barre d'onglets.

**Photos et vidéos de fond** — Page « Recadrer », zoom et choix de l'extrait ; vidéo convertie en
un clip de 30 secondes au plus, à la taille de l'écran ; photo enregistrée à la taille utile,
sans le lieu ni l'appareil.

**Enrichissement** — Année, numéros de piste et de disque lus dans les fichiers ; MusicBrainz
propose d'abord l'album d'origine et redemande quand son service refuse.

**Lecture** — Reprise fiable après un appel ou l'assistant vocal ; délai réglable du bouton
« Titre précédent » ; mini-lecteur aux couleurs de la playlist, que l'on peut couper.

**Performance et stabilité** — Premier import environ huit fois plus rapide, changement de titre
et ouverture des onglets environ deux à trois fois plus rapides (mesures sur émulateur), fonds
arrêtés quand ils ne se voient pas, journal local des erreurs, base copiée avant sa mise à jour ;
un import ne reste plus bloqué sur un fichier, et n'en perd aucun quand l'app passe en arrière-plan.

Versions précédentes : étiquettes Git (`v1.6.1+4019` et avant).

### Points ouverts

- Paquet transitif `js` signalé *discontinued* par `pub` (dépendance web indirecte, sans
  impact Android).
- Mise à jour d'une playlist importée (même fichier, version supérieure) : le rapprochement est
  refait — une association manuelle vers un titre au nom sans rapport est à refaire, faute
  d'origine mémorisée.
- Vidéo HDR : convertie en couleurs ordinaires par la carte graphique (Android 10 ou plus) ; non
  vérifiable sur émulateur, dont le décodeur ne lit pas le 10 bits.
