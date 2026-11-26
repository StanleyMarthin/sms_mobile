/*
Tujuan: Menguji tombol aksi terpisah dan dokumentasi sesuai jenis pekerjaan.
Caller: Flutter test runner.
Dependensi: TaskCard, TaskStartSheet, TaskExecutionSheet, TaskModel.
Main Functions: main.
Side Effects: Tidak ada jaringan, kamera, atau penyimpanan nyata.
*/
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sm_system/core/di/injection.dart';
import 'package:sm_system/core/session/session_manager.dart';
import 'package:sm_system/core/constants/app_colors.dart';
import 'package:sm_system/features/task_execution/data/models/task_model.dart';
import 'package:sm_system/features/task_execution/domain/entities/task_draft.dart';
import 'package:sm_system/features/task_execution/domain/entities/task_entity.dart';
import 'package:sm_system/features/task_execution/domain/entities/task_execution_log.dart';
import 'package:sm_system/features/task_execution/presentation/widgets/task_card.dart';
import 'package:sm_system/features/task_execution/presentation/widgets/task_execution_sheet.dart';
import 'package:sm_system/features/task_execution/presentation/widgets/task_start_sheet.dart';

TaskEntity task({String state = 'RUNNING', bool technical = true}) {
  final now = DateTime.now();
  return TaskModel.fromTaskApiJson({
    'planId': 'documentation-plan',
    'coreId': 'core-1',
    'approvalState': 'APPROVED',
    'executionState': state,
    'ledgerState': 'UNMATERIALIZED',
    'version': 3,
    'projectionReady': true,
    'status': state == 'HOLD' ? 'PENDING' : 'PROSES',
    'isTechnical': technical,
    'submittedProgressPercent': 80,
    'taskDate': now.toIso8601String().substring(0, 10),
    if (state != 'NOT_STARTED')
      'startedAt': now.subtract(const Duration(hours: 1)).toIso8601String(),
    if (state == 'RUNNING')
      'activeSegmentStartedAt': now
          .subtract(const Duration(minutes: 20))
          .toIso8601String(),
    'targetHoursRevised': 8,
    'remainingHours': 4,
    'dailyTargetHours': 4,
    'jobName': 'Pekerjaan harian',
    'unitName': 'Unit uji',
    'panelName': 'Panel',
  }).toEntity();
}

Future<void> reveal(WidgetTester tester, Finder finder) async {
  await tester.scrollUntilVisible(
    finder,
    180,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.pumpAndSettle();
}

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
  setUp(() => WidgetController.hitTestWarningShouldBeFatal = true);
  tearDown(() {
    AppColors.isLight = false;
    WidgetController.hitTestWarningShouldBeFatal = false;
  });

  Future<void> openStart(
    WidgetTester tester,
    TaskEntity entry,
    void Function(TaskDraft) onStart,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => TaskStartSheet.show(
                context: context,
                task: entry,
                onStart: onStart,
              ),
              child: const Text('Buka'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Buka'));
    await tester.pumpAndSettle();
  }

  Future<void> openFinish(
    WidgetTester tester,
    TaskEntity entry,
    void Function(TaskExecutionLog) onSubmit,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => TaskExecutionSheet.show(
                context: context,
                task: entry,
                onSubmit: onSubmit,
              ),
              child: const Text('Buka'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Buka'));
    await tester.pumpAndSettle();
  }

  testWidgets('running card exposes Jeda and Selesaikan directly', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(child: TaskCard(task: task())),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Jeda'), findsOneWidget);
    expect(find.text('Selesaikan'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  for (final light in [false, true]) {
    for (final width in [320.0, 390.0]) {
      testWidgets(
        'direct actions work at $width with enlarged text, light=$light',
        (tester) async {
          AppColors.isLight = light;
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = Size(width, 900);
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          var paused = 0;
          var finished = 0;
          await tester.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: SingleChildScrollView(
                  child: MediaQuery(
                    data: const MediaQueryData(
                      textScaler: TextScaler.linear(2),
                    ),
                    child: TaskCard(
                      task: task(),
                      onHoldPressed: () => paused++,
                      onFinishPressed: () => finished++,
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          await tester.ensureVisible(find.text('Jeda'));
          await tester.tap(find.text('Jeda'));
          await tester.ensureVisible(find.text('Selesaikan'));
          await tester.tap(find.text('Selesaikan'));
          expect(paused, 1);
          expect(finished, 1);
          expect(
            tester
                .widget<LinearProgressIndicator>(
                  find.byType(LinearProgressIndicator),
                )
                .value,
            0.8,
          );
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox());
        },
      );
    }
  }

  testWidgets('finish sheet contains no nested pause action', (tester) async {
    await openFinish(tester, task(), (_) {});
    await reveal(tester, find.byKey(const Key('execution-finish')));
    expect(find.byKey(const Key('execution-hold')), findsNothing);
    expect(find.byKey(const Key('execution-finish')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('technical first start still requires documentation', (
    tester,
  ) async {
    TaskDraft? submitted;
    await openStart(
      tester,
      task(state: 'NOT_STARTED'),
      (value) => submitted = value,
    );
    final action = find.widgetWithText(FilledButton, 'Mulai Pekerjaan');
    await reveal(tester, action);
    await tester.tap(action);
    await tester.pumpAndSettle();
    expect(submitted, isNull);
    expect(
      find.text('Foto wajib diambil sebelum mulai pekerjaan.'),
      findsOneWidget,
    );
  });

  testWidgets('nontechnical first start needs no documentation', (
    tester,
  ) async {
    TaskDraft? submitted;
    await openStart(
      tester,
      task(state: 'NOT_STARTED', technical: false),
      (value) => submitted = value,
    );
    final action = find.widgetWithText(FilledButton, 'Mulai Pekerjaan');
    await reveal(tester, action);
    await tester.tap(action);
    await tester.pumpAndSettle();
    expect(submitted, isNotNull);
    expect(submitted!.photoBeforePath, isNull);
  });

  testWidgets('resuming a previously started task needs no new documentation', (
    tester,
  ) async {
    TaskDraft? submitted;
    await openStart(tester, task(state: 'HOLD'), (value) => submitted = value);
    final action = find.widgetWithText(FilledButton, 'Lanjut Pekerjaan');
    await reveal(tester, action);
    await tester.tap(action);
    await tester.pumpAndSettle();
    expect(submitted, isNotNull);
    expect(find.text('Foto Before'), findsNothing);
  });

  testWidgets('nontechnical finish does not require a photo', (tester) async {
    TaskExecutionLog? submitted;
    await openFinish(
      tester,
      task(technical: false),
      (value) => submitted = value,
    );
    await reveal(tester, find.byKey(const Key('execution-finish')));
    await tester.tap(find.byKey(const Key('execution-finish')));
    await tester.pumpAndSettle();
    expect(find.text('Selesaikan sesi kerja?'), findsOneWidget);
    await tester.tap(find.byKey(const Key('execution-confirm')));
    await tester.pumpAndSettle();
    expect(submitted!.v2Action, 'finish');
    expect(submitted!.photoProcess, isNull);
    expect(submitted!.photoAfter, isNull);
  });
}
