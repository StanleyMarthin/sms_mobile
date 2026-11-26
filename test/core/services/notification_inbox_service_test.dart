/*
Tujuan: Menjaga inbox notifikasi mobile bisa merge history backend dengan push
        lokal tanpa duplikasi dan tanpa menghidupkan ulang status unread lokal.
Caller: flutter test.
Dependensi: flutter_test, shared_preferences, NotificationInboxService.
Main Functions: main, _item, _message.
Side Effects: Tidak ada.
*/
import 'package:flutter_test/flutter_test.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sm_system/core/services/notification_inbox_service.dart';
import 'package:sm_system/core/session/session_manager.dart';
import 'package:sm_system/features/notifications/domain/entities/notification_item.dart';

void main() {
  group('NotificationInboxService', () {
    test('approval notifications open the existing approval route', () {
      for (final stage in ['DIVISION_REVIEW', 'UNIT_REVIEW', 'MANAGEMENT_REVIEW']) {
        expect(NotificationInboxService.resolveRoute({
          'module': 'job_plan', 'approvalState': ' ${stage.toLowerCase()} ',
          'planId': 'PLAN-1',
        }), '/plans/approval');
      }
      expect(NotificationInboxService.resolveRoute({
        'module': 'job_plan', 'approvalState': 'REJECTED',
      }), '/plans');
      expect(NotificationInboxService.resolveRoute({
        'module': 'task_execution', 'taskId': 'PLAN-1', 'status': 'CANCEL',
      }), '/tasks?taskId=PLAN-1');
    });

    setUp(() {
      SharedPreferences.setMockInitialValues({});
    });

    test(
      'merges remote items, keeps local read state, and sorts newest first',
      () async {
        final service = NotificationInboxService(
          storage: _FakeStorage('user-1'),
        );

        await service.mergeRemoteItems([
          NotificationItem(
            id: 'notif-1',
            title: 'Server',
            body: 'Lama',
            isRead: false,
            createdAt: '2026-09-01T08:00:00.000Z',
            targetRoute: '/notifications',
          ),
        ]);
        await service.markAllRead();

        await service.mergeRemoteItems([
          NotificationItem(
            id: 'notif-1',
            title: 'Server',
            body: 'Lama dari backend',
            isRead: false,
            createdAt: '2026-09-01T08:00:00.000Z',
            targetRoute: '/work-orders?woId=WO-1',
          ),
          NotificationItem(
            id: 'notif-2',
            title: 'Server Baru',
            body: 'Baru',
            isRead: false,
            createdAt: '2026-09-02T08:00:00.000Z',
            targetRoute: '/countdown?carId=CAR-1',
          ),
        ]);

        expect(service.items, hasLength(2));
        expect(service.items.first.id, 'notif-2');
        expect(service.items.first.isRead, isFalse);
        expect(service.items.last.id, 'notif-1');
        expect(service.items.last.isRead, isTrue);
        expect(service.unreadCount, 1);
      },
    );

    test('persists merged remote items under active user key', () async {
      final service = NotificationInboxService(storage: _FakeStorage('user-2'));

      await service.mergeRemoteItems([
        NotificationItem(
          id: 'notif-3',
          title: 'QC',
          body: 'Ready',
          isRead: false,
          createdAt: '2026-09-03T08:00:00.000Z',
          targetRoute: '/qc?qcId=123',
        ),
      ]);

      final prefs = await SharedPreferences.getInstance();
      final stored = prefs.getString('notification_inbox_user-2');
      expect(stored, contains('notif-3'));
      expect(stored, contains('/qc?qcId=123'));
    });

    test('cleared notifications stay cleared after sync and restart', () async {
      final storage = _FakeStorage('user-1');
      final service = NotificationInboxService(storage: storage);
      await service.mergeRemoteItems([_item('old')]);
      await service.clearAll();
      await service.mergeRemoteItems([_item('old')]);
      expect(service.items, isEmpty);

      final restarted = NotificationInboxService(storage: storage);
      await restarted.mergeRemoteItems([_item('old')]);
      expect(restarted.items, isEmpty);
      expect(restarted.unreadCount, 0);
    });

    test(
      'clear watermark also hides old history not fetched before clear',
      () async {
        final service = NotificationInboxService(
          storage: _FakeStorage('user-1'),
        );
        await service.clearAll();
        await service.mergeRemoteItems([_item('delayed-server-id')]);
        expect(service.items, isEmpty);
      },
    );

    test(
      'an unknown server timezone cannot suppress a new notification',
      () async {
        final service = NotificationInboxService(
          storage: _FakeStorage('user-1'),
        );
        await service.clearAll();
        await service.mergeRemoteItems([
          _item('naive-server-date', createdAt: '2026-01-01T08:00:00'),
        ]);
        expect(service.items.map((item) => item.id), ['naive-server-date']);
        await service.clearAll();
        await service.mergeRemoteItems([
          _item('naive-server-date', createdAt: '2026-01-01T08:00:00'),
        ]);
        expect(service.items, isEmpty);
      },
    );

    test('new alerts still arrive even with the same title and body', () async {
      final service = NotificationInboxService(storage: _FakeStorage('user-1'));
      await service.mergeRemoteItems([_item('old')]);
      await service.clearAll();
      final fresh = DateTime.now().add(const Duration(minutes: 1));
      await service.mergeRemoteItems([
        _item('old'),
        _item('new', createdAt: fresh.toIso8601String()),
      ]);
      expect(service.items.map((item) => item.id), ['new']);
      expect(service.unreadCount, 1);
    });

    test(
      'known IDs stay cleared even if their date changes or is invalid',
      () async {
        final service = NotificationInboxService(
          storage: _FakeStorage('user-1'),
        );
        final future = DateTime.now()
            .add(const Duration(days: 1))
            .toIso8601String();
        await service.mergeRemoteItems([
          _item('future', createdAt: future),
          _item('invalid', createdAt: 'unknown'),
        ]);
        await service.clearAll();
        final restarted = NotificationInboxService(
          storage: _FakeStorage('user-1'),
        );
        await restarted.mergeRemoteItems([
          _item('future', createdAt: future),
          _item('invalid', createdAt: future),
        ]);
        expect(restarted.items, isEmpty);
      },
    );

    test(
      'clear state is isolated when the account changes on the same service',
      () async {
        final storage = _FakeStorage('user-1');
        final service = NotificationInboxService(storage: storage);
        await service.mergeRemoteItems([_item('shared-id')]);
        await service.clearAll();
        storage.userId = 'user-2';
        await service.mergeRemoteItems([_item('shared-id')]);
        expect(service.items.map((item) => item.id), ['shared-id']);
        storage.userId = 'user-1';
        await service.mergeRemoteItems([_item('shared-id')]);
        expect(service.items, isEmpty);
      },
    );

    test('foreground replay stays hidden and fresh push is retained', () async {
      final service = NotificationInboxService(storage: _FakeStorage('user-1'));
      await service.saveRemoteMessage(_message('old-push'));
      await service.clearAll();
      await service.saveRemoteMessage(_message('old-push'));
      await service.saveRemoteMessage(
        _message(
          'new-push',
          sentTime: DateTime.now().add(const Duration(minutes: 1)),
        ),
      );
      expect(service.items.map((item) => item.id), ['new-push']);
    });

    test(
      'background replay respects clear state and stores new push for active user',
      () async {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(SessionManager.keyUserId, 'user-1');
        final service = NotificationInboxService(
          storage: _FakeStorage('user-1'),
        );
        await service.saveRemoteMessage(_message('old-push'));
        await service.clearAll();
        await NotificationInboxService.persistBackgroundMessage(
          _message('old-push'),
        );
        await NotificationInboxService.persistBackgroundMessage(
          _message('other-transport-old-id'),
        );
        await NotificationInboxService.persistBackgroundMessage(
          _message(
            'new-background',
            sentTime: DateTime.now().add(const Duration(minutes: 1)),
          ),
        );
        final restarted = NotificationInboxService(
          storage: _FakeStorage('user-1'),
        );
        await restarted.ensureLoaded();
        expect(restarted.items.map((item) => item.id), ['new-background']);
        await service.ensureLoaded();
        expect(service.items.map((item) => item.id), ['new-background']);
      },
    );

    test('concurrent clear and replay cannot restore the old inbox', () async {
      final service = NotificationInboxService(storage: _FakeStorage('user-1'));
      await service.mergeRemoteItems([_item('old')]);
      await Future.wait([
        service.clearAll(),
        service.mergeRemoteItems([_item('old')]),
      ]);
      final restarted = NotificationInboxService(
        storage: _FakeStorage('user-1'),
      );
      await restarted.ensureLoaded();
      expect(service.items, isEmpty);
      expect(restarted.items, isEmpty);
    });
  });
}

NotificationItem _item(String id, {String? createdAt}) => NotificationItem(
  id: id,
  title: 'Approval',
  body: 'Menunggu persetujuan',
  isRead: false,
  createdAt: createdAt ?? '2026-01-01T08:00:00Z',
  targetRoute: '/plans',
);

RemoteMessage _message(String id, {DateTime? sentTime}) => RemoteMessage(
  messageId: id,
  sentTime: sentTime ?? DateTime.utc(2026, 1, 1, 8),
  notification: const RemoteNotification(title: 'Approval', body: 'Menunggu'),
);

class _FakeStorage {
  _FakeStorage(this.userId);

  String userId;

  Future<String?> read({required String key}) async {
    if (key == SessionManager.keyUserId) {
      return userId;
    }
    return null;
  }
}
