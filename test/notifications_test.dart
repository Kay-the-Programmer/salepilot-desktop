import 'package:flutter_test/flutter_test.dart';
import 'package:salepilot_desktop/data/api/api_client.dart';
import 'package:salepilot_desktop/data/models/app_notification.dart';
import 'package:salepilot_desktop/data/repositories/notifications_repository.dart';
import 'package:salepilot_desktop/features/notifications/notifications_controller.dart';

class _FakeNotificationsRepository extends NotificationsRepository {
  _FakeNotificationsRepository()
      : super(api: ApiClient(tokenProvider: () async => null));

  List<AppNotification> toReturn = [];
  final List<String> markedRead = [];

  @override
  Future<List<AppNotification>> fetchForStore(String storeId) async => toReturn;

  @override
  Future<void> markAsRead(String id) async {
    markedRead.add(id);
  }
}

AppNotification _n(String id, {bool isRead = false}) => AppNotification.fromJson({
      'id': id,
      'title': 'Title $id',
      'message': 'Message $id',
      'type': 'info',
      'isRead': isRead,
      'createdAt': '2026-07-19T10:00:00.000Z',
    });

void main() {
  test('AppNotification parses the backend camelCase shape', () {
    final n = AppNotification.fromJson({
      'id': 'abc',
      'storeId': 's1',
      'userId': 'u1',
      'title': 'Low stock',
      'message': 'Sugar is below its reorder point',
      'type': 'info',
      'isRead': false,
      'link': '/inventory',
      'referenceId': 'p1',
      'createdAt': '2026-07-19T10:00:00.000Z',
    });
    expect(n.id, 'abc');
    expect(n.title, 'Low stock');
    expect(n.isRead, false);
    expect(n.createdAt, isNotNull);
    // Tolerates missing optionals.
    final minimal = AppNotification.fromJson({'id': 'x', 'title': 't', 'message': 'm'});
    expect(minimal.type, 'info');
    expect(minimal.isRead, false);
    expect(minimal.createdAt, isNull);
  });

  test('refresh loads notifications and flags new arrivals only after first load', () async {
    final repo = _FakeNotificationsRepository()..toReturn = [_n('1'), _n('2', isRead: true)];
    final controller = NotificationsController(repo, 'store-1');
    // Constructor kicks off the initial refresh.
    await Future<void>.delayed(Duration.zero);
    expect(controller.state.loadedOnce, true);
    expect(controller.state.notifications.length, 2);
    expect(controller.state.unreadCount, 1);
    expect(controller.state.arrivalTick, 0, reason: 'initial load is not an arrival');

    repo.toReturn = [_n('3'), ...repo.toReturn];
    await controller.refresh();
    expect(controller.state.arrivalTick, 1);
    expect(controller.state.latestArrival?.id, '3');
    controller.dispose();
  });

  test('markAsRead is optimistic; markAllAsRead fans out PATCHes', () async {
    final repo = _FakeNotificationsRepository()..toReturn = [_n('1'), _n('2'), _n('3', isRead: true)];
    final controller = NotificationsController(repo, 'store-1');
    await Future<void>.delayed(Duration.zero);

    await controller.markAsRead('1');
    expect(controller.state.unreadCount, 1);
    expect(repo.markedRead, ['1']);

    await controller.markAllAsRead();
    expect(controller.state.unreadCount, 0);
    expect(repo.markedRead.toSet(), {'1', '2'});
    controller.dispose();
  });

  test('no store id means no polling and no fetch', () async {
    final repo = _FakeNotificationsRepository()..toReturn = [_n('1')];
    final controller = NotificationsController(repo, null);
    await Future<void>.delayed(Duration.zero);
    expect(controller.state.loadedOnce, false);
    expect(controller.state.notifications, isEmpty);
    controller.dispose();
  });
}
