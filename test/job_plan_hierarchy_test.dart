/*
Tujuan: Verifikasi kelompok divisi dan riwayat sesi monitoring tanpa server.
Caller: Flutter test runner.
Dependensi: JobPlanVerificationView, JobPlanApiModel, fake JobPlanRepository.
Main Functions: main.
Side Effects: Tidak ada HTTP atau data produksi.
*/
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sm_system/core/di/injection.dart';
import 'package:sm_system/core/session/session_manager.dart';
import 'package:sm_system/features/job_plan/data/models/job_plan_api_model.dart';
import 'package:sm_system/features/job_plan/domain/entities/job_plan.dart';
import 'package:sm_system/features/job_plan/domain/repositories/job_plan_repository.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sm_system/features/job_plan/data/datasources/job_plan_verification_store.dart';
import 'package:sm_system/features/job_plan/presentation/widgets/job_plan_verification_view.dart';
import 'package:sm_system/features/job_plan/presentation/utils/job_plan_division_helper.dart';
import 'package:sm_system/features/job_plan/presentation/widgets/job_plan_division_section.dart';
import 'package:sm_system/core/constants/app_colors.dart';
import 'package:sm_system/core/theme/app_theme.dart';
import 'package:sm_system/core/errors/failures.dart';
import 'package:sm_system/features/job_plan/presentation/utils/job_plan_command_feedback.dart';

class _MonitoringSession extends SessionManager {
  @override
  bool get mobileEnabled => true;
  @override
  bool hasPerm(String permission) => permission == Perms.taskCheckpoint;
}

JobPlan _plan(String id, int division, {String? date}) =>
    JobPlanApiModel.fromJson({
      'available_actions': ['monitor'],
      'plan_id': id,
      'core_id': 'CORE-$id',
      'car_id': 'UNIT-$division',
      'division_id': division,
      'division_name': division == 4 ? 'Interior' : 'Body',
      'employee_id': 'EMP-$division',
      'employee_name': 'PIC $division',
      'unit_name': 'Unit $division',
      'panel_name': 'Panel $id',
      'task_date': date ?? '2026-10-30',
      'planned_start_minute': 480,
      'planned_work_minutes': 60,
      'approval_state': 'APPROVED',
      'execution_state': 'RUNNING',
      'active_segment_started_at': '2026-10-30T03:00:00Z',
      'actual_start': '2026-10-30T01:00:00Z',
      'progress_percent': 80,
      'execution_note': 'Gangguan listrik',
      'execution_segments': [
        {
          'segment_id': 'SEG-1',
          'started_at': '2026-10-30T01:00:00Z',
          'finished_at': '2026-10-30T02:00:00Z',
          'break_minutes': 0,
          'worked_minutes': 60,
          'close_reason': 'HOLD',
        },
      ],
    }).toEntity();

String _clock(String raw) {
  final time = DateTime.parse(raw).toLocal();
  return '${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}';
}

class _Pages implements JobPlanRepository {
  final calls = <int>[];
  @override
  Future<List<JobPlan>> listOperationalPlans({
    String view = 'browse',
    int page = 1,
    int limit = 20,
    String? unitId,
    String? employeeId,
    String? date,
    String? divisionId,
    String? approvalState,
    String? executionState,
  }) async {
    calls.add(page);
    if (page == 1) {
      return List.generate(200, (i) => _plan('FIRST-$i', 4, date: date));
    }
    if (page == 2) return [_plan('LAST', 5, date: date)];
    return [];
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _RetryRepository implements JobPlanRepository {
  final attempts = <Map<String, Object?>>[];
  bool fail = true;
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
    attempts.add({
      'planId': planId,
      'commandId': metadata.commandId,
      'expectedVersion': metadata.expectedVersion,
      'verifiedTotalMinutes': verifiedTotalMinutes,
      'progressSeen': progressSeen,
      'note': note,
    });
    if (fail) throw StateError('Network unavailable');
    return _plan(planId, 4);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    final fonts =
        '${File(Platform.resolvedExecutable).parent.parent.parent.path}/material_fonts';
    for (final family in ['Roboto', 'Ahem', 'MaterialIcons']) {
      final file = File(
        '$fonts/${family == 'MaterialIcons' ? 'MaterialIcons-Regular.otf' : 'Roboto-Regular.ttf'}',
      );
      final loader = FontLoader(family)
        ..addFont(file.readAsBytes().then(ByteData.sublistView));
      await loader.load();
    }
  });
  setUp(() async {
    await sl.reset();
    SharedPreferences.setMockInitialValues({});
    sl.registerSingleton<SessionManager>(_MonitoringSession());
  });
  tearDown(sl.reset);
  test('only definite monitoring rejections allow a fresh command', () {
    for (final code in [
      'ERR_CORRECTION_NOTE_REQUIRED',
      'ERR_ACTUAL_CORRECTION_NOT_FINISHED',
      'ERR_INVALID_ACTUAL_TIME',
      'ERR_COUNTDOWN_LEDGER_CONFLICT',
      'ERR_ACTUAL_LEDGER_LOCKED',
      'ERR_APPROVAL_FORBIDDEN',
      'ERR_INVALID_VERIFY_TOTAL',
      'ERR_STALE_PLAN',
    ]) {
      expect(
        JobPlanCommandFeedback.monitoringRejectedBeforeCommit(
          ServerFailure(message: code, errorCode: code),
        ),
        isTrue,
      );
    }
    for (final code in ['ERR_COMMAND_IN_PROGRESS', 'ERR_REDIS_UNAVAILABLE']) {
      expect(
        JobPlanCommandFeedback.monitoringRejectedBeforeCommit(
          ServerFailure(message: code, errorCode: code),
        ),
        isFalse,
      );
    }
  });
  test(
    'read model retains manual progress, note, active start and immutable segments',
    () {
      final plan = _plan('A', 4);
      expect(plan.progress, 80);
      expect(plan.executionNote, 'Gangguan listrik');
      expect(plan.actualTimeLabel, '${_clock('2026-10-30T01:00:00Z')} - -');
      expect(plan.executionSegments.single.workedMinutes, 60);
      expect(plan.activeSegmentStartedAt, '2026-10-30T03:00:00Z');
      expect(
        plan.copyWith(unitName: 'Updated').executionSegments.single.segmentId,
        'SEG-1',
      );
    },
  );

  testWidgets('monitoring loads every page before grouping divisions', (
    tester,
  ) async {
    final repo = _Pages();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: JobPlanVerificationView(repository: repo)),
      ),
    );
    await tester.pumpAndSettle();
    expect(repo.calls, [1, 2, 3]);
    expect(find.byKey(const ValueKey('division-4')), findsOneWidget);
    expect(find.byKey(const ValueKey('division-5')), findsOneWidget);
    expect(find.text('201 rencana'), findsOneWidget);
  });

  for (final width in [320.0, 390.0, 768.0]) {
    testWidgets('division expansion and segment windows fit width $width', (
      tester,
    ) async {
      tester.view.physicalSize = Size(width, 1200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: JobPlanVerificationView(
              initialPlans: [_plan('A', 4), _plan('B', 5)],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Panel: Panel A'), findsNothing);
      final header = find
          .descendant(
            of: find.byKey(const ValueKey('division-4')),
            matching: find.byType(ListTile),
          )
          .first;
      await tester.tap(header);
      await tester.pumpAndSettle();
      expect(find.text('Panel: Panel A'), findsOneWidget);
      expect(
        find.textContaining(
          'Sesi 1: ${_clock('2026-10-30T01:00:00Z')} - ${_clock('2026-10-30T02:00:00Z')}',
        ),
        findsOneWidget,
      );
      expect(find.textContaining('Ditunda'), findsOneWidget);
      expect(
        find.textContaining(
          'Sesi berjalan: Mulai ${_clock('2026-10-30T03:00:00Z')}',
        ),
        findsOneWidget,
      );
      expect(find.text('Catatan pelaksana: Gangguan listrik'), findsOneWidget);
      await tester.tap(header);
      await tester.pumpAndSettle();
      expect(find.text('Panel: Panel A'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    'single managed division opens directly and keyboard can collapse',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: JobPlanVerificationView(initialPlans: [_plan('A', 4)]),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Panel: Panel A'), findsOneWidget);
      final header = find
          .descendant(
            of: find.byKey(const ValueKey('division-4')),
            matching: find.byType(ListTile),
          )
          .first;
      await tester.tap(header);
      await tester.pumpAndSettle();
      expect(find.text('Panel: Panel A'), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('division disclosure supports keyboard Enter and Space', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: JobPlanDivisionSection(
            group: JobPlanDivisionGroup('4', 'Interior', [_plan('A', 4)]),
            itemBuilder: (_) => const Text('Rencana dalam divisi'),
          ),
        ),
      ),
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.text('Rencana dalam divisi'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pumpAndSettle();
    expect(find.text('Rencana dalam divisi'), findsNothing);
  });

  for (final light in [false, true]) {
    testWidgets('SMS theme $light monitoring fits 390px and large text', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(390, 1200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      AppColors.isLight = light;
      addTearDown(() => AppColors.isLight = false);
      final imageKey = GlobalKey();
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(),
          home: RepaintBoundary(
            key: imageKey,
            child: Scaffold(
              body: JobPlanVerificationView(initialPlans: [_plan('A', 4)]),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.runAsync(() async {
        final boundary =
            imageKey.currentContext!.findRenderObject()
                as RenderRepaintBoundary;
        final png = await (await boundary.toImage()).toByteData(
          format: ui.ImageByteFormat.png,
        );
        final dir = Directory('/tmp/sms-manual-progress-20261030/evidence');
        await dir.create(recursive: true);
        await File(
          '${dir.path}/monitoring-${light ? 'light' : 'dark'}-390.png',
        ).writeAsBytes(png!.buffer.asUint8List());
      });
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(),
          home: MediaQuery(
            data: const MediaQueryData(textScaler: TextScaler.linear(2)),
            child: Scaffold(
              body: JobPlanVerificationView(initialPlans: [_plan('A', 4)]),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    'monitoring restores failed command after page restart and retries same payload',
    (tester) async {
      final repo = _RetryRepository();
      const store = JobPlanVerificationStore('KD-1');
      Future<void> mount() async {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: JobPlanVerificationView(
                initialPlans: [_plan('A', 4)],
                repository: repo,
                verificationStore: store,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      await mount();
      await tester.ensureVisible(find.text('Input monitoring'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Input monitoring'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).at(0), '60');
      await tester.enterText(find.byType(TextField).at(1), '40');
      await tester.enterText(
        find.byType(TextField).at(2),
        'Koreksi pengukuran',
      );
      await tester.tap(find.text('Kirim'));
      await tester.pumpAndSettle();
      expect(repo.attempts, hasLength(1));
      expect((await store.load())['A']!.progress, 40);
      expect(await const JobPlanVerificationStore('KD-2').load(), isEmpty);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
      repo.fail = false;
      await mount();
      expect(find.text('Input monitoring'), findsNothing);
      await tester.ensureVisible(find.text('Coba lagi verifikasi'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Coba lagi verifikasi'));
      await tester.pumpAndSettle();
      expect(repo.attempts, hasLength(2));
      expect(repo.attempts.last, repo.attempts.first);
      expect(await store.load(), isEmpty);
      expect(find.text('Monitoring tersimpan.'), findsOneWidget);
      expect(find.text('Monitoring berikutnya'), findsOneWidget);
    },
  );
}
