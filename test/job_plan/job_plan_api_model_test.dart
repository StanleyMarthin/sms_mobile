/*
Tujuan: Mengunci kontrak parsing read model Job Plan dari backend.
Caller: Flutter test runner.
Dependensi: JobPlanApiModel dan CommandMetadata.
Main Functions: main().
Side Effects: Tidak ada.
*/

import 'package:flutter_test/flutter_test.dart';
import 'package:sm_system/features/job_plan/data/models/job_plan_api_model.dart';
import 'package:sm_system/features/job_plan/domain/entities/job_plan.dart';

void main() {
  test(
    'server available actions survive parsing and copy without role inference',
    () {
      for (final key in ['available_actions', 'availableActions']) {
        final plan = JobPlanApiModel.fromJson({
          key: ['approve', 'monitor'],
          'urgent': true,
        }).toEntity();
        expect(plan.allowsAction('approve'), true);
        expect(plan.copyWith(unitName: 'Unit').availableActions, [
          'approve',
          'monitor',
        ]);
        expect(plan.copyWith(unitName: 'Unit').urgent, true);
      }
      expect(JobPlanApiModel.fromJson({}).toEntity().availableActions, isEmpty);
      expect(
        JobPlanApiModel.fromJson({
          'available_actions': true,
        }).toEntity().availableActions,
        isEmpty,
      );
    },
  );

  test(
    'retains supplemental workflow marker without changing normal plans',
    () {
      expect(
        JobPlanApiModel.fromJson({'urgent': true}).toEntity().urgent,
        isTrue,
      );
      expect(JobPlanApiModel.fromJson({'urgent': 1}).toEntity().urgent, isTrue);
      expect(JobPlanApiModel.fromJson({}).toEntity().urgent, isFalse);
    },
  );

  test('normalizes case and whitespace at the operational model boundary', () {
    final payload = <String, dynamic>{
      'plan_id': 'Plan-Mixed',
      'core_id': 'Core-Mixed',
      'legacy_status': ' done ',
      'approval_state': ' approved ',
      'execution_state': ' validated ',
      'ledger_state': ' finalized ',
      'note': 'Keep Original Case',
    };
    final plan = JobPlanApiModel.fromJson(payload).toEntity();

    expect(plan.status, 'DONE');
    expect(plan.approvalState, 'APPROVED');
    expect(plan.executionState, 'VALIDATED');
    expect(plan.ledgerState, 'FINALIZED');
    expect(plan.planId, 'Plan-Mixed');
    expect(plan.coreId, 'Core-Mixed');
    expect(plan.note, 'Keep Original Case');
    expect(payload['legacy_status'], ' done ');
  });

  test('reads legacy status without inventing monitoring or QC evidence', () {
    final plan = JobPlanApiModel.fromJson({'status': 'DoNe'}).toEntity();
    final ongoing = JobPlanApiModel.fromJson({
      'legacyStatus': 'onprogress',
    }).toEntity();

    expect(plan.status, 'DONE');
    expect(ongoing.status, 'ONPROGRESS');
    expect(plan.approvalState, isEmpty);
    expect(plan.executionState, isEmpty);
    expect(plan.ledgerState, isEmpty);
  });

  test(
    'unknown state remains unknown rather than becoming an approved state',
    () {
      final plan = JobPlanApiModel.fromJson({
        'approvalState': 'future_approval',
        'executionState': 'future_execution',
        'ledgerState': 'future_ledger',
      }).toEntity();

      expect(plan.approvalState, 'FUTURE_APPROVAL');
      expect(plan.executionState, 'FUTURE_EXECUTION');
      expect(plan.ledgerState, 'FUTURE_LEDGER');
    },
  );

  test('JobPlanApiModel maps Countdown-owned V2 read contract', () {
    final plan = JobPlanApiModel.fromJson({
      'planId': 'plan-1',
      'coreId': 'core-1',
      'panelId': 'panel-1',
      'unitId': 'unit-1',
      'unitName': 'MB 220S',
      'panelName': 'Dashboard Wood Trim',
      'countdownName': 'Restore Dashboard Wood',
      'employeeId': 'emp-1',
      'employeeName': 'Budi',
      'taskDate': '2026-09-15',
      'startMinute': 480,
      'durationMinutes': 240,
      'approvalState': 'DIVISION_REVIEW',
      'executionState': 'NOT_STARTED',
      'ledgerState': 'UNMATERIALIZED',
      'version': 12,
      'createdAt': '2026-09-14T08:00:00+07:00',
    }).toEntity();

    expect(plan.id, 'plan-1');
    expect(plan.sourceType, 'COUNTDOWN');
    expect(plan.sourceId, 'core-1');
    expect(plan.coreId, 'core-1');
    expect(plan.panelId, 'panel-1');
    expect(plan.unitId, 'unit-1');
    expect(plan.countdownName, 'Restore Dashboard Wood');
    expect(plan.employeeId, 'emp-1');
    expect(plan.employeeName, 'Budi');
    expect(plan.taskDate, '2026-09-15');
    expect(plan.startMinute, 480);
    expect(plan.durationMinutes, 240);
    expect(plan.approvalState, 'DIVISION_REVIEW');
    expect(plan.executionState, 'NOT_STARTED');
    expect(plan.ledgerState, 'UNMATERIALIZED');
    expect(plan.version, 12);
  });

  test(
    'JobPlanApiModel accepts operational id aliases from mobile backend',
    () {
      final plan = JobPlanApiModel.fromJson({
        'jobPlanId': 'PLAN-ALIAS-1',
        'coreId': 'core-1',
        'unitId': 'unit-1',
        'unitName': 'MB 220S',
        'panelName': 'Dashboard Wood Trim',
        'countdownName': 'Restore Dashboard Wood',
      }).toEntity();

      expect(plan.id, 'PLAN-ALIAS-1');
      expect(plan.operationalPlanId, 'PLAN-ALIAS-1');
      expect(plan.hasOperationalPlanId, isTrue);
    },
  );

  test('JobPlan operational id rejects pending placeholder', () {
    final plan = JobPlanApiModel.fromJson({
      'planId': 'pending',
      'coreId': 'core-1',
      'unitId': 'unit-1',
      'unitName': 'MB 220S',
      'panelName': 'Dashboard Wood Trim',
      'countdownName': 'Restore Dashboard Wood',
    }).toEntity();

    expect(plan.id, 'pending');
    expect(plan.operationalPlanId, isEmpty);
    expect(plan.hasOperationalPlanId, isFalse);
  });

  test('JobPlanApiModel maps actual execution window from runtime API', () {
    final plan = JobPlanApiModel.fromJson({
      'plan_id': 'PLAN-ACTUAL-1',
      'core_id': 'core-1',
      'unit_name': 'Jaguar XK120',
      'panel_name': 'Body depan',
      'jobdescription': 'Cleaning',
      'task_date': '2026-09-30',
      'planned_start_minute': 480,
      'planned_work_minutes': 60,
      'actual_start': '2026-09-30T08:00:00+07:00',
      'actual_finish': '2026-09-30T09:00:00+07:00',
      'accumulated_work_minutes': 60,
      'actual_progress_percent': 80,
    }).toEntity();

    expect(plan.actualStart, '2026-09-30T08:00:00+07:00');
    expect(plan.actualFinish, '2026-09-30T09:00:00+07:00');
    expect(plan.actualTimeLabel, '08:00 - 09:00');
    expect(plan.accumulatedMinutes, 60);
    expect(plan.progress, 80);
  });

  test('CommandMetadata carries command id and expected version only', () {
    const metadata = CommandMetadata(
      commandId: 'mobile-approval-1',
      expectedVersion: 12,
    );

    expect(metadata.commandId, 'mobile-approval-1');
    expect(metadata.expectedVersion, 12);
  });
}
