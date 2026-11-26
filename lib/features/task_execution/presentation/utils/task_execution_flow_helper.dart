/*
Tujuan: Utilitas flow task execution untuk kalkulasi progress kumulatif, anchor tanggal submit, dan breakdown normal vs overtime.
Caller: TaskExecutionSheet, unit test task execution, dan flow submit operator.
Dependensi: material.dart, CountdownHelper.
Main Functions: buildTaskDateTime, buildSessionFinishDateTime, computeSessionHours, computeRealtimeProgressPercent, resolveSubmitStatus, splitWorkedHours.
Side Effects: Tidak ada; seluruh fungsi bersifat pure/in-memory.
*/
import 'package:flutter/material.dart';

class TaskExecutionWorkedHoursBreakdown {
  TaskExecutionWorkedHoursBreakdown({
    required this.normalHours,
    required this.overtimeHours,
    required this.totalWorkedHours,
  });

  final double normalHours;
  final double overtimeHours;
  final double totalWorkedHours;
}

class TaskExecutionFlowHelper {
  TaskExecutionFlowHelper._();

  static DateTime buildTaskDateTime({
    required String taskDate,
    required TimeOfDay time,
  }) {
    final parsedTaskDate = DateTime.tryParse(taskDate);
    final anchor = parsedTaskDate ?? DateTime.now();
    return DateTime(
      anchor.year,
      anchor.month,
      anchor.day,
      time.hour,
      time.minute,
    );
  }

  static DateTime buildSessionFinishDateTime({
    required DateTime startedAt,
    required TimeOfDay finishTime,
    bool allowOvernight = false,
    DateTime? referenceTime,
  }) {
    final anchor = allowOvernight && referenceTime != null
        ? referenceTime
        : startedAt;
    final finish = DateTime(
      anchor.year,
      anchor.month,
      anchor.day,
      finishTime.hour,
      finishTime.minute,
    );
    return finish;
  }

  static double computeSessionHours({
    required TimeOfDay startTime,
    required TimeOfDay finishTime,
    required int breakDurationMinutes,
    DateTime? startedAt,
    DateTime? finishedAt,
  }) {
    if (startedAt != null && finishedAt != null) {
      final minutes =
          finishedAt.difference(startedAt).inMinutes - breakDurationMinutes;
      return minutes.clamp(0, double.maxFinite) / 60.0;
    }
    final startMinutes = (startTime.hour * 60) + startTime.minute;
    var finishMinutes = (finishTime.hour * 60) + finishTime.minute;
    if (finishMinutes <= startMinutes) {
      finishMinutes += 24 * 60;
    }

    final workedMinutes = (finishMinutes - startMinutes - breakDurationMinutes)
        .clamp(0, 24 * 60);
    return workedMinutes / 60.0;
  }

  static double computeRealtimeProgressPercent({
    required double recordedWorkedHours,
    required double currentSessionHours,
    required double totalTargetHours,
  }) {
    if (totalTargetHours <= 0) return 0.0;
    final totalWorkedHours = (recordedWorkedHours + currentSessionHours).clamp(
      0.0,
      totalTargetHours,
    );
    return (((totalWorkedHours / totalTargetHours) * 100).clamp(
      0.0,
      100.0,
    )).toDouble();
  }

  static String resolveSubmitStatus({
    required String selectedStatus,
    required double progressPercent,
  }) {
    if (selectedStatus.trim().toLowerCase() == 'done' ||
        progressPercent >= 100) {
      return 'done';
    }
    if (selectedStatus.trim().toLowerCase() == 'on_progress') {
      return 'on_progress';
    }
    return 'pending';
  }

  static TaskExecutionWorkedHoursBreakdown splitWorkedHours({
    required String taskDate,
    required TimeOfDay startTime,
    required TimeOfDay finishTime,
    required int breakDurationMinutes,
  }) {
    final startDt = buildTaskDateTime(taskDate: taskDate, time: startTime);
    var finishDt = buildTaskDateTime(taskDate: taskDate, time: finishTime);
    if (!finishDt.isAfter(startDt)) {
      finishDt = finishDt.add(Duration(days: 1));
    }

    final totalWorkedHours = computeSessionHours(
      startTime: startTime,
      finishTime: finishTime,
      breakDurationMinutes: breakDurationMinutes,
    );
    if (totalWorkedHours <= 0) {
      return TaskExecutionWorkedHoursBreakdown(
        normalHours: 0,
        overtimeHours: 0,
        totalWorkedHours: 0,
      );
    }

    final activationDt = DateTime(
      startDt.year,
      startDt.month,
      startDt.day,
      18,
      0,
    );

    if (finishDt.isBefore(activationDt)) {
      return TaskExecutionWorkedHoursBreakdown(
        normalHours: totalWorkedHours,
        overtimeHours: 0,
        totalWorkedHours: totalWorkedHours,
      );
    }

    final overtimeStartDt = DateTime(
      startDt.year,
      startDt.month,
      startDt.day,
      17,
      0,
    );

    if (!overtimeStartDt.isAfter(startDt)) {
      return TaskExecutionWorkedHoursBreakdown(
        normalHours: 0,
        overtimeHours: totalWorkedHours,
        totalWorkedHours: totalWorkedHours,
      );
    }

    final totalWorkedMinutes = (totalWorkedHours * 60).round();
    final overtimeMinutes = finishDt
        .difference(overtimeStartDt)
        .inMinutes
        .clamp(0, totalWorkedMinutes);
    final normalMinutes = (totalWorkedMinutes - overtimeMinutes).clamp(
      0,
      totalWorkedMinutes,
    );

    return TaskExecutionWorkedHoursBreakdown(
      normalHours: normalMinutes / 60.0,
      overtimeHours: overtimeMinutes / 60.0,
      totalWorkedHours: totalWorkedHours,
    );
  }
}
