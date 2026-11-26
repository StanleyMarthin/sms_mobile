/*
Tujuan: Memverifikasi aksi sesi V2, baseline progres manual, dan riwayat aktual operator.
Caller: Flutter test runner.
Dependensi: TaskExecutionSheet, TaskModel, TaskDraft, fake foto lokal.
Main Functions: main.
Side Effects: Membuat dan menghapus satu foto uji di direktori temporary; tanpa HTTP atau perangkat.
*/
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sm_system/core/di/injection.dart';
import 'package:sm_system/core/session/session_manager.dart';
import 'package:sm_system/core/constants/app_colors.dart';
import 'package:sm_system/core/widgets/clock_time_input.dart';
import 'package:sm_system/features/task_execution/data/models/task_model.dart';
import 'package:sm_system/features/task_execution/domain/entities/task_draft.dart';
import 'package:sm_system/features/task_execution/domain/entities/task_entity.dart';
import 'package:sm_system/features/task_execution/domain/entities/task_execution_log.dart';
import 'package:sm_system/features/task_execution/presentation/widgets/task_execution_sheet.dart';

TaskEntity _task({double progress = 80, String state = 'RUNNING'}) =>
    TaskModel.fromTaskApiJson({
      'planId': 'widget-plan',
      'approvalState': 'APPROVED',
      'executionState': state,
      'ledgerState': 'UNMATERIALIZED',
      'version': 3,
      'projectionReady': true,
      'status': 'PROSES',
      'submittedProgressPercent': progress,
      'executionNote': 'Catatan tersimpan.',
      if (state == 'HOLD')
        'photos': {
          'process': ['https://photos.example/process.jpg'],
        },
      'startedAt': '2026-10-30T08:00:00+07:00',
      'activeSegmentStartedAt': '2026-10-30T09:00:00+07:00',
      'targetHoursRevised': 10,
      'remainingHours': 8,
      'taskDate': '2026-10-30',
      'jobName': 'Fitting panel',
      'instruction': 'Pertahankan panel asli.',
      'executionSegments': [
        {
          'segmentId': 'segment-first',
          'startedAt': '2026-10-30T08:00:00+07:00',
          'finishedAt': '2026-10-30T08:45:00+07:00',
          'workedMinutes': 45,
          'closeReason': 'HOLD',
        },
      ],
    }).toEntity();

Future<void> _reveal(WidgetTester tester, Finder finder) async {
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
  late Directory temp;
  late String photoPath;
  setUpAll(() {
    WidgetController.hitTestWarningShouldBeFatal = true;
    temp = Directory.systemTemp.createTempSync('sms-execution-widget-');
    final photo = File('${temp.path}/process.png');
    photo.writeAsBytesSync(
      base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
      ),
    );
    photoPath = photo.path;
  });
  tearDownAll(() {
    WidgetController.hitTestWarningShouldBeFatal = false;
    temp.deleteSync(recursive: true);
  });

  Future<void> open(
    WidgetTester tester, {
    required void Function(TaskExecutionLog) onSubmit,
    TaskDraft? draft,
    double progress = 80,
    bool light = false,
    double width = 360,
    String state = 'RUNNING',
    String action = 'finish',
    TaskEntity? task,
    List<TaskEntity> otherTasks = const [],
  }) async {
    AppColors.isLight = light;
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = Size(width, 800);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      AppColors.isLight = false;
    });
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(
          brightness: light ? Brightness.light : Brightness.dark,
        ),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => TaskExecutionSheet.show(
                context: context,
                task: task ?? _task(progress: progress, state: state),
                otherTasks: otherTasks,
                action: action,
                draft: draft,
                onSubmit: onSubmit,
              ),
              child: const Text('Buka sesi'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Buka sesi'));
    await tester.pumpAndSettle();
  }

  testWidgets('canonical Pending requires reason and closes through finish', (
    tester,
  ) async {
    TaskExecutionLog? submitted;
    await open(tester, progress: 0, onSubmit: (log) => submitted = log);
    final finishInput = find.byWidgetPredicate(
      (widget) => widget is ClockTimeInput && widget.labelText == 'Jam Selesai',
    );
    await _reveal(tester, finishInput);
    final finishFields = find.descendant(
      of: finishInput,
      matching: find.byType(TextField),
    );
    await tester.enterText(finishFields.first, '09');
    await tester.enterText(finishFields.last, '02');
    tester.testTextInput.hide();
    await _reveal(tester, find.text('Pending').last);
    await tester.tap(find.text('Pending').last);
    final notes = find.byWidgetPredicate(
      (widget) =>
          widget is TextField &&
          widget.decoration?.hintText == 'Tulis catatan harian (opsional)...',
    );
    await _reveal(tester, notes);
    await tester.enterText(notes, '');
    await _reveal(tester, find.byKey(const Key('execution-finish')));
    await tester.tap(find.byKey(const Key('execution-finish')));
    await tester.pumpAndSettle();
    expect(find.text('Isi alasan Pending/Cancel.'), findsOneWidget);
    expect(submitted, isNull);
    await _reveal(tester, notes);
    await tester.enterText(notes, 'Material belum tersedia');
    await _reveal(tester, find.byKey(const Key('execution-finish')));
    await tester.tap(find.byKey(const Key('execution-finish')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('execution-confirm')));
    await tester.pumpAndSettle();
    expect(submitted?.status, 'pending');
    expect(submitted?.v2Action, 'finish');
    expect(submitted?.dailyNotes, 'Material belum tersedia');
  });

  for (final hasNewDayPlan in [false, true]) {
    testWidgets(
      'overnight overtime finish with unstarted plan=$hasNewDayPlan',
      (tester) async {
        TaskExecutionLog? submitted;
        final now = DateTime.now();
        final start = DateTime(now.year, now.month, now.day - 1, 17);
        final task = TaskModel.fromTaskApiJson({
          'planId': 'overnight',
          'approvalState': 'APPROVED',
          'executionState': 'RUNNING',
          'ledgerState': 'UNMATERIALIZED',
          'projectionReady': true,
          'isTechnical': false,
          'isOvertime': true,
          'taskDate': start.toIso8601String().split('T').first,
          'startedAt': start.toIso8601String(),
          'activeSegmentStartedAt': start.toIso8601String(),
          'submittedProgressPercent': 50,
          'targetHoursRevised': 24,
          'dailyTargetHours': 9,
          'remainingHours': 24,
        }).toEntity();
        await open(
          tester,
          task: task,
          onSubmit: (value) => submitted = value,
          otherTasks: hasNewDayPlan
              ? [
                  TaskModel.fromTaskApiJson({
                    'planId': 'NEW-DAY-UNSTARTED',
                    'taskDate': now.toIso8601String().split('T').first,
                    'approvalState': 'APPROVED',
                    'executionState': 'NOT_STARTED',
                    'ledgerState': 'UNMATERIALIZED',
                    'projectionReady': true,
                    'planDaily': {
                      'startTime': '00:00',
                      'targetFinishTime': '08:00',
                      'dailyTargetHours': 8,
                    },
                    'targetHoursRevised': 8,
                    'remainingHours': 8,
                  }).toEntity(),
                ]
              : [],
        );
        final finishInput = find.byWidgetPredicate(
          (w) => w is ClockTimeInput && w.labelText == 'Jam Selesai',
        );
        await _reveal(tester, finishInput);
        final fields = find.descendant(
          of: finishInput,
          matching: find.byType(TextField),
        );
        await tester.enterText(fields.first, '02');
        await tester.enterText(fields.last, '00');
        tester.testTextInput.hide();
        await _reveal(tester, find.byKey(const Key('execution-finish')));
        await tester.tap(find.byKey(const Key('execution-finish')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('execution-confirm')), findsOneWidget);
        await tester.tap(find.byKey(const Key('execution-confirm')));
        await tester.pumpAndSettle();
        expect(
          DateTime.parse(submitted!.finishTime).toUtc(),
          DateTime(now.year, now.month, now.day, 2).toUtc(),
        );
      },
    );
  }

  testWidgets(
    'held task closes at last progress with no additional work or photos',
    (tester) async {
      TaskExecutionLog? submitted;
      await open(
        tester,
        onSubmit: (log) => submitted = log,
        state: 'HOLD',
        progress: 80,
      );
      expect(
        find.text(
          'Sesi sedang dijeda. Menutup sesi tidak menambah waktu kerja.',
        ),
        findsOneWidget,
      );
      expect(find.byKey(const Key('execution-hold')), findsNothing);
      await _reveal(tester, find.byKey(const Key('execution-finish')));
      await tester.tap(find.byKey(const Key('execution-finish')));
      await tester.pumpAndSettle();
      expect(find.text('Tambahan waktu kerja: 0 menit'), findsOneWidget);
      await tester.tap(find.byKey(const Key('execution-confirm')));
      await tester.pumpAndSettle();
      expect(submitted?.v2Action, 'finish');
      expect(submitted?.progressPercent, 80);
      expect(submitted?.breakDurationMinutes, 0);
      expect(
        DateTime.parse(
          submitted!.finishTime,
        ).difference(DateTime.now()).inMinutes.abs(),
        lessThan(1),
      );
    },
  );

  testWidgets(
    'server manual progress and note survive open, auto mode, and old draft',
    (tester) async {
      await open(
        tester,
        onSubmit: (_) {},
        progress: 80.5,
        draft: TaskDraft(
          plandailyId: 'widget-plan',
          startTime: '2026-10-30T08:00:00+07:00',
          progressPercent: 40,
          createdAt: '2026-10-30T08:00:00+07:00',
        ),
      );
      final finishInput = find.byWidgetPredicate(
        (w) => w is ClockTimeInput && w.labelText == 'Jam Selesai',
      );
      await _reveal(tester, finishInput);
      final finishFields = find.descendant(
        of: finishInput,
        matching: find.byType(TextField),
      );
      await tester.enterText(finishFields.first, '09');
      await tester.enterText(finishFields.last, '01');
      await _reveal(tester, find.byKey(const Key('execution-progress')));
      final input = tester.widget<TextField>(
        find.byKey(const Key('execution-progress')),
      );
      expect(input.controller!.text, '80.5');
      await tester.enterText(find.byKey(const Key('execution-progress')), '90');
      tester.testTextInput.hide();
      await tester.drag(find.byType(ListView), const Offset(0, 220));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Otomatis').hitTestable());
      await tester.pumpAndSettle();
      expect(double.parse(input.controller!.text), 80.5);
      await _reveal(tester, find.byKey(const Key('execution-notes')));
      expect(
        tester
            .widget<TextFormField>(find.byKey(const Key('execution-notes')))
            .controller!
            .text,
        'Catatan tersimpan.',
      );
      expect(tester.takeException(), isNull);
    },
  );

  for (final action in ['finish']) {
    testWidgets(
      '$action submits partial progress and note without completing job',
      (tester) async {
        TaskExecutionLog? submitted;
        await open(
          tester,
          onSubmit: (log) => submitted = log,
          action: action,
          draft: TaskDraft(
            plandailyId: 'widget-plan',
            startTime: '2026-10-30T09:00:00+07:00',
            photoProcessPath: photoPath,
            progressPercent: 80,
            createdAt: '2026-10-30T09:00:00+07:00',
          ),
        );
        final finishInput = find.byWidgetPredicate(
          (w) => w is ClockTimeInput && w.labelText == 'Jam Selesai',
        );
        await _reveal(tester, finishInput);
        final fields = find.descendant(
          of: finishInput,
          matching: find.byType(TextField),
        );
        await tester.enterText(fields.first, '23');
        await tester.enterText(fields.last, '59');
        await _reveal(tester, find.byKey(const Key('execution-progress')));
        await tester.enterText(
          find.byKey(const Key('execution-progress')),
          '80.5',
        );
        await _reveal(tester, find.byKey(const Key('execution-notes')));
        await tester.enterText(
          find.byKey(const Key('execution-notes')),
          'Sudah dirakit.',
        );
        tester.testTextInput.hide();
        await _reveal(tester, find.byKey(Key('execution-$action')));
        await tester.tap(find.byKey(Key('execution-$action')));
        await tester.pumpAndSettle();
        expect(
          find.text(
            action == 'hold' ? 'Jeda pekerjaan?' : 'Selesaikan sesi kerja?',
          ),
          findsOneWidget,
        );
        await tester.tap(find.byKey(const Key('execution-confirm')));
        await tester.pumpAndSettle();
        expect(submitted, isNotNull);
        expect(submitted!.v2Action, action);
        expect(submitted!.isV2, isTrue);
        expect(submitted!.progressPercent, 80.5);
        expect(submitted!.status, isNot('done'));
        expect(submitted!.dailyNotes, 'Sudah dirakit.');
        expect(submitted!.startTime, contains('T09:00:00'));
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final light in [false, true]) {
    testWidgets(
      'pause asks only a reason and preserves progress (${light ? 'light' : 'dark'})',
      (tester) async {
        TaskExecutionLog? submitted;
        await open(
          tester,
          light: light,
          width: 320,
          action: 'hold',
          onSubmit: (log) => submitted = log,
          draft: TaskDraft(
            plandailyId: 'widget-plan',
            startTime: '2026-10-30T09:00:00+07:00',
            progressPercent: 95,
            photoProcessPath: photoPath,
            notes: 'Catatan lama',
            createdAt: '2026-10-30T09:00:00+07:00',
          ),
        );
        expect(find.text('Jeda pekerjaan?'), findsOneWidget);
        expect(find.byType(ClockTimeInput), findsNothing);
        expect(find.byKey(const Key('execution-progress')), findsNothing);
        expect(find.byKey(const Key('execution-notes')), findsNothing);
        expect(find.byType(TextField), findsOneWidget);
        expect(find.text('Catatan lama'), findsNothing);
        await tester.tap(find.byKey(const Key('execution-confirm')));
        await tester.pumpAndSettle();
        expect(find.text('Isi alasan jeda.'), findsOneWidget);
        expect(submitted, isNull);
        await tester.enterText(
          find.byKey(const Key('pause-reason')),
          '  Menunggu sparepart  ',
        );
        final before = DateTime.now().subtract(const Duration(seconds: 1));
        await tester.tap(find.byKey(const Key('execution-confirm')));
        await tester.pumpAndSettle();
        expect(submitted?.v2Action, 'hold');
        expect(submitted?.progressPercent, 80);
        expect(submitted?.dailyNotes, 'Menunggu sparepart');
        expect(submitted?.photoProcess, isNull);
        expect(submitted?.breakDurationMinutes, 0);
        expect(DateTime.parse(submitted!.finishTime).isAfter(before), isTrue);
        expect(find.byType(AlertDialog), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('cancel pause sends no command', (tester) async {
    var submissions = 0;
    await open(tester, action: 'hold', onSubmit: (_) => submissions++);
    await tester.tap(find.text('Batal'));
    await tester.pumpAndSettle();
    expect(submissions, 0);
    expect(find.byType(TaskExecutionSheet), findsNothing);
  });

  testWidgets('pause at zero progress needs no photos or time form', (
    tester,
  ) async {
    TaskExecutionLog? submitted;
    await open(
      tester,
      action: 'hold',
      progress: 0,
      onSubmit: (log) => submitted = log,
    );
    await tester.enterText(
      find.byKey(const Key('pause-reason')),
      'Gangguan alat',
    );
    await tester.tap(find.byKey(const Key('execution-confirm')));
    await tester.pumpAndSettle();
    expect(submitted?.v2Action, 'hold');
    expect(submitted?.progressPercent, 0);
    expect(submitted?.photoAfter, isNull);
  });

  testWidgets('operator cannot reduce recorded 80 to 40', (tester) async {
    TaskExecutionLog? submitted;
    await open(tester, onSubmit: (log) => submitted = log);
    await _reveal(tester, find.byKey(const Key('execution-progress')));
    await tester.enterText(find.byKey(const Key('execution-progress')), '40');
    tester.testTextInput.hide();
    await _reveal(tester, find.byKey(const Key('execution-finish')));
    await tester.tap(find.byKey(const Key('execution-finish')));
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byType(SnackBar),
        matching: find.textContaining(
          'KD atau atasan melalui Monitoring dengan catatan',
        ),
      ),
      findsOneWidget,
    );
    expect(find.byType(AlertDialog), findsNothing);
    expect(submitted, isNull);
  });

  for (final action in ['finish']) {
    testWidgets('zero progress $action defers photo policy to backend', (
      tester,
    ) async {
      TaskExecutionLog? submitted;
      await open(
        tester,
        progress: 0,
        action: action,
        onSubmit: (log) => submitted = log,
      );
      final finishInput = find.byWidgetPredicate(
        (w) => w is ClockTimeInput && w.labelText == 'Jam Selesai',
      );
      await _reveal(tester, finishInput);
      final fields = find.descendant(
        of: finishInput,
        matching: find.byType(TextField),
      );
      await tester.enterText(fields.first, '23');
      await tester.enterText(fields.last, '59');
      tester.testTextInput.hide();
      await _reveal(tester, find.byKey(Key('execution-$action')));
      await tester.tap(find.byKey(Key('execution-$action')));
      await tester.pumpAndSettle();
      if (action == 'hold') {
        expect(find.text('Jeda pekerjaan?'), findsOneWidget);
        await tester.tap(find.byKey(const Key('execution-confirm')));
        await tester.pumpAndSettle();
        expect(submitted!.v2Action, 'hold');
        expect(submitted!.progressPercent, 0);
        expect(submitted!.photoProcess, isNull);
        expect(submitted!.photoAfter, isNull);
      } else {
        expect(find.byType(AlertDialog), findsOneWidget);
        await tester.tap(find.byKey(const Key('execution-confirm')));
        await tester.pumpAndSettle();
        expect(submitted?.v2Action, 'finish');
        expect(submitted?.photoProcess, isNull);
      }
    });
  }

  for (final light in [false, true]) {
    testWidgets(
      'actual start and segments fit narrow ${light ? 'light' : 'dark'} sheet',
      (tester) async {
        await open(tester, onSubmit: (_) {}, light: light, width: 320);
        await _reveal(tester, find.text('Mulai aktual'));
        expect(find.text('2026-10-30 08:00'), findsOneWidget);
        await _reveal(tester, find.textContaining('Sesi 1:'));
        expect(find.textContaining('45 menit'), findsOneWidget);
        expect(find.byKey(const Key('execution-hold')), findsNothing);
        await _reveal(tester, find.byKey(const Key('execution-finish')));
        expect(
          tester.getSize(find.byKey(const Key('execution-finish'))).height,
          greaterThanOrEqualTo(44),
        );
      },
    );
  }
}
