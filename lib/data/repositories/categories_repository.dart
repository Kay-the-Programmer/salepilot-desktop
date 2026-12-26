import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../api/api_client.dart';
import '../db/app_database.dart';
import '../models/category.dart';

const _uuid = Uuid();

class CategoriesRepository {
  CategoriesRepository({required this.api, required this.db, this.viewer});
  final ApiClient api;
  final AppDatabase db;

  /// Who is signed in, as user and role. Without it nothing is remembered about
  /// versions and every pull downloads the list.
  final String? Function()? viewer;

  Stream<List<Category>> watchAll() => db.watchCategories().map(
        (rows) => rows
            .map(_toModel)
            .toList(),
      );

  Future<List<Category>> listAll() async {
    final rows = await db.allCategories();
    return rows.map(_toModel).toList();
  }

  Future<Category?> findById(String id) async {
    final rows = await db.allCategories();
    for (final r in rows) {
      if (r.id == id) return _toModel(r);
    }
    return null;
  }

  /// Concurrent callers share one request (see ProductsRepository.pullFromServer).
  Future<void> pullFromServer() {
    return _inFlight ??= _pull().whenComplete(() => _inFlight = null);
  }

  Future<void>? _inFlight;

  Future<void> _pull() async {
    final asking = viewer?.call();
    final answer = await api.getIfChanged(
      '/categories',
      version: await db.savedVersion('categories', asking),
    );
    if (answer.unchanged) return;
    final res = answer.data;
    final list = res is List
        ? res
        : (res is Map && res['data'] is List)
            ? res['data'] as List
            : null;
    final rows = (list ?? const []).map((j) {
      final c = Category.fromJson(Map<String, dynamic>.from(j as Map));
      return CategoriesCompanion.insert(
        id: c.id,
        name: c.name,
        parentId: Value(c.parentId),
        // Menu order, so a restaurant's sections render the way the owner
        // arranged them on the web rather than alphabetically.
        sortOrder: Value(c.sortOrder),
        isHidden: Value(c.isHidden),
      );
    }).toList();
    await db.transaction(() async {
      await db.upsertCategories(rows);
      // An answer that was not understood must not be remembered as the list.
      await db.saveVersion('categories',
          viewer: asking, version: list == null ? null : answer.version);
    });
  }

  /// Create a new category. Online: server creates + we upsert the returned
  /// row. Offline: fall back to a local-only row with `local-*` id so the
  /// user can attach it immediately; reconciliation happens on next pull.
  Future<Category> createCategory({required String name}) async {
    final body = {'name': name};
    try {
      final res = await api.post('/categories', body: body);
      final json = res is Map
          ? Map<String, dynamic>.from(res)
          : <String, dynamic>{};
      final inner = (json['data'] is Map)
          ? Map<String, dynamic>.from(json['data'] as Map)
          : json;
      final created = Category.fromJson(inner.isEmpty ? body : inner);
      final id = created.id.isEmpty ? 'local-${_uuid.v4()}' : created.id;
      await db.upsertCategories([
        CategoriesCompanion.insert(
          id: id,
          name: created.name,
          parentId: Value(created.parentId),
        ),
      ]);
      return Category(id: id, name: created.name, parentId: created.parentId);
    } on ApiException {
      final localId = 'local-${_uuid.v4()}';
      await db.upsertCategories([
        CategoriesCompanion.insert(id: localId, name: name),
      ]);
      return Category(id: localId, name: name);
    }
  }

  /// One place that turns a stored row into a model, so the menu-ordering
  /// fields cannot be dropped by one read path and kept by another.
  static Category _toModel(CategoryRow r) => Category(
        id: r.id,
        name: r.name,
        parentId: r.parentId,
        sortOrder: r.sortOrder,
        isHidden: r.isHidden,
      );
}
