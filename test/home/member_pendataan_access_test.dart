/*
Tujuan: Memastikan menu pendataan anggota mengikuti permission DB dan dapat dibuka.
Caller: Flutter test runner.
Dependensi: HomePage, SessionManager, GoRouter dan repository fake.
Main Functions: main.
Side Effects: Navigasi widget lokal; tanpa HTTP dan storage nyata.
*/
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:sm_system/core/auth/rbac.dart';
import 'package:sm_system/core/di/injection.dart';
import 'package:sm_system/core/services/notification_inbox_service.dart';
import 'package:sm_system/core/session/session_manager.dart';
import 'package:sm_system/features/home/presentation/pages/home_page.dart';
import 'package:sm_system/features/notifications/domain/entities/notification_item.dart';
import 'package:sm_system/features/notifications/domain/repositories/notifications_repository.dart';
import 'package:sm_system/features/profile/domain/entities/profile_data.dart';
import 'package:sm_system/features/profile/domain/repositories/profile_repository.dart';

class _Storage {
  final values = <String, String>{};
  Future<String?> read({required String key}) async => values[key];
  Future<void> write({required String key, required String value}) async {
    values[key] = value;
  }

  Future<void> delete({required String key}) async {
    values.remove(key);
  }
}

class _Profile implements ProfileRepository {
  @override
  Future<ProfileData> getProfile() async =>
      throw StateError('No photo fixture');
  @override
  Future<void> logout() async {}
}

class _Notifications implements NotificationsRepository {
  @override
  Future<List<NotificationItem>> getNotifications({
    required String? role,
  }) async => [];
}

class _Inbox extends NotificationInboxService {
  _Inbox() : super(storage: _Storage());
  @override
  Future<void> ensureLoaded() async {}
  @override
  Future<void> mergeRemoteItems(Iterable<NotificationItem> items) async {}
}

Future<SessionManager> _session({required bool pendataan}) async {
  final session = SessionManager(storage: _Storage());
  await session.login(
    token: 'test',
    refreshToken: 'test',
    userId: 'FIELD-1',
    employeeId: 'FIELD-1',
    fullName: 'Anggota',
    role: 'team_lapangan',
    divisionName: 'INTERIOR',
    jabatan: 'Anggota',
    divisionId: 4,
    accessBucket: 'FIELD',
    scopeBasis: 'SELF_ONLY',
    mobileEnabled: true,
    permissions: [
      Perms.taskView,
      Perms.taskExecute,
      Perms.warehouseRequest,
      Perms.profileView,
      if (pendataan) ...[Perms.unitCatalogView, Perms.unitCatalogSurvey],
    ],
  );
  sl.registerSingleton<SessionManager>(session);
  sl.registerSingleton<ProfileRepository>(_Profile());
  sl.registerSingleton<NotificationsRepository>(_Notifications());
  sl.registerSingleton<NotificationInboxService>(_Inbox());
  return session;
}

void main() {
  tearDown(sl.reset);

  testWidgets(
    'anggota dengan grant pendataan dapat membuka menu pada layar sempit',
    (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final session = await _session(pendataan: true);
      expect(canOpenMobileRoute(session, '/unit-preparation'), true);
      final router = GoRouter(
        initialLocation: '/home',
        routes: [
          GoRoute(path: '/home', builder: (_, _) => const HomePage()),
          GoRoute(
            path: '/unit-preparation',
            builder: (_, _) => const Scaffold(body: Text('Pendataan terbuka')),
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(MaterialApp.router(routerConfig: router));
      await tester.pumpAndSettle();
      expect(find.text('Tugas'), findsOneWidget);
      expect(find.text('Pendataan\nUnit'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('Pendataan\nUnit'));
      await tester.pumpAndSettle();
      expect(find.text('Pendataan terbuka'), findsOneWidget);
    },
  );

  testWidgets('nama anggota tanpa grant tidak membuka pendataan', (
    tester,
  ) async {
    final session = await _session(pendataan: false);
    expect(canOpenMobileRoute(session, '/unit-preparation'), false);
    await tester.pumpWidget(const MaterialApp(home: HomePage()));
    await tester.pumpAndSettle();
    expect(find.text('Tugas'), findsOneWidget);
    expect(find.text('Pendataan\nUnit'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
