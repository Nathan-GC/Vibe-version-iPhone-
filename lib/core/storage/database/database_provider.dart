import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app_database.dart';

/// Instance unique de la base locale, partagée par tous les repositories.
final Provider<AppDatabase> appDatabaseProvider = Provider<AppDatabase>((ref) {
  final AppDatabase db = AppDatabase();
  ref.onDispose(db.close);
  return db;
});
