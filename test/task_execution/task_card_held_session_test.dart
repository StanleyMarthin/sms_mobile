/*
Tujuan: Memastikan sesi V2 yang dijeda dapat dilanjutkan atau ditutup tanpa mulai ulang.
Caller: Flutter test runner.
Dependensi: TaskCard, TaskModel, AppColors.
Main Functions: main.
Side Effects: Tidak ada HTTP atau penyimpanan nyata.
*/
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sm_system/core/di/injection.dart';
import 'package:sm_system/core/session/session_manager.dart';
import 'package:sm_system/core/constants/app_colors.dart';
import 'package:sm_system/features/task_execution/data/models/task_model.dart';
import 'package:sm_system/features/task_execution/presentation/widgets/task_card.dart';

class _WorkerSession extends SessionManager {
  @override
  bool get mobileEnabled => true;
  @override
  bool hasPerm(String permission) => {
    Perms.taskExecute,
    Perms.taskSubmit,
    Perms.taskBreak,
    Perms.taskPending,
  }.contains(permission);
}

void main() {
  setUp(() async {
    await sl.reset();
    sl.registerSingleton<SessionManager>(_WorkerSession());
  });
  tearDown(sl.reset);
  testWidgets('historical task with a draft has no execution controls', (
    tester,
  ) async {
    final task = TaskModel.fromTaskApiJson({
      'planId': 'historical-plan',
      'status': 'ONPROGRESS',
      'remainingHours': 4,
      'startedAt': '2026-10-30T08:00:00+07:00',
      'submittedProgressPercent': 40,
    }).toEntity();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: TaskCard(task: task, hasDraft: true),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Riwayat pekerjaan'), findsOneWidget);
    expect(find.text('Selesaikan'), findsNothing);
    expect(find.text('Mulai Kerjakan'), findsNothing);
    expect(find.text('Lanjut'), findsNothing);
    expect(find.text('Jeda'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('cancelled attempt is not shown as successful work', (
    tester,
  ) async {
    final task = TaskModel.fromTaskApiJson({
      'planId': 'CANCELLED',
      'executionState': 'FINISHED_PENDING_VALIDATION',
      'approvalState': 'APPROVED',
      'executionStatus': 'cancel',
      'status': 'READY_QC',
      'submittedProgressPercent': 100,
      'remainingHours': 0,
    }).toEntity();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: TaskCard(task: task)),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Dibatalkan'), findsWidgets);
    expect(find.byIcon(Icons.check_circle), findsNothing);
    expect(find.text('Lanjut'), findsNothing);
    expect(find.text('Mulai'), findsNothing);
  });

  testWidgets('card distinguishes actual deadline from unchanged plan window', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 1100);
    addTearDown(() {
      tester.view.resetDevicePixelRatio();
      tester.view.resetPhysicalSize();
    });
    final task = TaskModel.fromTaskApiJson({
      'planId': 'ACTUAL-OT',
      'taskDate': '2026-11-06',
      'approvalState': 'APPROVED',
      'executionState': 'RUNNING',
      'ledgerState': 'UNMATERIALIZED',
      'projectionReady': true,
      'isOvertime': true,
      'executionBudgetMinutes': 540,
      'executionDeadline': '2026-11-07T02:00:00+07:00',
      'planDaily': {
        'startTime': '17:00',
        'targetFinishTime': '22:00',
        'dailyTargetHours': 5,
      },
      'startedAt': '2026-11-06T17:00:00+07:00',
      'activeSegmentStartedAt': '2026-11-06T17:00:00+07:00',
      'targetHoursRevised': 20,
      'remainingHours': 20,
    }).toEntity();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(child: TaskCard(task: task)),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Batas sesi'), findsOneWidget);
    expect(find.text('2026-11-07 02:00'), findsOneWidget);
    expect(find.text('Plan 17:00-22:00'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('replacement pending cannot resume or start again', (
    tester,
  ) async {
    final task = TaskModel.fromTaskApiJson({
      'planId': 'OLD',
      'status': 'PENDING',
      'approvalState': 'APPROVED',
      'executionState': 'HOLD',
      'projectionReady': true,
      'replacedByPlanId': 'NEW',
      'executionNote': 'Sparepart belum tersedia',
      'startedAt': '2026-11-16T08:00:00+07:00',
    }).toEntity();
    expect(task.canResume, isFalse);
    expect(task.canStart, isFalse);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: TaskCard(task: task)),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Pending · Diganti'), findsWidgets);
    expect(find.text('Lanjut'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  for (final width in [320.0, 390.0]) {
    for (final projectionReady in [true, false]) {
      testWidgets(
        'held task has distinct resume and close at $width syncing=${!projectionReady}',
        (tester) async {
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = Size(width, 1100);
          addTearDown(() {
            tester.view.resetDevicePixelRatio();
            tester.view.resetPhysicalSize();
            AppColors.isLight = false;
          });
          final task = TaskModel.fromTaskApiJson({
            'planDailyId': 'PLAN-HELD',
            'coreId': 'CORE-1',
            'status': 'PENDING',
            'approvalState': 'APPROVED',
            'executionState': 'HOLD',
            'ledgerState': 'UNMATERIALIZED',
            'projectionReady': projectionReady,
            'version': 7,
            'submittedProgressPercent': 80.5,
            'taskDate': '2026-10-30',
            'startedAt': '2026-10-30T08:00:00+07:00',
            'completedAt': '2026-10-30T09:00:00+07:00',
            'hasMonitoringRecord': true,
            'dailyTargetHours': 2,
            'targetHoursRevised': 8,
            'remainingHours': 6,
            'unit': {'unitId': 'CAR-1', 'unitName': 'FERRARI'},
            'division': {'divisionName': 'BODY'},
            'task': {
              'namaPanel': 'PANEL',
              'jobName': 'Fitting',
              'jobDescription': 'Pasang panel',
            },
          }).toEntity();
          var resumed = 0;
          var closed = 0;
          await tester.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: SingleChildScrollView(
                  child: TaskCard(
                    task: task,
                    hasDraft: true,
                    onStartPressed: () => resumed++,
                    onFinishPressed: () => closed++,
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(find.text('Lanjut'), findsOneWidget);
          expect(find.text('Selesaikan'), findsOneWidget);
          await tester.ensureVisible(find.text('Selesaikan'));
          await tester.tap(find.text('Selesaikan'));
          await tester.pump();
          expect(closed, 1);
          expect(resumed, 0);
          await tester.ensureVisible(find.text('Lanjut'));
          await tester.tap(find.text('Lanjut'));
          await tester.pump();
          expect(resumed, 1);
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox());
        },
      );
    }
  }
}
