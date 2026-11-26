/*
Tujuan: Mengunci koreksi jam aktual pekerjaan tertutup, durasi produktif, dan retry monitoring.
Caller: Flutter test runner.
Dependensi: JobPlanVerificationView, JobPlanRepository, JobPlanVerificationStore, fake HTTP adapter.
Main Functions: main.
Side Effects: SharedPreferences mock dan HTTP in-memory; tidak menyentuh server atau data nyata.
*/
import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sm_system/core/di/injection.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sm_system/core/constants/app_colors.dart';
import 'package:sm_system/core/theme/app_theme.dart';
import 'package:sm_system/core/network/api_client.dart';
import 'package:sm_system/core/session/session_manager.dart';
import 'package:sm_system/core/utils/time_parser.dart';
import 'package:sm_system/features/job_plan/data/datasources/job_plan_verification_store.dart';
import 'package:sm_system/features/job_plan/data/datasources/remote_job_plan_datasource.dart';
import 'package:sm_system/features/job_plan/data/models/job_plan_api_model.dart';
import 'package:sm_system/features/job_plan/domain/entities/job_plan.dart';
import 'package:sm_system/features/job_plan/domain/repositories/job_plan_repository.dart';
import 'package:sm_system/features/job_plan/presentation/widgets/job_plan_verification_view.dart';

String _stamp(int hour, int minute) =>
    TimeParser.formatIsoWithOffset(DateTime(2026, 10, 31, hour, minute, 7));

class _CheckpointSession extends SessionManager {
  @override
  bool get mobileEnabled => true;
  @override
  bool hasPerm(String code) => code == Perms.taskCheckpoint;
}

class _Repository implements JobPlanRepository {
  String state = 'FINISHED_PENDING_VALIDATION';
  int version = 7;
  bool fail = false;
  final attempts = <Map<String, Object?>>[];

  JobPlan get plan => JobPlanApiModel.fromJson({
    'plan_id': 'plan-clock',
    'core_id': 'core-clock',
    'approval_state': 'APPROVED',
    'available_actions': ['monitor', 'validate'],
    'execution_state': state,
    'version': version,
    'task_date': '2026-10-31',
    'actual_start': _stamp(8, 0),
    'actual_finish': _stamp(9, 30),
    'accumulated_work_minutes': 60,
    'persisted_work_minutes': 60,
    'progress_percent': 20,
    'execution_segments': [
      {
        'segment_id': 'first',
        'started_at': _stamp(8, 0),
        'finished_at': _stamp(8, 30),
        'worked_minutes': 30,
        'break_minutes': 0,
        'close_reason': 'HOLD',
      },
      {
        'segment_id': 'last',
        'started_at': _stamp(9, 0),
        'finished_at': _stamp(9, 30),
        'worked_minutes': 30,
        'break_minutes': 0,
        'close_reason': 'FINISH',
      },
    ],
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
    attempts.add({
      'planId': planId,
      'commandId': metadata.commandId,
      'expectedVersion': metadata.expectedVersion,
      'verifiedTotalMinutes': verifiedTotalMinutes,
      'progressSeen': progressSeen,
      'note': note,
      'actualStart': actualStart,
      'actualFinish': actualFinish,
    });
    if (fail) throw StateError('Response lost');
    return plan;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

const _store = JobPlanVerificationStore('KD-clock');

Future<void> _open(
  WidgetTester tester,
  _Repository repository, {
  bool finalValidation = false,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: JobPlanVerificationView(
          planId: 'plan-clock',
          repository: repository,
          verificationStore: _store,
          finalValidation: finalValidation,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(
    find.text(finalValidation ? 'Setujui validasi' : 'Input monitoring'),
  );
  await tester.pumpAndSettle();
}

Future<void> _changeTime(
  WidgetTester tester,
  String label,
  int hour,
  int minute,
) async {
  await tester.ensureVisible(find.text(label));
  await tester.tap(find.text(label));
  await tester.pumpAndSettle();
  expect(find.byType(DatePickerDialog), findsOneWidget);
  expect(
    tester.widget<DatePickerDialog>(find.byType(DatePickerDialog)).initialDate,
    DateTime(2026, 10, 31),
  );
  await tester.tap(
    find.descendant(
      of: find.byType(DatePickerDialog),
      matching: find.text('OK'),
    ),
  );
  await tester.pumpAndSettle();
  expect(find.byType(TimePickerDialog), findsOneWidget);
  expect(
    tester.widget<TimePickerDialog>(find.byType(TimePickerDialog)).initialTime,
    label == 'Mulai aktual'
        ? const TimeOfDay(hour: 8, minute: 0)
        : const TimeOfDay(hour: 9, minute: 30),
  );
  final fields = find.descendant(
    of: find.byType(TimePickerDialog),
    matching: find.byType(TextField),
  );
  expect(fields, findsNWidgets(2));
  await tester.enterText(fields.at(0), hour.toString().padLeft(2, '0'));
  await tester.enterText(fields.at(1), minute.toString().padLeft(2, '0'));
  await tester.tap(
    find.descendant(
      of: find.byType(TimePickerDialog),
      matching: find.text('OK'),
    ),
  );
  await tester.pumpAndSettle();
}

class _MemoryStorage {
  final values = <String, String>{};
  Future<String?> read({required String key}) async => values[key];
  Future<void> write({required String key, required String value}) async {
    values[key] = value;
  }

  Future<void> delete({required String key}) async {
    values.remove(key);
  }
}

class _Adapter implements HttpClientAdapter {
  RequestOptions? request;
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    request = options;
    return ResponseBody.fromString(
      jsonEncode({'planId': 'plan-clock'}),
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
  setUp(() => SharedPreferences.setMockInitialValues({}));

  for (final light in [false, true]) {
    testWidgets('actual correction fits 320px and large text in light=$light', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(320, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      AppColors.isLight = light;
      addTearDown(() => AppColors.isLight = false);
      final repo = _Repository();
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: const TextScaler.linear(1.5)),
            child: child!,
          ),
          home: Scaffold(
            body: JobPlanVerificationView(
              planId: 'plan-clock',
              repository: repo,
              verificationStore: _store,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Input monitoring'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.tap(find.byTooltip('Koreksi jam aktual'));
      await tester.pumpAndSettle();
      for (final label in ['Mulai aktual', 'Selesai aktual']) {
        await tester.ensureVisible(find.text(label));
        await tester.pumpAndSettle();
        expect(find.text(label).hitTestable(), findsOneWidget);
        expect(tester.takeException(), isNull);
      }
      await tester.ensureVisible(find.text('Kirim'));
      await tester.pumpAndSettle();
      expect(find.text('Kirim').hitTestable(), findsOneWidget);
      await tester.tap(find.text('Kirim'));
      await tester.pumpAndSettle();
      expect(repo.attempts, hasLength(1));
      expect(repo.attempts.single['actualStart'], isNull);
      expect(repo.attempts.single['actualFinish'], isNull);
      expect(tester.takeException(), isNull);
    });
  }

  for (final state in ['FINISHED_PENDING_VALIDATION', 'VALIDATED']) {
    testWidgets('closed $state offers actual clock correction', (tester) async {
      await _open(tester, _Repository()..state = state);
      expect(find.byTooltip('Koreksi jam aktual'), findsOneWidget);
      await tester.tap(find.byTooltip('Koreksi jam aktual'));
      await tester.pumpAndSettle();
      expect(find.text('Mulai aktual'), findsOneWidget);
      expect(find.text('Selesai aktual'), findsOneWidget);
      expect(
        tester
            .widget<TextFormField>(
              find.widgetWithText(TextFormField, 'Total menit terverifikasi'),
            )
            .controller!
            .text,
        '60',
      );
      expect(tester.takeException(), isNull);
    });
  }

  for (final state in ['RUNNING', 'HOLD']) {
    testWidgets('$state cannot correct worker clocks', (tester) async {
      await _open(tester, _Repository()..state = state);
      expect(find.byTooltip('Koreksi jam aktual'), findsNothing);
    });
  }

  testWidgets('final validation does not expose clock correction', (
    tester,
  ) async {
    await _open(tester, _Repository(), finalValidation: true);
    expect(find.byTooltip('Koreksi jam aktual'), findsNothing);
  });

  testWidgets('correction preserves pause gap and requires a reason', (
    tester,
  ) async {
    final repo = _Repository();
    await _open(tester, repo);
    await tester.tap(find.byTooltip('Koreksi jam aktual'));
    await tester.pumpAndSettle();
    await _changeTime(tester, 'Selesai aktual', 9, 45);
    final total = tester.widget<TextFormField>(
      find.widgetWithText(TextFormField, 'Total menit terverifikasi'),
    );
    expect(total.controller!.text, '75');
    expect(
      tester
          .widget<TextField>(
            find.descendant(
              of: find.widgetWithText(
                TextFormField,
                'Total menit terverifikasi',
              ),
              matching: find.byType(TextField),
            ),
          )
          .readOnly,
      isTrue,
    );
    await tester.tap(find.text('Kirim'));
    await tester.pumpAndSettle();
    expect(repo.attempts, isEmpty);
    expect(find.byType(AlertDialog), findsOneWidget);
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Catatan'),
      'Jam selesai lupa ditutup',
    );
    await tester.tap(find.text('Kirim'));
    await tester.pumpAndSettle();
    expect(repo.attempts, hasLength(1));
    final sent = repo.attempts.single;
    expect(sent['verifiedTotalMinutes'], 75);
    expect(sent['progressSeen'], 20);
    expect(sent['note'], 'Jam selesai lupa ditutup');
    expect(
      DateTime.parse(sent['actualStart']! as String).toLocal(),
      DateTime.parse(_stamp(8, 0)).toLocal(),
    );
    expect(
      DateTime.parse(sent['actualFinish']! as String).toLocal(),
      DateTime.parse(_stamp(9, 45)).toLocal(),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('invalid finish cannot submit a correction', (tester) async {
    final repo = _Repository();
    await _open(tester, repo);
    await tester.tap(find.byTooltip('Koreksi jam aktual'));
    await tester.pumpAndSettle();
    await _changeTime(tester, 'Selesai aktual', 7, 45);
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Catatan'),
      'Koreksi salah',
    );
    await tester.tap(find.text('Kirim'));
    await tester.pumpAndSettle();
    expect(repo.attempts, isEmpty);
    expect(find.byType(AlertDialog), findsOneWidget);
  });

  testWidgets(
    'uncertain response retries the same clock correction after reopen',
    (tester) async {
      final repo = _Repository()..fail = true;
      await _open(tester, repo);
      await tester.tap(find.byTooltip('Koreksi jam aktual'));
      await tester.pumpAndSettle();
      await _changeTime(tester, 'Selesai aktual', 9, 45);
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Catatan'),
        'Koreksi jam selesai',
      );
      await tester.tap(find.text('Kirim'));
      await tester.pumpAndSettle();
      expect(repo.attempts, hasLength(1));
      expect(find.byType(AlertDialog), findsOneWidget);
      await tester.tap(find.text('Batal'));
      await tester.pumpAndSettle();
      expect(find.text('Coba lagi verifikasi'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
      repo.fail = false;
      repo.version = 12;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: JobPlanVerificationView(
              planId: 'plan-clock',
              repository: repo,
              verificationStore: _store,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Coba lagi verifikasi'));
      await tester.pumpAndSettle();
      expect(repo.attempts, hasLength(2));
      expect(repo.attempts.last, repo.attempts.first);
      expect((await _store.load()), isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  test(
    'pending store reads old commands and retains correction clocks',
    () async {
      final old = PendingJobPlanVerification.fromJson({
        'commandId': 'old',
        'expectedVersion': 1,
        'verifiedTotalMinutes': 12,
      });
      expect(old.actualStart, isNull);
      expect(old.actualFinish, isNull);
      await _store.save(
        'plan-clock',
        PendingJobPlanVerification(
          metadata: const CommandMetadata(
            commandId: 'clock',
            expectedVersion: 7,
          ),
          verifiedTotal: 75,
          progress: 20,
          note: 'Koreksi',
          actualStart: _stamp(8, 0),
          actualFinish: _stamp(9, 45),
        ),
      );
      final restored = (await _store.load())['plan-clock']!;
      expect(restored.actualStart, _stamp(8, 0));
      expect(restored.actualFinish, _stamp(9, 45));
    },
  );

  test(
    'monitor API serializes actual correction with command identity',
    () async {
      final adapter = _Adapter();
      final session = SessionManager(storage: _MemoryStorage());
      await session.login(
        token: 'token',
        refreshToken: 'refresh',
        userId: 'KD-clock',
        employeeId: 'KD-clock',
        fullName: 'Ketua Divisi',
        role: 'kd',
        divisionName: 'Interior',
        jabatan: 'KD',
        divisionId: 4,
        permissions: const [],
      );
      final source = RemoteJobPlanDataSource(
        apiClient: ApiClient(
          sessionManager: session,
          dio: Dio()..httpClientAdapter = adapter,
        ),
        sessionManager: session,
      );
      await source.monitorPlan(
        planId: 'plan-clock',
        metadata: const CommandMetadata(commandId: 'clock', expectedVersion: 7),
        verifiedTotalMinutes: 75,
        progressSeen: 20,
        note: 'Koreksi',
        actualStart: _stamp(8, 0),
        actualFinish: _stamp(9, 45),
      );
      final payload = adapter.request!.data as Map<String, dynamic>;
      expect(
        adapter.request!.path.endsWith('/sm/job-plans/v2/plan-clock/monitor'),
        isTrue,
      );
      expect(payload['commandId'], 'clock');
      expect(payload['expectedVersion'], 7);
      expect(payload['actualStart'], _stamp(8, 0));
      expect(payload['actualFinish'], _stamp(9, 45));
      expect(payload['verifiedTotalMinutes'], 75);
    },
  );
}
