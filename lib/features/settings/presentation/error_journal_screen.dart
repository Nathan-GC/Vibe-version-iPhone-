import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/diagnostics/error_journal.dart';
import '../../../core/networking/musicbrainz/musicbrainz_client.dart';
import '../../../core/shared/widgets/fast_scrollbar.dart';
import '../../../core/theme/design_system/app_spacing.dart';

/// À invalider pour relire : le journal ne prévient pas, une erreur peut
/// survenir pendant un dessin.
final errorJournalEntriesProvider = FutureProvider.autoDispose<List<ErrorEntry>>((ref) => ErrorJournal.instance.read());

/// Paramètres > Journal des erreurs (D59).
class ErrorJournalScreen extends ConsumerWidget {
  const ErrorJournalScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final List<ErrorEntry>? entries = ref.watch(errorJournalEntriesProvider).value;
    final TextTheme text = Theme.of(context).textTheme;

    return Scaffold(
      appBar: AppBar(title: const Text('Journal des erreurs')),
      body: entries == null
          ? const SizedBox.shrink()
          : FastScrollbar(
              child: ListView.builder(
                padding: const EdgeInsets.all(AppSpacing.m),
                itemCount: entries.length + 1,
                itemBuilder: (context, index) {
                  if (index == 0) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('Ce journal reste sur ton téléphone. Copie-le pour signaler un problème.'),
                        const SizedBox(height: AppSpacing.m),
                        if (entries.isEmpty)
                          const Text('Aucune erreur enregistrée.')
                        else
                          Wrap(
                            spacing: AppSpacing.s,
                            runSpacing: AppSpacing.s,
                            children: [
                              FilledButton.icon(
                                onPressed: () => _copy(context, entries),
                                icon: const Icon(Icons.copy_outlined),
                                label: const Text('Copier'),
                              ),
                              OutlinedButton.icon(
                                onPressed: () => _clear(context, ref),
                                icon: const Icon(Icons.delete_outline),
                                label: const Text('Effacer'),
                              ),
                            ],
                          ),
                        const SizedBox(height: AppSpacing.s),
                      ],
                    );
                  }
                  final ErrorEntry entry = entries[index - 1];
                  return Padding(
                    padding: const EdgeInsets.symmetric(vertical: AppSpacing.s),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [Text(_heading(entry), style: text.titleSmall), Text(entry.message)],
                    ),
                  );
                },
              ),
            ),
    );
  }

  static String _heading(ErrorEntry entry) {
    String two(int value) => '$value'.padLeft(2, '0');
    final DateTime d = entry.date;
    return '${two(d.day)}/${two(d.month)}/${d.year} ${two(d.hour)}:${two(d.minute)} · ${entry.place}'
        '${entry.count > 1 ? ' · ×${entry.count}' : ''}';
  }

  Future<void> _copy(BuildContext context, List<ErrorEntry> entries) async {
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    final String report = [
      // La version de l'app n'est écrite qu'à cet endroit du code.
      '${MusicBrainzClient.userAgent.split(' ').first} · '
          '${Platform.operatingSystem} ${Platform.operatingSystemVersion}',
      for (final ErrorEntry entry in entries) ['', _heading(entry), entry.message, ...entry.stack].join('\n'),
    ].join('\n');
    await Clipboard.setData(ClipboardData(text: report));
    messenger.showSnackBar(const SnackBar(content: Text('Journal copié')));
  }

  Future<void> _clear(BuildContext context, WidgetRef ref) async {
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Effacer le journal ?'),
        content: const Text('Les erreurs enregistrées seront perdues.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Annuler')),
          TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('Effacer')),
        ],
      ),
    );
    if (confirmed != true) return;
    await ErrorJournal.instance.clear();
    if (context.mounted) ref.invalidate(errorJournalEntriesProvider);
  }
}
