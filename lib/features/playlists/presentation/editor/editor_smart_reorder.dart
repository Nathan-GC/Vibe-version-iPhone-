import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/shared/widgets/fast_scrollbar.dart';
import '../../../../core/shared/widgets/track_row.dart';
import '../../../../core/theme/design_system/app_spacing.dart';
import '../../domain/playlist_editor_entry.dart';
import 'editor_track_row.dart';

/// Réorganisation par bloc : cocher des titres, même éloignés, puis les réunir à
/// une position. [entries] : les titres visibles seulement.
class EditorSmartReorder extends StatelessWidget {
  const EditorSmartReorder({
    super.key,
    required this.controller,
    required this.entries,
    required this.selectedKeys,
    required this.onToggle,
    required this.onLongPress,
    required this.onMove,
  });

  final ScrollController controller;
  final List<PlaylistEditorEntry> entries;
  final Set<String> selectedKeys;
  final ValueChanged<PlaylistEditorEntry> onToggle;
  final ValueChanged<PlaylistEditorEntry> onLongPress;

  /// Nul pendant un enregistrement.
  final VoidCallback? onMove;

  @override
  Widget build(BuildContext context) {
    final int count = entries.where((entry) => selectedKeys.contains(entry.key)).length;
    return Column(
      children: [
        Expanded(
          child: FastScrollbar(
            controller: controller,
            child: CustomScrollView(
              controller: controller,
              slivers: [
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(AppSpacing.m, AppSpacing.s, AppSpacing.m, AppSpacing.s),
                    child: Text(
                      '1. Coche les titres à regrouper, même éloignés.\n'
                      '2. « Déplacer » : ils sont réunis à la position choisie, dans leur ordre actuel.',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                ),
                SliverFixedExtentList.builder(
                  itemCount: entries.length,
                  itemExtent: TrackRow.extentOf(context),
                  itemBuilder: (context, index) {
                    final PlaylistEditorEntry entry = entries[index];
                    return EditorTrackRow(
                      key: ValueKey(entry.key),
                      entry: entry,
                      leading: Checkbox(
                        value: selectedKeys.contains(entry.key),
                        semanticLabel: 'Sélectionner ${entry.title}',
                        onChanged: (_) => onToggle(entry),
                      ),
                      // La position, pour viser la cible.
                      trailing: Text('${index + 1}', semanticsLabel: 'position ${index + 1}'),
                      onTap: () => onToggle(entry),
                      onLongPress: () => onLongPress(entry),
                    );
                  },
                ),
              ],
            ),
          ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.m),
            // Le bouton passe sous le texte quand la place manque (grand texte).
            child: SizedBox(
              width: double.infinity,
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: AppSpacing.s,
                runSpacing: AppSpacing.xs,
                children: [
                  Text(count == 0
                      ? 'Aucun titre sélectionné'
                      : '$count titre${count > 1 ? 's' : ''} sélectionné${count > 1 ? 's' : ''}'),
                  FilledButton.icon(
                    icon: const Icon(Icons.low_priority),
                    label: const Text('Déplacer…'),
                    onPressed: count == 0 ? null : onMove,
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Position (1 à [maxPosition]) que prendra le premier titre du bloc.
Future<int?> askBlockPosition(BuildContext context, {required int count, required int maxPosition}) => showDialog<int>(
      context: context,
      builder: (context) => _MoveBlockDialog(count: count, maxPosition: maxPosition),
    );

// StatefulWidget pour posséder (et libérer) son contrôleur de saisie.
class _MoveBlockDialog extends StatefulWidget {
  const _MoveBlockDialog({required this.count, required this.maxPosition});

  final int count;
  final int maxPosition;

  @override
  State<_MoveBlockDialog> createState() => _MoveBlockDialogState();
}

class _MoveBlockDialogState extends State<_MoveBlockDialog> {
  final TextEditingController _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final int? position = int.tryParse(_controller.text);
    if (position == null) return;
    Navigator.of(context).pop(position.clamp(1, widget.maxPosition));
  }

  @override
  Widget build(BuildContext context) {
    final int count = widget.count;
    return AlertDialog(
      scrollable: true,
      title: Text('Déplacer $count titre${count > 1 ? 's' : ''}'),
      content: TextField(
        controller: _controller,
        autofocus: true,
        keyboardType: TextInputType.number,
        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
        decoration: InputDecoration(
          labelText: 'Nouvelle position',
          helperText: 'De 1 à ${widget.maxPosition} — position du 1er titre du bloc',
          helperMaxLines: 3,
        ),
        onSubmitted: (_) => _submit(),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(1), child: const Text('Au début')),
        TextButton(onPressed: () => Navigator.of(context).pop(widget.maxPosition), child: const Text('À la fin')),
        FilledButton(onPressed: _submit, child: const Text('Déplacer')),
      ],
    );
  }
}
