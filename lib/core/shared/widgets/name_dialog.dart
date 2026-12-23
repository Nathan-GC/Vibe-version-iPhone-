import 'package:material_ui/material_ui.dart';

/// Demande un nom (carrousel, playlist). Le bouton reste inactif tant que le
/// champ est vide. `null` si l'utilisateur renonce, sinon le nom sans espaces
/// autour.
Future<String?> askName(
  BuildContext context, {
  required String title,
  required String confirmLabel,
  required String hint,
  String initial = '',
}) {
  return showDialog<String>(
    context: context,
    builder: (context) => _NameDialog(title: title, confirmLabel: confirmLabel, hint: hint, initial: initial),
  );
}

class _NameDialog extends StatefulWidget {
  const _NameDialog({required this.title, required this.confirmLabel, required this.hint, required this.initial});

  final String title;
  final String confirmLabel;
  final String hint;
  final String initial;

  @override
  State<_NameDialog> createState() => _NameDialogState();
}

class _NameDialogState extends State<_NameDialog> {
  late final TextEditingController _controller = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _confirm() {
    final String name = _controller.text.trim();
    if (name.isNotEmpty) Navigator.of(context).pop(name);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: TextField(
        controller: _controller,
        autofocus: true,
        textCapitalization: TextCapitalization.sentences,
        decoration: InputDecoration(hintText: widget.hint),
        onSubmitted: (_) => _confirm(),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Annuler')),
        ValueListenableBuilder<TextEditingValue>(
          valueListenable: _controller,
          builder: (context, value, _) => FilledButton(
            onPressed: value.text.trim().isEmpty ? null : _confirm,
            child: Text(widget.confirmLabel),
          ),
        ),
      ],
    );
  }
}
