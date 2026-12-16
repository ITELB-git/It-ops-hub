import 'dart:convert';

import 'package:flutter/services.dart';

import 'local_store.dart';

/// Loads the company's starting inventory (without any passwords) on first run.
class Seeder {
  static const _flag = 'seeded.v1';

  static Future<void> seedIfEmpty(LocalStore store, {bool force = false}) async {
    if (!force && store.meta(_flag) != null) return;
    final raw = await rootBundle.loadString('assets/seed/seed.json');
    final data = jsonDecode(raw) as Map<String, dynamic>;
    data.forEach((table, rows) {
      store.putMany(table, List<Map<String, dynamic>>.from(rows as List), dirty: false);
    });
    store.setMeta(_flag, DateTime.now().toIso8601String());
  }
}
