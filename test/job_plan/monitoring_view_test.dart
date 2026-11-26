/*
Tujuan: Mengunci payload dan tampilan monitoring KD Job Plan.
Caller: Flutter test runner.
Dependensi: RemoteJobPlanDataSource, JobPlanVerificationView, fake Dio adapter.
Main Functions: main().
Side Effects: Tidak ada; HTTP ditangkap fake adapter in-memory.
*/

import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sm_system/core/di/injection.dart';
import 'package:sm_system/core/network/api_client.dart';
import 'package:sm_system/core/session/session_manager.dart';
import 'package:sm_system/features/job_plan/data/datasources/remote_job_plan_datasource.dart';
import 'package:sm_system/features/job_plan/domain/entities/job_plan.dart';
import 'package:sm_system/features/job_plan/presentation/widgets/job_plan_verification_view.dart';

class _CheckpointSession extends SessionManager {
  @override
  bool get mobileEnabled => true;
  @override
  bool hasPerm(String code) => code == Perms.taskCheckpoint;
}

class _MemoryStorage {
  final Map<String, String> values = {};
  Future<String?> read({required String key}) async => values[key];
  Future<void> write({required String key, required String value}) async {
    values[key] = value;
  }

  Future<void> delete({required String key}) async => values.remove(key);
}

class _CaptureAdapter implements HttpClientAdapter {
  RequestOptions? request;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    request = options;
    return ResponseBody.fromString(
      jsonEncode({
        'success': true,
        'data': {'planId': 'plan-1', 'version': 13},
      }),
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  setUp(() => sl.registerSingleton<SessionManager>(_CheckpointSession()));
  tearDown(sl.reset);
  test(
    'monitorPlan posts corrected clocks without changing execution state locally',
    () async {
      final adapter = _CaptureAdapter();
      final session = SessionManager(storage: _MemoryStorage());
      await session.login(
        token: 'token',
        refreshToken: 'refresh',
        userId: 'KD-1',
        employeeId: 'KD-1',
        fullName: 'KD',
        role: 'kd',
        divisionName: 'Interior',
        jabatan: 'KD',
        divisionId: 1,
        permissions: const [],
      );
      final dataSource = RemoteJobPlanDataSource(
        apiClient: ApiClient(
          sessionManager: session,
          dio: Dio()..httpClientAdapter = adapter,
        ),
        sessionManager: session,
      );

      await dataSource.monitorPlan(
        planId: 'plan-1',
        metadata: const CommandMetadata(
          commandId: 'cmd-monitor-1',
          expectedVersion: 12,
        ),
        verifiedTotalMinutes: 600,
        actualStart: '2026-10-31T08:00:00+07:00',
        actualFinish: '2026-10-31T18:00:00+07:00',
        progressSeen: 80,
        note: 'OK',
      );

      final payload = adapter.request!.data as Map<String, dynamic>;
      expect(
        adapter.request!.path.endsWith('/sm/job-plans/v2/plan-1/monitor'),
        isTrue,
      );
      expect(payload['commandId'], 'cmd-monitor-1');
      expect(payload['expectedVersion'], 12);
      expect(payload['verifiedTotalMinutes'], 600);
      expect(payload['progressSeen'], 80);
      expect(payload['actualStart'], '2026-10-31T08:00:00+07:00');
      expect(payload['actualFinish'], '2026-10-31T18:00:00+07:00');
    },
  );

  testWidgets(
    'monitoring page displays accumulated verified and pending minutes',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: JobPlanVerificationView(
              initialPlans: [
                JobPlan(
                  availableActions: ['monitor', 'validate'],
                  planId: 'plan-1',
                  coreId: 'core-1',
                  carId: 'unit-1',
                  sourceType: 'COUNTDOWN',
                  sourceRefId: 'core-1',
                  unitName: 'MB220S',
                  panelName: 'Dashboard Wood',
                  assignedDivision: 'Interior',
                  assignedUserId: 'emp-1',
                  assignedTo: 'Budi',
                  description: 'Restore Dashboard',
                  targetHours: 20,
                  workDate: '2026-09-15',
                  startTime: '08:00',
                  finishTime: '12:00',
                  isOvertime: false,
                  deadline: '2026-09-15',
                  status: 'APPROVED',
                  note: '',
                  approvalState: 'APPROVED',
                  executionState: 'RUNNING',
                  ledgerState: 'MATERIALIZED',
                  version: 12,
                  accumulatedMinutes: 720,
                  verifiedMinutes: 600,
                  unverifiedMinutes: 120,
                  actualStart: '2026-09-15T08:00:00+07:00',
                  actualFinish: '2026-09-15T12:00:00+07:00',
                  progress: 80,
                ),
                JobPlan(
                  availableActions: ['monitor', 'validate'],
                  planId: 'plan-2',
                  coreId: 'core-2',
                  carId: 'unit-1',
                  sourceType: 'COUNTDOWN',
                  sourceRefId: 'core-2',
                  unitName: 'MB220S',
                  panelName: 'No Pending Panel',
                  assignedDivision: 'Interior',
                  assignedUserId: 'emp-1',
                  assignedTo: 'Budi',
                  description: 'Not started',
                  targetHours: 4,
                  workDate: '2026-09-15',
                  startTime: '13:00',
                  finishTime: '17:00',
                  isOvertime: false,
                  deadline: '2026-09-15',
                  status: 'APPROVED',
                  note: '',
                  approvalState: 'APPROVED',
                  executionState: 'NOT_STARTED',
                  ledgerState: 'MATERIALIZED',
                  version: 1,
                  accumulatedMinutes: 0,
                  verifiedMinutes: 0,
                  unverifiedMinutes: 0,
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('1 rencana'), findsOneWidget);
      expect(find.text('Durasi: 12 jam'), findsOneWidget);
      expect(find.text('Terverifikasi: 10 jam'), findsOneWidget);
      expect(find.text('Belum diverifikasi: 2 jam'), findsOneWidget);
      expect(
        find.textContaining(
          'Monitoring 1: ${DateTime.parse("2026-09-15T12:00:00+07:00").toLocal().hour.toString().padLeft(2, "0")}:00 (80%)',
        ),
        findsOneWidget,
      );
      expect(find.text('No Pending Panel'), findsNothing);
      expect(find.text('Input monitoring'), findsOneWidget);
    },
  );
}
