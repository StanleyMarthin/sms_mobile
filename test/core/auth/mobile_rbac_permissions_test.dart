/*
Tujuan: Mengunci grant DB, pencabutan akses, scope, dan guard route mobile.
Caller: Flutter test runner.
Dependensi: SessionManager, RBAC, storage memori.
Main Functions: main.
Side Effects: Memori test saja.
*/
import 'package:flutter_test/flutter_test.dart';
import 'package:sm_system/features/task_execution/presentation/utils/task_action_access.dart';
import 'package:sm_system/core/auth/rbac.dart';
import 'package:sm_system/core/di/injection.dart';
import 'package:sm_system/core/session/session_manager.dart';

class Memory {
  final values = <String, String>{};
  Future<String?> read({required String key}) async => values[key];
  Future<void> write({required String key, required String value}) async {
    values[key] = value;
  }

  Future<void> delete({required String key}) async {
    values.remove(key);
  }
}

Future<SessionManager> make({
  String role = 'custom',
  String? bucket = 'GLOBAL',
  List<String> grants = const [],
  bool? mobile = true,
  String? scope = 'SELF_ONLY',
}) async {
  final s = SessionManager(storage: Memory());
  sl.registerSingleton<SessionManager>(s);
  await s.login(
    token: 'test',
    refreshToken: 'test',
    userId: 'test',
    employeeId: 'test',
    fullName: 'Test',
    jabatan: 'Test',
    role: role,
    divisionName: 'Test',
    divisionId: 1,
    permissions: grants,
    accessBucket: bucket,
    mobileEnabled: mobile,
    scopeBasis: scope,
  );
  return s;
}

void main() {
  test(
    'task actions require their exact grant and disabled app fails closed',
    () async {
      await make(role: 'mis', grants: [Perms.taskSubmit]);
      expect(canPerformTaskAction('start'), false);
      expect(canPerformTaskAction('hold'), false);
      expect(canPerformTaskAction('finish'), true);
      expect(canPerformTaskAction('cancel'), false);
      expect(canPerformTaskAction('unknown'), false);
    },
  );

  tearDown(sl.reset);
  test(
    'GLOBAL granted create and revision rights are not filtered by role',
    () async {
      final s = await make(
        role: 'mis',
        grants: [
          Perms.woCreate,
          Perms.woExtensionRequest,
          Perms.countdownMarkQcReady,
          Perms.countdownRequestRevision,
        ],
      );
      for (final p in [
        Permission.woCreate,
        Permission.woExtensionRequest,
        Permission.countdownMarkQcReady,
        Permission.countdownRequestRevision,
      ]) {
        expect(hasPermission(s.role, p), true, reason: p.name);
      }
    },
  );
  test(
    'revoked KD permissions cannot be restored by its name or bucket',
    () async {
      final s = await make(role: 'KD', bucket: 'KD');
      expect(hasPermission(s.role, Permission.woCreate), false);
      expect(hasPermission(s.role, Permission.jobPlanReview), false);
    },
  );
  test('raw MIS name cannot invent global scope', () async {
    final s = await make(role: 'mis', bucket: null, scope: null);
    expect(s.canViewAllUnits, false);
    expect(s.canAccessUnit('other'), false);
  });
  test('GLOBAL bucket cannot override explicit SELF_ONLY scope', () async {
    final s = await make(role: 'mis', bucket: 'GLOBAL', scope: 'SELF_ONLY');
    expect(s.canViewAllUnits, false);
    expect(s.canViewAssignedUnits, false);
  });
  test('mobile disabled and missing profile never grant actions', () async {
    final s = await make(grants: [Perms.woCreate], mobile: false);
    expect(s.hasPerm(Perms.woCreate), false);
    expect(hasPermission(s.role, Permission.woCreate), false);
  });
  test('no DI session means no static role grants', () {
    expect(hasPermission('mis', Permission.woApprovePm), false);
    expect(getPermissions('pm'), isEmpty);
  });
  test(
    'route grant controls deep links and disabled app goes nowhere',
    () async {
      final s = await make(role: 'mis', grants: [Perms.profileView]);
      expect(canOpenMobileRoute(s, '/profile'), true);
      expect(canOpenMobileRoute(s, '/countdown'), false);
      expect(canOpenMobileRoute(s, '/tasks'), false);
    },
  );
  test('permission codes normalize case but never unknown or empty', () async {
    final s = await make(grants: [' view_all_units ', Perms.woCreate]);
    expect(s.hasPerm('VIEW_ALL_UNITS'), true);
    expect(s.hasPerm(''), false);
    expect(s.hasPerm('NOT_GRANTED'), false);
  });
}
