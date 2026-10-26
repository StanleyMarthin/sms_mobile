/*
Tujuan: Helper pemecahan log task execution untuk kebutuhan split normal vs overtime.
Caller: Modul job plan saat split jam kerja normal vs overtime pada draft plan.
Dependensi: TimeParser, CountdownHelper.
Main Functions: splitJobPlanItem.
Side Effects: Tidak ada; hanya transformasi data in-memory.
*/
import '../../../countdown/presentation/utils/countdown_helper.dart';

class TaskExecutionHelper {
  static int _parseMinutes(String value) {
    final parts = value.split(':');
    if (parts.length != 2) return 0;
    return (int.tryParse(parts[0]) ?? 0) * 60 + (int.tryParse(parts[1]) ?? 0);
  }

  static String _formatMinutes(int minutes) {
    final normalized = ((minutes % (24 * 60)) + (24 * 60)) % (24 * 60);
    return '${(normalized ~/ 60).toString().padLeft(2, '0')}:${(normalized % 60).toString().padLeft(2, '0')}';
  }

  static int _workMinutesBetween({
    required DateTime date,
    required int startMinutes,
    required int finishMinutes,
  }) {
    if (finishMinutes <= startMinutes) return 0;
    final breakStart = CountdownHelper.breakStartMinutesForDate(date);
    final breakEnd = breakStart + CountdownHelper.breakMinutesForDate(date);
    final breakOverlap =
        (finishMinutes < breakEnd ? finishMinutes : breakEnd) -
        (startMinutes > breakStart ? startMinutes : breakStart);
    return finishMinutes -
        startMinutes -
        breakOverlap.clamp(0, 24 * 60).toInt();
  }

  /// Splits a Job Plan draft item into Normal and Overtime if needed.
  static List<Map<String, dynamic>> splitJobPlanItem(
    Map<String, dynamic> item,
  ) {
    final targetHours = (item['targetHours'] as num?)?.toDouble() ?? 0.0;
    if (targetHours <= 0) return [item];
    final totalProjectHours =
        (item['totalProjectHours'] as num?)?.toDouble() ?? targetHours;
    final hasSeparatedProjectTarget =
        totalProjectHours > 0.0 && totalProjectHours > targetHours;

    final taskDate = DateTime.parse(item['taskDate'] as String);
    final startTimeStr = item['startTime'] as String;
    final finishTimeStr = item['finishTime'] as String;

    final startMins = _parseMinutes(startTimeStr);
    final finishMins = _parseMinutes(finishTimeStr);

    final threshold = CountdownHelper.normalThresholdForDate(taskDate);
    final thresholdMins = threshold.hour * 60 + threshold.minute;

    bool needsSplit = false;
    int splitMins = finishMins;

    // Time-based split
    if (!hasSeparatedProjectTarget && finishMins > thresholdMins) {
      if (startMins < thresholdMins) {
        needsSplit = true;
        splitMins = thresholdMins;
      } else {
        // Already OT
        return [Map<String, dynamic>.from(item)..['isOvertime'] = true];
      }
    }

    if (!needsSplit || splitMins >= finishMins) {
      return [item];
    }

    final normalHours =
        _workMinutesBetween(
          date: taskDate,
          startMinutes: startMins,
          finishMinutes: splitMins,
        ) /
        60.0;
    final otHours = targetHours - normalHours;

    if (normalHours <= 0 || otHours <= 0) {
      return [item];
    }

    final normalItem = Map<String, dynamic>.from(item)
      ..['targetHours'] = normalHours
      ..['finishTime'] = _formatMinutes(splitMins)
      ..['isOvertime'] = false;

    final otItem = Map<String, dynamic>.from(item)
      ..['draftItemId'] = '${item['draftItemId']}_ot'
      ..['targetHours'] = otHours
      ..['startTime'] = normalItem['finishTime']
      ..['finishTime'] = finishTimeStr
      ..['isOvertime'] = true;

    return [normalItem, otItem];
  }
}
