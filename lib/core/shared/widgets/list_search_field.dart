import 'package:material_ui/material_ui.dart';

/// En dessous de ce nombre de titres, un écran n'affiche pas de recherche.
const int kSearchFieldMinTracks = 12;

/// Range le clavier pour de bon. `FocusScope.of(context).unfocus()` ne suffit pas :
/// la page garde le champ en mémoire, et le clavier revient en fermant une feuille.
void leaveTextField() => FocusManager.instance.primaryFocus?.unfocus();

/// Champ de recherche au-dessus d'une liste. Toucher ailleurs le quitte.
class ListSearchField extends StatelessWidget {
  const ListSearchField({super.key, required this.controller, required this.onChanged, this.hintText});

  final TextEditingController controller;
  final ValueChanged<String> onChanged;
  final String? hintText;

  @override
  Widget build(BuildContext context) {
    // Écoute le contrôleur : la croix suit le texte même si l'écran ne se
    // reconstruit pas.
    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: controller,
      builder: (context, value, _) => TextField(
        controller: controller,
        textInputAction: TextInputAction.search,
        decoration: InputDecoration(
          prefixIcon: const Icon(Icons.search),
          hintText: hintText,
          border: const OutlineInputBorder(),
          isDense: true,
          suffixIcon: value.text.isEmpty
              ? null
              : IconButton(
                  icon: const Icon(Icons.clear),
                  tooltip: 'Effacer',
                  onPressed: () {
                    controller.clear();
                    onChanged('');
                  },
                ),
        ),
        onChanged: onChanged,
        onTapOutside: (_) => leaveTextField(),
      ),
    );
  }
}
