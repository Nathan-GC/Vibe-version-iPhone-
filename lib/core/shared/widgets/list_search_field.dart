import 'package:material_ui/material_ui.dart';

/// En dessous de ce nombre de titres, un écran n'affiche pas de recherche.
const int kSearchFieldMinTracks = 12;

/// Range le clavier pour de bon. `FocusScope.of(context).unfocus()` ne suffit pas :
/// la page garde le champ en mémoire, et le clavier revient en fermant une feuille.
void leaveTextField() => FocusManager.instance.primaryFocus?.unfocus();

/// Champ de recherche au-dessus d'une liste. Toucher ailleurs le quitte.
class ListSearchField extends StatelessWidget {
  const ListSearchField({
    super.key,
    required this.controller,
    required this.onChanged,
    this.results,
    this.hintText,
    this.color,
  });

  final TextEditingController controller;
  final ValueChanged<String> onChanged;

  /// Défilement de la liste filtrée : remis en haut quand le texte change, sinon
  /// les premiers résultats resteraient au-dessus de l'écran.
  final ScrollController? results;

  final String? hintText;

  /// Couleur de tout le champ, sur un fond où celles du thème sont illisibles.
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final Color? color = this.color;
    OutlineInputBorder? outline(Color? side, [double width = 1]) =>
        side == null ? null : OutlineInputBorder(borderSide: BorderSide(color: side, width: width));
    void changed(String text) {
      if (results?.hasClients ?? false) results!.jumpTo(0);
      onChanged(text);
    }

    // Écoute le contrôleur : la croix suit le texte même si l'écran ne se
    // reconstruit pas.
    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: controller,
      builder: (context, value, _) => TextField(
        controller: controller,
        textInputAction: TextInputAction.search,
        style: color == null ? null : TextStyle(color: color),
        cursorColor: color,
        decoration: InputDecoration(
          prefixIcon: const Icon(Icons.search),
          hintText: hintText,
          border: const OutlineInputBorder(),
          enabledBorder: outline(color?.withValues(alpha: 0.5)),
          focusedBorder: outline(color, 2),
          hintStyle: color == null ? null : TextStyle(color: color.withValues(alpha: 0.7)),
          prefixIconColor: color,
          suffixIconColor: color,
          isDense: true,
          suffixIcon: value.text.isEmpty
              ? null
              : IconButton(
                  icon: const Icon(Icons.clear),
                  tooltip: 'Effacer',
                  onPressed: () {
                    controller.clear();
                    changed('');
                  },
                ),
        ),
        onChanged: changed,
        onTapOutside: (_) => leaveTextField(),
      ),
    );
  }
}
