import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:disk_space_plus/disk_space_plus.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../platform/app_platform.dart';
import '../filename_sanitizer/filename_sanitizer.dart';
import '../music_folder_resolver.dart';
import 'imported_audio_file.dart';
import 'insufficient_storage_exception.dart';

/// Point de passage obligé pour toute copie de fichier vers /Music/AppFolder/ :
/// garantit que [checkAvailableStorage] est vérifié avant chaque écriture disque
/// (Disk Guard) et centralise le renommage des fichiers.
class StorageManagerService {
  /// [appFolderResolver] : surchargeable en test (sinon [MusicFolderResolver.resolve]).
  StorageManagerService({
    DiskSpacePlus? diskSpace,
    FilenameSanitizer? filenameSanitizer,
    Future<Directory> Function()? appFolderResolver,
    this.isUsed,
  })  : _diskSpace = diskSpace ?? DiskSpacePlus(),
        _filenameSanitizer = filenameSanitizer ?? FilenameSanitizer(),
        _resolveAppFolder = appFolderResolver ?? MusicFolderResolver.resolve;

  final DiskSpacePlus _diskSpace;
  final FilenameSanitizer _filenameSanitizer;
  final Future<Directory> Function() _resolveAppFolder;

  /// Un titre, en bibliothèque ou masqué, montre-t-il encore cette image ? Le nom
  /// du fichier ne suffit pas à le savoir : la pochette d'une autre version
  /// (`<id>~2`) porte l'id de base, celle d'un titre renommé son ancien id.
  final Future<bool> Function(String path)? isUsed;

  static final RegExp _illegalFilenameChars = RegExp(r'[\\/:*?"<>|]');

  Future<void> checkAvailableStorage(int requiredBytes) async {
    final double? freeMb = await _diskSpace.getFreeDiskSpace;
    // `disk_space_plus` (plugin tiers) peut renvoyer null si le canal natif
    // échoue — un espace "impossible à déterminer" n'est PAS un espace nul :
    // le traiter comme tel bloquait silencieusement TOUS les imports dès que
    // le plugin ratait un appel, sans aucun message clair côté utilisateur.
    // On laisse plutôt l'écriture disque elle-même échouer si le disque est
    // réellement plein.
    if (freeMb == null) return;

    final int availableBytes = (freeMb * 1024 * 1024).round();
    if (availableBytes < requiredBytes) {
      throw InsufficientStorageException(requiredBytes: requiredBytes, availableBytes: availableBytes);
    }
  }

  /// Copie le fichier source vers /Music/AppFolder/, renommé en
  /// `{artist}-{title}` d'après le nom de fichier sanitizé. L'extension reste la
  /// sienne : l'iPhone refuse d'ouvrir un `.m4a` nommé `.mp3`.
  /// Renvoie aussi ce résultat de sanitization (calculé sur le nom *original*)
  /// pour que le scan n'ait pas à le redériver depuis le nom déjà renommé.
  Future<ImportedAudioFile> importAudioFile(File sourceFile) async {
    final int sizeBytes = await sourceFile.length();
    await checkAvailableStorage(sizeBytes);

    final Directory appFolder = await _resolveAppFolder();

    final SanitizedFilename sanitized = _filenameSanitizer.sanitizeFilename(p.basename(sourceFile.path));
    final String artist = sanitized.artist.replaceAll(_illegalFilenameChars, '');
    final String title = sanitized.title.replaceAll(_illegalFilenameChars, '');
    // Deux imports différents peuvent sanitizer vers le même nom (ex. deux
    // fichiers "Unknown" faute de tags/nom exploitable) — sans garde-fou,
    // le second écraserait silencieusement le premier sur disque.
    final String extension = p.extension(sourceFile.path).toLowerCase();
    final String name = '${_stemOf('$artist-$title')}${extension.isEmpty ? '.mp3' : extension}';
    final String targetPath = await _uniquePath(p.join(appFolder.path, name));

    return ImportedAudioFile(file: await sourceFile.copy(targetPath), sanitizedFromOriginalName: sanitized);
  }

  Future<String> _uniquePath(String path) async {
    if (!await File(path).exists()) return path;

    final String dir = p.dirname(path);
    final String base = p.basenameWithoutExtension(path);
    final String ext = p.extension(path);

    int counter = 2;
    String candidate = p.join(dir, '$base ($counter)$ext');
    while (await File(candidate).exists()) {
      counter++;
      candidate = p.join(dir, '$base ($counter)$ext');
    }
    return candidate;
  }

  /// Un nom de fichier est limité à 255 octets, qu'un titre japonais ou cyrillique
  /// dépasse vite (trois ou deux octets par lettre) : la copie échouait. Au-delà,
  /// le début de [name] et son empreinte.
  static String _stemOf(String name) {
    final List<int> bytes = utf8.encode(name);
    if (bytes.length <= 200) return name;
    return '${String.fromCharCodes(name.runes.take(40))}-${sha1.convert(bytes)}';
  }

  /// Chemin neuf `Music/AppFolder/<folderName>/<id>_<epochMs><extension>`, unique
  /// à chaque appel : réécrire toujours le même chemin cassait la vidéo en cours
  /// de lecture (ExoPlayer garde le fichier ouvert) et laissait le cache d'images
  /// Flutter (indexé par chemin) servir l'ancienne image.
  Future<String> newOwnedFilePath(String folderName, String id, String extension) async {
    final Directory appFolder = await _resolveAppFolder();
    final Directory folder = Directory(p.join(appFolder.path, folderName));
    if (!await folder.exists()) {
      await folder.create(recursive: true);
    }
    final String stem = _stemOf(id);
    int stamp = DateTime.now().millisecondsSinceEpoch;
    String path = p.join(folder.path, '${stem}_$stamp$extension');
    // Deux appels dans la même milliseconde ne doivent pas produire le même nom.
    while (await File(path).exists()) {
      stamp++;
      path = p.join(folder.path, '${stem}_$stamp$extension');
    }
    return path;
  }

  /// Supprime, dans `<folderName>/`, les fichiers des ids de [keep] autres que le
  /// chemin à garder pour chacun (vide : aucun) : ancien format `<id><ext>` et
  /// nouveau `<id>_<epochMs><ext>`. Une seule lecture du dossier, quel que soit le
  /// nombre d'ids. Au mieux : ne lève jamais d'erreur.
  Future<void> deleteOtherOwnedFiles(
    String folderName,
    Map<String, String> keep, {
    bool Function(String extension)? onlyExtension,
  }) async {
    if (keep.isEmpty) return;
    // Un id long a pu servir de nom tel quel avant d'être raccourci.
    final Map<String, String> keepByStem = {
      for (final MapEntry(key: id, value: path) in keep.entries)
        for (final String stem in {id, _stemOf(id)}) stem: path.isEmpty ? '' : p.normalize(path),
    };
    try {
      final Directory appFolder = await _resolveAppFolder();
      final Directory folder = Directory(p.join(appFolder.path, folderName));
      if (!await folder.exists()) return;
      await for (final FileSystemEntity entity in folder.list(followLinks: false)) {
        if (entity is! File) continue;
        final String name = p.basenameWithoutExtension(entity.path);
        final String? kept = keepByStem[name] ?? keepByStem[name.replaceFirst(_stampSuffix, '')];
        if (kept == null || kept == p.normalize(entity.path)) continue;
        if (onlyExtension != null && !onlyExtension(p.extension(entity.path))) continue;
        if (await isUsed?.call(entity.path) ?? false) continue;
        await _deleteQuietly(entity);
      }
    } catch (_) {
      // Nettoyage purement opportuniste (dossier illisible, stockage démonté…).
    }
  }

  /// Exactement un `epochMs`, 13 chiffres jusqu'en 2286 : l'id `artiste_titre_2`
  /// n'est pas un fichier de l'id `artiste_titre`.
  static final RegExp _stampSuffix = RegExp(r'_\d{13}$');

  static Future<void> _deleteQuietly(FileSystemEntity entity) async {
    try {
      if (await entity.exists()) await entity.delete(recursive: entity is Directory);
    } on FileSystemException {
      // Fichier verrouillé ou déjà parti : le prochain import réessaiera.
    }
  }

  static const Set<String> _videoExtensions = {'.mp4', '.mov', '.m4v', '.webm', '.mkv', '.3gp'};
  static bool _isVideoExtension(String ext) => _videoExtensions.contains(ext.toLowerCase());

  /// Copie [sourceFile], fait enregistrer son nouveau chemin en base par [save],
  /// puis seulement supprime l'ancien fichier : si l'un des deux échoue, la copie
  /// est retirée, l'ancien fichier et la base restent intacts, et l'erreur remonte.
  ///
  /// [sameKind] : image et vidéo de fond d'une même playlist cohabitent dans
  /// `vibe_backgrounds/` ; importer l'une ne doit pas supprimer l'autre.
  Future<void> _importOwned(
    File sourceFile,
    String folderName,
    String id,
    Future<void> Function(String path) save, {
    bool Function(String extension)? sameKind,
  }) async {
    await checkAvailableStorage(await sourceFile.length());

    final File copy = File(await newOwnedFilePath(folderName, id, p.extension(sourceFile.path)));
    try {
      await sourceFile.copy(copy.path);
      await save(copy.path);
    } catch (_) {
      await _deleteQuietly(copy);
      rethrow;
    }
    await deleteOtherOwnedFiles(folderName, {id: copy.path}, onlyExtension: sameKind);
    await discardCachedFile(sourceFile);
  }

  /// `image_picker` copie ce qui est choisi dans le cache de l'app et l'y laisse :
  /// une vidéo de fond y restait en double. Sert aussi aux fichiers en attente
  /// qu'on abandonne. Jamais un fichier hors du cache.
  static Future<void> discardCachedFile(File file) async {
    try {
      final Directory cache = await getTemporaryDirectory();
      // iOS : `image_picker` copie dans tmp/, à côté du cache.
      final bool pickedOnIphone = AppPlatform.isIOS && p.basename(file.path).startsWith('image_picker_');
      if (pickedOnIphone || p.isWithin(cache.path, file.path)) await _deleteQuietly(file);
    } catch (_) {
      // Plateforme sans cache : Android videra le sien au besoin.
    }
  }

  static const String _cropPrefix = 'recadrage_';

  /// Fichier neuf du cache où écrire une photo ou une vidéo recadrée.
  static Future<File> newCropFile(String extension) async {
    final Directory cache = await getTemporaryDirectory();
    return File(p.join(cache.path, '$_cropPrefix${DateTime.now().millisecondsSinceEpoch}$extension'));
  }

  /// Recadrages non enregistrés, analyses audio coupées avec l'app (voir
  /// `BassAnalysisService` et `SilenceTrimmer`), photos réduites par `image_picker`.
  static final RegExp _abandonedFile = RegExp('^($_cropPrefix|bass_analysis_|silence_|scaled_)');

  /// `image_picker` range chaque copie dans un dossier au nom aléatoire.
  static final RegExp _pickerFolder = RegExp(r'^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$');

  /// Au démarrage : vide du cache ce que plus personne n'attend. Jusqu'à la 1.6.1,
  /// chaque vidéo de fond choisie y laissait une copie entière.
  static Future<void> deleteAbandonedFiles({@visibleForTesting DateTime? now}) async {
    final Directory cache = await getTemporaryDirectory();
    await for (final FileSystemEntity entry in cache.list()) {
      final String name = p.basename(entry.path);
      final Duration? delay = switch (entry) {
        Directory() when _pickerFolder.hasMatch(name) => Duration.zero,
        // Copie de l'APK choisi dans Paramètres : Android peut relancer l'app
        // pendant que l'utilisateur autorise l'installation, qui la lit ensuite.
        Directory() when name == 'file_picker' => const Duration(hours: 1),
        // Une analyse a pu commencer dès l'ouverture : son fichier est tout récent.
        File() when _abandonedFile.hasMatch(name) => const Duration(minutes: 1),
        _ => null,
      };
      if (delay == null) continue;
      final Duration age = (now ?? DateTime.now()).difference((await entry.stat()).modified);
      if (age >= delay) await _deleteQuietly(entry);
    }
  }

  /// Copie une image choisie via `image_picker` (Vibe Creator) dans
  /// `Music/AppFolder/vibe_backgrounds/<playlistId>_<epochMs>.<ext>` (chemin
  /// unique), puis supprime les anciens fichiers de cette playlist. [save] : voir
  /// [_importOwned], comme pour les imports suivants.
  Future<void> importVibeBackgroundImage(
    File sourceFile,
    String playlistId, {
    required Future<void> Function(String path) save,
  }) =>
      _importOwned(sourceFile, 'vibe_backgrounds', playlistId, save, sameKind: (String e) => !_isVideoExtension(e));

  /// Vidéo de fond (Vibe Creator, Section 4.3) : même dossier et même principe
  /// que [importVibeBackgroundImage]. Le chemin unique force
  /// `VibeVideoBackground` à recharger la vidéo.
  Future<void> importVibeBackgroundVideo(
    File sourceFile,
    String playlistId, {
    required Future<void> Function(String path) save,
  }) =>
      _importOwned(sourceFile, 'vibe_backgrounds', playlistId, save, sameKind: _isVideoExtension);

  /// Image de la Vibe "Behind the window" (preset `neon`), dans son propre
  /// dossier `Music/AppFolder/window_backgrounds/` : surtout pas
  /// `vibe_backgrounds/`, sinon importer l'une supprimerait celle de la Vibe
  /// personnalisée de la même playlist (même id). Remplace l'éventuelle image
  /// précédente de cette playlist.
  Future<void> importWindowBackgroundImage(
    File sourceFile,
    String playlistId, {
    required Future<void> Function(String path) save,
  }) =>
      _importOwned(sourceFile, 'window_backgrounds', playlistId, save);

  /// Pochette choisie manuellement (appui long sur un morceau) dans
  /// `Music/AppFolder/track_covers/`.
  Future<void> importTrackCoverImage(
    File sourceFile,
    String trackId, {
    required Future<void> Function(String path) save,
  }) =>
      _importOwned(sourceFile, 'track_covers', trackId, save);

  /// Pochette de playlist choisie depuis l'éditeur dans
  /// `Music/AppFolder/playlist_covers/`.
  Future<void> importPlaylistCoverImage(
    File sourceFile,
    String playlistId, {
    required Future<void> Function(String path) save,
  }) =>
      _importOwned(sourceFile, 'playlist_covers', playlistId, save);

  /// Pochette, image et vidéo de fond d'une playlist qui vient d'être supprimée.
  Future<void> deletePlaylistFiles(String playlistId) async {
    for (final String folder in const ['playlist_covers', 'vibe_backgrounds', 'window_backgrounds']) {
      await deleteOtherOwnedFiles(folder, {playlistId: ''});
    }
  }

  /// Pochettes de titres qui viennent d'être supprimés : id de chaque titre et
  /// chemin de sa pochette, qui peut porter un autre id (voir [isUsed]).
  Future<void> deleteTrackCovers(Map<String, String> coverPathById) => deleteOtherOwnedFiles('track_covers', {
        for (final MapEntry(key: id, value: path) in coverPathById.entries) ...{
          id: '',
          p.basenameWithoutExtension(path).replaceFirst(_stampSuffix, ''): '',
        },
      });
}
