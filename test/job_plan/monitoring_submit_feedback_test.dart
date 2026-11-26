/*
Tujuan: Memastikan hasil monitoring terlihat dan form tidak hilang sebelum simpan terkonfirmasi.
Caller: Flutter test runner.
Dependensi: JobPlanVerificationView, fake repository, SharedPreferences mock.
Main Functions: main.
Side Effects: Tidak ada HTTP atau data produksi.
*/
import 'dart:async';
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
import 'package:sm_system/features/job_plan/presentation/widgets/job_plan_verification_view.dart';
import 'package:sm_system/features/task_execution/presentation/widgets/task_execution_detail_sheet.dart';

class _CheckpointSession extends SessionManager {
  bool granted = true;
  @override
  bool get mobileEnabled => true;
  @override
  bool hasPerm(String code) => granted && code == Perms.taskCheckpoint;
}

class _Repository implements JobPlanRepository {
  Object? error;
  Completer<JobPlan>? pending;
  int progress = 20;
  List<String> actions = ['monitor', 'validate'];
  int historyCount = 0;
  int? historicalProgress;
  final calls = <Map<String, Object?>>[];
  JobPlan get plan => JobPlanApiModel.fromJson({
    'plan_id': 'feedback',
    'core_id': 'core',
    'version': 7 + calls.length,
    'approval_state': 'APPROVED',
    'available_actions': actions,
    'execution_state': 'FINISHED_PENDING_VALIDATION',
    'actual_start': '2026-10-31T08:00:00Z',
    'actual_finish': '2026-10-31T08:12:00Z',
    'accumulated_work_minutes': 12,
    'persisted_work_minutes': 12,
    'progress_percent': progress,
    'monitoring_history': List.generate(
      historyCount,
      (i) => {
        'sequence': i + 1,
        'time': '08:12',
        'progress': historicalProgress ?? progress,
      },
    ),
  }).toEntity();
  @override
  Future<JobPlan> getOperationalPlan(String planId) async => plan;
  @override
  Future<JobPlan> monitorPlan({
    required String planId,
    required CommandMetadata metadata,
    int? verifiedTotalMinutes,
    int? progressSeen,
    String? note,
    String? actualStart,
    String? actualFinish,
  }) async {
    calls.add({
      'id': metadata.commandId,
      'version': metadata.expectedVersion,
      'minutes': verifiedTotalMinutes,
      'progress': progressSeen,
      'note': note,
      'start': actualStart,
      'finish': actualFinish,
    });
    if (pending != null) return pending!.future;
    if (error != null) throw error!;
    historyCount++;
    progress = progressSeen ?? progress;
    return plan;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Widget _detail(_Repository repo) => TaskExecutionDetailSheet(
  title: 'Detail Monitoring',
  unitName: 'Unit',
  panelName: 'Panel',
  jobName: 'Jobdesc',
  description: 'Pekerjaan',
  divisionName: 'Interior',
  taskDate: '31/10/2026',
  planStartTime: '08:00',
  planFinishTime: '09:00',
  planDuration: '1j',
  actualStartTime: '08:00',
  actualFinishTime: '08:12',
  actualDuration: '12m',
  progress: 20,
  status: 'ONPROGRESS',
  category: 'MAIN',
  actions: JobPlanVerificationView(
    planId: 'feedback',
    repository: repo,
    verificationStore: const JobPlanVerificationStore('feedback-kd'),
  ),
);

Future<void> _open(
  WidgetTester tester,
  _Repository repo, {
  bool openForm = true,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => showModalBottomSheet<void>(
              context: context,
              isScrollControlled: true,
              builder: (_) => Padding(
                padding: const EdgeInsets.all(20),
                child: JobPlanVerificationView(
                  planId: 'feedback',
                  repository: repo,
                  verificationStore: const JobPlanVerificationStore(
                    'feedback-kd',
                  ),
                ),
              ),
            ),
            child: const Text('Detail'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Detail'));
  await tester.pumpAndSettle();
  if (openForm) {
    await tester.tap(find.text('Input monitoring'));
    await tester.pumpAndSettle();
  }
}

void main() {
  setUp(() => sl.registerSingleton<SessionManager>(_CheckpointSession()));
  tearDown(sl.reset);
  setUp(() => SharedPreferences.setMockInitialValues({}));
  testWidgets('server missing action hides input even with checkpoint grant', (tester) async {
    final repo = _Repository()..actions = [];
    await _open(tester, repo, openForm: false);
    expect(find.text('Input monitoring'), findsNothing);
    expect(repo.calls, isEmpty);
  });
  testWidgets('revoked checkpoint grant hides input despite server action', (tester) async {
    (sl<SessionManager>() as _CheckpointSession).granted = false;
    final repo = _Repository();
    await _open(tester, repo, openForm: false);
    expect(find.text('Input monitoring'), findsNothing);
    expect(repo.calls, isEmpty);
  });
  testWidgets('grant revoked after opening form prevents mutation', (tester) async {
    final repo = _Repository();
    await _open(tester, repo);
    (sl<SessionManager>() as _CheckpointSession).granted = false;
    await tester.tap(find.text('Kirim'));
    await tester.pumpAndSettle();
    expect(repo.calls, isEmpty);
    expect(find.text('Anda tidak memiliki izin untuk aksi ini.'), findsOneWidget);
  });
  testWidgets(
    'dialog waits for confirmed save and prevents double submit or back',
    (tester) async {
      final repo = _Repository()..pending = Completer<JobPlan>();
      await _open(tester, repo);
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Catatan'),
        'Sudah diperiksa',
      );
      await tester.tap(find.text('Kirim'));
      await tester.pump();
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(find.text('Mengirim verifikasi...'), findsWidgets);
      await tester.binding.handlePopRoute();
      await tester.pump();
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(repo.calls, hasLength(1));
      repo.pending!.complete(repo.plan);
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text('Monitoring tersimpan.'), findsOneWidget);
      expect(find.text('Monitoring berikutnya'), findsOneWidget);
      expect(find.text('Input monitoring'), findsNothing);
    },
  );
  testWidgets('definite rejection remains inline with entered values', (
    tester,
  ) async {
    final repo = _Repository()
      ..error = const ServerFailure(
        message: 'Monitoring sudah lengkap.',
        errorCode: 'ERR_MONITORING_COMPLETE',
      );
    await _open(tester, repo);
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Progres (%)'),
      '40',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Catatan'),
      'Tetap simpan isian',
    );
    await tester.tap(find.text('Kirim'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.text('Monitoring sudah lengkap.'), findsWidgets);
    expect(find.widgetWithText(TextFormField, '40'), findsOneWidget);
    expect(
      find.widgetWithText(TextFormField, 'Tetap simpan isian'),
      findsOneWidget,
    );
    expect(find.text('Monitoring tersimpan.'), findsNothing);
  });
  testWidgets('uncertain retry locks entered payload and reuses command', (
    tester,
  ) async {
    final repo = _Repository()..error = StateError('Response lost');
    await _open(tester, repo);
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Catatan'),
      'Periksa sekali',
    );
    await tester.tap(find.text('Kirim'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    final note = tester.widget<TextField>(
      find.descendant(
        of: find.widgetWithText(TextFormField, 'Catatan'),
        matching: find.byType(TextField),
      ),
    );
    expect(note.readOnly, isTrue);
    repo.error = null;
    await tester.tap(find.text('Coba lagi verifikasi').last);
    await tester.pumpAndSettle();
    expect(repo.calls, hasLength(2));
    expect(repo.calls.first, repo.calls.last);
    expect(find.text('Monitoring tersimpan.'), findsOneWidget);
  });
  testWidgets(
    'complete monitoring retains history without a correction button',
    (tester) async {
      final repo = _Repository()..historyCount = 3;
      await _open(tester, repo, openForm: false);
      expect(find.text('Monitoring lengkap.'), findsOneWidget);
      expect(find.textContaining('Monitoring 3:'), findsOneWidget);
      expect(find.text('Koreksi monitoring'), findsNothing);
      expect(find.text('Input monitoring'), findsNothing);
      expect(find.byType(AlertDialog), findsNothing);
      expect(repo.calls, isEmpty);
    },
  );
  testWidgets(
    'complete monitoring retains retry for an uncertain saved command',
    (tester) async {
      final repo = _Repository()..historyCount = 3;
      await const JobPlanVerificationStore('feedback-kd').save(
        'feedback',
        const PendingJobPlanVerification(
          metadata: CommandMetadata(
            commandId: 'pending-original',
            expectedVersion: 7,
          ),
          verifiedTotal: 12,
          progress: 20,
          note: 'Periksa ulang respons',
        ),
      );
      await _open(tester, repo, openForm: false);
      expect(find.text('Koreksi monitoring'), findsNothing);
      await tester.tap(find.text('Coba lagi verifikasi'));
      await tester.pumpAndSettle();
      expect(repo.calls.single['id'], 'pending-original');
      expect(repo.calls.single['version'], 7);
      expect(find.text('Monitoring tersimpan.'), findsOneWidget);
      expect(find.text('Coba lagi verifikasi'), findsNothing);
    },
  );
  testWidgets('reopened progress keeps normal monitoring available', (
    tester,
  ) async {
    final repo = _Repository()
      ..historyCount = 3
      ..historicalProgress = 100;
    await _open(tester, repo);
    expect(find.text('Koreksi monitoring'), findsNothing);
    await tester.tap(find.text('Kirim'));
    await tester.pumpAndSettle();
    expect(repo.calls, hasLength(1));
    expect(find.text('Monitoring tersimpan.'), findsOneWidget);
  });
  testWidgets(
    'complete history remains readable without a correction control at narrow width',
    (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final repo = _Repository()..historyCount = 3;
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: const TextScaler.linear(1.5)),
            child: child!,
          ),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showModalBottomSheet<void>(
                  context: context,
                  isScrollControlled: true,
                  builder: (_) => _detail(repo),
                ),
                child: const Text('Buka detail'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Buka detail'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('Koreksi monitoring'), findsNothing);
      expect(find.text('Monitoring lengkap.'), findsOneWidget);
      expect(find.textContaining('Monitoring 3:'), findsOneWidget);
      expect(find.byType(AlertDialog), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'stale version requires reviewing refreshed data before another command',
    (tester) async {
      final repo = _Repository()
        ..error = const ServerFailure(
          message: 'Stale',
          errorCode: 'ERR_STALE_PLAN',
        );
      await _open(tester, repo);
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Catatan'),
        'Jangan hilang',
      );
      await tester.tap(find.text('Kirim'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Tutup form dan buka kembali'), findsWidgets);
      expect(
        tester
            .widget<FilledButton>(find.widgetWithText(FilledButton, 'Kirim'))
            .onPressed,
        isNull,
      );
      expect(repo.calls, hasLength(1));
      await tester.tap(find.text('Tutup'));
      await tester.pumpAndSettle();
      repo.error = null;
      await tester.tap(find.text('Input monitoring'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Kirim'));
      await tester.pumpAndSettle();
      expect(repo.calls.last['version'], 8);
    },
  );
}
