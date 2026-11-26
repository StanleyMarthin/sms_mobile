/*
Tujuan: Memastikan detail tugas membuka input monitoring yang sama tanpa halaman tambahan.
Caller: Flutter test runner.
Dependensi: TaskViewPage, TaskViewBloc, repository sintetis, SharedPreferences mock.
Main Functions: main.
Side Effects: Tidak ada HTTP atau penyimpanan nyata.
*/
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sm_system/features/job_plan/data/models/job_plan_api_model.dart';
import 'package:sm_system/features/job_plan/domain/entities/job_plan.dart';
import 'package:sm_system/features/job_plan/domain/repositories/job_plan_repository.dart';
import 'package:sm_system/core/di/injection.dart';
import 'package:sm_system/core/errors/failures.dart';
import 'package:sm_system/core/session/session_manager.dart';
import 'package:sm_system/features/task_execution/data/models/view_task_model.dart';
import 'package:sm_system/features/task_execution/domain/entities/task_filter.dart';
import 'package:sm_system/features/task_execution/domain/entities/view_task_entity.dart';
import 'package:sm_system/features/task_execution/domain/repositories/view_task_repository.dart';
import 'package:sm_system/features/task_execution/presentation/bloc/task_view/task_view_bloc.dart';
import 'package:sm_system/features/task_execution/presentation/pages/task_view_page.dart';

class _Session extends SessionManager {
  @override
  bool get mobileEnabled => true;
  @override
  String? get role => 'kd';
  @override
  String? get employeeId => 'KD-1';
  @override
  String? get userId => 'KD-1';
  @override
  bool get canViewAssignedUnits => true;
  @override
  bool hasPerm(String permission) => true;
  @override
  bool hasAnyPerm(List<String> permissions) => true;
}

class _Repository implements ViewTaskRepository {
  _Repository({this.canonical = true, this.assignedToSelf = false});
  final bool canonical;
  final bool assignedToSelf;
  @override
  Future<Either<Failure, ViewTaskResponse>> getViewTasks(
    TaskFilter filter,
  ) async => Right(
    ViewTaskResponse(
      type: 'daily',
      date: '2026-10-31',
      tasks: [
        ViewTaskModel.fromJson({
          'planDailyId': 'V2-1',
          if (canonical) 'executionState': 'HOLD',
          'status': canonical ? 'PENDING' : 'ONPROGRESS',
          'submittedProgressPercent': 80,
          if (canonical) ...{
            'startedAt': '2026-10-31T08:00:00+07:00',
            'accumulatedMinutes': 30,
            'executionSegments': [
              {
                'startedAt': '2026-10-31T08:00:00+07:00',
                'finishedAt': '2026-10-31T08:30:00+07:00',
                'workedMinutes': 30,
                'closeReason': 'HOLD',
              },
            ],
          },
          if (!canonical)
            'checkpointHistory': [
              {
                'sessionNumber': 1,
                'startWorkTime': '08:00',
                'finishWorkTime': '08:30',
                'checkpointTime': '08:30',
                'progress': 80,
                'jobStatus': 'ON_PROGRESS',
                'actorRole': 'KD',
                'actorName': 'Ketua Divisi',
                'note': 'Hasil diperiksa',
              },
            ],
          'division': <String, dynamic>{
            'divisionId': '4',
            'divisionName': 'Interior',
          },
          'unit': <String, dynamic>{'unitId': 'C1', 'unitName': 'Unit QA'},
          'employee': <String, dynamic>{
            'employeeId': assignedToSelf ? 'KD-1' : 'EMP-1',
            'employeeName': 'PIC QA',
          },
          'task': <String, dynamic>{
            'jobName': 'Fitting panel',
            'startTime': '08:00',
            'targetFinishTime': '09:00',
          },
        }).toEntity(),
      ],
    ),
  );
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Plans implements JobPlanRepository {
  final loaded = <String>[];
  final commands = <Map<String, Object?>>[];
  bool fail = false;
  Completer<JobPlan>? pending;
  int version = 7;
  String executionState = 'HOLD';
  JobPlan get plan => JobPlanApiModel.fromJson({
    'plan_id': 'V2-1',
    'core_id': 'CORE-1',
    'approval_state': 'APPROVED',
    'execution_state': executionState,
    'source': 'REDIS_V2',
    'version': version,
    'available_actions': ['monitor'],
    'accumulated_work_minutes': 30,
    'persisted_work_minutes': 20,
    'actual_start': '08:00',
    'actual_finish': '08:30',
    'progress_percent': 80,
  }).toEntity();
  @override
  Future<Map<String, dynamic>?> getDraft({required String userId}) async =>
      null;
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
  }) async => [];

  @override
  Future<JobPlan> getOperationalPlan(String planId) async {
    loaded.add(planId);
    return plan;
  }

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
    commands.add({
      'planId': planId,
      'commandId': metadata.commandId,
      'expectedVersion': metadata.expectedVersion,
      'minutes': verifiedTotalMinutes,
      'progress': progressSeen,
      'note': note,
    });
    if (pending != null) return pending!.future;
    if (fail) throw StateError('Network unavailable');
    return plan;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  for (final dark in [false, true]) {
    testWidgets('request icons sit beside Filter at 320px, dark=$dark', (
      tester,
    ) async {
      await sl.reset();
      sl.registerSingleton<SessionManager>(_Session());
      sl.registerSingleton<JobPlanRepository>(_Plans());
      sl.registerFactory<TaskViewBloc>(
        () => TaskViewBloc(repository: _Repository()),
      );
      addTearDown(sl.reset);
      tester.view.physicalSize = const Size(320, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          theme: dark ? ThemeData.dark() : ThemeData.light(),
          home: const Scaffold(body: TaskViewPage()),
        ),
      );
      await tester.pumpAndSettle();
      final add = find.widgetWithIcon(IconButton, Icons.add_task);
      final requests = find.widgetWithIcon(
        IconButton,
        Icons.assignment_outlined,
      );
      expect(add, findsOneWidget);
      expect(requests, findsOneWidget);
      expect(find.text('Tambah / ganti jobdesc'), findsNothing);
      expect(find.text('Lihat pengajuan saya'), findsNothing);
      expect(
        tester.getCenter(add).dy,
        closeTo(tester.getCenter(find.text('Filter')).dy, 1),
      );
      expect(
        tester.getCenter(requests).dy,
        closeTo(tester.getCenter(add).dy, 1),
      );
      expect(tester.getSize(add).width, greaterThanOrEqualTo(44));
      expect(tester.getSize(requests).height, greaterThanOrEqualTo(44));
      await tester.tap(add);
      await tester.pumpAndSettle();
      expect(find.text('Jenis tugas'), findsNothing);
      expect(find.text('Tambah jobdesc'), findsOneWidget);
      await tester.tap(find.text('Batal'));
      await tester.pumpAndSettle();
      await tester.tap(requests);
      await tester.pumpAndSettle();
      expect(find.text('Pengajuan tugas saya'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  setUp(() => SharedPreferences.setMockInitialValues({}));
  test('execution actual survives mapping without monitoring history', () {
    for (final snake in [false, true]) {
      final payload = <String, dynamic>{
        'planDailyId': 'actual-1',
        'executionState': 'HOLD',
        'division': <String, dynamic>{},
        'unit': <String, dynamic>{},
        'employee': <String, dynamic>{},
        'task': <String, dynamic>{},
        snake ? 'started_at' : 'startedAt': '2026-10-31T23:00:00+07:00',
        snake ? 'accumulated_work_minutes' : 'accumulatedMinutes': 90,
        snake ? 'execution_segments' : 'executionSegments': [
          {snake ? 'finished_at' : 'finishedAt': '2026-10-31T23:30:00+07:00'},
          {snake ? 'finished_at' : 'finishedAt': '2026-11-01T01:00:00+07:00'},
        ],
      };
      final model = ViewTaskModel.fromJson(payload);
      for (final entity in [
        model.toEntity(),
        ViewTaskModel.fromJson(model.toJson()).toEntity(),
      ]) {
        expect(entity.actualStartTime, '23:00');
        expect(entity.actualFinishTime, '01:00');
        expect(entity.actualMinutes, 90);
        expect(entity.hoursUsed, 1.5);
        expect(entity.checkpointHistory, isEmpty);
      }
    }
  });

  test('zero actual remains separate from monitoring duration', () {
    final entity = ViewTaskModel.fromJson({
      'planDailyId': 'zero',
      'executionState': 'RUNNING',
      'accumulatedMinutes': 0,
      'startedAt': '08:00',
      'division': <String, dynamic>{},
      'unit': <String, dynamic>{},
      'employee': <String, dynamic>{},
      'task': <String, dynamic>{'targetHours': 8},
      'checkpointHistory': [
        {
          'sessionNumber': 1,
          'startWorkTime': '08:00',
          'finishWorkTime': '09:00',
          'progress': 50,
        },
      ],
    }).toEntity();
    expect(entity.actualMinutes, 0);
    expect(entity.actualFinishTime, '--:--');
  });

  test('daily actual does not overwrite cumulative Countdown usage', () {
    final entity = ViewTaskModel.fromJson({
      'planDailyId': 'cumulative',
      'executionState': 'HOLD',
      'accumulatedMinutes': 30,
      'division': <String, dynamic>{},
      'unit': <String, dynamic>{},
      'employee': <String, dynamic>{},
      'task': <String, dynamic>{'targetHours': 8, 'remainingHours': 2},
    }).toEntity();
    expect(entity.actualMinutes, 30);
    expect(entity.hoursUsed, 6);
  });

  testWidgets('historical assignment to management remains read-only', (
    tester,
  ) async {
    await sl.reset();
    sl.registerSingleton<SessionManager>(_Session());
    sl.registerFactory<TaskViewBloc>(
      () => TaskViewBloc(
        repository: _Repository(canonical: false, assignedToSelf: true),
      ),
    );
    addTearDown(sl.reset);
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: TaskViewPage())),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Unit QA'));
    await tester.pumpAndSettle();
    expect(find.text('Riwayat pekerjaan'), findsOneWidget);
    expect(find.text('Mulai sebagai PIC'), findsNothing);
    expect(find.text('Lanjutkan sebagai PIC'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'historical management task exposes history without checkpoint form',
    (tester) async {
      await sl.reset();
      sl.registerSingleton<SessionManager>(_Session());
      sl.registerFactory<TaskViewBloc>(
        () => TaskViewBloc(repository: _Repository(canonical: false)),
      );
      addTearDown(sl.reset);
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: TaskViewPage())),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Unit QA'));
      await tester.pumpAndSettle();
      expect(find.text('Riwayat pekerjaan'), findsOneWidget);
      expect(find.text('Input monitoring'), findsNothing);
      expect(find.text('Buka Monitoring Job Plan'), findsNothing);
      expect(find.text('Validasi Final'), findsNothing);
      expect(find.textContaining('Monitoring 1 •'), findsOneWidget);
      expect(find.text('Ubah'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  test(
    'monitoring recognizes snake-case runtime state and canonical status',
    () {
      final model = ViewTaskModel.fromJson({
        'planDailyId': 'Plan-Mixed',
        'execution_state': ' hold ',
        'status': ' pending ',
        'division': <String, dynamic>{},
        'unit': <String, dynamic>{},
        'employee': <String, dynamic>{},
        'task': <String, dynamic>{},
      });

      expect(model.status, 'PENDING');
      expect(model.isV2Plan, isTrue);
      expect(model.planDailyId, 'Plan-Mixed');
    },
  );

  testWidgets(
    'detail monitoring opens input for the selected paused task without another page',
    (tester) async {
      tester.view.physicalSize = const Size(320, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await sl.reset();
      final plans = _Plans();
      sl.registerSingleton<SessionManager>(_Session());
      sl.registerSingleton<JobPlanRepository>(plans);
      sl.registerFactory<TaskViewBloc>(
        () => TaskViewBloc(repository: _Repository()),
      );
      addTearDown(sl.reset);
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: TaskViewPage())),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Unit QA'));
      await tester.pumpAndSettle();
      expect(find.text('Detail Monitoring'), findsOneWidget);
      expect(find.text('Buka Monitoring Job Plan'), findsNothing);
      expect(find.text('Input monitoring'), findsOneWidget);
      expect(plans.loaded, ['V2-1']);
      expect(find.text('08:00'), findsOneWidget);
      expect(find.text('08:30'), findsOneWidget);
      expect(find.text('30m'), findsOneWidget);
      expect(find.text('Akhir sesi terakhir'), findsOneWidget);
      await tester.ensureVisible(find.text('Input monitoring'));
      await tester.tap(find.text('Input monitoring'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(find.text('Aktual terakhir: 08:00 - 08:30'), findsOneWidget);
      expect(
        tester
            .widget<TextFormField>(
              find.widgetWithText(TextFormField, 'Total menit terverifikasi'),
            )
            .controller!
            .text,
        '30',
      );
      expect(
        tester
            .widget<TextFormField>(
              find.widgetWithText(TextFormField, 'Progres (%)'),
            )
            .controller!
            .text,
        '80',
      );

      await tester.enterText(
        find.widgetWithText(TextFormField, 'Catatan'),
        'Pekerjaan sedang jeda',
      );
      await tester.tap(find.text('Kirim'));
      await tester.pumpAndSettle();
      expect(plans.commands, hasLength(1));
      expect(plans.commands.single, containsPair('planId', 'V2-1'));
      expect(plans.commands.single, containsPair('expectedVersion', 7));
      expect(plans.commands.single, containsPair('progress', 80));
      expect(plans.commands.single, containsPair('minutes', 30));
      expect(
        plans.commands.single,
        containsPair('note', 'Pekerjaan sedang jeda'),
      );
      expect(find.text('Detail Monitoring'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'unstarted task does not open an input form from stale task data',
    (tester) async {
      await sl.reset();
      final plans = _Plans()..executionState = 'NOT_STARTED';
      sl.registerSingleton<SessionManager>(_Session());
      sl.registerSingleton<JobPlanRepository>(plans);
      sl.registerFactory<TaskViewBloc>(
        () => TaskViewBloc(repository: _Repository()),
      );
      addTearDown(sl.reset);
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: TaskViewPage())),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Unit QA'));
      await tester.pumpAndSettle();
      expect(find.text('Input monitoring'), findsNothing);
      expect(
        find.text('Monitoring tersedia setelah pekerjaan dimulai.'),
        findsOneWidget,
      );
      expect(plans.commands, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('reopening task detail retries the original monitoring command', (
    tester,
  ) async {
    await sl.reset();
    final plans = _Plans()..fail = true;
    sl.registerSingleton<SessionManager>(_Session());
    sl.registerSingleton<JobPlanRepository>(plans);
    sl.registerFactory<TaskViewBloc>(
      () => TaskViewBloc(repository: _Repository()),
    );
    addTearDown(sl.reset);
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: TaskViewPage())),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Unit QA'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Input monitoring'));
    await tester.tap(find.text('Input monitoring'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Progres (%)'),
      '80',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Catatan'),
      'Periksa panel',
    );
    await tester.tap(find.text('Kirim'));
    await tester.pumpAndSettle();
    expect(plans.commands, hasLength(1));
    expect(find.byType(AlertDialog), findsOneWidget);
    await tester.tap(find.text('Batal'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byIcon(Icons.close_rounded));
    await tester.tap(find.byIcon(Icons.close_rounded));
    await tester.pumpAndSettle();
    plans.fail = false;
    plans.version = 9;
    await tester.tap(find.text('Unit QA'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Coba lagi verifikasi'));
    await tester.tap(find.text('Coba lagi verifikasi'));
    await tester.pumpAndSettle();
    expect(plans.commands, hasLength(2));
    expect(plans.commands.last, plans.commands.first);
    expect(tester.takeException(), isNull);
  });
  testWidgets('saving completes before detail can be closed', (tester) async {
    await sl.reset();
    final plans = _Plans()..pending = Completer<JobPlan>();
    sl.registerSingleton<SessionManager>(_Session());
    sl.registerSingleton<JobPlanRepository>(plans);
    sl.registerFactory<TaskViewBloc>(
      () => TaskViewBloc(repository: _Repository()),
    );
    addTearDown(sl.reset);
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: TaskViewPage())),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Unit QA'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Input monitoring'));
    await tester.tap(find.text('Input monitoring'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Kirim'));
    await tester.pumpAndSettle();
    expect(plans.commands, hasLength(1));
    expect(find.byType(AlertDialog), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(find.byType(AlertDialog), findsOneWidget);
    plans.pending!.complete(plans.plan);
    await tester.pumpAndSettle();
    expect(find.text('Monitoring tersimpan.'), findsOneWidget);
    await tester.ensureVisible(find.byIcon(Icons.close_rounded));
    await tester.tap(find.byIcon(Icons.close_rounded));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Detail Monitoring'), findsNothing);
  });
}
