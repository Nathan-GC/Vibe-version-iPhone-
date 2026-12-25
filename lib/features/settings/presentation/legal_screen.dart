import 'package:material_ui/material_ui.dart';

import '../../../core/platform/app_platform.dart';
import '../../../core/shared/constants/app_constants.dart';
import '../../../core/theme/design_system/app_spacing.dart';

// Mentions légales et RGPD : identité et contact du responsable de traitement
// (renseignés par l'éditeur le 27/10/2026).
const String _editor = 'Nathan Gillot';
const String _editorAddress = '22370';
const String _contactEmail = AppConstants.contactEmail;

/// Paramètres > Légal : textes juridiques de l'application, en lecture seule.
/// Les licences des dépendances viennent de `showLicensePage` (Flutter les
/// collecte automatiquement depuis chaque paquet).
class LegalScreen extends StatelessWidget {
  const LegalScreen({super.key, this.openDocument});

  /// Titres des documents acceptés à l'étape 1 de l'onboarding, qui y
  /// renvoie directement (voir [openDocument]).
  static const String terms = "Conditions d'utilisation";
  static const String privacy = 'Politique de confidentialité';

  /// Date des textes en vigueur, enregistrée comme version acceptée lors
  /// du consentement (OnboardingStorage.acceptLegal) — à changer à chaque
  /// modification des conditions ou de la politique de confidentialité.
  static const String lastUpdated = '25 décembre 2026';

  /// Titre du document à afficher déjà déplié, sinon tous sont repliés.
  final String? openDocument;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Légal')),
      body: ListView(
        padding: const EdgeInsets.only(bottom: AppSpacing.l),
        children: [
          for (final (String title, IconData icon, String body) in _documents)
            ExpansionTile(
              initiallyExpanded: title == openDocument,
              leading: Icon(icon),
              title: Text(title),
              expandedCrossAxisAlignment: CrossAxisAlignment.start,
              childrenPadding: const EdgeInsets.fromLTRB(AppSpacing.m, 0, AppSpacing.m, AppSpacing.m),
              children: [SelectableText(body)],
            ),
          ListTile(
            leading: const Icon(Icons.code_outlined),
            title: const Text('Licences open source'),
            subtitle: const Text('Bibliothèques et composants intégrés à Vibe'),
            onTap: () => showLicensePage(context: context, applicationName: 'Vibe'),
          ),
          Padding(
            padding: const EdgeInsets.all(AppSpacing.m),
            child: Text('Dernière mise à jour : $lastUpdated', style: Theme.of(context).textTheme.bodySmall),
          ),
        ],
      ),
    );
  }
}

// iOS : ces deux passages diffèrent d'Android (voir AppPlatform). Écrits directement dans les textes : la sauvegarde
// iCloud, et les vidéos de fond converties par FFmpeg (Media3 sur Android).
String get _permissions => AppPlatform.isIOS
    ? '''5. Autorisations iOS
• Fichiers audio : aucune autorisation ; Vibe lit uniquement les morceaux déposés dans son dossier (Fichiers > Sur mon iPhone > Vibe) ou choisis dans le sélecteur de fichiers.
• Photos : aucune autorisation ; le sélecteur d'iOS ne transmet que l'image ou la vidéo que vous choisissez (pochette, fond de Vibe).
• Lecture en arrière-plan : pour continuer la lecture écran verrouillé.
• Actualisation en arrière-plan : contrôle périodique du nettoyage de la bibliothèque.
• Notifications : rappel local de nettoyage de la bibliothèque, généré sur l'appareil.'''
    : '''5. Autorisations Android
• Accès aux fichiers audio : pour importer et analyser vos morceaux.
• Photos et vidéos : aucune autorisation ; le sélecteur d'Android ne transmet que l'image ou la vidéo que vous choisissez.
• Internet : pour les services tiers ci-dessus.
• Lecture en arrière-plan : pour continuer la lecture écran éteint.
• Notifications : rappel local de nettoyage de la bibliothèque, généré sur l'appareil.
• Installation d'applications : uniquement dans la version distribuée hors Google Play, pour la mise à jour manuelle depuis un fichier APK que vous choisissez.''';

String get _eraseAll => AppPlatform.isIOS
    ? '''• Tout effacer : désinstallez l'application (appui long sur son icône > « Supprimer l'app », ou Réglages > Général > Stockage iPhone > Vibe). La bibliothèque, les playlists, les préférences, les copies de fichiers importés et les morceaux déposés dans Fichiers > Sur mon iPhone > Vibe sont alors supprimés.'''
    : '''• Tout effacer : Paramètres Android > Applications > Vibe > Stockage > « Effacer les données », ou désinstallez l'application. La bibliothèque, les playlists, les préférences et les copies de fichiers importés sont alors supprimés.''';

List<(String, IconData, String)> get _documents => [
      (
        'Mentions légales',
        Icons.business_outlined,
        '''Éditeur de l'application Vibe :
$_editor
$_editorAddress
Contact : $_contactEmail

Vibe est une application gratuite, distribuée sans publicité. Elle n'est ni affiliée, ni approuvée, ni sponsorisée par Apple, la MetaBrainz Foundation (MusicBrainz, Cover Art Archive), Tune My Music ou les services de musique cités dans l'application (Spotify, Deezer, Apple Music) ; ces noms sont des marques de leurs propriétaires respectifs.''',
      ),
      (
        LegalScreen.privacy,
        Icons.privacy_tip_outlined,
        '''Responsable du traitement : $_editor ($_contactEmail).

1. Principe
Vibe fonctionne localement. Il n'y a ni compte, ni publicité, ni outil de mesure d'audience, ni traceur. L'éditeur ne reçoit et ne conserve aucune de vos données.

2. Données conservées sur votre appareil
• Votre bibliothèque : titres, artistes, albums, genres, dates de sortie, pochettes, durées, emplacement des fichiers, nombre d'écoutes et date de dernière écoute.
• Vos playlists et vos carrousels : contenu, ordre, titres masqués, images et réglages visuels.
• Vos préférences : thème, couleur, réglages du lecteur, dernière file de lecture et les 8 derniers codes couleur saisis dans l'éditeur de Vibe.
• La version des conditions d'utilisation et de la politique de confidentialité que vous avez acceptée au premier lancement.
• Les copies des fichiers audio que vous importez.
• Les photos et les vidéos que vous choisissez comme fond ou comme pochette : Vibe en garde une version recadrée et allégée, sans le lieu ni l'appareil de la prise de vue, dans le dossier de l'application. Elle est remplacée quand vous en choisissez une autre, et supprimée quand vous retirez le fond ou supprimez la playlist ou le titre. L'original reste dans votre galerie, sans modification. Un fond choisi avec une version précédente de Vibe reste tel qu'il avait été copié, jusqu'à ce que vous le recadriez ou le remplaciez.
• Le tempo estimé et le profil des basses de vos morceaux, calculés hors ligne sur l'appareil (FFmpeg) lorsque la Vibe « Behind the window » est affichée. Les couleurs de l'image importée sont analysées sur l'appareil, sans être enregistrées. Aucune de ces données n'est envoyée.
• Une copie de votre base de données, faite automatiquement avant sa mise à jour par une nouvelle version de Vibe, dans le dossier de l'application.
• Un journal des 200 dernières erreurs techniques, sans titre de musique, nom de fichier ni nom de compte. Vous pouvez le lire, le copier et l'effacer dans Paramètres > « Journal des erreurs ». Il n'est jamais envoyé.
Si la sauvegarde iCloud est activée sur votre iPhone, iOS peut aussi copier ces données dans votre propre compte iCloud (Réglages > votre nom > iCloud) ; l'éditeur n'y a pas accès.

3. Données transmises à des services tiers
Seulement lorsque la fonction concernée est utilisée, Vibe envoie des requêtes à :
• Apple (iTunes Search API) : titre et artiste des morceaux, ou votre recherche, pour compléter pochette, album, date de sortie et genre ; la date de sortie sert aussi à ranger les playlists d'artiste. Dans la recherche, la découverte et la page d'un artiste, les images et extraits audio de 30 secondes que vous consultez sont chargés depuis les serveurs d'Apple.
• MusicBrainz et Cover Art Archive (MetaBrainz Foundation) : titre et artiste, lorsque Apple ne trouve rien ou que vous choisissez cette source ; les requêtes identifient l'application (nom, version, contact de l'éditeur), jamais vous.
• Tune My Music : Vibe n'envoie rien à ce site. Le bouton « Ouvrir Tune My Music » ouvre votre navigateur ; c'est vous qui y déposez le fichier exporté, selon les conditions de ce site.
Au premier lancement, Vibe vous demande si vous souhaitez importer automatiquement vos fichiers audio puis, si vous acceptez, les enrichir automatiquement ; si vous refusez l'import, l'enrichissement automatique est désactivé. Il s'applique ensuite après chaque import (Apple, puis MusicBrainz en repli) tant qu'il est activé dans Paramètres > Confidentialité ; désactivé, aucune connexion automatique n'est faite : l'import et l'affichage restent entièrement hors-ligne.
Les pochettes trouvées pour votre bibliothèque sont téléchargées une seule fois depuis les serveurs d'Apple ou du Cover Art Archive, puis enregistrées sur votre appareil : leur affichage ne se connecte plus à internet. En revanche, les images et extraits affichés dans la recherche, la découverte, la page d'un artiste et la recherche de pochette de l'éditeur de métadonnées sont chargés au moment où vous les consultez. Comme pour toute connexion internet, votre adresse IP est alors visible par ces services, qui la traitent selon leurs propres politiques :
Apple : apple.com/legal/privacy
MetaBrainz (MusicBrainz, Cover Art Archive) : metabrainz.org/privacy
La police d'affichage est intégrée à l'application : aucun service de polices n'est contacté.

4. Base légale et transferts hors de l'Union européenne
L'enrichissement automatique (Apple, puis MusicBrainz en repli) repose sur votre consentement explicite, demandé au premier lancement. Vous pouvez le retirer à tout moment avec le réglage « Enrichissement automatique à l'importation » (Paramètres > Confidentialité) ; le retrait ne remet pas en cause les envois déjà faits. Les autres envois (recherche, découverte, page d'un artiste) n'ont lieu que lorsque vous utilisez la fonction concernée, à votre demande.
Apple (Apple Inc.) et la MetaBrainz Foundation (MusicBrainz, Cover Art Archive) sont établis aux États-Unis : les requêtes qui leur sont envoyées (titre, artiste ou recherche, et votre adresse IP) peuvent donc être traitées hors de l'Union européenne. Ces transferts reposent sur les garanties décrites par chacun de ces services dans sa politique de confidentialité (notamment le cadre de protection des données UE–États-Unis, pour les organisations qui y adhèrent).

$_permissions

6. Durée de conservation
Vos données restent sur l'appareil tant que l'application est installée, ou jusqu'à ce que vous les supprimiez (voir « Suppression de vos données »).

7. Vos droits
Vos données étant sur votre appareil, vous pouvez les consulter, les corriger et les supprimer directement dans l'application. Pour toute question : $_contactEmail. Pour les données traitées par Apple ou la MetaBrainz Foundation, adressez-vous à ces services. Vous pouvez introduire une réclamation auprès de la CNIL (cnil.fr).''',
      ),
      (
        LegalScreen.terms,
        Icons.description_outlined,
        '''1. Objet
Vibe est un lecteur de musique pour les fichiers audio présents sur votre appareil. En utilisant l'application, vous acceptez les présentes conditions.

2. Vos fichiers
Vibe ne télécharge et ne diffuse aucune musique. Vous êtes responsable des fichiers que vous importez (musique, photos, vidéos) et devez disposer des droits nécessaires pour les utiliser et les partager, notamment lors de l'export de playlists.

3. Contenus tiers
Les pochettes, métadonnées et aperçus proviennent de services tiers (Apple, MusicBrainz et Cover Art Archive) et restent la propriété de leurs titulaires. Leur exactitude n'est pas garantie et leur usage est soumis aux conditions de ces services.

4. Licence
L'éditeur vous accorde un droit d'utilisation personnel et gratuit de l'application. Les composants open source intégrés restent régis par leurs propres licences (voir « Licences open source »), qui prévalent pour ces composants.

5. Responsabilité
L'application est fournie « en l'état », sans garantie de fonctionnement ininterrompu. Dans les limites permises par la loi, l'éditeur ne peut être tenu responsable d'une perte de données : conservez une copie de vos fichiers audio.

6. Évolution et droit applicable
Ces conditions peuvent évoluer ; la date de dernière mise à jour figure en bas de cette page. Elles sont régies par le droit français.''',
      ),
      (
        'Tarifs et remboursement',
        Icons.receipt_long_outlined,
        '''Vibe est entièrement gratuite : aucun achat intégré, aucun abonnement, aucun frais caché. Aucune somme n'étant perçue, aucun remboursement n'est à prévoir.''',
      ),
      (
        'Cookies et traceurs',
        Icons.cookie_outlined,
        '''Vibe n'utilise ni cookie, ni traceur publicitaire ou de mesure d'audience. Les seules informations enregistrées sur l'appareil (préférences, bibliothèque) sont strictement nécessaires au fonctionnement de l'application : elles ne requièrent pas votre consentement et ne sont partagées avec personne. C'est pourquoi aucun bandeau de consentement n'est affiché.''',
      ),
      (
        'Âge minimum',
        Icons.family_restroom_outlined,
        '''Vibe ne demande aucun compte et l'éditeur ne collecte aucune donnée, y compris pour les mineurs. Les fonctions en ligne interrogent Apple et MusicBrainz, dont les services ont leurs propres conditions, notamment d'âge minimum. Si vous avez moins de 15 ans, demandez l'accord d'un parent avant de les utiliser.''',
      ),
      (
        'Suppression de vos données',
        Icons.delete_outline,
        '''Toutes vos données sont stockées sur votre appareil. Pour les supprimer :
• Un morceau : appui long > « Supprimer le fichier de l'appareil ».
• Une playlist : appui long sur sa pochette > « Supprimer ».
$_eraseAll
Les fichiers d'origine restés ailleurs sur l'appareil, les playlists exportées et une éventuelle sauvegarde iCloud ne sont pas concernés. L'éditeur ne détenant aucune donnée vous concernant, aucune demande de suppression ne lui est nécessaire.''',
      ),
      (
        'Crédits',
        Icons.palette_outlined,
        '''• Police Outfit : SIL Open Font License 1.1, intégrée à l'application (texte de la licence dans « Licences open source »).
• Métadonnées : Apple iTunes Search API ; MusicBrainz (données principales CC0, genres issus des tags MusicBrainz sous licence CC BY-NC-SA 3.0, musicbrainz.org).
• Pochettes : Apple ; Cover Art Archive (coverartarchive.org), chaque image restant la propriété de ses ayants droit.
• Analyse des fichiers audio hors ligne (silences, métadonnées, basses, tempo estimé) et enregistrement des photos et des vidéos recadrées : FFmpeg (ffmpeg.org), sous licence GNU LGPL 3.0, via la bibliothèque ffmpeg_kit_flutter_new_min, variante sans composant GPL. Le texte de la licence figure dans « Licences open source » ; les sources de FFmpeg sont disponibles sur ffmpeg.org/download.html et celles de la bibliothèque sur github.com/sk3llo/ffmpeg_kit_flutter.''',
      ),
    ];
