/*
Tujuan: Model parser kontrak read-only Job Plan dari backend.
Caller: JobPlanRepositoryImpl dan test model V2.
Dependensi: JobPlan entity.
Main Functions: JobPlanApiModel.fromJson, toEntity.
Side Effects: Tidak ada.
*/
library;

import '../../domain/entities/job_plan.dart';

class JobPlanApiModel {
  const JobPlanApiModel({required this.json});

  factory JobPlanApiModel.fromJson(Map<String, dynamic> json) {
    return JobPlanApiModel(json: json);
  }

  final Map<String, dynamic> json;

  JobPlan toEntity() {
    final planId = _string([
      'planId',
      'plan_id',
      'jobPlanId',
      'job_plan_id',
      'operationalPlanId',
      'operational_plan_id',
      'id',
    ]);
    final coreId = _string(['coreId', 'core_id']);
    final employeeId = _string([
      'employeeId',
      'employee_id',
      'assignedUserId',
      'assigned_user_id',
    ]);
    final employeeName = _string([
      'employeeName',
      'employee_name',
      'assignedUserName',
      'assignedTo',
    ]);
    final taskDate = _string(['taskDate', 'task_date', 'workDate']);
    final startMinute =
        _int('startMinute', 'plannedStartMinute', 'planned_start_minute') ?? 0;
    final durationMinutes =
        _int('durationMinutes', 'plannedWorkMinutes', 'planned_work_minutes') ??
        _durationFromFinish(startMinute) ??
        (_hours('dailyTargetHours', 'targetHours') * 60).round();
    final startTime = _minuteLabel(startMinute);
    final finishTime = _minuteLabel(startMinute + durationMinutes);
    final description = _string([
      'countdownName',
      'countdown_name',
      'jobdescription',
      'description',
    ]);

    return JobPlan(
      planId: planId,
      coreId: coreId,
      carId: _string(['unitId', 'unit_id', 'carId', 'car_id']),
      sourceType: _string(['sourceType', 'source_type'], fallback: 'COUNTDOWN'),
      sourceId: _string(['sourceId', 'source_id'], fallback: coreId),
      sourceRefId: _string(['sourceRefId', 'source_ref_id'], fallback: coreId),
      unitName: _string(['unitName', 'unit_name']),
      panelName: _string(['panelName', 'panel_name']),
      panelId: _string(['panelId', 'panel_id']),
      unitId: _string(['unitId', 'unit_id', 'carId', 'car_id']),
      divisionId: _string(['divisionId', 'division_id']),
      countdownName: description,
      assignedDivision: _string(['divisionName', 'division_name']),
      assignedUserId: employeeId,
      assignedTo: employeeName,
      employeeId: employeeId,
      employeeName: employeeName,
      description: description,
      targetHours: durationMinutes / 60,
      workDate: taskDate,
      taskDate: taskDate,
      startTime: startTime,
      finishTime: finishTime,
      startMinute: startMinute,
      durationMinutes: durationMinutes,
      isOvertime: _bool('isOvertime', 'is_overtime'),
      urgent: _bool('urgent', 'isUrgent'),
      availableActions:
          (json['availableActions'] ?? json['available_actions']) is List
          ? List<String>.unmodifiable(
              (json['availableActions'] ?? json['available_actions'] as List)
                  .whereType<String>(),
            )
          : const [],
      deadline: _string(['deadline'], fallback: taskDate),
      status: _string([
        'legacy_status',
        'legacyStatus',
        'status',
        'approvalState',
        'approval_state',
      ]).toUpperCase(),
      approvalState: _string(['approvalState', 'approval_state']).toUpperCase(),
      executionState: _string([
        'executionState',
        'execution_state',
      ]).toUpperCase(),
      ledgerState: _string(['ledgerState', 'ledger_state']).toUpperCase(),
      createdBy: _string(['createdBy', 'created_by']),
      version: _int('version') ?? 0,
      readSource: _string(['source']),
      readOnly: _bool('readOnly', 'read_only'),
      createdAt: DateTime.tryParse(_string(['createdAt', 'created_at'])),
      updatedAt: DateTime.tryParse(_string(['updatedAt', 'updated_at'])),
      waitingFor: _string(['waitingFor', 'waiting_for']),
      currentApproverType: _string([
        'currentApproverType',
        'current_approver_type',
      ]),
      accumulatedMinutes:
          _int('accumulatedMinutes', 'accumulated_work_minutes') ?? 0,
      verifiedMinutes:
          _int(
            'verifiedMinutes',
            'persisted_work_minutes',
            'verified_minutes',
          ) ??
          0,
      unverifiedMinutes:
          _int(
            'unverifiedMinutes',
            'unverified_work_minutes',
            'unverifiedWorkMinutes',
          ) ??
          0,
      actualStart: _string(['actualStart', 'actual_start', 'actualStartTime']),
      actualFinish: _string([
        'actualFinish',
        'actual_finish',
        'actualFinishTime',
      ]),
      countdownTargetMinutes:
          _int(
            'countdownTargetMinutes',
            'countdown_target_minutes',
            'targetMinutes',
          ) ??
          0,
      progress:
          _int('progressPercent', 'progress_percent') ??
          _int('progress', 'actual_progress_percent', 'progressSeen') ??
          0,
      monitoringHistory: _monitoringHistory(),
      executionSegments: _executionSegments(),
      activeSegmentStartedAt: _string([
        'activeSegmentStartedAt',
        'active_segment_started_at',
      ]),
      executionNote: _string(['executionNote', 'execution_note']),
      note: _string(['note']),
    );
  }

  List<JobPlanMonitoringEntry> _monitoringHistory() {
    final raw = json['monitoringHistory'] ?? json['monitoring_history'];
    if (raw is! List) return const [];
    final entries = <JobPlanMonitoringEntry>[];
    for (final item in raw.whereType<Map>()) {
      entries.add(
        JobPlanMonitoringEntry(
          sequence: _readInt(item['sequence']) ?? entries.length + 1,
          time: item['time']?.toString(),
          progress: _readInt(item['progress']),
          note: item['note']?.toString(),
        ),
      );
    }
    return entries;
  }

  List<JobPlanExecutionSegment> _executionSegments() {
    final raw = json['executionSegments'] ?? json['execution_segments'];
    if (raw is! List) return const [];
    return List.unmodifiable(
      raw.whereType<Map>().map(
        (item) => JobPlanExecutionSegment(
          segmentId: '${item['segmentId'] ?? item['segment_id'] ?? ''}',
          startedAt: '${item['startedAt'] ?? item['started_at'] ?? ''}',
          finishedAt: '${item['finishedAt'] ?? item['finished_at'] ?? ''}',
          workedMinutes:
              _readInt(item['workedMinutes'] ?? item['worked_minutes']) ?? 0,
          breakMinutes:
              _readInt(item['breakMinutes'] ?? item['break_minutes']) ?? 0,
          closeReason: '${item['closeReason'] ?? item['close_reason'] ?? ''}',
        ),
      ),
    );
  }

  String _string(List<String> keys, {String fallback = ''}) {
    for (final key in keys) {
      final value = json[key];
      final text = value?.toString().trim() ?? '';
      if (text.isNotEmpty && text.toLowerCase() != 'null') return text;
    }
    return fallback;
  }

  int? _int(String first, [String? second, String? third]) {
    for (final key in [
      first,
      if (second != null) second,
      if (third != null) third,
    ]) {
      final value = json[key];
      if (value is num) return value.round();
      final parsed = int.tryParse(value?.toString() ?? '');
      if (parsed != null) return parsed;
    }
    return null;
  }

  int? _readInt(Object? value) {
    if (value is num) return value.round();
    return int.tryParse(value?.toString() ?? '');
  }

  double _hours(String first, String second) {
    for (final key in [first, second]) {
      final value = json[key];
      if (value is num) return value.toDouble();
      final parsed = double.tryParse(value?.toString() ?? '');
      if (parsed != null) return parsed;
    }
    return 0;
  }

  bool _bool(String first, String second) {
    final value = json[first] ?? json[second];
    if (value is bool) return value;
    if (value is num) return value == 1;
    return value?.toString().toLowerCase() == 'true';
  }

  int? _durationFromFinish(int startMinute) {
    final finish = _int(
      'finishMinute',
      'plannedFinishMinute',
      'planned_finish_minute',
    );
    if (finish == null || finish <= startMinute) return null;
    return finish - startMinute;
  }

  String _minuteLabel(int minute) {
    final normalized = minute.clamp(0, 24 * 60);
    final h = '${normalized ~/ 60}'.padLeft(2, '0');
    final m = '${normalized % 60}'.padLeft(2, '0');
    return '$h:$m';
  }
}
