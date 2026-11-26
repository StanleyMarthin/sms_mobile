/*
Tujuan: Implementasi repository Job Plan untuk mapping legacy dan read model V2.
Caller: DI, JobPlanPage, JobPlanDetailPage, JobPlanList.
Dependensi: JobPlanDataSource, JobPlan, JobPlanApiModel, Failure helper.
Main Functions: getPlans, browsePlans, getOperationalPlan, listOperationalPlans.
Side Effects: Delegasi HTTP/mock melalui datasource.
*/
library;

import 'package:fpdart/fpdart.dart' as fp;
import 'package:sm_system/core/errors/failures.dart';
import 'package:sm_system/core/errors/error_message.dart';
import '../../domain/entities/job_plan.dart';
import '../../domain/entities/job_plan_options.dart';
import '../../domain/repositories/job_plan_repository.dart';
import '../datasources/job_plan_datasource.dart';
import '../models/job_plan_api_model.dart';

class JobPlanRepositoryImpl implements JobPlanRepository {
  JobPlanRepositoryImpl({required this.dataSource});

  final JobPlanDataSource dataSource;

  @override
  Future<List<JobPlan>> getPlans() async {
    final plans = await dataSource.getPlans();
    return plans.map(_mapPlan).toList();
  }

  @override
  Future<fp.Either<Failure, List<JobPlan>>> getApprovalQueue({
    String? divisionId,
    String? unitId,
    String? taskDate,
    int limit = 100,
    int offset = 0,
  }) async {
    try {
      final results = await dataSource.getApprovalQueue(
        divisionId: divisionId,
        unitId: unitId,
        taskDate: taskDate,
        limit: limit,
        offset: offset,
      );
      return fp.Right(results.map(_mapPlan).toList());
    } catch (e) {
      return fp.Left(
        ServerFailure(
          message: friendlyMessage(e, fallback: 'Gagal memuat data'),
        ),
      );
    }
  }

  @override
  Future<fp.Either<Failure, Map<String, dynamic>>> getApprovalRaw({
    String? divisionId,
    String? unitId,
    String? taskDate,
    int limit = 100,
    int offset = 0,
  }) async {
    try {
      final raw = await dataSource.getApprovalRaw(
        divisionId: divisionId,
        unitId: unitId,
        taskDate: taskDate,
        limit: limit,
        offset: offset,
      );
      return fp.Right(raw);
    } catch (e) {
      return fp.Left(
        ServerFailure(
          message: friendlyMessage(e, fallback: 'Gagal memuat data'),
        ),
      );
    }
  }

  @override
  Future<Map<String, List<Map<String, dynamic>>>> getDropdowns({
    String? divisionId,
    String? carId,
    String? searchUser,
    int userLimit = 200,
  }) {
    return dataSource.getDropdowns(
      divisionId: divisionId,
      carId: carId,
      searchUser: searchUser,
      userLimit: userLimit,
    );
  }

  @override
  Future<List<Map<String, dynamic>>> getDropdownUsers({
    required String divisionId,
    String? search,
    int limit = 200,
  }) {
    return dataSource.getDropdownUsers(
      divisionId: divisionId,
      search: search,
      limit: limit,
    );
  }

  @override
  Future<fp.Either<Failure, List<JobPlan>>> browsePlans({
    String? divisionId,
    String? unitId,
    String? role,
    String? taskDate,
    int limit = 100,
    int offset = 0,
  }) async {
    try {
      final maps = await dataSource.browsePlans(
        divisionId: divisionId,
        unitId: unitId,
        role: role,
        taskDate: taskDate,
        limit: limit,
        offset: offset,
      );
      return fp.Right(maps.map(_mapPlan).toList());
    } catch (e) {
      return fp.Left(
        ServerFailure(
          message: friendlyMessage(e, fallback: 'Gagal memuat data'),
        ),
      );
    }
  }

  @override
  Future<JobPlan> getOperationalPlan(String planId) async {
    final item = await dataSource.getOperationalPlan(planId);
    return JobPlanApiModel.fromJson(item).toEntity();
  }

  @override
  Future<List<JobPlan>> listOperationalPlans({
    String view = "browse",
    int page = 1,
    int limit = 20,
    String? unitId,
    String? employeeId,
    String? date,
    String? divisionId,
    String? approvalState,
    String? executionState,
  }) async {
    final items = await dataSource.listOperationalPlans(
      view: view,
      page: page,
      limit: limit,
      unitId: unitId,
      employeeId: employeeId,
      date: date,
      divisionId: divisionId,
      approvalState: approvalState,
      executionState: executionState,
    );
    return items
        .map((item) => JobPlanApiModel.fromJson(item).toEntity())
        .toList();
  }

  @override
  Future<JobPlan> createCountdownPlan({
    required String coreId,
    required String employeeId,
    required String taskDate,
    required int plannedStartMinute,
    required int plannedWorkMinutes,
    required String jobDescription,
    required String commandId,
    bool isPriority = false,
    bool isRework = false,
  }) async {
    final item = await dataSource.createCountdownPlan(
      coreId: coreId,
      employeeId: employeeId,
      taskDate: taskDate,
      plannedStartMinute: plannedStartMinute,
      plannedWorkMinutes: plannedWorkMinutes,
      jobDescription: jobDescription,
      commandId: commandId,
      isPriority: isPriority,
      isRework: isRework,
    );
    return JobPlanApiModel.fromJson(item).toEntity();
  }

  @override
  Future<JobPlan> mutateApproval({
    required String planId,
    required String action,
    required CommandMetadata metadata,
    String? employeeId,
    String? taskDate,
    int? plannedStartMinute,
    int? plannedWorkMinutes,
    String? note,
    String? rejectReason,
  }) async {
    final item = await dataSource.mutateApproval(
      planId: planId,
      action: action,
      metadata: metadata,
      employeeId: employeeId,
      taskDate: taskDate,
      plannedStartMinute: plannedStartMinute,
      plannedWorkMinutes: plannedWorkMinutes,
      note: note,
      rejectReason: rejectReason,
    );
    return JobPlanApiModel.fromJson(item).toEntity();
  }

  @override
  Future<JobPlan> monitorPlan({
    required String planId,
    required CommandMetadata metadata,
    int? verifiedTotalMinutes,
    int? progressSeen,
    String? note,
    String? actualStart,
    String? actualFinish,
  }) async {
    final item = await dataSource.monitorPlan(
      planId: planId,
      metadata: metadata,
      verifiedTotalMinutes: verifiedTotalMinutes,
      progressSeen: progressSeen,
      note: note,
      actualStart: actualStart,
      actualFinish: actualFinish,
    );
    return JobPlanApiModel.fromJson(item).toEntity();
  }

  @override
  Future<JobPlan> validatePlan({
    required String planId,
    required CommandMetadata metadata,
    int? verifiedTotalMinutes,
    int? progressSeen,
    String? note,
  }) async {
    final item = await dataSource.validatePlan(
      planId: planId,
      metadata: metadata,
      verifiedTotalMinutes: verifiedTotalMinutes,
      progressSeen: progressSeen,
      note: note,
    );
    return JobPlanApiModel.fromJson(item).toEntity();
  }

  @override
  Future<JobPlanOptions> getOptions({
    String? divisionId,
    String? unitId,
    String? coreId,
  }) async {
    final raw = await dataSource.getDropdowns(
      divisionId: divisionId,
      carId: unitId,
      coreId: coreId,
    );
    return JobPlanOptions.fromDropdowns(raw);
  }

  @override
  Future<Map<String, dynamic>> getAdditionalDropdowns({String? divisionId}) {
    return dataSource.getAdditionalDropdowns(divisionId: divisionId);
  }

  @override
  Future<void> saveDraft({
    required String userId,
    required List<Map<String, dynamic>> items,
    required String sourceType,
    bool replaceItems = true,
    String? note,
  }) {
    return dataSource.saveDraft(
      userId: userId,
      items: items,
      sourceType: sourceType,
      replaceItems: replaceItems,
      note: note,
    );
  }

  @override
  Future<Map<String, dynamic>?> getDraft({required String userId}) {
    return dataSource.getDraft(userId: userId);
  }

  @override
  Future<void> deleteDraft({required String userId}) {
    return dataSource.deleteDraft(userId: userId);
  }

  @override
  Future<List<String>> submitDraft({
    required String userId,
    required List<Map<String, dynamic>> items,
    required String sourceType,
    String? note,
  }) {
    return dataSource.submitDraft(
      userId: userId,
      items: items,
      sourceType: sourceType,
      note: note,
    );
  }

  @override
  Future<fp.Either<Failure, JobPlan>> approvePlan({
    required String planId,
    required String userId,
  }) async {
    try {
      final result = await dataSource.approvePlan(
        planId: planId,
        userId: userId,
      );
      return fp.Right(_mapPlan(result));
    } catch (e) {
      return fp.Left(
        ServerFailure(
          message: friendlyMessage(
            e,
            fallback: 'Gagal menyetujui rencana kerja',
          ),
        ),
      );
    }
  }

  @override
  Future<JobPlan> rejectPlan({
    required String planId,
    required String userId,
    required String rejectNote,
  }) async {
    final result = await dataSource.rejectPlan(
      planId: planId,
      userId: userId,
      rejectNote: rejectNote,
    );
    return _mapPlan(result);
  }

  @override
  Future<JobPlan> resubmitPlan({
    required String planId,
    required String userId,
    required List<Map<String, dynamic>> items,
  }) async {
    final result = await dataSource.resubmitPlan(
      planId: planId,
      userId: userId,
      items: items,
    );
    return _mapPlan(result);
  }

  @override
  Future<void> deleteRejectedPlan({
    required String planId,
    required String userId,
  }) async {
    return dataSource.deleteRejectedPlan(planId: planId, userId: userId);
  }

  @override
  Future<JobPlan> createPlan({
    String coreId = '',
    String carId = '',
    String sourceType = 'ADDITIONAL',
    String sourceRefId = '',
    String? initialStatus,
    bool syncToTasks = false,
    bool isUrgent = false,
    int? panelId,
    required String unitName,
    required String panelName,
    required String assignedDivision,
    required String assignedUserId,
    required String assignedTo,
    required String description,
    required double targetHours,
    double? totalProjectHours,
    String? startDate,
    String? deadlineDate,
    required String workDate,
    required String startTime,
    required String finishTime,
    required bool isOvertime,
    bool isNonTechnicalJob = false,
    required String note,
  }) async {
    return _mapPlan(
      await dataSource.createPlan(
        coreId: coreId,
        carId: carId,
        sourceType: sourceType,
        sourceRefId: sourceRefId,
        initialStatus: initialStatus,
        syncToTasks: syncToTasks,
        isUrgent: isUrgent,
        panelId: panelId,
        unitName: unitName,
        panelName: panelName,
        assignedDivision: assignedDivision,
        assignedUserId: assignedUserId,
        assignedTo: assignedTo,
        description: description,
        targetHours: targetHours,
        totalProjectHours: totalProjectHours,
        startDate: startDate,
        deadlineDate: deadlineDate,
        workDate: workDate,
        startTime: startTime,
        finishTime: finishTime,
        isOvertime: isOvertime,
        isNonTechnicalJob: isNonTechnicalJob,
        note: note,
      ),
    );
  }

  @override
  Future<JobPlan> reviewPlan({
    required String planId,
    required bool approved,
  }) async {
    return _mapPlan(
      await dataSource.reviewPlan(planId: planId, approved: approved),
    );
  }

  @override
  Future<JobPlan> updatePlan({
    required String planId,
    required double targetHours,
    required String deadline,
  }) async {
    return _mapPlan(
      await dataSource.updatePlan(
        planId: planId,
        targetHours: targetHours,
        deadline: deadline,
      ),
    );
  }

  JobPlan _mapPlan(Map<String, dynamic> item) {
    final plannedWorkMinutes = _parseInt(
      item['plannedWorkMinutes'] ??
          item['planned_work_minutes'] ??
          item['durationMinutes'] ??
          item['duration_minutes'],
    );
    final targetHours = _parseHours(
      plannedWorkMinutes != 0
          ? plannedWorkMinutes / 60
          : item['targetHours'] ??
                item['target_hours'] ??
                item['dailyTargetHours'],
    );
    final plannedStartMinute = _parseInt(
      item['plannedStartMinute'] ??
          item['planned_start_minute'] ??
          item['startMinute'] ??
          item['start_minute'],
    );
    final plannedFinishMinute = _parseInt(
      item['plannedFinishMinute'] ?? item['planned_finish_minute'],
    );
    final startTime =
        (plannedStartMinute == 0
            ? null
            : _minutesToClock(plannedStartMinute)) ??
        _normalizeTime(
          item['startTime'] ?? item['start_time'] ?? item['targetStartHours'],
        ) ??
        '08:00';
    final finishTime =
        (plannedFinishMinute == 0
            ? null
            : _minutesToClock(plannedFinishMinute)) ??
        _normalizeTime(
          item['finishTime'] ??
              item['finish_time'] ??
              item['targetFinishHours'],
        ) ??
        _addHours(startTime, targetHours);

    return JobPlan(
      availableActions:
          (item['availableActions'] ?? item['available_actions']) is List
          ? List<String>.unmodifiable(
              (item['availableActions'] ?? item['available_actions'] as List)
                  .whereType<String>(),
            )
          : const [],
      planId: (item['planId'] ?? item['id'] ?? '').toString(),
      coreId: (item['coreId'] ?? item['core_id'] ?? '').toString(),
      carId: (item['carId'] ?? item['car_id'] ?? '').toString(),
      sourceType: (item['sourceType'] ?? item['source_type'] ?? 'ADDITIONAL')
          .toString(),
      sourceId: (item['sourceId'] ?? item['source_id'] ?? item['coreId'] ?? '')
          .toString(),
      sourceRefId: (item['sourceRefId'] ?? item['source_ref_id'] ?? '')
          .toString(),
      unitName: (item['unitName'] ?? item['unit_name'] ?? '').toString(),
      panelName: (item['panelName'] ?? item['panel_name'] ?? '').toString(),
      panelId: (item['panelId'] ?? item['panel_id'] ?? '').toString(),
      unitId: (item['unitId'] ?? item['unit_id'] ?? item['carId'] ?? '')
          .toString(),
      divisionId: (item['divisionId'] ?? item['division_id'] ?? '').toString(),
      countdownName: (item['countdownName'] ?? item['countdown_name'] ?? '')
          .toString(),
      assignedDivision:
          (item['assignedDivision'] ??
                  item['assigned_division'] ??
                  item['divisionName'] ??
                  item['division_name'] ??
                  '')
              .toString(),
      assignedUserId:
          (item['assignedUserId'] ??
                  item['assigned_user_id'] ??
                  item['employeeId'] ??
                  item['employee_id'] ??
                  '')
              .toString(),
      assignedTo:
          (item['assignedUserName'] ??
                  item['assigned_user_name'] ??
                  item['employeeName'] ??
                  item['employee_name'] ??
                  item['assignedTo'] ??
                  item['assigned_to'] ??
                  '')
              .toString(),
      description: (item['jobdescription'] ?? item['description'] ?? '')
          .toString(),
      targetHours: targetHours,
      workDate:
          (item['workDate'] ??
                  item['work_date'] ??
                  item['deadline'] ??
                  item['taskDate'] ??
                  item['task_date'] ??
                  '')
              .toString(),
      startTime: startTime,
      finishTime: finishTime,
      urgent:
          (item['urgent'] ?? item['isUrgent']) == true ||
          (item['urgent'] ?? item['isUrgent']) == 1 ||
          '${item['urgent'] ?? item['isUrgent']}'.toLowerCase() == 'true',
      isOvertime:
          (item['isOvertime'] ?? item['is_overtime'] ?? false) == true ||
          (item['isOvertime'] ?? item['is_overtime'] ?? 0) == 1,
      deadline:
          (item['deadline'] ??
                  item['deadlineDate'] ??
                  item['deadline_date'] ??
                  '')
              .toString(),
      status: _normalizeApprovalStatus((item['status'] ?? '').toString()),
      approvalState: (item['approvalState'] ?? item['approval_state'] ?? '')
          .toString(),
      executionState: (item['executionState'] ?? item['execution_state'] ?? '')
          .toString(),
      ledgerState: (item['ledgerState'] ?? item['ledger_state'] ?? '')
          .toString(),
      createdBy: (item['createdBy'] ?? item['created_by'] ?? '').toString(),
      version: _parseInt(item['version']),
      readSource: (item['source'] ?? '').toString(),
      readOnly:
          (item['readOnly'] ?? item['read_only'] ?? false) == true ||
          (item['readOnly'] ?? item['read_only'] ?? 0) == 1,
      note: (item['note'] ?? '').toString(),
      employeeId:
          (item['employeeId'] ?? item['employee_id'] ?? item['assignedUserId'])
              ?.toString(),
      employeeName:
          (item['employeeName'] ??
                  item['employee_name'] ??
                  item['assignedUserName'] ??
                  item['assigned_user_name'])
              ?.toString(),
      taskDate: (item['taskDate'] ?? item['task_date'] ?? item['workDate'])
          ?.toString(),
      startMinute: plannedStartMinute == 0 ? null : plannedStartMinute,
      durationMinutes: plannedWorkMinutes == 0 ? null : plannedWorkMinutes,
      panelCustomNote:
          item['panelCustomNote']?.toString() ??
          item['panel_custom_note']?.toString(),
      rejectNote:
          item['rejectNote']?.toString() ?? item['reject_note']?.toString(),
      targetHoursAlias:
          item['targetHours_alias']?.toString() ??
          item['target_hours_alias']?.toString() ??
          item['dailyTargetHours_alias']?.toString(),
      remainingHoursAlias:
          item['remainingHours_alias']?.toString() ??
          item['remaining_hours_alias']?.toString(),
      progress:
          (item['progress'] ?? item['actual_progress_percent'] ?? 0) is num
          ? ((item['progress'] ?? item['actual_progress_percent'] ?? 0) as num)
                .toInt()
          : int.tryParse(
                  (item['progress'] ?? item['actual_progress_percent'])
                          ?.toString() ??
                      '0',
                ) ??
                0,
      totalActualHours:
          (item['totalActualHours'] ?? item['total_actual_hours'] ?? 0.0) is num
          ? ((item['totalActualHours'] ?? item['total_actual_hours'] ?? 0.0)
                    as num)
                .toDouble()
          : double.tryParse(
                  (item['totalActualHours'] ?? item['total_actual_hours'])
                          ?.toString() ??
                      '0',
                ) ??
                0.0,
      monitoringHistory: _parseMonitoringHistory(item),
    );
  }

  List<JobPlanMonitoringEntry> _parseMonitoringHistory(
    Map<String, dynamic> item,
  ) {
    final raw = item['monitoringHistory'] ?? item['monitoring_history'];
    if (raw is! List) return const [];
    final entries = <JobPlanMonitoringEntry>[];
    for (final value in raw.whereType<Map>()) {
      entries.add(
        JobPlanMonitoringEntry(
          sequence: _parseInt(value['sequence'] ?? entries.length + 1),
          time: value['time']?.toString(),
          progress: value['progress'] == null
              ? null
              : _parseInt(value['progress']),
          note: value['note']?.toString(),
        ),
      );
    }
    return entries;
  }

  String _normalizeApprovalStatus(String rawStatus) {
    return switch (rawStatus.trim().toUpperCase()) {
      'PENDING_PM' ||
      'PENDING_MANAGER' ||
      'PENDING_MP_APPROVAL' ||
      'MENUNGGU MP' => 'PENDING_MP',
      'PENDING_PROJECT_HEAD' ||
      'PENDING_KEPALA_PROJECT' ||
      'PENDING_KP_APPROVAL' ||
      'MENUNGGU KP' => 'PENDING_KP',
      'PENDING_ADVISOR' ||
      'PENDING_ADVISOR_APPROVAL' ||
      'MENUNGGU ADV' => 'PENDING_ADV',
      'DIVISION_REVIEW' => 'PENDING_ADV',
      'UNIT_REVIEW' => 'PENDING_KP',
      'MANAGEMENT_REVIEW' => 'PENDING_MP',
      'APPROVED' => 'PLAN',
      'CANCELLED' => 'CANCEL',
      final s => s,
    };
  }

  String? _normalizeTime(Object? value) {
    if (value == null) return null;
    if (value is num) return _secondsToTime(value.toDouble());
    final raw = value.toString().trim();
    if (raw.isEmpty || raw.toLowerCase() == 'null') return null;
    final numeric = double.tryParse(raw);
    if (numeric != null) return _secondsToTime(numeric);
    final parts = raw.split(':');
    if (parts.length < 2) return null;
    return '${parts[0].padLeft(2, '0')}:${parts[1].padLeft(2, '0')}';
  }

  String _secondsToTime(double seconds) {
    final totalMinutes = (seconds / 60).round();
    return _minutesToClock(totalMinutes);
  }

  String _minutesToClock(int minutes) {
    final normalizedMinutes = minutes % (24 * 60);
    final h = '${normalizedMinutes ~/ 60}'.padLeft(2, '0');
    final m = '${normalizedMinutes % 60}'.padLeft(2, '0');
    return '$h:$m';
  }

  double _parseHours(Object? value) {
    if (value == null) return 0.0;
    if (value is num) return _normalizeHourNumber(value.toDouble());
    final raw = value.toString().trim();
    final segments = raw.split(':');
    if (segments.length == 3) {
      return (double.tryParse(segments[0]) ?? 0) +
          ((double.tryParse(segments[1]) ?? 0) / 60) +
          ((double.tryParse(segments[2]) ?? 0) / 3600);
    }
    if (segments.length == 2) {
      return (double.tryParse(segments[0]) ?? 0) +
          ((double.tryParse(segments[1]) ?? 0) / 60);
    }
    return _normalizeHourNumber(double.tryParse(raw) ?? 0.0);
  }

  double _normalizeHourNumber(double value) {
    if (value <= 24) return value;
    if (value <= 24 * 60) return value / 60;
    return value / 3600;
  }

  int _parseInt(Object? value) {
    if (value is num) return value.toInt();
    return int.tryParse(value?.toString() ?? '') ?? 0;
  }

  String _addHours(String startTime, double hours) {
    final parts = startTime.split(':');
    if (parts.length < 2 || hours <= 0) return startTime;
    final totalMinutes =
        (int.tryParse(parts[0]) ?? 8) * 60 +
        (int.tryParse(parts[1]) ?? 0) +
        (hours * 60).round();
    final h = '${(totalMinutes ~/ 60) % 24}'.padLeft(2, '0');
    final m = '${totalMinutes % 60}'.padLeft(2, '0');
    return '$h:$m';
  }
}
