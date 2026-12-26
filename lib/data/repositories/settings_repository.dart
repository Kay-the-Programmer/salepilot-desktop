import 'dart:convert';

import '../api/api_client.dart';
import '../db/app_database.dart';
import '../models/store_settings.dart';

class SettingsRepository {
  SettingsRepository({required this.api, required this.db, this.viewer});
  final ApiClient api;
  final AppDatabase db;

  /// Who is signed in, as user and role. Without it nothing is remembered about
  /// versions and every pull downloads the list.
  final String? Function()? viewer;

  static const _key = 'store_settings_json';

  Future<StoreSettings> load() async {
    final raw = await db.getSetting(_key);
    if (raw == null) return StoreSettings();
    try {
      return StoreSettings.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {
      return StoreSettings();
    }
  }

  Future<StoreSettings> pullFromServer() async {
    try {
      final asking = viewer?.call();
      final answer = await api.getIfChanged(
        '/settings',
        version: await db.savedVersion('settings', asking),
      );
      if (answer.unchanged) return load();
      final res = answer.data;
      Map<String, dynamic> json;
      if (res is Map) {
        json = Map<String, dynamic>.from(res);
      } else {
        json = const {};
      }
      final settings = StoreSettings.fromJson(json);
      await db.transaction(() async {
        await db.setSetting(_key, jsonEncode(settings.toJson()));
        await db.saveVersion('settings',
            viewer: asking, version: res is Map ? answer.version : null);
      });
      return settings;
    } on ApiException {
      // Endpoint may not exist or user lacks permission — fall back to defaults
      return load();
    }
  }
}
