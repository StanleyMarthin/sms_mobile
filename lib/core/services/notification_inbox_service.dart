/*
Tujuan: Service inbox notifikasi lokal untuk menyimpan, merge, dan navigasi item notifikasi mobile.
Caller: FcmService, HomePage notification bell, NotificationsPage.
Dependensi: FirebaseMessaging, SharedPreferences, AppSecureStorage, SessionManager.
Main Functions: ensureLoaded, saveRemoteMessage, mergeRemoteItems, markAllRead, clearAll, resolveRoute.
Side Effects: Baca/tulis SharedPreferences dan notify listener UI.
*/
import 'dart:convert';

import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../features/notifications/domain/entities/notification_item.dart';
import '../security/app_secure_storage.dart';
import '../session/session_manager.dart';

class NotificationInboxService extends ChangeNotifier {
  NotificationInboxService({this.storage = AppSecureStorage.instance});

  static const String _storagePrefix = 'notification_inbox_';
  final dynamic storage;

  List<NotificationItem> _items = [];
  String? _activeStorageKey;
  Set<String> _clearedIds = {};
  DateTime? _clearedThrough;
  Future<void> _pending = Future<void>.value();

  List<NotificationItem> get items => List.unmodifiable(_items);
  int get unreadCount => _items.where((item) => !item.isRead).length;
  bool get hasUnread => unreadCount > 0;

  Future<void> init() async {
    await ensureLoaded();
  }

  Future<void> ensureLoaded() => _withLoadedInbox(() async {});

  Future<void> _withLoadedInbox(Future<void> Function() update) {
    final next = _pending.then((_) async {
      await _loadFromKey(await _resolveStorageKey());
      await update();
    });
    _pending = next.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return next;
  }

  Future<void> saveRemoteMessage(RemoteMessage message) async {
    final title = message.notification?.title?.trim();
    final body = message.notification?.body?.trim();
    final data = Map<String, dynamic>.from(message.data);
    if ((title == null || title.isEmpty) && (body == null || body.isEmpty)) {
      return;
    }

    await _upsertItem(
      _itemFromPayload(
        id: _buildMessageId(
          messageId: message.messageId,
          data: data,
          title: title,
          body: body,
          sentTime: message.sentTime,
        ),
        title: title ?? 'Notifikasi',
        body: body ?? '-',
        createdAt: message.sentTime ?? DateTime.now(),
        data: data,
      ),
    );
  }

  Future<void> mergeRemoteItems(Iterable<NotificationItem> items) =>
      _withLoadedInbox(() async {
        final merged = <String, NotificationItem>{
          for (final item in _items) item.id: item,
        };
        var changed = false;

        for (final item in items) {
          if (item.id.trim().isEmpty ||
              _wasCleared(item, _clearedIds, _clearedThrough)) {
            continue;
          }

          final existing = merged[item.id];
          final next = existing == null
              ? item
              : item.copyWith(
                  isRead: existing.isRead || item.isRead,
                  targetRoute: existing.targetRoute == '/notifications'
                      ? item.targetRoute
                      : existing.targetRoute,
                );
          if (!_sameItem(existing, next)) {
            changed = true;
          }
          merged[item.id] = next;
        }

        if (!changed) {
          return;
        }

        _items = merged.values.toList(growable: false)
          ..sort((a, b) => _compareCreatedAtDesc(a.createdAt, b.createdAt));
        await _persistCurrent();
        notifyListeners();
      });

  Future<void> markAllRead() => _withLoadedInbox(() async {
    if (_items.isEmpty || _items.every((item) => item.isRead)) return;
    _items = _items
        .map((item) => item.isRead ? item : item.copyWith(isRead: true))
        .toList(growable: false);
    await _persistCurrent();
    notifyListeners();
  });

  Future<void> clearAll() => _withLoadedInbox(() async {
    final prefs = await SharedPreferences.getInstance();
    final key = _activeStorageKey!;
    _clearedIds.addAll(_items.map((item) => item.id));
    _clearedThrough = DateTime.now().toUtc();
    if (!await prefs.setStringList(
          '${key}_cleared_ids',
          _clearedIds.toList(),
        ) ||
        !await prefs.setString(
          '${key}_cleared_through',
          _clearedThrough!.toIso8601String(),
        )) {
      throw StateError('Gagal menyimpan penghapusan notifikasi.');
    }
    _items = [];
    await _persistCurrent();
    notifyListeners();
  });

  static Future<void> persistBackgroundMessage(RemoteMessage message) async {
    final title = message.notification?.title?.trim();
    final body = message.notification?.body?.trim();
    if ((title == null || title.isEmpty) && (body == null || body.isEmpty)) {
      return;
    }

    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    final key = await _resolveStorageKeyStatic(prefs);
    final raw = prefs.getString(key);
    final clearedIds = (prefs.getStringList('${key}_cleared_ids') ?? [])
        .toSet();
    final clearedThrough = DateTime.tryParse(
      prefs.getString('${key}_cleared_through') ?? '',
    );
    final decoded = _decodeItems(
      raw,
    ).where((item) => !_wasCleared(item, clearedIds, clearedThrough)).toList();
    final data = Map<String, dynamic>.from(message.data);
    final item = _itemFromPayload(
      id: _buildMessageId(
        messageId: message.messageId,
        data: data,
        title: title,
        body: body,
        sentTime: message.sentTime,
      ),
      title: title ?? 'Notifikasi',
      body: body ?? '-',
      createdAt: message.sentTime ?? DateTime.now(),
      data: data,
    );
    if (_wasCleared(item, clearedIds, clearedThrough)) return;
    final exists = decoded.any((entry) => entry.id == item.id);
    if (exists) return;
    decoded.insert(0, item);
    await prefs.setString(
      key,
      jsonEncode(decoded.map((entry) => entry.toMap()).toList()),
    );
  }

  static String resolveRoute(Map<String, dynamic> data) {
    final module = '${data['module'] ?? data['type'] ?? ''}'.toLowerCase();
    final woId = _pickFirst(data, ['reqId', 'woId']);
    final taskId = _pickFirst(data, ['plandailyId', 'taskId']);
    final qcId = _pickFirst(data, ['coreId', 'qcId']);
    final carId = _pickFirst(data, ['carId', 'unitId']);

    if (module.contains('warehouse')) {
      return '/warehouse';
    }
    if (module == 'wo' || module == 'wo_ext' || module.contains('wo')) {
      return woId == null
          ? '/work-orders'
          : '/work-orders?woId=${Uri.encodeComponent(woId)}';
    }
    if (module.contains('job_plan')) {
      final stage = '${data['approvalState'] ?? data['approval_state'] ?? ''}'
          .trim().toUpperCase();
      if ({'DIVISION_REVIEW', 'UNIT_REVIEW', 'MANAGEMENT_REVIEW'}.contains(stage)) {
        return '/plans/approval';
      }
      return '/plans';
    }
    if (module == 'qc' || module.contains('qc')) {
      return qcId == null ? '/qc' : '/qc?qcId=${Uri.encodeComponent(qcId)}';
    }
    if (module.contains('task')) {
      return taskId == null
          ? '/tasks'
          : '/tasks?taskId=${Uri.encodeComponent(taskId)}';
    }
    if (module.contains('countdown') || module.contains('revision')) {
      return carId == null
          ? '/countdown'
          : '/countdown?carId=${Uri.encodeComponent(carId)}';
    }
    if (module.contains('pr')) {
      final reqId = _pickFirst(data, ['reqId']);
      return reqId == null ? '/pr' : '/pr?reqId=${Uri.encodeComponent(reqId)}';
    }
    if (module.contains('wov')) {
      final reqId = _pickFirst(data, ['reqId']);
      return reqId == null
          ? '/wov'
          : '/wov?reqId=${Uri.encodeComponent(reqId)}';
    }
    return '/notifications';
  }

  Future<void> _upsertItem(NotificationItem item) => _withLoadedInbox(() async {
    if (_wasCleared(item, _clearedIds, _clearedThrough)) return;
    final exists = _items.any((entry) => entry.id == item.id);
    if (exists) return;
    _items = [item, ..._items];
    await _persistCurrent();
    notifyListeners();
  });

  Future<void> _loadFromKey(String key) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    _activeStorageKey = key;
    _clearedIds = (prefs.getStringList('${key}_cleared_ids') ?? []).toSet();
    _clearedThrough = DateTime.tryParse(
      prefs.getString('${key}_cleared_through') ?? '',
    );
    _items =
        _decodeItems(prefs.getString(key))
            .where((item) => !_wasCleared(item, _clearedIds, _clearedThrough))
            .toList()
          ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    notifyListeners();
  }

  Future<void> _persistCurrent() async {
    final prefs = await SharedPreferences.getInstance();
    final key = _activeStorageKey ?? await _resolveStorageKey();
    _activeStorageKey = key;
    await prefs.setString(
      key,
      jsonEncode(_items.map((item) => item.toMap()).toList()),
    );
  }

  Future<String> _resolveStorageKey() async {
    return _resolveStorageKeyStatic(storage);
  }

  static Future<String> _resolveStorageKeyStatic(dynamic storage) async {
    final userId =
        ((storage is SharedPreferences
                    ? storage.getString(SessionManager.keyUserId)
                    : await storage.read(key: SessionManager.keyUserId)) ??
                '')
            .trim();
    final employeeId =
        ((storage is SharedPreferences
                    ? storage.getString(SessionManager.keyEmployeeId)
                    : await storage.read(key: SessionManager.keyEmployeeId)) ??
                '')
            .trim();
    final suffix = userId.isNotEmpty
        ? userId
        : employeeId.isNotEmpty
        ? employeeId
        : 'guest';
    return '$_storagePrefix$suffix';
  }

  static List<NotificationItem> _decodeItems(String? raw) {
    if (raw == null || raw.isEmpty) return <NotificationItem>[];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return <NotificationItem>[];
      return decoded
          .whereType<Map<String, dynamic>>()
          .map(NotificationItem.fromMap)
          .toList(growable: false);
    } catch (_) {
      return <NotificationItem>[];
    }
  }

  static bool _wasCleared(
    NotificationItem item,
    Set<String> ids,
    DateTime? through,
  ) {
    if (ids.contains(item.id)) return true;
    final createdAt = DateTime.tryParse(item.createdAt);
    // Tanggal server tanpa zona hanya memakai ID agar notifikasi baru tidak ikut hilang.
    return through != null &&
        createdAt != null &&
        createdAt.isUtc &&
        !createdAt.isAfter(through);
  }

  static NotificationItem _itemFromPayload({
    required String id,
    required String title,
    required String body,
    required DateTime createdAt,
    required Map<String, dynamic> data,
  }) {
    return NotificationItem(
      id: id,
      title: title,
      body: body,
      isRead: false,
      createdAt: createdAt.toUtc().toIso8601String(),
      targetRoute: resolveRoute(data),
    );
  }

  static String _buildMessageId({
    required String? messageId,
    required Map<String, dynamic> data,
    required String? title,
    required String? body,
    required DateTime? sentTime,
  }) {
    if (messageId != null && messageId.trim().isNotEmpty) {
      return messageId.trim();
    }
    final primaryId = _pickFirst(data, [
      'id',
      'reqId',
      'logId',
      'plandailyId',
      'planId',
      'coreId',
      'countdownId',
    ]);
    final seed = [
      '${data['module'] ?? data['type'] ?? 'general'}',
      primaryId ?? '',
      title ?? '',
      body ?? '',
      '${sentTime?.millisecondsSinceEpoch ?? DateTime.now().millisecondsSinceEpoch}',
    ].join('|');
    return seed;
  }

  static String? _pickFirst(Map<String, dynamic> data, List<String> keys) {
    for (final key in keys) {
      final value = '${data[key] ?? ''}'.trim();
      if (value.isNotEmpty) return value;
    }
    return null;
  }

  static bool _sameItem(NotificationItem? left, NotificationItem right) {
    return left != null &&
        left.id == right.id &&
        left.title == right.title &&
        left.body == right.body &&
        left.isRead == right.isRead &&
        left.createdAt == right.createdAt &&
        left.targetRoute == right.targetRoute;
  }

  static int _compareCreatedAtDesc(String left, String right) {
    final leftDate = DateTime.tryParse(left);
    final rightDate = DateTime.tryParse(right);
    if (leftDate != null && rightDate != null) {
      return rightDate.compareTo(leftDate);
    }
    return right.compareTo(left);
  }
}
