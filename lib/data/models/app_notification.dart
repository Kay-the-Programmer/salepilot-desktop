/// A store/user notification from the backend `notifications` table, served by
/// GET /notifications/stores/:storeId as a camelCase array (same contract the
/// web app's NotificationContext consumes).
class AppNotification {
  AppNotification({
    required this.id,
    required this.title,
    required this.message,
    required this.type,
    required this.isRead,
    this.storeId,
    this.userId,
    this.link,
    this.referenceId,
    this.createdAt,
  });

  final String id;
  final String title;
  final String message;
  final String type; // info | system_priority | system_targeted | ...
  final bool isRead;
  final String? storeId;
  final String? userId;
  final String? link;
  final String? referenceId;
  final DateTime? createdAt;

  factory AppNotification.fromJson(Map<String, dynamic> json) {
    return AppNotification(
      id: (json['id'] ?? '').toString(),
      title: (json['title'] ?? '').toString(),
      message: (json['message'] ?? '').toString(),
      type: (json['type'] ?? 'info').toString(),
      isRead: json['isRead'] == true,
      storeId: json['storeId']?.toString(),
      userId: json['userId']?.toString(),
      link: json['link']?.toString(),
      referenceId: json['referenceId']?.toString(),
      createdAt: json['createdAt'] == null
          ? null
          : DateTime.tryParse(json['createdAt'].toString()),
    );
  }

  AppNotification copyWith({bool? isRead}) {
    return AppNotification(
      id: id,
      title: title,
      message: message,
      type: type,
      isRead: isRead ?? this.isRead,
      storeId: storeId,
      userId: userId,
      link: link,
      referenceId: referenceId,
      createdAt: createdAt,
    );
  }
}
