import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme.dart';
import '../../data/models/app_notification.dart';
import 'notifications_controller.dart';

/// Bell button for the POS top bar: unread badge + anchored notifications
/// panel. Self-contained ConsumerWidget so the (stateless) top bar can embed
/// it without new props.
class NotificationsBell extends ConsumerWidget {
  const NotificationsBell({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final unread = ref.watch(notificationsProvider.select((s) => s.unreadCount));

    return IconButton(
      tooltip: 'Notifications',
      onPressed: () {
        // Refresh in the background so the panel opens with current data soon
        // even if the last poll was ~30s ago.
        ref.read(notificationsProvider.notifier).refresh();
        showDialog(
          context: context,
          barrierColor: Colors.transparent,
          builder: (_) => const _NotificationsPanel(),
        );
      },
      icon: Stack(
        clipBehavior: Clip.none,
        children: [
          const Icon(Icons.notifications_outlined),
          if (unread > 0)
            Positioned(
              top: -4,
              right: -6,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                constraints: const BoxConstraints(minWidth: 16),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.error,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  unread > 99 ? '99+' : '$unread',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 9.5,
                    fontWeight: FontWeight.w800,
                    height: 1.2,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _NotificationsPanel extends ConsumerWidget {
  const _NotificationsPanel();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(notificationsProvider);
    final scheme = Theme.of(context).colorScheme;

    return Align(
      alignment: Alignment.topRight,
      child: Padding(
        padding: const EdgeInsets.only(top: 76, right: AppTokens.s4),
        child: Material(
          elevation: 8,
          color: scheme.surfaceContainerLowest,
          borderRadius: BorderRadius.circular(12),
          clipBehavior: Clip.antiAlias,
          child: SizedBox(
            width: 400,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 540),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(
                        AppTokens.s4, AppTokens.s3, AppTokens.s2, AppTokens.s2),
                    child: Row(
                      children: [
                        const Text(
                          'Notifications',
                          style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
                        ),
                        const Spacer(),
                        if (state.unreadCount > 0)
                          TextButton(
                            onPressed: () => ref
                                .read(notificationsProvider.notifier)
                                .markAllAsRead(),
                            child: const Text('Mark all read'),
                          ),
                        IconButton(
                          tooltip: 'Close',
                          onPressed: () => Navigator.of(context).pop(),
                          icon: const Icon(Icons.close, size: 18),
                        ),
                      ],
                    ),
                  ),
                  Divider(height: 1, color: scheme.outlineVariant),
                  Flexible(
                    child: !state.loadedOnce
                        ? const Padding(
                            padding: EdgeInsets.all(AppTokens.s6),
                            child: Center(
                              child: SizedBox(
                                width: 24,
                                height: 24,
                                child: CircularProgressIndicator(strokeWidth: 2.5),
                              ),
                            ),
                          )
                        : state.notifications.isEmpty
                            ? Padding(
                                padding: const EdgeInsets.all(AppTokens.s6),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(Icons.notifications_off_outlined,
                                        size: 36, color: scheme.onSurfaceVariant),
                                    const SizedBox(height: AppTokens.s2),
                                    Text(
                                      'No notifications yet',
                                      style: TextStyle(
                                        color: scheme.onSurfaceVariant,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ],
                                ),
                              )
                            : ListView.separated(
                                shrinkWrap: true,
                                padding: const EdgeInsets.symmetric(
                                    vertical: AppTokens.s1),
                                itemCount: state.notifications.length,
                                separatorBuilder: (_, _) => Divider(
                                    height: 1,
                                    indent: AppTokens.s4,
                                    color: scheme.outlineVariant
                                        .withValues(alpha: 0.5)),
                                itemBuilder: (context, i) => _NotificationTile(
                                    notification: state.notifications[i]),
                              ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _NotificationTile extends ConsumerWidget {
  const _NotificationTile({required this.notification});

  final AppNotification notification;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final n = notification;
    final priority = n.type == 'system_priority';

    return InkWell(
      onTap: n.isRead
          ? null
          : () => ref.read(notificationsProvider.notifier).markAsRead(n.id),
      child: Container(
        color: n.isRead ? null : scheme.primary.withValues(alpha: 0.05),
        padding: const EdgeInsets.symmetric(
            horizontal: AppTokens.s4, vertical: AppTokens.s3),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              priority
                  ? Icons.campaign_outlined
                  : Icons.notifications_outlined,
              size: 20,
              color: priority
                  ? scheme.error
                  : (n.isRead ? scheme.onSurfaceVariant : scheme.primary),
            ),
            const SizedBox(width: AppTokens.s3),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          n.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight:
                                n.isRead ? FontWeight.w600 : FontWeight.w800,
                          ),
                        ),
                      ),
                      const SizedBox(width: AppTokens.s2),
                      Text(
                        _relativeTime(n.createdAt),
                        style: TextStyle(
                            fontSize: 11, color: scheme.onSurfaceVariant),
                      ),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    n.message,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12.5,
                      color: scheme.onSurfaceVariant,
                      height: 1.35,
                    ),
                  ),
                ],
              ),
            ),
            if (!n.isRead)
              Padding(
                padding: const EdgeInsets.only(left: AppTokens.s2, top: 4),
                child: Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(
                    color: scheme.primary,
                    shape: BoxShape.circle,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  static String _relativeTime(DateTime? time) {
    if (time == null) return '';
    final diff = DateTime.now().difference(time.toLocal());
    if (diff.inMinutes < 1) return 'now';
    if (diff.inMinutes < 60) return '${diff.inMinutes}m ago';
    if (diff.inHours < 24) return '${diff.inHours}h ago';
    if (diff.inDays < 7) return '${diff.inDays}d ago';
    final t = time.toLocal();
    return '${t.day}/${t.month}/${t.year}';
  }
}
