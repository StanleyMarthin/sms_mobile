/*
Tujuan: Membatasi rencana ulang pada pekerjaan belum tuntas dan nonaktif.
Caller: Flutter test runner.
Dependensi: canReplanTask.
Main Functions: main.
Side Effects: Tidak ada HTTP atau perubahan data.
*/
import 'package:flutter_test/flutter_test.dart';
import 'package:sm_system/features/job_plan/presentation/widgets/replan_job_button.dart';
import 'package:sm_system/features/task_execution/data/models/view_task_model.dart';

void main() {
  test(
    'monitoring task preserves canonical execution state through mapping',
    () {
      final model = ViewTaskModel.fromJson({
        'planDailyId': 'PLAN',
        'executionState': ' running ',
        'division': {'divisionId': '1', 'divisionName': 'Mechanic'},
        'unit': {'unitId': 'U', 'unitName': 'Unit'},
        'employee': {'employeeId': 'E', 'employeeName': 'Person'},
        'task': <String, dynamic>{},
      });
      expect(model.toEntity().executionState, 'RUNNING');
      expect(model.toJson()['executionState'], 'RUNNING');
    },
  );
  test('unfinished OP/paused/cancelled work can be planned again', () {
    for (final status in [
      'ONPROGRESS',
      'ON_PROGRESS',
      'PENDING',
      'CANCEL',
      'HOLD',
    ]) {
      expect(
        canReplanTask(progress: 80, status: status, isRunning: false),
        isTrue,
      );
    }
  });
  test('done, 100 percent and running tasks never offer replan', () {
    for (final execution in ['RUNNING', 'NOT_STARTED']) {
      expect(
        canReplanTask(
          progress: 60,
          status: 'OP',
          isRunning: false,
          executionState: execution,
        ),
        isFalse,
      );
    }
    for (final approval in ['DRAFT', 'REJECTED', 'CANCELLED']) {
      expect(
        canReplanTask(
          progress: 60,
          status: 'OP',
          isRunning: false,
          executionState: 'HOLD',
          approvalState: approval,
        ),
        isFalse,
      );
    }
    expect(
      canReplanTask(progress: 100, status: 'ONPROGRESS', isRunning: false),
      isFalse,
    );
    expect(
      canReplanTask(progress: 80, status: 'DONE', isRunning: false),
      isFalse,
    );
    expect(
      canReplanTask(progress: 80, status: 'ONPROGRESS', isRunning: true),
      isFalse,
    );
    expect(
      canReplanTask(
        progress: double.nan,
        status: 'ONPROGRESS',
        isRunning: false,
      ),
      isFalse,
    );
  });
}
