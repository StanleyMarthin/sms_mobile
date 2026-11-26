/*
Tujuan: Menjaga progres parsial dan identitas retry saat validasi durasi Job Plan.
Caller: Flutter test runner.
Dependensi: JobPlanValidationPage, repository fake, SharedPreferences mock.
Main Functions: main.
Side Effects: Preferensi lokal in-memory; tanpa HTTP atau produksi.
*/
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sm_system/core/di/injection.dart';
import 'package:sm_system/core/session/session_manager.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sm_system/core/errors/failures.dart';
import 'package:sm_system/features/job_plan/data/datasources/job_plan_verification_store.dart';
import 'package:sm_system/features/job_plan/data/models/job_plan_api_model.dart';
import 'package:sm_system/features/job_plan/domain/entities/job_plan.dart';
import 'package:sm_system/features/job_plan/domain/repositories/job_plan_repository.dart';
import 'package:sm_system/features/job_plan/presentation/pages/job_plan_validation_page.dart';

class _MonitoringSession extends SessionManager {
  @override
  bool get mobileEnabled => true;
  @override
  bool hasPerm(String permission) => permission == Perms.taskCheckpoint;
}

JobPlan _plan() => JobPlanApiModel.fromJson({
  'available_actions': ['validate'],
  'plan_id': 'PLAN-1',
  'core_id': 'CORE-1',
  'division_id': 4,
  'division_name': 'Interior',
  'unit_name': 'Unit QA',
  'panel_name': 'Panel QA',
  'task_date': '2026-10-30',
  'planned_start_minute': 480,
  'planned_work_minutes': 120,
  'approval_state': 'APPROVED',
  'execution_state': 'FINISHED_PENDING_VALIDATION',
  'accumulated_work_minutes': 60,
  'persisted_work_minutes': 30,
  'progress_percent': 80,
  'version': 9,
}).toEntity();

class _Repository implements JobPlanRepository {
  final attempts = <Map<String, Object?>>[];
  bool fail = false;
  Object error = StateError('Network unavailable');

  @override
  Future<JobPlan> validatePlan({
    required String planId,
    required CommandMetadata metadata,
    int? verifiedTotalMinutes,
    int? progressSeen,
    String? note,
  }) async {
    attempts.add({
      'planId': planId,
      'commandId': metadata.commandId,
      'expectedVersion': metadata.expectedVersion,
      'verifiedTotalMinutes': verifiedTotalMinutes,
      'progressSeen': progressSeen,
      'note': note,
    });
    if (fail) throw error;
    return _plan();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  setUpAll(() => WidgetController.hitTestWarningShouldBeFatal = true);
  tearDownAll(() => WidgetController.hitTestWarningShouldBeFatal = false);
  setUp(() async {
    await sl.reset();
    SharedPreferences.setMockInitialValues({});
    sl.registerSingleton<SessionManager>(_MonitoringSession());
  });
  tearDown(sl.reset);
  testWidgets('labor validation does not replace partial progress with 100', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 1200);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final repo = _Repository();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: JobPlanValidationPage(
            initialPlans: [_plan()],
            repository: repo,
            verificationStore: const JobPlanVerificationStore(
              'KD-1',
              operation: 'validation',
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Setujui validasi'));
    await tester.tap(find.text('Setujui validasi'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Kirim'));
    await tester.pumpAndSettle();
    expect(repo.attempts, hasLength(1));
    expect(repo.attempts.single['progressSeen'], isNull);
    expect(repo.attempts.single['verifiedTotalMinutes'], 60);
  });

  testWidgets(
    'validation restores failed command without mixing monitoring or user queues',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(800, 1200);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final repo = _Repository()..fail = true;
      const store = JobPlanVerificationStore('KD-1', operation: 'validation');
      const monitoring = JobPlanVerificationStore('KD-1');
      await monitoring.save(
        'PLAN-1',
        const PendingJobPlanVerification(
          metadata: CommandMetadata(
            commandId: 'monitor-other-command',
            expectedVersion: 8,
          ),
          verifiedTotal: 30,
          progress: 80,
          note: 'Monitoring',
        ),
      );
      Future<void> mount() async {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: JobPlanValidationPage(
                initialPlans: [_plan()],
                repository: repo,
                verificationStore: store,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      await mount();
      await tester.ensureVisible(find.text('Setujui validasi'));
      await tester.tap(find.text('Setujui validasi'));
      await tester.pumpAndSettle();
      expect(find.text('Progres (%)'), findsNothing);
      await tester.enterText(
        find.byType(TextField).last,
        'Durasi sesuai catatan',
      );
      await tester.tap(find.text('Kirim'));
      await tester.pumpAndSettle();
      expect(repo.attempts, hasLength(1));
      final stored = (await store.load())['PLAN-1']!;
      expect(stored.progress, isNull);
      expect(stored.verifiedTotal, 60);
      expect(
        await const JobPlanVerificationStore(
          'KD-2',
          operation: 'validation',
        ).load(),
        isEmpty,
      );
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
      repo.fail = false;
      await mount();
      expect(find.text('Setujui validasi'), findsNothing);
      await tester.ensureVisible(find.text('Coba lagi verifikasi'));
      await tester.tap(find.text('Coba lagi verifikasi'));
      await tester.pumpAndSettle();
      expect(repo.attempts, hasLength(2));
      expect(repo.attempts.last, repo.attempts.first);
      expect(repo.attempts.last['progressSeen'], isNull);
      expect(await store.load(), isEmpty);
      expect(
        (await monitoring.load())['PLAN-1']!.metadata.commandId,
        'monitor-other-command',
      );
    },
  );

  testWidgets(
    'definite stale rejection clears pending validation for a fresh version',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(800, 1200);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final repo = _Repository()
        ..fail = true
        ..error = const ServerFailure(
          message: 'Stale plan',
          errorCode: 'ERR_STALE_PLAN',
        );
      const store = JobPlanVerificationStore('KD-1', operation: 'validation');
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: JobPlanValidationPage(
              initialPlans: [_plan()],
              repository: repo,
              verificationStore: store,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Setujui validasi'));
      await tester.tap(find.text('Setujui validasi'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Kirim'));
      await tester.pumpAndSettle();
      expect(repo.attempts, hasLength(1));
      expect(await store.load(), isEmpty);
      expect(find.text('Coba lagi verifikasi'), findsNothing);
      expect(find.text('Setujui validasi'), findsOneWidget);
    },
  );
}
