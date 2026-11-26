/*
Tujuan: Mengunci akses menu/route Job Plan berbasis permission backend.
Caller: Flutter test runner.
Dependensi: SessionManager dan JobPlanAccess.
Main Functions: main().
Side Effects: Tidak ada.
*/

import 'package:flutter_test/flutter_test.dart';
import 'package:sm_system/core/session/session_manager.dart';
import 'package:sm_system/features/job_plan/presentation/utils/job_plan_access.dart';

class _MemoryStorage {
  final Map<String, String> values = {};
  Future<String?> read({required String key}) async => values[key];
  Future<void> write({required String key, required String value}) async {
    values[key] = value;
  }

  Future<void> delete({required String key}) async => values.remove(key);
}

void main() {
  test(
    'role or bucket never grants supplemental or monitoring without permission',
    () async {
      for (final bucket in ['KD', 'KP', 'ADV', 'GLOBAL']) {
        final session = await _session([], accessBucket: bucket);
        expect(
          JobPlanAccess.canRequestSupplemental(session),
          false,
          reason: bucket,
        );
        expect(JobPlanAccess.canMonitor(session), false, reason: bucket);
      }
    },
  );
  test('checkpoint permission grants monitoring regardless of role', () async {
    final session = await _session(['TASK_CHECKPOINT'], accessBucket: 'FIELD');
    expect(JobPlanAccess.canMonitor(session), true);
  });
  test(
    'read-only monitoring permission does not grant monitoring mutation',
    () async {
      final session = await _session([
        'LIST_CAR_PROGRESS',
      ], accessBucket: 'FIELD');
      expect(JobPlanAccess.canMonitor(session), false);
      expect(JobPlanAccess.canTrack(session), true);
    },
  );

  test(
    'task execution permission can request supplemental work without opening planner',
    () async {
      final session = await _session(['TASK_EXECUTE'], accessBucket: 'FIELD');
      expect(JobPlanAccess.canRequestSupplemental(session), isTrue);
      expect(JobPlanAccess.canCreate(session), isFalse);
      expect(JobPlanAccess.canOpenAny(session), isFalse);
      final viewer = await _session(['TASK_VIEW'], accessBucket: 'FIELD');
      expect(JobPlanAccess.canRequestSupplemental(viewer), isFalse);
      final pendingOnly = await _session([
        'TASK_PENDING',
      ], accessBucket: 'FIELD');
      expect(JobPlanAccess.canRequestSupplemental(pendingOnly), isFalse);
    },
  );

  test(
    'canonical routes preserve permission checks and reject unknown routes',
    () async {
      final session = await _session(const ['TASK_VIEW']);
      expect(JobPlanAccess.canOpenRoute(session, '/plans'), isTrue);
      expect(JobPlanAccess.canOpenRoute(session, '/plans/create'), isFalse);
      expect(JobPlanAccess.canOpenRoute(session, '/plans/approval'), isFalse);
      expect(JobPlanAccess.canOpenRoute(session, '/plans/unknown'), isFalse);
    },
  );

  test(
    'legacy deep-link routes are hidden when backend permissions are absent',
    () async {
      final session = await _session(const []);

      expect(JobPlanAccess.canOpenAny(session), isFalse);
      expect(JobPlanAccess.canOpenRoute(session, '/job-plans/v2'), isFalse);
    },
  );

  test('planning permission exposes only the unified job plan page', () async {
    final session = await _session(const ['CREATE_TASK']);

    expect(JobPlanAccess.canCreate(session), isTrue);
    expect(JobPlanAccess.canOpenRoute(session, '/job-plans/v2'), isTrue);
    expect(JobPlanAccess.canOpenRoute(session, '/job-plans/v2/create'), isTrue);
    expect(JobPlanAccess.canOpenRoute(session, '/plans/create'), isTrue);
    expect(
      JobPlanAccess.canOpenRoute(session, '/job-plans/v2/calendar'),
      isFalse,
    );
  });

  test('review permission exposes approval and tracking', () async {
    final session = await _session(const ['REVIEW_TASK']);

    expect(JobPlanAccess.canApprove(session), isTrue);
    expect(
      JobPlanAccess.canOpenRoute(session, '/job-plans/v2/approval'),
      isTrue,
    );
    expect(
      JobPlanAccess.canOpenRoute(session, '/job-plans/v2/approval-tracking'),
      isFalse,
    );
  });

  test('read monitoring opens browse but cannot validate', () async {
    final session = await _session(const ['LIST_CAR_PROGRESS']);

    expect(
      JobPlanAccess.canOpenRoute(session, '/job-plans/v2/monitoring'),
      isTrue,
    );
    expect(
      JobPlanAccess.canOpenRoute(session, '/job-plans/v2/validation'),
      isFalse,
    );
    expect(
      JobPlanAccess.canOpenRoute(session, '/job-plans/v2/approval'),
      isFalse,
    );
  });

  test('operator execution access stays on task route only', () async {
    final session = await _session(const [
      'TASK_EXECUTE',
    ], accessBucket: 'FIELD');

    expect(JobPlanAccess.canExecute(session), isTrue);
    expect(JobPlanAccess.canOpenAny(session), isFalse);
    expect(
      JobPlanAccess.canOpenRoute(session, '/job-plans/v2/approval'),
      isFalse,
    );
  });

  test('task view permission opens the unified list only', () async {
    final session = await _session(const ['TASK_VIEW']);

    expect(JobPlanAccess.canTrack(session), isTrue);
    expect(JobPlanAccess.canOpenRoute(session, '/plans'), isTrue);
    expect(
      JobPlanAccess.canOpenRoute(session, '/job-plans/v2/calendar'),
      isFalse,
    );
  });
}

Future<SessionManager> _session(
  List<String> permissions, {
  String? accessBucket,
}) async {
  final session = SessionManager(storage: _MemoryStorage());
  await session.login(
    token: 'token',
    refreshToken: 'refresh',
    userId: 'U-1',
    employeeId: 'U-1',
    fullName: 'User',
    role: 'custom',
    divisionName: 'Interior',
    jabatan: 'Staff',
    divisionId: 1,
    permissions: permissions,
    accessBucket: accessBucket ?? (permissions.isEmpty ? 'FIELD' : 'KD'),
    mobileEnabled: true,
  );
  return session;
}
