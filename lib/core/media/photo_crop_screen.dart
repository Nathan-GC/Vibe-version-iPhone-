import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../diagnostics/error_journal.dart';
import '../storage/storage_manager/storage_manager_service.dart';
import '../theme/design_system/app_spacing.dart';
import 'crop_frame.dart';
import 'crop_geometry.dart';
import 'photo_export.dart';

/// FFmpeg n'existe pas en test.
@visibleForTesting
JpegWriter jpegWriter = writeJpeg;

/// Page « Recadrer » d'une photo. Se ferme avec le chemin d'un JPEG neuf dans le
/// cache de l'app, ou sans rien si on la quitte.
class PhotoCropScreen extends StatefulWidget {
  const PhotoCropScreen({super.key, required this.photo, required this.target, required this.errorPlace});

  /// Libérée par la page, après sa sortie de l'écran.
  final OpenedPhoto photo;

  /// Taille voulue ; ses proportions sont celles du cadre.
  final Size target;

  /// Rubrique du Journal des erreurs.
  final String errorPlace;

  @override
  State<PhotoCropScreen> createState() => _PhotoCropScreenState();
}

class _PhotoCropScreenState extends State<PhotoCropScreen> {
  late Rect _crop = centeredCrop(widget.photo.size, widget.target.aspectRatio);
  bool _saving = false;

  @override
  void dispose() {
    widget.photo.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    // Un second appui peut arriver avant que le bouton ne soit redessiné.
    if (_saving) return;
    setState(() => _saving = true);
    try {
      final File output = await StorageManagerService.newCropFile('.jpg');
      await exportPhoto(widget.photo, crop: _crop, target: widget.target, output: output.path, write: jpegWriter);
      if (mounted) {
        Navigator.of(context).pop(output.path);
      } else {
        await StorageManagerService.discardCachedFile(output);
      }
    } on Object catch (error, stack) {
      recordError(widget.errorPlace, error, stack);
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Impossible d\'enregistrer la photo')));
    }
  }

  @override
  Widget build(BuildContext context) {
    // Pas de retour pendant l'écriture : le fichier d'origine sert encore.
    return PopScope(
      canPop: !_saving,
      child: Scaffold(
        appBar: AppBar(
          leading: IconButton(
            tooltip: 'Annuler',
            icon: const Icon(Icons.close),
            onPressed: _saving ? null : () => Navigator.of(context).pop(),
          ),
          title: const Text('Recadrer'),
        ),
        body: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(AppSpacing.m, AppSpacing.s, AppSpacing.m, AppSpacing.m),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text('Déplace la photo, pince pour zoomer.', textAlign: TextAlign.center),
                const SizedBox(height: AppSpacing.s),
                Expanded(
                  child: IgnorePointer(
                    ignoring: _saving,
                    child: CropFrame(
                      mediaSize: widget.photo.size,
                      aspectRatio: widget.target.aspectRatio,
                      crop: _crop,
                      onChanged: (crop) => _crop = crop,
                      // Le fond d'un PNG détouré, tel qu'il sera enregistré (voir `exportPhoto`).
                      child: ColoredBox(
                        color: Colors.white,
                        child: RawImage(image: widget.photo.preview, fit: BoxFit.fill),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: AppSpacing.s),
                FilledButton(
                  onPressed: _saving ? null : _save,
                  child: _saving
                      ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                      : const Text('Valider'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
