/*
Tujuan: Entity domain task execution operator untuk menentukan state start, progress, submit, dan selesai.
Caller: TaskBloc, TaskListPage, TaskCard, dan use case task execution.
Dependensi: Equatable.
Main Functions: planId, canStart, isMonitoringLocked, isInProgress, isCompleted, mobileExecutionState.
Side Effects: Tidak ada; hanya komputasi state bisnis in-memory.
*/
library;

import 'package:equatable/equatable.dart';

class TaskExecutionSegment extends Equatable {
  final String segmentId;
  final String startedAt;
  final String? finishedAt;
  final int breakMinutes;
  final int workedMinutes;
  final String? closeReason;

  const TaskExecutionSegment({
    required this.segmentId,
    required this.startedAt,
    this.finishedAt,
    this.breakMinutes = 0,
    this.workedMinutes = 0,
    this.closeReason,
  });

  @override
  List<Object?> get props => [
    segmentId,
    startedAt,
    finishedAt,
    breakMinutes,
    workedMinutes,
    closeReason,
  ];
}

/// Represents a mechanic's daily task assignment from SM Restoration ERP.
///
/// This task appears on the mechanic's dashboard for the current day and combines:
/// 1. Daily assignment info (plandaily_id, assigned date, daily hours)
/// 2. Core job details (what to do, which panel, which car)
/// 3. Lock status (can the mechanic start work?)
///
/// Properties are mapped from ERD tables:
/// - **plandailyId** (trx_jobdesc_plandaily.id): Unique daily assignment ID
/// - **coreId** (trx_jobdesc_core.id): The underlying core job
/// - **carId** (cars.id): Which unit/project this is for
/// - **unitName** (cars.unit_name): Human-readable car identification
/// - **panelName** (master_panels.name): Physical location (e.g., "Fender Kiri")
/// - **jobName** (master_job_types.job_name): What to do (e.g., "Spray cat")
/// - **divisionName** (sm_divisi.name): Division (e.g., "BODY PAINT")
/// - **status** (trx_jobdesc_core.status): Job execution status
/// - **isPanelLocked** (trx_car_panel_status.is_locked): CRITICAL - panel lock status
/// - **dailyTargetHours**: Expected hours for today
/// - **targetHoursRevised**: Total hours allocated (from contract + extensions)
/// - **remainingHours**: Hours still needed to complete job
/// - **taskDate**: Date of this assignment
class TaskEntity extends Equatable {
  /// Unique identifier for this daily assignment record.
  /// From: trx_jobdesc_plandaily.id
  /// Example: "550e8400-e29b-41d4-a716-446655440001"
  final String plandailyId;

  /// The underlying core job this daily assignment is based on.
  /// From: trx_jobdesc_core.id
  final String coreId;

  /// Which car/unit this job is for.
  /// From: cars.id
  final String carId;

  /// Human-readable car identification.
  /// From: cars.unit_name
  /// Example: "Nissan Datsun 1975"
  final String unitName;

  /// Physical panel/location being worked on.
  /// From: master_panels.name
  /// Example: "Fender Kiri", "Pintu Supir", "Ruang Mesin"
  final String panelName;

  /// Type of job to be performed.
  /// From: master_job_types.job_name
  /// Example: "Spray cat", "Sanding", "Fitting", "Turunkan Mesin"
  final String jobName;

  /// Division responsible for this work.
  /// From: sm_divisi.name
  /// Example: "BODY PAINT", "MECHANIC", "BODY WORK"
  final String divisionName;

  /// Current status of the core job.
  /// From: trx_jobdesc_core.status
  /// Valid values: "PROSES", "QC_READY", "DONE"
  final String status;

  /// **CRITICAL BUSINESS RULE #1**: Panel lock status
  /// From: trx_car_panel_status.is_locked
  /// - true: Panel is locked by another mechanic/division → "Start" button DISABLED
  /// - false: Panel is available → "Start" button ENABLED (if status == 'PROSES')
  /// This is the key validation preventing concurrent work on same panel.
  final bool isPanelLocked;

  /// Hours allocated for today's work.
  /// From: trx_jobdesc_plandaily.daily_target_hours
  /// Example: 8.0 hours
  final double dailyTargetHours;

  /// Total hours allocated from contract + all extensions.
  /// From: trx_jobdesc_core.target_hours_revised
  /// Example: 40.0 hours (initial 30 + extension 10)
  final double targetHoursRevised;

  /// Remaining hours to complete the full job.
  /// From: trx_jobdesc_core.remaining_hours
  /// Calculated as: target_hours_revised - total_actual_hours
  /// Example: 15.0 hours left
  final double remainingHours;

  /// Date this assignment was created.
  /// From: trx_jobdesc_plandaily.task_date
  /// ISO 8601 format: "2026-02-20"
  final String taskDate;

  /// Planned start time for this task.
  /// Example: "08:00"
  final String startTime;

  /// Planned finish time for this task.
  /// Example: "16:00"
  final String targetFinishTime;

  /// ISO 8601 formatted timestamp when this plandaily was created.
  /// From: trx_jobdesc_plandaily.created_at
  final String createdAt;

  /// ISO 8601 formatted timestamp when mechanic started work.
  /// From: trx_jobdesc_actual.start_time (first log for this plandaily)
  /// Null if work hasn't started yet.
  final String? startedAt;
  final String? activeSegmentStartedAt;

  /// ISO 8601 formatted timestamp when mechanic finished work.
  /// From: trx_jobdesc_actual.finish_time (last completed log)
  /// Null if work is still in progress or not started.
  final String? completedAt;

  /// Task category from trx_jobdesc_core.task_category.
  /// Valid values: "MAIN", "ADDITIONAL", "WO", "WOV"
  final String taskCategory;

  /// Detailed task description from trx_jobdesc_core.job_description.
  final String jobDescription;

  /// Optional instruction / note for the mechanic.
  /// From: trx_jobdesc_plandaily.note
  final String? instruction;

  /// Name of the mechanic who currently holds the panel lock.
  /// Null if panel is not locked or locked by the current user.
  final String? lockedByName;

  /// Owner / customer name from cars table.
  /// From: cars.owner_name
  /// Example: "Mr. JAMES", "Mr. SILMY"
  final String ownerName;

  /// Total actual hours accumulated across all days.
  /// From: trx_jobdesc_core.total_actual_hours
  final double totalActualHours;

  /// Progress explicitly submitted by operator, when backend provides it.
  final double? submittedProgressPercent;
  final String? executionNote;
  final List<TaskExecutionSegment> executionSegments;
  final bool isTechnical;
  final List<String> photosBefore;
  final List<String> photosProcess;
  final List<String> photosAfter;

  /// True after OP has submitted at least one monitoring/progress record.
  /// Once set, OP can no longer reopen or resubmit this task from the mobile flow.
  final bool hasMonitoringRecord;

  /// Indicates if this task is a rework
  final bool isRework;

  /// Indicates if this task was performed during overtime
  final bool isOvertime;

  /// Indicates if this task is marked as priority
  final bool isPriority;

  /// Job Plan V2 semantic fields. Null means legacy task payload.
  final String? approvalState;
  final String? executionState;
  final String? ledgerState;
  final int? version;
  final int accumulatedMinutes;
  final int verifiedMinutes;
  final bool projectionReady;
  final int? executionBudgetMinutes;
  final String? executionDeadline;
  final String? continuationOf;
  final String? replacedByPlanId;

  const TaskEntity({
    required this.plandailyId,
    required this.coreId,
    required this.carId,
    required this.unitName,
    required this.panelName,
    required this.jobName,
    required this.divisionName,
    required this.status,
    required this.isPanelLocked,
    required this.dailyTargetHours,
    required this.targetHoursRevised,
    required this.remainingHours,
    required this.taskDate,
    this.startTime = '08:00',
    this.targetFinishTime = '16:00',
    required this.createdAt,
    this.startedAt,
    this.activeSegmentStartedAt,
    this.completedAt,
    required this.taskCategory,
    required this.jobDescription,
    this.instruction,
    this.lockedByName,
    required this.ownerName,
    required this.totalActualHours,
    this.submittedProgressPercent,
    this.executionNote,
    this.executionSegments = const [],
    this.isTechnical = true,
    this.photosBefore = const [],
    this.photosProcess = const [],
    this.photosAfter = const [],
    this.hasMonitoringRecord = false,
    this.isRework = false,
    this.isOvertime = false,
    this.isPriority = false,
    this.approvalState,
    this.executionState,
    this.ledgerState,
    this.version,
    this.accumulatedMinutes = 0,
    this.verifiedMinutes = 0,
    this.projectionReady = false,
    this.executionBudgetMinutes,
    this.executionDeadline,
    this.continuationOf,
    this.replacedByPlanId,
  });

  String get planId => plandailyId;

  bool get hasStarted =>
      startedAt != null ||
      executionSegments.isNotEmpty ||
      accumulatedMinutes > 0;

  bool get isV2 =>
      approvalState != null || executionState != null || ledgerState != null;

  int get unverifiedMinutes =>
      (accumulatedMinutes - verifiedMinutes).clamp(0, accumulatedMinutes);

  double get executionWorkedHours {
    final activeStart = isInProgress
        ? DateTime.tryParse(activeSegmentStartedAt ?? '')
        : null;
    final activeSeconds = activeStart == null
        ? 0
        : DateTime.now()
              .difference(activeStart)
              .inSeconds
              .clamp(0, double.maxFinite);
    return accumulatedMinutes / 60 + activeSeconds / 3600;
  }

  bool get _jobProgressComplete =>
      submittedProgressPercent == 100 ||
      (submittedProgressPercent == null &&
          {
            'READY_QC',
            'QC_READY',
            'DONE',
          }.contains(status.trim().toUpperCase()));

  bool get isCancelled =>
      {'CANCEL', 'CANCELLED'}.contains(status.trim().toUpperCase());

  String get mobileExecutionState {
    if (replacedByPlanId != null) return 'REPLACED';
    if (isCancelled) return 'CANCEL';
    if (!isV2) return status.trim().toUpperCase();
    final execution = executionState?.trim().toUpperCase();
    final ledger = ledgerState?.trim().toUpperCase();
    if (execution == 'RUNNING') return 'RUNNING';
    if (execution == 'HOLD') return 'HOLD';
    if (execution == 'FINISHED_PENDING_VALIDATION') {
      return 'WAITING_VALIDATION';
    }
    if (execution == 'VALIDATED' && ledger == 'FINALIZED') {
      return _jobProgressComplete ? 'WAITING_QC' : 'SESSION_CLOSED';
    }
    if (approvalState?.trim().toUpperCase() == 'APPROVED') {
      return projectionReady ? 'APPROVED' : 'SYNCING';
    }
    return approvalState?.trim().toUpperCase() ?? 'ON_PROGRESS';
  }

  String get mobileExecutionLabel => switch (mobileExecutionState) {
    'REPLACED' => 'Pending · Diganti',
    'APPROVED' => 'Siap',
    'RUNNING' => 'Berjalan',
    'HOLD' => hasStarted ? 'Jeda' : 'Pending',
    'WAITING_VALIDATION' => 'Menunggu KD',
    'WAITING_QC' => 'Menunggu QC',
    'SESSION_CLOSED' => 'Sesi ditutup',
    'DONE' => 'Selesai',
    'CANCEL' => 'Dibatalkan',
    'SYNCING' => 'Sinkron',
    _ => mobileExecutionState,
  };

  // Resume memakai state canonical; projection hanya wajib untuk start pertama.
  bool get canResume =>
      replacedByPlanId == null &&
      !isCancelled &&
      isV2 &&
      approvalState?.trim().toUpperCase() == 'APPROVED' &&
      executionState?.trim().toUpperCase() == 'HOLD';

  bool get canStart {
    return replacedByPlanId == null &&
        isV2 &&
        !isCancelled &&
        approvalState?.trim().toUpperCase() == 'APPROVED' &&
        executionState?.trim().toUpperCase() == 'NOT_STARTED' &&
        projectionReady;
  }

  /// Returns true when at least one execution session has been closed/submitted.
  bool get hasClosedExecutionSession =>
      completedAt != null && completedAt!.trim().isNotEmpty;

  /// Returns true when OP has already submitted the monitoring form.
  /// Ini mengunci kartu agar tidak bisa di-klik "Selesaikan" lagi
  /// sampai sesi pengerjaan berikutnya dimulai.
  bool get isMonitoringLocked => isV2
      ? {
          'FINISHED_PENDING_VALIDATION',
          'VALIDATED',
        }.contains(executionState?.trim().toUpperCase())
      : hasMonitoringRecord || hasClosedExecutionSession;

  /// Returns true if work has started on this task.
  bool get isInProgress {
    return isV2 &&
        !isCancelled &&
        executionState?.trim().toUpperCase() == 'RUNNING';
  }

  /// Returns true if work has been completed (status is terminal).
  /// Note: completedAt != null does NOT mean completed — a task can have
  /// a finish_time from a submitted session but still need more work (< 100%).
  bool get isCompleted {
    if (isCancelled) return true;
    if (isV2) {
      return executionState?.trim().toUpperCase() == 'VALIDATED' &&
          _jobProgressComplete;
    }
    final normalizedStatus = status.trim().toUpperCase();
    final noRemainingWork = remainingHours <= 0.0001;
    return normalizedStatus == 'READY_QC' ||
        normalizedStatus == 'DONE' ||
        normalizedStatus == 'CANCEL' ||
        normalizedStatus == 'SUBMITTED' ||
        noRemainingWork;
  }

  /// Returns progress percentage based on target hours.
  /// Returns progress percentage as double (0-100).
  /// Calculated as: (targetHoursRevised - remainingHours) / targetHoursRevised * 100
  /// If target is 0, returns 0%
  double get progressPercent {
    final submittedProgress = submittedProgressPercent;
    if (submittedProgress != null) {
      return submittedProgress.clamp(0.0, 100.0);
    }
    if (targetHoursRevised <= 0) return 0;
    final hoursUsed = targetHoursRevised - remainingHours;
    return (hoursUsed / targetHoursRevised) * 100;
  }

  /// Returns hours used so far.
  /// Calculated as: targetHoursRevised - remainingHours
  double get hoursUsed {
    final plannedUsed = targetHoursRevised - remainingHours;
    if (plannedUsed > 0) return plannedUsed;
    if (totalActualHours > 0) return totalActualHours;
    return plannedUsed.clamp(0.0, double.infinity);
  }

  /// Compares all properties for equality.
  /// This is critical for BLoC state comparisons and UI rebuilds.
  @override
  List<Object?> get props => [
    plandailyId,
    coreId,
    carId,
    unitName,
    panelName,
    jobName,
    divisionName,
    status,
    isPanelLocked,
    dailyTargetHours,
    targetHoursRevised,
    remainingHours,
    taskDate,
    startTime,
    targetFinishTime,
    createdAt,
    startedAt,
    activeSegmentStartedAt,
    completedAt,
    taskCategory,
    jobDescription,
    instruction,
    lockedByName,
    ownerName,
    totalActualHours,
    submittedProgressPercent,
    executionNote,
    executionSegments,
    isTechnical,
    photosBefore,
    photosProcess,
    photosAfter,
    hasMonitoringRecord,
    isRework,
    isOvertime,
    isPriority,
    approvalState,
    executionState,
    ledgerState,
    version,
    accumulatedMinutes,
    verifiedMinutes,
    projectionReady,
    executionBudgetMinutes,
    executionDeadline,
    continuationOf,
    replacedByPlanId,
  ];
}
