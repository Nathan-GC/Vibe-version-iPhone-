# Documentation Master & Guide Utilisateur — Vibe Player

À jour de la version 1.7.0.

---

## Partie 1 — Architecture

Vibe Player lit la musique enregistrée sur le téléphone, sans compte ni serveur. Tout vit en
local ; internet ne sert qu'à compléter les informations des titres et à la recherche.

### Briques techniques

| Domaine | Choix |
| :--- | :--- |
| Interface | Flutter, `material_ui`, police Outfit embarquée |
| Navigation | `go_router`, `StatefulShellRoute.indexedStack` (trois onglets gardés en mémoire) |
| État | Riverpod 3 |
| Données | Drift (SQLite), schéma 23, migrations testées et base copiée avant chacune |
| Lecture | `just_audio` + `audio_service` (ExoPlayer / Media3), `audio_session` pour les interruptions |
| Analyse audio | FFmpeg (variante LGPL « min ») : tags, silences, basses, tempo |
| Photos de fond | Décodage Flutter à la taille utile, JPEG écrit par FFmpeg |
| Vidéos de fond | `video_player` pour la lecture, Media3 Transformer (`packages/vibe_media`) pour la conversion |
| Réseau | `dio` : iTunes Search API, puis MusicBrainz et Cover Art Archive en repli |

### Dossiers

| Dossier | Contenu |
| :--- | :--- |
| `lib/app/` | Démarrage, routes, barre d'onglets, retour |
| `lib/core/audio_engine/` | Lecteur, file d'attente, extraits en ligne, règle des interruptions |
| `lib/core/storage/` | Base, scan, import, tags, silences, fichiers de l'app |
| `lib/core/media/` | Photos et vidéos : choix, page « Recadrer », enregistrement |
| `lib/core/theme/` | Thème, espacements, Vibes, lisibilité, barres du système |
| `lib/core/shared/` | Widgets et textes communs (`TrackRow`, `FastScrollbar`, `StateMessage`…) |
| `lib/core/playlist_manifest/` | Fichier `.json` d'une playlist, CSV et autres listes de titres |
| `lib/core/diagnostics/` | Journal des erreurs |
| `lib/features/` | Un dossier par écran : découverte, carrousels, lecteur, playlists, bibliothèque, paramètres, premier lancement |

### Vibes

Chaque playlist a la sienne ; une nouvelle playlist reçoit OLED.

| Vibe | Rendu |
| :--- | :--- |
| Behind the window (`neon`) | Image choisie par l'utilisateur derrière une vitre. Ses deux couleurs vives dominantes sont détectées sur l'appareil et crépitent comme des néons, au rythme des basses et du tempo. Quatre animations (Discret, Néon, Intense, Night City), pluie au choix, trois flashs par seconde au plus |
| Retro, Organic, Space (`oled`) | Fonds animés par shader |
| OLED (`newOled`) | Noir pur, sans animation |
| Personnalisé (`custom`) | Dégradé de couleurs (Fluide, Dégradé animé, Radiation), ou photo, ou vidéo |

La Vibe couvre tout l'écran, derrière la barre d'onglets. Les couleurs des boutons, des textes et
des icônes du système s'en déduisent et restent lisibles (`vibe_readability.dart`). Les fonds
s'arrêtent quand ils ne se voient pas : autre onglet, écran éteint, app en arrière-plan.

### Photos et vidéos de fond

1. Le sélecteur du système ne donne que le fichier choisi : aucune autorisation demandée.
2. La page « Recadrer » montre un cadre aux proportions de l'écran (carré pour une pochette) ; on
   déplace, on pince ou on utilise le curseur de zoom. Pour une vidéo, on choisit aussi l'extrait.
3. Une photo est décodée à la taille utile et enregistrée une seule fois en JPEG de haute qualité,
   à la taille de l'écran (1 200 px de côté pour une pochette). Une vidéo devient un clip H.264
   muet de 30 secondes au plus, 1 080 px de large et 30 images par seconde au plus, en couleurs
   ordinaires si l'original est en HDR. Rien n'est jamais agrandi.
4. Le lieu, l'appareil et la date de la prise de vue ne sont pas repris. L'original n'est pas
   modifié, et aucune copie n'en reste dans l'app.
5. Quitter la page ne change rien ; un fond n'est remplacé qu'à l'enregistrement.

Si une vidéo devient illisible, le Lecteur affiche les couleurs de la Vibe à sa place.

### Règles à respecter

- **Enrichissement** : iTunes d'abord, MusicBrainz ensuite. Deux échecs au plus par titre, puis il
  attend une action de l'utilisateur ; un échec ne compte que si tous les catalogues ont répondu.
  Le réglage « Enrichissement automatique » coupé, aucune connexion automatique.
- **MusicBrainz** : son service de recherche refuse environ une demande sur deux (erreur 503) ; on
  redemande jusqu'à cinq fois, à 1,1 s d'écart au moins. L'album d'origine passe devant les
  compilations et les concerts (`musicbrainz_client.dart`).
- **Artistes** : « A feat. B », « A & B »… donnent plusieurs artistes, sauf les noms qui contiennent
  eux-mêmes une virgule ou un « & » (`ProtectedArtistNames`).
- **Lecture** : un fichier absent ou illisible est sauté, sans arrêter la file.
- **Import** : FFmpeg et FFprobe ont 30 s par fichier (`execute_ffmpeg.dart`) ; sans réponse, le titre
  est importé sans découpage des silences. Une app gelée en arrière-plan n'y perd rien
  (`awake_timeout.dart`).
- **Interruptions** : appel, assistant vocal, alarme mettent la lecture en attente ; elle reprend
  seule si elle était en cours (`audio_interruption_policy.dart`).
- **Fichiers** : une image ou une vidéo n'est supprimée qu'après l'enregistrement de celle qui la
  remplace.

---

## Partie 2 — L'application, écran par écran

Trois onglets : **Découverte**, **Lecteur**, **Espace**. Le bouton Retour refait le chemin
parcouru en sens inverse, jusqu'au Lecteur ; un retour de plus quitte l'application. Le
mini-lecteur reste en bas des autres pages (réglable).

### Découverte

- Recherche dans la bibliothèque et en ligne ; extraits de 30 secondes, jamais joués seuls.
- Carrousels d'artistes créés par l'utilisateur (« Créer un carrousel », puis le carré « + ») :
  artistes rangés par nombre de titres, carrousels dans l'ordre choisi.
- Appui simple sur un artiste : lecture de ses titres, dans l'ordre de parution. Appui long :
  page d'édition, avec la page de l'artiste (titres connus, discographie) à côté.
- Import / Export (voir plus bas).

### Lecteur

- Pochette, progression, aléatoire, file de lecture, Titres likés, ajout à une playlist.
- Mode Focus : l'interface s'efface après quelques secondes sans toucher l'écran ; un appui la
  ramène.
- Liste de lecture : recherche, et lecture à partir d'un titre par simple appui.

### Espace

- Carrousels de playlists, « Mes playlists » d'abord ; une playlist peut être dans plusieurs.
  L'engrenage d'un carrousel en change le nom et le contenu.
- Appui simple : lecture. Appui long : page d'édition (ordre, titres masqués, nom, pochette, Vibe,
  export, suppression). Un titre masqué est sauté dans cette playlist seulement.
- **Bibliothèque** : titres à renommer, à enrichir, prêts ; import de fichiers, doublons, fusion
  d'artistes. **Nettoyage** : titres sans playlist.

### Import / Export

- Import : fichier Vibe (`.json`), `.spotdl`, `.csv` (Tune My Music, tableurs), `.m3u`, `.m3u8`,
  `.txt`. Les titres absents du téléphone restent grisés et se complètent quand leur fichier
  arrive.
- Export : fichier Vibe (`.json`, avec la Vibe) ou CSV pour Tune My Music, coupé tous les
  500 titres.

### Paramètres

Thème et couleur principale, délai du bouton « précédent », mini-lecteur, enrichissement
automatique, mise à jour par fichier APK, journal des erreurs, textes légaux.

---

## Partie 3 — Avant de modifier l'application

- `flutter analyze` à 0 issue et tous les tests verts, dans les deux dépôts (Android et iPhone).
- Un comportement nouveau ou corrigé a son test, écrit d'abord.
- Un gain de performance se mesure avant et après ; sans gain mesuré, le code ne change pas.
- Réutiliser les composants communs (`TrackRow`, `FastScrollbar`, `ListSearchField`,
  `StateMessage`, `pickPhoto`, `pickVideo`, `recordError`) plutôt que d'en créer de semblables.
- Vérifier à l'écran : petit téléphone, texte à 200 %, thème sombre, animations du système
  coupées.
- `MediaQuery.viewPadding` vaut zéro sous la barre d'onglets : lire `View.of(context).viewPadding`.
  La taille d'écran donnée par Flutter peut valoir -1 × -1 au démarrage : voir `screenTarget`.
- Ne jamais lancer `flutter clean` sur le poste de build : les archives des versions livrées sont
  dans `build/`.
