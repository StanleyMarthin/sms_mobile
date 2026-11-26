/*
Tujuan: Entity domain Job Plan untuk legacy plan dan read model Job Plan.
Caller: JobPlanRepository, JobPlanPage, JobPlanDetailPage, dan unit test.
Dependensi: Tidak ada.
Main Functions: JobPlan, CommandMetadata, id, scheduleTimeLabel.
Side Effects: Tidak ada; hanya struktur data dan getter.
*/
library;

class JobPlan {
  JobPlan({
    required this.planId,
    required this.coreId,
    required this.carId,
    required this.sourceType,
    required this.sourceRefId,
    required this.unitName,
    required this.panelName,
    required this.assignedDivision,
    required this.assignedUserId,
    required this.assignedTo,
    required this.description,
    required this.targetHours,
    required this.workDate,
    required this.startTime,
    required this.finishTime,
    required this.isOvertime,
    required this.deadline,
    required this.status,
    required this.note,
    this.sourceId,
    this.panelId,
    this.unitId,
    this.divisionId,
    this.countdownName,
    this.employeeId,
    this.employeeName,
    this.taskDate,
    this.startMinute,
    this.durationMinutes,
    this.approvalState,
    this.executionState,
    this.ledgerState,
    this.createdBy,
    this.version = 0,
    this.readSource,
    this.readOnly = false,
    this.createdAt,
    this.updatedAt,
    this.waitingFor,
    this.currentApproverType,
    this.accumulatedMinutes = 0,
    this.verifiedMinutes = 0,
    this.unverifiedMinutes = 0,
    this.actualStart,
    this.actualFinish,
    this.countdownTargetMinutes = 0,
    this.panelCustomNote,
    this.rejectNote,
    this.targetHoursAlias,
    this.remainingHoursAlias,
    this.progress = 0,
    this.totalActualHours = 0.0,
    this.monitoringHistory = const [],
    this.executionSegments = const [],
    this.activeSegmentStartedAt,
    this.executionNote,
    this.urgent = false,
    this.availableActions = const [],
  });

  final String planId;
  final String coreId;
  final String carId;
  final String sourceType;
  final String sourceRefId;
  final String? sourceId;
  final String unitName;
  final String panelName;
  final String? panelId;
  final String? unitId;
  final String? divisionId;
  final String? countdownName;
  final String assignedDivision;
  final String assignedUserId;
  final String assignedTo;
  final String? employeeId;
  final String? employeeName;
  final String description;
  final double targetHours;
  final String workDate;
  final String? taskDate;
  final String startTime;
  final String finishTime;
  final int? startMinute;
  final int? durationMinutes;
  final bool isOvertime;
  final bool urgent;
  final List<String> availableActions;

  bool allowsAction(String action) =>
      !readOnly && availableActions.contains(action);
  final String deadline;
  final String status;
  final String note;
  final String? approvalState;
  final String? executionState;
  final String? ledgerState;
  final String? createdBy;
  final int version;
  final String? readSource;
  final bool readOnly;
  final DateTime? createdAt;
  final DateTime? updatedAt;
  final String? waitingFor;
  final String? currentApproverType;
  final int accumulatedMinutes;
  final int verifiedMinutes;
  final int unverifiedMinutes;
  final String? actualStart;
  final String? actualFinish;
  final int countdownTargetMinutes;
  final String? panelCustomNote;
  final String? rejectNote;
  final String? targetHoursAlias;
  final String? remainingHoursAlias;
  final int progress;
  final double totalActualHours;
  final List<JobPlanMonitoringEntry> monitoringHistory;
  final List<JobPlanExecutionSegment> executionSegments;
  final String? activeSegmentStartedAt;
  final String? executionNote;

  String get id => planId;

  bool get hasOperationalPlanId => operationalPlanId.isNotEmpty;

  String get operationalPlanId {
    final value = planId.trim();
    if (value.isEmpty || value.toLowerCase() == 'pending') return '';
    return value;
  }

  String get resolvedSourceId {
    final explicit = sourceId?.trim() ?? '';
    if (explicit.isNotEmpty) return explicit;
    final ref = sourceRefId.trim();
    if (ref.isNotEmpty) return ref;
    return coreId;
  }

  String get resolvedCountdownName {
    final value = countdownName?.trim() ?? '';
    return value.isNotEmpty ? value : description;
  }

  String get resolvedEmployeeId {
    final value = employeeId?.trim() ?? '';
    return value.isNotEmpty ? value : assignedUserId;
  }

  String get resolvedEmployeeName {
    final value = employeeName?.trim() ?? '';
    return value.isNotEmpty ? value : assignedTo;
  }

  String get resolvedTaskDate {
    final value = taskDate?.trim() ?? '';
    return value.isNotEmpty ? value : workDate;
  }

  String get scheduleTimeLabel => '$startTime - $finishTime';

  String get actualTimeLabel {
    final start = _clockLabel(actualStart);
    final finish = _clockLabel(actualFinish);
    if (start.isEmpty && finish.isEmpty) return '-';
    if (start.isEmpty) return '- - $finish';
    if (finish.isEmpty) return '$start - -';
    return '$start - $finish';
  }

  JobPlan copyWith({
    String? unitName,
    String? panelName,
    String? assignedDivision,
    String? assignedTo,
    String? divisionId,
    String? unitId,
    String? employeeName,
  }) {
    return JobPlan(
      planId: planId,
      coreId: coreId,
      carId: carId,
      sourceType: sourceType,
      sourceId: sourceId,
      sourceRefId: sourceRefId,
      unitName: unitName ?? this.unitName,
      panelName: panelName ?? this.panelName,
      panelId: panelId,
      unitId: unitId ?? this.unitId,
      divisionId: divisionId ?? this.divisionId,
      countdownName: countdownName,
      assignedDivision: assignedDivision ?? this.assignedDivision,
      assignedUserId: assignedUserId,
      assignedTo: assignedTo ?? this.assignedTo,
      employeeId: employeeId,
      employeeName: employeeName ?? this.employeeName,
      description: description,
      targetHours: targetHours,
      workDate: workDate,
      taskDate: taskDate,
      startTime: startTime,
      finishTime: finishTime,
      startMinute: startMinute,
      durationMinutes: durationMinutes,
      isOvertime: isOvertime,
      deadline: deadline,
      status: status,
      note: note,
      approvalState: approvalState,
      executionState: executionState,
      ledgerState: ledgerState,
      createdBy: createdBy,
      version: version,
      readSource: readSource,
      readOnly: readOnly,
      createdAt: createdAt,
      updatedAt: updatedAt,
      waitingFor: waitingFor,
      currentApproverType: currentApproverType,
      accumulatedMinutes: accumulatedMinutes,
      verifiedMinutes: verifiedMinutes,
      unverifiedMinutes: unverifiedMinutes,
      actualStart: actualStart,
      actualFinish: actualFinish,
      countdownTargetMinutes: countdownTargetMinutes,
      panelCustomNote: panelCustomNote,
      rejectNote: rejectNote,
      targetHoursAlias: targetHoursAlias,
      remainingHoursAlias: remainingHoursAlias,
      progress: progress,
      totalActualHours: totalActualHours,
      monitoringHistory: monitoringHistory,
      executionSegments: executionSegments,
      activeSegmentStartedAt: activeSegmentStartedAt,
      executionNote: executionNote,
      urgent: urgent,
      availableActions: availableActions,
    );
  }

  static String _clockLabel(String? value) {
    final text = value?.trim() ?? '';
    if (text.isEmpty) return '';
    final parsed = DateTime.tryParse(text)?.toLocal();
    if (parsed != null) {
      return '${parsed.hour.toString().padLeft(2, '0')}:${parsed.minute.toString().padLeft(2, '0')}';
    }
    if (text.contains('T')) {
      final time = text.split('T').last;
      return time.length >= 5 ? time.substring(0, 5) : time;
    }
    return text.length >= 5 ? text.substring(0, 5) : text;
  }
}

class JobPlanExecutionSegment {
  const JobPlanExecutionSegment({
    required this.segmentId,
    required this.startedAt,
    required this.finishedAt,
    required this.workedMinutes,
    required this.breakMinutes,
    required this.closeReason,
  });
  final String segmentId;
  final String startedAt;
  final String finishedAt;
  final int workedMinutes;
  final int breakMinutes;
  final String closeReason;
}

class JobPlanMonitoringEntry {
  const JobPlanMonitoringEntry({
    required this.sequence,
    this.time,
    this.progress,
    this.note,
  });

  final int sequence;
  final String? time;
  final int? progress;
  final String? note;
}

class CommandMetadata {
  const CommandMetadata({
    required this.commandId,
    required this.expectedVersion,
  });

  final String commandId;
  final int expectedVersion;
}
