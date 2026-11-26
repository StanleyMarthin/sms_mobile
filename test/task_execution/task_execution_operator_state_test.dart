/*
Tujuan: Verifikasi state operator task execution agar sesi yang sudah disubmit tidak kembali ke tombol start.
Caller: flutter test.
Dependensi: flutter_test, TaskModel, TaskEntity.
Main Functions: test closed session lock state, test backend alias normalization.
Side Effects: Tidak ada; hanya assertion unit test.
*/
import 'package:flutter_test/flutter_test.dart';
import 'package:sm_system/features/task_execution/data/models/task_model.dart';
import 'package:sm_system/features/task_execution/data/models/view_task_model.dart';
import 'package:sm_system/features/task_execution/domain/entities/view_task_entity.dart';
import 'package:sm_system/features/task_execution/domain/entities/task_entity.dart';

TaskEntity _buildTaskEntity({
  required String status,
  required double remainingHours,
  String? startedAt,
  String? completedAt,
  bool hasMonitoringRecord = false,
}) {
  return TaskEntity(
    plandailyId: 'pd-1',
    coreId: 'core-1',
    carId: 'car-1',
    unitName: 'FERRARI F355',
    panelName: 'DASHBOARD',
    jobName: 'ASSEMBLY',
    divisionName: 'INTERIOR',
    status: status,
    isPanelLocked: false,
    dailyTargetHours: 4,
    targetHoursRevised: 8,
    remainingHours: remainingHours,
    taskDate: '2026-05-11',
    startTime: '08:00',
    targetFinishTime: '12:00',
    createdAt: '2026-05-11T07:00:00+07:00',
    startedAt: startedAt,
    completedAt: completedAt,
    taskCategory: 'MAIN',
    jobDescription: 'Pasang dashboard',
    ownerName: 'Mr. Test',
    totalActualHours: 4,
    hasMonitoringRecord: hasMonitoringRecord,
  );
}

void main() {
  test(
    'management task view keeps the reported percentage after labor validation',
    () {
      final model = ViewTaskModel.fromJson({
        'planDailyId': 'manual-view',
        'status': 'PROSES',
        'submittedProgressPercent': 80,
        'executionState': 'FINISHED_PENDING_VALIDATION',
        'division': <String, dynamic>{},
        'unit': <String, dynamic>{},
        'employee': <String, dynamic>{},
        'task': {
          'targetHoursRevised': 10,
          'remainingHours': 9,
          'totalActualHours': 1,
        },
        'finalValidations': [
          {
            'role': 'KD',
            'name': 'Ketua Divisi',
            'time': '2026-10-31T09:00:00+07:00',
          },
        ],
      });
      expect(model.toEntity().progressPercent, 80);
      expect(model.toEntity().isV2Plan, isTrue);
      expect(
        ViewTaskModel.fromJson(model.toJson()).toEntity().isV2Plan,
        isTrue,
      );
      expect(
        ViewTaskModel.fromJson(model.toJson()).toEntity().progressPercent,
        80,
      );
    },
  );
  test(
    'V2 work duration sums closed segments and active time without counting paused gaps',
    () {
      for (final state in ['RUNNING', 'HOLD', 'FINISHED_PENDING_VALIDATION']) {
        final task = TaskModel.fromJson({
          'planId': 'duration',
          'approvalState': 'APPROVED',
          'executionState': state,
          'accumulatedMinutes': 60,
          'startedAt': DateTime.now()
              .subtract(const Duration(hours: 3))
              .toIso8601String(),
          'activeSegmentStartedAt': DateTime.now()
              .subtract(const Duration(minutes: 30))
              .toIso8601String(),
        }).toEntity();
        expect(
          task.executionWorkedHours,
          closeTo(state == 'RUNNING' ? 1.5 : 1, 0.01),
        );
      }
    },
  );
  test(
    'V2 paused or resumed tasks remain actionable after a closed segment and monitoring',
    () {
      for (final state in ['HOLD', 'RUNNING', 'FINISHED_PENDING_VALIDATION']) {
        final task = TaskModel.fromTaskApiJson({
          'planDailyId': 'pd-v2',
          'coreId': 'core-v2',
          'approvalState': 'APPROVED',
          'executionState': state,
          'ledgerState': 'MATERIALIZED',
          'projectionReady': true,
          'version': 9,
          'status': 'PROSES',
          'submittedProgressPercent': 80,
          'hasMonitoringRecord': true,
          'completedAt': '2026-10-30T09:00:00+07:00',
          'startedAt': '2026-10-30T08:00:00+07:00',
        }).toEntity();
        expect(task.isMonitoringLocked, state == 'FINISHED_PENDING_VALIDATION');
        expect(task.canResume, state == 'HOLD');
        expect(task.isInProgress, state == 'RUNNING');
      }
    },
  );
  test(
    'labor validation of partial progress closes the session without sending job to QC',
    () {
      final task = TaskModel.fromJson({
        'planId': 'partial',
        'approvalState': 'APPROVED',
        'executionState': 'VALIDATED',
        'ledgerState': 'FINALIZED',
        'submittedProgressPercent': 80,
        'status': 'ONPROGRESS',
      }).toEntity();
      expect(task.isCompleted, isFalse);
      expect(task.mobileExecutionLabel, 'Sesi ditutup');
      expect(task.isMonitoringLocked, isTrue);
    },
  );
  group('TaskEntity operator gating', () {
    test('closed execution session is locked and cannot start again', () {
      final entity = _buildTaskEntity(
        status: 'PROSES',
        remainingHours: 4,
        startedAt: '2026-05-11T08:00:00+07:00',
        completedAt: '2026-05-11T10:00:00+07:00',
      );

      expect(entity.canStart, isFalse);
      expect(entity.isMonitoringLocked, isTrue);
      expect(entity.isInProgress, isFalse);
      expect(entity.isCompleted, isFalse);
    });

    test('no remaining work is treated as completed even if status lags', () {
      final entity = _buildTaskEntity(
        status: 'PROSES',
        remainingHours: 0,
        startedAt: '2026-05-11T08:00:00+07:00',
        completedAt: '2026-05-11T12:00:00+07:00',
      );

      expect(entity.isCompleted, isTrue);
      expect(entity.canStart, isFalse);
    });
  });

  group('TaskFinalValidation display labels', () {
    test('shows QA for technical ADV role', () {
      const validation = TaskFinalValidation(
        role: 'ADV',
        name: 'Quality Assurance',
        note: '',
        time: '2026-08-10T08:00:00+07:00',
      );

      expect(validation.role, 'ADV');
      expect(validation.roleLabel, 'QA');
    });
  });

  group('TaskModel.fromTaskApiJson', () {
    test('normalizes backend aliases for final done session', () {
      final model = TaskModel.fromTaskApiJson({
        'planDailyId': 'pd-1',
        'coreId': 'core-1',
        'status': 'PROSES',
        'dailyTargetHours': 4,
        'remainingHours': 0,
        'actualProgressPercent': 100,
        'taskDate': '2026-05-11',
        'started_at': '2026-05-11T08:00:00+07:00',
        'completed_at': '2026-05-11T12:00:00+07:00',
        'division': {'divisionName': 'INTERIOR'},
        'unit': {
          'unitId': 'car-1',
          'unitName': 'FERRARI F355',
          'owner': 'Mr. Test',
        },
        'task': {
          'namaPanel': 'DASHBOARD',
          'jobName': 'ASSEMBLY',
          'jobDescription': 'Pasang dashboard',
          'startTime': '08:00',
          'targetFinishTime': '12:00',
        },
      });

      expect(model.status, 'DONE');
      expect(model.hasMonitoringRecord, isTrue);
      expect(model.startedAt, '2026-05-11T08:00:00+07:00');
      expect(model.completedAt, '2026-05-11T12:00:00+07:00');
      expect(model.toEntity().isCompleted, isTrue);
    });

    test(
      'keeps partial submitted session locked instead of returning to start',
      () {
        final model = TaskModel.fromTaskApiJson({
          'planDailyId': 'pd-1',
          'coreId': 'core-1',
          'status': 'PROSES',
          'dailyTargetHours': 4,
          'targetHoursRevised': 8,
          'remainingHours': 4,
          'actualProgressPercent': 50,
          'startedAt': '2026-05-11T08:00:00+07:00',
          'completedAt': '2026-05-11T10:00:00+07:00',
          'division': {'divisionName': 'INTERIOR'},
          'unit': {
            'unitId': 'car-1',
            'unitName': 'FERRARI F355',
            'owner': 'Mr. Test',
          },
          'task': {
            'namaPanel': 'DASHBOARD',
            'jobName': 'ASSEMBLY',
            'jobDescription': 'Pasang dashboard',
            'startTime': '08:00',
            'targetFinishTime': '12:00',
          },
        });

        expect(model.status, 'PROSES');
        expect(model.hasMonitoringRecord, isTrue);
        expect(model.toEntity().canStart, isFalse);
        expect(model.toEntity().isMonitoringLocked, isTrue);
        expect(model.toEntity().isCompleted, isFalse);
      },
    );

    test(
      'parses plan aliases and derives finish time for execution detail',
      () {
        final model = TaskModel.fromTaskApiJson({
          'planDailyId': 'pd-2',
          'coreId': 'core-2',
          'status': 'ASSIGNED',
          'daily_target_hours': 4,
          'plan_starttime': '08:00',
          'task_date': '2026-05-11',
          'division': {'divisionName': 'INTERIOR'},
          'unit': {
            'unitId': 'car-2',
            'unitName': 'JAGUAR XK120',
            'owner': 'Mr. Test',
          },
          'task': {
            'namaPanel': 'DOOR TRIM',
            'jobName': 'UPHOLSTERY',
            'jobDescription': 'Pasang door trim',
          },
        });

        expect(model.dailyTargetHours, 4);
        expect(model.startTime, '08:00');
        expect(model.targetFinishTime, '12:00');
      },
    );

    test('prefers cumulative total actual hours from countdown payload', () {
      final model = TaskModel.fromTaskApiJson({
        'planDailyId': 'pd-3',
        'coreId': 'core-3',
        'status': 'PLAN',
        'dailyTargetHours': 2,
        'targetHoursRevised': 10,
        'remainingHours': 2,
        'totalActualHours': 8,
        'actualProgressPercent': 80,
        'division': {'divisionName': 'INTERIOR'},
        'unit': {
          'unitId': 'car-3',
          'unitName': 'PORSCHE 911',
          'owner': 'Mr. Test',
        },
        'task': {
          'namaPanel': 'DOOR PANEL',
          'jobName': 'ASSEMBLY',
          'jobDescription': 'Pasang panel pintu',
          'startTime': '08:00',
          'targetFinishTime': '10:00',
        },
      });

      expect(model.totalActualHours, 8);
      expect(model.toEntity().hoursUsed, 8);
      expect(model.toEntity().progressPercent, 80);
    });

    test('prefers submitted manual progress over remaining-hours estimate', () {
      final model = TaskModel.fromTaskApiJson({
        'planDailyId': 'pd-manual-progress',
        'coreId': 'core-manual-progress',
        'status': 'PROSES',
        'targetHoursRevised': 10,
        'remainingHours': 8,
        'progressPercent': 75,
        'division': {'divisionName': 'INTERIOR'},
        'unit': {'unitId': 'car-3', 'unitName': 'PORSCHE 911'},
        'task': {
          'namaPanel': 'DOOR PANEL',
          'jobName': 'ASSEMBLY',
          'jobDescription': 'Pasang panel pintu',
        },
      });

      expect(model.toEntity().progressPercent, 75);
    });

    test('prefers explicit semantic blocks from backend task payload', () {
      final model = TaskModel.fromTaskApiJson({
        'planDailyId': 'pd-4',
        'coreId': 'core-4',
        'status': 'PROSES',
        'planDaily': {
          'startTime': '09:00',
          'targetFinishTime': '11:00',
          'dailyTargetHours': 2,
        },
        'countdownCumulative': {
          'targetHoursTotal': 10,
          'remainingHours': 2,
          'totalActualHours': 8,
          'progressPercent': 80,
        },
        'executionLatest': {
          'startedAt': '2026-05-11T09:00:00+07:00',
          'completedAt': '2026-05-11T11:00:00+07:00',
          'status': 'pending',
        },
        'division': {'divisionName': 'INTERIOR'},
        'unit': {
          'unitId': 'car-4',
          'unitName': 'PORSCHE 964',
          'owner': 'Mr. Test',
        },
        'task': {
          'namaPanel': 'CENTER CONSOLE',
          'jobName': 'ASSEMBLY',
          'jobDescription': 'Pasang console',
        },
      });

      expect(model.dailyTargetHours, 2);
      expect(model.targetHoursRevised, 10);
      expect(model.remainingHours, 2);
      expect(model.totalActualHours, 8);
      expect(model.startTime, '09:00');
      expect(model.targetFinishTime, '11:00');
      expect(model.startedAt, '2026-05-11T09:00:00+07:00');
      expect(model.completedAt, '2026-05-11T11:00:00+07:00');
    });
  });

  group('ViewTaskModel.fromJson', () {
    test(
      'parses plan aliases and derives finish time for monitoring detail',
      () {
        final model = ViewTaskModel.fromJson({
          'planDailyId': 'pd-view-1',
          'status': 'PROSES',
          'daily_target_hours': 3.5,
          'plan_starttime': '08:30',
          'division': {'divisionId': 'div-1', 'divisionName': 'INTERIOR'},
          'unit': {'unitId': 'car-1', 'unitName': 'FERRARI F355'},
          'employee': {'employeeId': 'emp-1', 'employeeName': 'HARIS'},
          'task': {
            'nama_panel': 'DASHBOARD',
            'job_name': 'ASSEMBLY',
            'description': 'Pasang dashboard',
          },
          'checkpointHistory': const [],
        });

        expect(model.task.targetHours, 3.5);
        expect(model.task.startTime, '08:30');
        expect(model.task.targetFinishTime, '12:00');
      },
    );

    test(
      'maps cumulative target metrics for monitoring summary and detail',
      () {
        final model = ViewTaskModel.fromJson({
          'planDailyId': 'pd-view-2',
          'status': 'PROSES',
          'dailyTargetHours': 2,
          'division': {'divisionId': 'div-1', 'divisionName': 'INTERIOR'},
          'unit': {'unitId': 'car-1', 'unitName': 'FERRARI F355'},
          'employee': {'employeeId': 'emp-1', 'employeeName': 'HARIS'},
          'task': {
            'namaPanel': 'DASHBOARD',
            'jobName': 'ASSEMBLY',
            'description': 'Pasang dashboard',
            'target_hours_revised': 10,
            'remaining_hours': 2,
            'total_actual_hours': 8,
            'targetStartHours': '08:00',
          },
          'checkpointHistory': const [],
        });

        final entity = model.toEntity();
        expect(entity.task.targetHours, 2);
        expect(entity.task.targetHoursRevised, 10);
        expect(entity.task.remainingHours, 2);
        expect(entity.task.totalActualHours, 8);
        expect(entity.hoursUsed, 8);
        expect(entity.progressPercent, 80);
        expect(entity.task.targetFinishTime, '10:00');
      },
    );

    test('prefers explicit semantic blocks for monitoring payload', () {
      final model = ViewTaskModel.fromJson({
        'planDailyId': 'pd-view-3',
        'status': 'PROSES',
        'division': {'divisionId': 'div-1', 'divisionName': 'INTERIOR'},
        'unit': {'unitId': 'car-1', 'unitName': 'FERRARI F355'},
        'employee': {'employeeId': 'emp-1', 'employeeName': 'HARIS'},
        'planDaily': {
          'startTime': '08:00',
          'targetFinishTime': '10:00',
          'dailyTargetHours': 2,
        },
        'countdownCumulative': {
          'targetHoursTotal': 10,
          'remainingHours': 2,
          'totalActualHours': 8,
          'progressPercent': 80,
        },
        'executionLatest': {
          'startedAt': '2026-05-11T08:00:00+07:00',
          'completedAt': '2026-05-11T10:00:00+07:00',
        },
        'task': {
          'namaPanel': 'DASHBOARD',
          'jobName': 'ASSEMBLY',
          'description': 'Pasang dashboard',
        },
        'checkpointHistory': const [],
      });

      final entity = model.toEntity();
      expect(entity.task.targetHours, 2);
      expect(entity.task.targetHoursRevised, 10);
      expect(entity.task.remainingHours, 2);
      expect(entity.task.totalActualHours, 8);
      expect(entity.task.startTime, '08:00');
      expect(entity.task.targetFinishTime, '10:00');
      expect(entity.progressPercent, 80);
    });

    test('keeps management checkpoint note and local role label visible', () {
      final model = ViewTaskModel.fromJson({
        'planDailyId': 'pd-view-4',
        'status': 'PROSES',
        'division': {'divisionId': 'div-1', 'divisionName': 'INTERIOR'},
        'unit': {'unitId': 'car-1', 'unitName': 'FERRARI F355'},
        'employee': {'employeeId': 'emp-1', 'employeeName': 'HARIS'},
        'task': {
          'namaPanel': 'DASHBOARD',
          'jobName': 'ASSEMBLY',
          'description': 'Pasang dashboard',
          'startTime': '08:00',
          'targetFinishTime': '10:00',
        },
        'checkpointHistory': [
          {
            'sessionNumber': 1,
            'time': '09:00',
            'progress': 60,
            'status': 'monitoring',
            'actorRole': 'Kepala Divisi Interior',
            'actorName': 'RUHIAT',
            'note': 'Rapihkan gap panel kanan.',
          },
        ],
      });

      final entity = model.toEntity();
      expect(entity.managementCheckpointHistory, hasLength(1));
      expect(entity.managementCheckpointHistory.first.checkpointTime, '09:00');
      expect(entity.managementCheckpointHistory.first.progress, 60);
      expect(
        entity.managementCheckpointHistory.first.note,
        'Rapihkan gap panel kanan.',
      );
    });
  });
}
