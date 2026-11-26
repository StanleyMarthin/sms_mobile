/*
Tujuan: Mengunci kalkulasi submit task execution untuk progress kumulatif, anchor tanggal task, dan split overtime.
Caller: flutter test.
Dependensi: flutter_test, material.dart, TaskExecutionFlowHelper.
Main Functions: test buildTaskDateTime, computeRealtimeProgressPercent, splitWorkedHours, resolveSubmitStatus.
Side Effects: Tidak ada; hanya assertion unit test.
*/
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sm_system/features/task_execution/presentation/utils/task_execution_flow_helper.dart';

void main() {
  group('TaskExecutionFlowHelper', () {
    test('overtime finish retains next-day and resumed active-start dates', () {
      final start = DateTime(2026, 11, 6, 17);
      final night = TaskExecutionFlowHelper.buildSessionFinishDateTime(
        startedAt: start,
        finishTime: const TimeOfDay(hour: 2, minute: 0),
        allowOvernight: true,
        referenceTime: DateTime(2026, 11, 7, 2),
      );
      expect(night, DateTime(2026, 11, 7, 2));
      final resumed = TaskExecutionFlowHelper.buildSessionFinishDateTime(
        startedAt: DateTime(2026, 11, 7, 0, 30),
        finishTime: const TimeOfDay(hour: 2, minute: 0),
        allowOvernight: true,
      );
      expect(resumed, DateTime(2026, 11, 7, 2));
      final fullDay = TaskExecutionFlowHelper.buildSessionFinishDateTime(
        startedAt: start,
        finishTime: const TimeOfDay(hour: 17, minute: 0),
        allowOvernight: true,
        referenceTime: DateTime(2026, 11, 7, 17),
      );
      expect(fullDay.difference(start), const Duration(hours: 24));
      final normal = TaskExecutionFlowHelper.buildSessionFinishDateTime(
        startedAt: start,
        finishTime: const TimeOfDay(hour: 2, minute: 0),
      );
      expect(normal.isBefore(start), isTrue);
    });

    test('actual overtime uses the finish calendar date beyond 24 hours', () {
      final start = DateTime(2026, 11, 6, 17);
      final finish = TaskExecutionFlowHelper.buildSessionFinishDateTime(
        startedAt: start,
        finishTime: const TimeOfDay(hour: 2, minute: 0),
        allowOvernight: true,
        referenceTime: DateTime(2026, 11, 8, 2),
      );
      expect(finish, DateTime(2026, 11, 8, 2));
      final hours = TaskExecutionFlowHelper.computeSessionHours(
        startTime: const TimeOfDay(hour: 17, minute: 0),
        finishTime: const TimeOfDay(hour: 2, minute: 0),
        breakDurationMinutes: 60,
        startedAt: start,
        finishedAt: finish,
      );
      expect(hours, 32);
      final normal = TaskExecutionFlowHelper.buildSessionFinishDateTime(
        startedAt: start,
        finishTime: const TimeOfDay(hour: 18, minute: 0),
        referenceTime: DateTime(2026, 11, 8, 18),
      );
      expect(normal, DateTime(2026, 11, 6, 18));
    });

    test(
      'anchors submit timestamps to the task date instead of device today',
      () {
        final dt = TaskExecutionFlowHelper.buildTaskDateTime(
          taskDate: '2026-05-20',
          time: const TimeOfDay(hour: 9, minute: 30),
        );

        expect(dt.year, 2026);
        expect(dt.month, 5);
        expect(dt.day, 20);
        expect(dt.hour, 9);
        expect(dt.minute, 30);
      },
    );

    test('computes realtime progress against total target hours', () {
      final progress = TaskExecutionFlowHelper.computeRealtimeProgressPercent(
        recordedWorkedHours: 8,
        currentSessionHours: 1,
        totalTargetHours: 10,
      );

      expect(progress, 90);
    });

    test('resolves non-final submit status to pending', () {
      expect(
        TaskExecutionFlowHelper.resolveSubmitStatus(
          selectedStatus: 'pending',
          progressPercent: 80,
        ),
        'pending',
      );
      expect(
        TaskExecutionFlowHelper.resolveSubmitStatus(
          selectedStatus: 'done',
          progressPercent: 100,
        ),
        'done',
      );
    });

    test('splits weekday work into normal and overtime hours', () {
      final breakdown = TaskExecutionFlowHelper.splitWorkedHours(
        taskDate: '2026-05-13',
        startTime: const TimeOfDay(hour: 8, minute: 0),
        finishTime: const TimeOfDay(hour: 18, minute: 0),
        breakDurationMinutes: 60,
      );

      expect(breakdown.normalHours, 8);
      expect(breakdown.overtimeHours, 1);
      expect(breakdown.totalWorkedHours, 9);
    });

    test('does not count overtime before 18:00 activation', () {
      final breakdown = TaskExecutionFlowHelper.splitWorkedHours(
        taskDate: '2026-05-16',
        startTime: const TimeOfDay(hour: 8, minute: 0),
        finishTime: const TimeOfDay(hour: 17, minute: 30),
        breakDurationMinutes: 60,
      );

      expect(breakdown.normalHours, 8.5);
      expect(breakdown.overtimeHours, 0);
      expect(breakdown.totalWorkedHours, 8.5);
    });

    test('counts overtime from 17:00 once work finishes at 18:00', () {
      final breakdown = TaskExecutionFlowHelper.splitWorkedHours(
        taskDate: '2026-05-16',
        startTime: const TimeOfDay(hour: 8, minute: 0),
        finishTime: const TimeOfDay(hour: 18, minute: 0),
        breakDurationMinutes: 60,
      );

      expect(breakdown.normalHours, 8);
      expect(breakdown.overtimeHours, 1);
      expect(breakdown.totalWorkedHours, 9);
    });
  });
}
