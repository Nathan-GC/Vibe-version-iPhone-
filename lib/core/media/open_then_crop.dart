import 'dart:async';

import 'package:material_ui/material_ui.dart';

/// Ouvre la page « Recadrer » tout de suite, pendant que la photo ou la vidéo choisie se lit. Sans elle rien ne bougeait à
/// l'écran, parfois plus de trois secondes : le lecteur d'Android insiste avant de renoncer à une vidéo illisible.
///
/// Rend ce que rend la page de [builder], `null` si on quitte. L'échec de [open] est relancé ici, une fois la page fermée.
Future<String?> openThenCrop<T extends Object>(
  NavigatorState navigator, {
  required Future<T> Function() open,
  required FutureOr<void> Function(T media) discard,
  required Widget Function(BuildContext context, T media) builder,
}) async {
  // L'écran d'où l'on vient a pu se fermer pendant que la galerie était ouverte.
  if (!navigator.mounted) return null;
  // Navigateur racine : la page couvre aussi la barre d'onglets.
  final Object? result = await Navigator.of(navigator.context, rootNavigator: true).push<Object>(
    MaterialPageRoute<Object>(
      fullscreenDialog: true,
      builder: (_) => _Opening<T>(open: open, discard: discard, builder: builder),
    ),
  );
  if (result is _Failure) Error.throwWithStackTrace(result.error, result.stack);
  return result as String?;
}

class _Failure {
  const _Failure(this.error, this.stack);

  final Object error;
  final StackTrace stack;
}

class _Opening<T extends Object> extends StatefulWidget {
  const _Opening({required this.open, required this.discard, required this.builder});

  final Future<T> Function() open;
  final FutureOr<void> Function(T media) discard;
  final Widget Function(BuildContext context, T media) builder;

  @override
  State<_Opening<T>> createState() => _OpeningState<T>();
}

class _OpeningState<T extends Object> extends State<_Opening<T>> {
  /// Construite une seule fois : le cadre ne change pas de forme sous les doigts quand la fenêtre change de taille.
  Widget? _page;

  @override
  void initState() {
    super.initState();
    unawaited(_open());
  }

  Future<void> _open() async {
    try {
      final T media = await widget.open();
      if (!mounted) return await widget.discard(media);
      setState(() => _page = widget.builder(context, media));
    } on Object catch (error, stack) {
      // Déjà en train de se fermer : un second retour fermerait l'écran d'en dessous.
      if (mounted && ModalRoute.of(context)!.isCurrent) Navigator.of(context).pop(_Failure(error, stack));
    }
  }

  @override
  Widget build(BuildContext context) =>
      _page ??
      Scaffold(
        appBar: AppBar(
          leading: IconButton(
            tooltip: 'Annuler',
            icon: const Icon(Icons.close),
            onPressed: () => Navigator.of(context).pop(),
          ),
          title: const Text('Recadrer'),
        ),
        body: const Center(child: CircularProgressIndicator(semanticsLabel: 'Ouverture')),
      );
}
