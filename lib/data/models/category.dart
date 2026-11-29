class Category {
  Category({
    required this.id,
    required this.name,
    this.parentId,
    this.sortOrder = 0,
    this.isHidden = false,
  });

  final String id;
  final String name;
  final String? parentId;

  /// Position on a restaurant's menu. A menu is read Starters → Desserts,
  /// never alphabetically. Retail stores leave this at 0 and fall back to name
  /// order.
  final int sortOrder;

  /// Kept off the till — a seasonal section, or a kitchen that is closed.
  final bool isHidden;

  factory Category.fromJson(Map<String, dynamic> json) => Category(
        id: (json['id'] ?? '').toString(),
        name: (json['name'] ?? '').toString(),
        parentId: json['parentId']?.toString(),
        sortOrder: _toInt(json['sortOrder']),
        isHidden: json['isHidden'] == true,
      );

  static int _toInt(dynamic v) {
    if (v == null) return 0;
    if (v is int) return v;
    if (v is num) return v.toInt();
    return int.tryParse(v.toString()) ?? 0;
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        if (parentId != null) 'parentId': parentId,
        'sortOrder': sortOrder,
        'isHidden': isHidden,
      };
}
