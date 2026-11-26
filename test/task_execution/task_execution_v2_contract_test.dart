/*
Tujuan: Mengunci kontrak mobile Task Execution untuk Job Plan V2.
Caller: Flutter test runner.
Dependensi: ApiTaskDataSource, TaskModel, SessionManager, Dio fake adapter.
Main Functions: main.
Side Effects: Tidak ada; HTTP ditangkap fake adapter in-memory.
*/
import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sm_system/core/network/api_client.dart';
import 'package:sm_system/core/session/session_manager.dart';
import 'package:sm_system/features/task_execution/data/datasources/api_task_datasource.dart';
import 'package:sm_system/features/task_execution/data/datasources/api_view_task_datasource.dart';
import 'package:sm_system/features/task_execution/data/datasources/remote_task_datasource.dart';
import 'package:sm_system/features/task_execution/data/models/task_model.dart';
import 'package:sm_system/features/task_execution/domain/entities/task_execution_log.dart';

class _MemoryStorage {
  final Map<String, String> _values = {};

  Future<String?> read({required String key}) async => _values[key];

  Future<void> write({required String key, required String value}) async {
    _values[key] = value;
  }

  Future<void> delete({required String key}) async {
    _values.remove(key);
  }
}

class _CaptureAdapter implements HttpClientAdapter {
  RequestOptions? request;
  final Map<String, dynamic> responseData;

  _CaptureAdapter({this.responseData = const {}});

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
        'data': {
          'planId': options.path
              .split('/')
              .elementAt(options.path.split('/').length - 2),
          'executionState': 'RUNNING',
          'ledgerState': 'UNMATERIALIZED',
          'version': 8,
          'projectionReady': true,
          ...responseData,
        },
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
  test('historical mutations fail before any HTTP request', () async {
    final session = SessionManager(storage: _MemoryStorage());
    final dio = Dio(BaseOptions(baseUrl: 'https://api.example.test'));
    final capture = _CaptureAdapter();
    dio.httpClientAdapter = capture;
    final source = ApiTaskDataSource(
      apiClient: ApiClient(dio: dio, sessionManager: session),
      sessionManager: session,
    );
    final actions = <Future<TaskModel> Function()>[
      () => source.startJobExecution('historical-plan'),
      () => source.finishJobExecution('historical-plan'),
      () => source.submitTaskExecution(
        const TaskExecutionLog(
          plandailyId: 'historical-plan',
          startTime: '2026-10-30T08:00:00+07:00',
          finishTime: '2026-10-30T09:00:00+07:00',
          breakDurationMinutes: 0,
          progressPercent: 80,
          status: 'on_progress',
        ),
      ),
    ];
    for (final action in actions) {
      await expectLater(
        action(),
        throwsA(
          isA<ClientException>()
              .having((error) => error.statusCode, 'statusCode', 409)
              .having(
                (error) => error.message,
                'message',
                contains('historis'),
              ),
        ),
      );
      expect(capture.request, isNull);
    }
  });

  test('retired management checkpoint writes fail before HTTP', () async {
    final session = SessionManager(storage: _MemoryStorage());
    final dio = Dio(BaseOptions(baseUrl: 'https://api.example.test'));
    final capture = _CaptureAdapter();
    dio.httpClientAdapter = capture;
    final source = ApiViewTaskDataSource(
      apiClient: ApiClient(dio: dio, sessionManager: session),
      sessionManager: session,
    );
    await expectLater(source.saveCheckpoint(
      planDailyId: 'historical-plan', startWorkTime: '08:00', finishWorkTime: '09:00',
      progress: 80, checkpointTime: '09:00', jobStatus: 'ONPROGRESS',
    ), throwsA(isA<ClientException>().having((error) => error.statusCode, 'statusCode', 409)));
    await expectLater(source.updateCheckpointSession(
      planDailyId: 'historical-plan', sessionNumber: 1,
      startWorkTime: '08:00', finishWorkTime: '09:00',
      progress: 80, checkpointTime: '09:00', jobStatus: 'ONPROGRESS',
    ), throwsA(isA<ClientException>().having((error) => error.statusCode, 'statusCode', 409)));
    expect(capture.request, isNull);
  });

  test(
    'historical task data stays readable without live execution actions',
    () {
      for (final status in ['PLAN', 'ONPROGRESS', 'PENDING']) {
        final task = TaskModel.fromJson({
          'planId': 'historical-plan',
          'status': status,
          'remainingHours': 4,
          'submittedProgressPercent': 40,
          'startedAt': '2026-10-30T08:00:00+07:00',
        }).toEntity();
        expect(task.status, status);
        expect(task.progressPercent, 40);
        expect(task.canStart, isFalse);
        expect(task.canResume, isFalse);
        expect(task.isInProgress, isFalse);
      }
    },
  );

  test('canonical Cancel wins completion fields and survives cached state', () {
    for (final parse in [TaskModel.fromJson, TaskModel.fromTaskApiJson]) {
      for (final resultKey in ['execution_status', 'executionStatus']) {
        final model = parse({
          'planId': 'cancelled-attempt',
          'status': 'READY_QC',
          resultKey: ' cancel ',
          'approvalState': 'APPROVED',
          'executionState': 'FINISHED_PENDING_VALIDATION',
          'ledgerState': 'UNMATERIALIZED',
          'submittedProgressPercent': 100,
          'remainingHours': 0,
        });
        for (final entity in [
          model.toEntity(),
          model.copyWith().toEntity(),
          TaskModel.fromJson(model.toJson()).toEntity(),
        ]) {
          expect(entity.status, 'CANCEL');
          expect(entity.mobileExecutionLabel, 'Dibatalkan');
          expect(entity.canStart, isFalse);
          expect(entity.canResume, isFalse);
          expect(entity.isInProgress, isFalse);
        }
      }
    }
  });

  test(
    'execution budget and deadline survive parsing cache copy and entity',
    () {
      for (final snake in [false, true]) {
        for (final parse in [TaskModel.fromJson, TaskModel.fromTaskApiJson]) {
          final model = parse({
            'planId': 'OT-ACTUAL',
            'taskDate': '2026-11-06',
            'approvalState': 'APPROVED',
            'executionState': 'RUNNING',
            'isOvertime': true,
            snake ? 'execution_budget_minutes' : 'executionBudgetMinutes': 540,
            snake ? 'execution_deadline' : 'executionDeadline':
                '2026-11-07T02:00:00+07:00',
            snake ? 'continuation_of' : 'continuationOf': 'PLAN-NORMAL',
          });
          for (final entity in [
            model.toEntity(),
            model.copyWith().toEntity(),
            TaskModel.fromJson(model.toJson()).toEntity(),
          ]) {
            expect(entity.executionBudgetMinutes, 540);
            expect(entity.executionDeadline, '2026-11-07T02:00:00+07:00');
            expect(entity.continuationOf, 'PLAN-NORMAL');
          }
        }
      }
      final legacy = TaskModel.fromJson({'planId': 'LEGACY'}).toEntity();
      expect(legacy.executionBudgetMinutes, isNull);
      expect(legacy.executionDeadline, isNull);
      expect(legacy.continuationOf, isNull);
    },
  );

  test('task state casing survives parsing and cached-model round trips', () {
    final model = TaskModel.fromTaskApiJson({
      'planId': 'Plan-Mixed',
      'status': ' proses ',
      'approval_state': ' approved ',
      'execution_state': ' hold ',
      'ledger_state': ' unmaterialized ',
      'remainingHours': 0,
      'submittedProgressPercent': 80,
    });
    final cached = TaskModel.fromJson(model.toJson());

    for (final item in [model, cached]) {
      expect(item.status, 'PROSES');
      expect(item.approvalState, 'APPROVED');
      expect(item.executionState, 'HOLD');
      expect(item.ledgerState, 'UNMATERIALIZED');
      expect(item.submittedProgressPercent, 80);
      expect(item.plandailyId, 'Plan-Mixed');
    }
  });

  test('V2 manual data survives older automatic fields and serialization', () {
    final model = TaskModel.fromTaskApiJson({
      'planId': 'manual-plan',
      'approvalState': 'APPROVED',
      'executionState': 'HOLD',
      'status': 'PROSES',
      'submittedProgressPercent': 80.5,
      'executionNote': 'Lanjut fitting besok.',
      'instruction': 'Pertahankan panel asli.',
      'startedAt': '2026-10-30T08:00:00+07:00',
      'activeSegmentStartedAt': '2026-10-30T10:00:00+07:00',
      'executionLatest': {
        'progressPercent': 40,
        'startedAt': '2026-10-30T10:00:00+07:00',
        'note': 'Catatan lama.',
      },
      'executionSegments': [
        {
          'segmentId': 'segment-1',
          'startedAt': '2026-10-30T08:00:00+07:00',
          'finishedAt': '2026-10-30T09:00:00+07:00',
          'breakMinutes': 10,
          'workedMinutes': 50,
          'closeReason': 'HOLD',
        },
      ],
    });
    final entity = model.toEntity();
    expect(entity.progressPercent, 80.5);
    expect(entity.executionNote, 'Lanjut fitting besok.');
    expect(entity.instruction, 'Pertahankan panel asli.');
    expect(entity.startedAt, '2026-10-30T08:00:00+07:00');
    expect(entity.activeSegmentStartedAt, '2026-10-30T10:00:00+07:00');
    expect(entity.executionSegments.single.segmentId, 'segment-1');
    expect(entity.executionSegments.single.workedMinutes, 50);
    expect(entity.executionSegments.single.breakMinutes, 10);
    expect(entity.executionSegments.single.closeReason, 'HOLD');
    final restored = TaskModel.fromJson(model.copyWith(version: 4).toJson());
    expect(restored.toEntity().progressPercent, 80.5);
    expect(restored.executionNote, entity.executionNote);
    expect(restored.executionSegments, entity.executionSegments);
    expect(restored.version, 4);
    expect(restored.activeSegmentStartedAt, entity.activeSegmentStartedAt);
  });

  test('V2 root zero and explicit status win over automatic completion', () {
    final model = TaskModel.fromTaskApiJson({
      'planId': 'zero-plan',
      'executionState': 'FINISHED_PENDING_VALIDATION',
      'submittedProgressPercent': 0,
      'remainingHours': 0,
      'status': 'PROSES',
      'executionLatest': {'progressPercent': 100},
    });
    expect(model.toEntity().progressPercent, 0);
    expect(model.status, 'PROSES');
    final fullProgress = TaskModel.fromTaskApiJson({
      'planId': 'full-manual-plan',
      'executionState': 'FINISHED_PENDING_VALIDATION',
      'progressPercent': 100,
      'status': 'PROSES',
    });
    expect(fullProgress.status, 'PROSES');
  });

  test('V2 parsers accept canonical snake fields and first actual start', () {
    final payload = <String, dynamic>{
      'planId': 'canonical-plan',
      'execution_state': 'RUNNING',
      'progress_percent': 65,
      'execution_note': 'Sudah dipasang.',
      'actual_start': '2026-10-30T08:00:00+07:00',
      'active_segment_started_at': '2026-10-30T10:00:00+07:00',
      'execution_segments': [
        {
          'segment_id': 'segment-snake',
          'started_at': '2026-10-30T08:00:00+07:00',
          'finished_at': '2026-10-30T09:00:00+07:00',
          'break_minutes': 0,
          'worked_minutes': 60,
          'close_reason': 'HOLD',
        },
      ],
    };
    for (final parse in [TaskModel.fromJson, TaskModel.fromTaskApiJson]) {
      final entity = parse(payload).toEntity();
      expect(entity.progressPercent, 65);
      expect(entity.executionNote, 'Sudah dipasang.');
      expect(entity.startedAt, '2026-10-30T08:00:00+07:00');
      expect(entity.activeSegmentStartedAt, '2026-10-30T10:00:00+07:00');
      expect(entity.executionSegments.single.segmentId, 'segment-snake');
      expect(entity.executionSegments.single.workedMinutes, 60);
    }
  });

  test(
    'V2 first start falls back to earliest segment before latest session',
    () {
      final payload = <String, dynamic>{
        'planId': 'segments-plan',
        'executionState': 'RUNNING',
        'executionLatest': {'startedAt': '2026-10-30T10:00:00+07:00'},
        'executionSegments': [
          {'segmentId': 'later', 'startedAt': '2026-10-30T10:00:00+07:00'},
          {'segmentId': 'first', 'startedAt': '2026-10-30T08:00:00+07:00'},
        ],
      };
      for (final parse in [TaskModel.fromJson, TaskModel.fromTaskApiJson]) {
        expect(parse(payload).startedAt, '2026-10-30T08:00:00+07:00');
      }
    },
  );

  test('TaskModel parses V2 execution contract without losing legacy id', () {
    final model = TaskModel.fromTaskApiJson({
      'planId': 'plan-v2-1',
      'coreId': 'core-1',
      'approvalState': 'APPROVED',
      'executionState': 'VALIDATED',
      'ledgerState': 'FINALIZED',
      'version': 12,
      'accumulatedMinutes': 300,
      'verifiedMinutes': 300,
      'projectionReady': true,
      'status': 'READY_QC',
      'taskDate': '2026-09-15',
      'dailyTargetHours': 5,
      'division': {'divisionName': 'BODY'},
      'unit': {'unitId': 'car-1', 'unitName': 'Mercedes 220S', 'owner': 'SM'},
      'task': {'namaPanel': 'Front Bumper', 'jobName': 'Repair'},
    });

    final entity = model.toEntity();

    expect(entity.planId, 'plan-v2-1');
    expect(entity.plandailyId, 'plan-v2-1');
    expect(entity.approvalState, 'APPROVED');
    expect(entity.executionState, 'VALIDATED');
    expect(entity.ledgerState, 'FINALIZED');
    expect(entity.version, 12);
    expect(entity.accumulatedMinutes, 300);
    expect(entity.verifiedMinutes, 300);
    expect(entity.unverifiedMinutes, 0);
    expect(entity.projectionReady, isTrue);
    expect(entity.mobileExecutionState, 'WAITING_QC');
    expect(entity.mobileExecutionLabel, 'Menunggu QC');
  });

  test('TaskModel exposes V2 hold as resumable mobile state', () {
    final entity = TaskModel.fromJson({
      'planId': 'plan-v2-hold',
      'startedAt': '2026-10-31T09:00:00+07:00',
      'approvalState': 'APPROVED',
      'executionState': 'HOLD',
      'ledgerState': 'UNMATERIALIZED',
      'version': 4,
      'projectionReady': true,
    }).toEntity();

    expect(entity.canStart, isFalse);
    expect(entity.canResume, isTrue);
    expect(entity.mobileExecutionState, 'HOLD');
    expect(entity.mobileExecutionLabel, 'Jeda');
  });

  test('approved paused execution resumes while its projection is syncing', () {
    for (final parse in [TaskModel.fromJson, TaskModel.fromTaskApiJson]) {
      final entity = parse({
        'planId': 'plan-paused-syncing',
        'approvalState': 'APPROVED',
        'executionState': 'HOLD',
        'ledgerState': 'UNMATERIALIZED',
        'projectionReady': false,
        'startedAt': '2026-11-05T09:00:00+07:00',
      }).toEntity();
      expect(entity.projectionReady, isFalse);
      expect(entity.canResume, isTrue);
      expect(entity.canStart, isFalse);
      expect(entity.mobileExecutionLabel, 'Jeda');
    }
  });

  test(
    'resume still requires approval and start still requires projection',
    () {
      for (final approval in [
        'DRAFT',
        'DIVISION_REVIEW',
        'REJECTED',
        'CANCELLED',
      ]) {
        final entity = TaskModel.fromJson({
          'planId': 'plan-not-approved',
          'approvalState': approval,
          'executionState': 'HOLD',
          'projectionReady': true,
        }).toEntity();
        expect(entity.canResume, isFalse);
      }
      final entity = TaskModel.fromJson({
        'planId': 'plan-initial-syncing',
        'approvalState': 'APPROVED',
        'executionState': 'NOT_STARTED',
        'projectionReady': false,
      }).toEntity();
      expect(entity.canStart, isFalse);
      expect(entity.canResume, isFalse);
    },
  );

  test('never-started day-end work is labeled Pending and can start later', () {
    final entity = TaskModel.fromJson({
      'planId': 'plan-v2-pending',
      'status': 'PENDING',
      'approvalState': 'APPROVED',
      'executionState': 'HOLD',
      'ledgerState': 'UNMATERIALIZED',
      'projectionReady': true,
    }).toEntity();

    expect(entity.hasStarted, isFalse);
    expect(entity.canResume, isTrue);
    expect(entity.mobileExecutionLabel, 'Pending');
  });

  test(
    'ApiTaskDataSource sends V2 start command with commandId and expectedVersion',
    () async {
      final adapter = _CaptureAdapter();
      final dio = Dio()..httpClientAdapter = adapter;
      final session = SessionManager(storage: _MemoryStorage());
      await session.login(
        token: 'token',
        refreshToken: 'refresh',
        userId: 'EMP-1',
        employeeId: 'EMP-1',
        fullName: 'Asep',
        role: 'operator',
        divisionName: 'BODY',
        jabatan: 'Operator',
        divisionId: 4,
        permissions: const [],
      );
      final dataSource = ApiTaskDataSource(
        apiClient: ApiClient(sessionManager: session, dio: dio),
        sessionManager: session,
      );

      await dataSource.startJobExecution(
        'plan-v2-1',
        isV2: true,
        commandId: 'cmd-start-1',
        expectedVersion: 7,
        photoBefore1Path: 'https://photos.example/before.jpg',
      );

      final payload = adapter.request!.data as Map<String, dynamic>;
      expect(
        adapter.request!.path.endsWith('/sm/job-plans/v2/plan-v2-1/execution'),
        isTrue,
      );
      expect(payload['action'], 'start');
      expect(payload['commandId'], 'cmd-start-1');
      expect(payload['expectedVersion'], 7);
      expect(payload['userId'], 'EMP-1');
      expect(payload['photos'], {
        'before': ['https://photos.example/before.jpg'],
      });
      expect(payload.containsKey('plandailyId'), isFalse);
    },
  );

  test('ApiTaskDataSource sends selected status to canonical finish', () async {
    final adapter = _CaptureAdapter();
    final dio = Dio()..httpClientAdapter = adapter;
    final session = SessionManager(storage: _MemoryStorage());
    await session.login(
      token: 'token',
      refreshToken: 'refresh',
      userId: 'EMP-1',
      employeeId: 'EMP-1',
      fullName: 'Asep',
      role: 'operator',
      divisionName: 'BODY',
      jabatan: 'Operator',
      divisionId: 4,
      permissions: const [],
    );
    final dataSource = ApiTaskDataSource(
      apiClient: ApiClient(sessionManager: session, dio: dio),
      sessionManager: session,
    );

    await dataSource.submitTaskExecution(
      const TaskExecutionLog(
        plandailyId: 'plan-v2-1',
        startTime: '2026-09-15T08:00:00+07:00',
        finishTime: '2026-09-15T10:00:00+07:00',
        breakDurationMinutes: 0,
        progressPercent: 80,
        status: 'pending',
        dailyNotes: 'Masih menunggu finishing.',
        isV2: true,
        commandId: 'cmd-hold-1',
        expectedVersion: 9,
      ),
    );
    expect((adapter.request!.data as Map<String, dynamic>)['action'], 'finish');
    final heldPayload = adapter.request!.data as Map<String, dynamic>;
    expect(heldPayload['status'], 'pending');
    expect(heldPayload['progressPercent'], 80);
    expect(heldPayload['note'], 'Masih menunggu finishing.');
    expect(heldPayload['commandId'], 'cmd-hold-1');
    expect(heldPayload['expectedVersion'], 9);
    expect(heldPayload.containsKey('photos'), isFalse);

    await dataSource.submitTaskExecution(
      const TaskExecutionLog(
        plandailyId: 'plan-v2-1',
        startTime: '2026-09-15T08:00:00+07:00',
        finishTime: '2026-09-15T12:00:00+07:00',
        breakDurationMinutes: 60,
        progressPercent: 100,
        status: 'done',
        dailyNotes: 'Pekerjaan selesai.',
        photoAfter: 'https://photos.example/after.jpg',
        isV2: true,
        commandId: 'cmd-finish-1',
        expectedVersion: 10,
      ),
    );
    final payload = adapter.request!.data as Map<String, dynamic>;
    expect(payload['action'], 'finish');
    expect(payload['manualBreakMinutes'], 60);
    expect(payload['expectedVersion'], 10);
    expect(payload['progressPercent'], 100);
    expect(payload['note'], 'Pekerjaan selesai.');
    expect(payload['commandId'], 'cmd-finish-1');
  });

  test(
    'Explicit V2 session action is independent of job progress status',
    () async {
      final adapter = _CaptureAdapter();
      final session = SessionManager(storage: _MemoryStorage());
      final dataSource = ApiTaskDataSource(
        apiClient: ApiClient(
          sessionManager: session,
          dio: Dio()..httpClientAdapter = adapter,
        ),
        sessionManager: session,
      );
      const partialFinish = TaskExecutionLog(
        plandailyId: 'plan-v2-1',
        startTime: '2026-10-30T08:00:00+07:00',
        finishTime: '2026-10-30T10:00:00+07:00',
        breakDurationMinutes: 0,
        progressPercent: 80,
        status: 'pending',
        isV2: true,
        v2Action: 'finish',
        commandId: 'finish-80',
        expectedVersion: 2,
      );
      expect(partialFinish.isDone, isFalse);
      await dataSource.submitTaskExecution(
        partialFinish.copyWith(photoAfter: null),
      );
      var payload = adapter.request!.data as Map<String, dynamic>;
      expect(payload['action'], 'finish');
      expect(payload['progressPercent'], 80);
      expect(payload['status'], 'pending');
      final held = partialFinish.copyWith(v2Action: 'hold', status: 'done');
      expect(held.isDone, isTrue);
      await dataSource.submitTaskExecution(held);
      payload = adapter.request!.data as Map<String, dynamic>;
      expect(payload['action'], 'hold');
      expect(payload['progressPercent'], 80);
    },
  );

  test(
    'V2 payload preserves fractional progress and finish keeps last manual 80',
    () async {
      final adapter = _CaptureAdapter(
        responseData: {
          'progressPercent': 80,
          'status': 'PROSES',
          'executionState': 'FINISHED_PENDING_VALIDATION',
        },
      );
      final session = SessionManager(storage: _MemoryStorage());
      final dataSource = ApiTaskDataSource(
        apiClient: ApiClient(
          sessionManager: session,
          dio: Dio()..httpClientAdapter = adapter,
        ),
        sessionManager: session,
      );
      await dataSource.submitTaskExecution(
        const TaskExecutionLog(
          plandailyId: 'plan-v2-1',
          startTime: '2026-09-15T08:00:00+07:00',
          finishTime: '2026-09-15T10:00:00+07:00',
          breakDurationMinutes: 0,
          progressPercent: 80.5,
          status: 'pending',
          isV2: true,
          commandId: 'cmd-fractional',
          expectedVersion: 7,
        ),
      );
      expect(
        (adapter.request!.data as Map<String, dynamic>)['progressPercent'],
        80.5,
      );

      final finished = await dataSource.finishJobExecution(
        'plan-v2-1',
        isV2: true,
        commandId: 'cmd-shortcut-finish',
        expectedVersion: 8,
      );
      final payload = adapter.request!.data as Map<String, dynamic>;
      expect(payload.containsKey('progressPercent'), isFalse);
      expect(finished.toEntity().progressPercent, 80);
      expect(finished.status, 'PROSES');
      expect(payload['action'], 'finish');
      expect(payload['commandId'], 'cmd-shortcut-finish');
      expect(payload['expectedVersion'], 8);
    },
  );

  test('ApiTaskDataSource can send V2 resume command', () async {
    final adapter = _CaptureAdapter();
    final dio = Dio()..httpClientAdapter = adapter;
    final session = SessionManager(storage: _MemoryStorage());
    await session.login(
      token: 'token',
      refreshToken: 'refresh',
      userId: 'EMP-1',
      employeeId: 'EMP-1',
      fullName: 'Asep',
      role: 'operator',
      divisionName: 'BODY',
      jabatan: 'Operator',
      divisionId: 4,
      permissions: const [],
    );
    final dataSource = ApiTaskDataSource(
      apiClient: ApiClient(sessionManager: session, dio: dio),
      sessionManager: session,
    );

    await dataSource.startJobExecution(
      'plan-v2-1',
      isV2: true,
      commandId: 'cmd-resume-1',
      expectedVersion: 11,
      v2Action: 'resume',
      plannedStartMinute: 9 * 60,
      plannedWorkMinutes: 90,
    );

    final payload = adapter.request!.data as Map<String, dynamic>;
    expect(payload['action'], 'resume');
    expect(
      payload['taskDate'],
      DateTime.now().toIso8601String().substring(0, 10),
    );
    expect(payload['commandId'], 'cmd-resume-1');
    expect(payload['expectedVersion'], 11);
    expect(payload.containsKey('resumeAt'), isTrue);
    expect(payload['plannedStartMinute'], 9 * 60);
    expect(payload['plannedWorkMinutes'], 90);
  });
}
