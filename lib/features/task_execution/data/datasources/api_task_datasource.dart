/*
Tujuan: Implementasi HTTP datasource task execution untuk mobile.
Caller: TaskRepositoryImpl.
Dependensi: ApiClient, ApiEndpoints, SessionManager, TimeParser.
Main Functions: getTodaysTasks, startJobExecution, submitTaskExecution.
Side Effects: HTTP GET/POST/PUT ke service sm_tasks.
*/
import '../../../../core/network/api_client.dart';
import '../../../../core/network/api_endpoints.dart';
import '../../../../core/session/session_manager.dart';
import '../../../../core/utils/time_parser.dart';
import '../../domain/entities/task_execution_log.dart';
import '../models/task_model.dart';
import 'remote_task_datasource.dart';

/// Real API implementation of [RemoteTaskDataSource].
///
/// Connects to:
/// - GET /tasks (mechanic's own tasks for today)
/// - POST /tasks action=start (JSON body)
/// - PUT /tasks action=submit (JSON body)
class ApiTaskDataSource implements RemoteTaskDataSource {
  final ApiClient apiClient;
  final SessionManager sessionManager;

  ApiTaskDataSource({required this.apiClient, required this.sessionManager});

  void _assertRemotePhotoUrl(String? value, String fieldName) {
    if (value == null || value.isEmpty) return;
    final lower = value.toLowerCase();
    if (lower.startsWith('http://') || lower.startsWith('https://')) return;
    throw DataFormatException(
      message:
          '$fieldName harus berupa URL publik hasil upload, bukan path lokal.',
    );
  }

  @override
  Future<List<TaskModel>> getTodaysTasks({
    required DateTime date,
    required bool isOvertime,
    bool forceOwnOnly = false,
  }) async {
    final dateStr =
        '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';

    final response = await apiClient.get(
      ApiEndpoints.tasks,
      queryParameters: {
        'userId': sessionManager.userId ?? sessionManager.employeeId ?? '',
        'date': dateStr,
        'isOvertime': isOvertime ? 1 : 0,
        if (forceOwnOnly) 'scope': 'self',
      },
    );

    final rawData = response.data;
    // BE wraps response as: {statusCode, data: {filters, data: [...]}}
    // So we need to drill: rawData['data']['data']
    List<dynamic> items;
    if (rawData is List) {
      items = rawData;
    } else if (rawData is Map) {
      final inner = rawData['data'];
      if (inner is List) {
        items = inner;
      } else if (inner is Map) {
        // Nested: data.data is the actual array
        items = (inner['data'] as List?) ?? [];
      } else {
        items = [];
      }
    } else {
      items = [];
    }

    return items
        .whereType<Map<String, dynamic>>()
        .map(_viewTaskJsonToTaskModel)
        .toList();
  }

  @override
  Future<TaskModel> getTaskById(String plandailyId) async {
    // GET /tasks filtered by the specific ID, then find matching one
    final tasks = await getTodaysTasks(date: DateTime.now(), isOvertime: false);
    return tasks.firstWhere(
      (t) => t.plandailyId == plandailyId,
      orElse: () => throw ClientException(
        statusCode: 404,
        message: 'Task $plandailyId tidak ditemukan',
      ),
    );
  }

  @override
  Future<TaskModel> startJobExecution(
    String plandailyId, {
    String? photoBefore1Path,
    String? photoBefore2Path,
    bool isV2 = false,
    String? commandId,
    int? expectedVersion,
    String? v2Action,
    int? plannedStartMinute,
    int? plannedWorkMinutes,
  }) async {
    _assertRemotePhotoUrl(photoBefore1Path, 'photoBefore1');
    _assertRemotePhotoUrl(photoBefore2Path, 'photoBefore2');

    if (isV2) {
      final action = v2Action == 'resume' ? 'resume' : 'start';
      final payload = _v2ExecutionPayload(
        planId: plandailyId,
        action: action,
        commandId: commandId,
        expectedVersion: expectedVersion,
        timestampField: action == 'resume' ? 'resumeAt' : 'startedAt',
        plannedStartMinute: plannedStartMinute,
        plannedWorkMinutes: plannedWorkMinutes,
      );
      final response = await apiClient.post(
        ApiEndpoints.jobPlanV2Execution(plandailyId),
        data: payload,
      );
      return TaskModel.fromJson({
        'planId': plandailyId,
        ..._responsePayload(response.data),
      });
    }

    // BE action=start: generates startTime itself — do NOT send startTime.
    // photoBefore1 wajib diisi (BE validates), photoBefore2/3 optional.
    final payload = <String, dynamic>{
      'action': 'start',
      'plandailyId': plandailyId,
      'userId': sessionManager.userId ?? sessionManager.employeeId ?? '',
      if (photoBefore1Path != null && photoBefore1Path.isNotEmpty)
        'photoBefore1': photoBefore1Path,
      if (photoBefore2Path != null && photoBefore2Path.isNotEmpty)
        'photoBefore2': photoBefore2Path,
    };

    final response = await apiClient.post(
      ApiEndpoints.taskStart,
      data: payload,
    );

    final data = response.data as Map<String, dynamic>? ?? {};
    final respData = data['data'] as Map<String, dynamic>? ?? {};
    final startTime =
        respData['startTime'] as String? ??
        TimeParser.formatIsoWithOffset(DateTime.now());

    // Return a minimal TaskModel with updated start info
    // The BLoC will refresh the full list after start
    return TaskModel(
      plandailyId: plandailyId,
      coreId: '',
      carId: '',
      unitName: '',
      panelName: '',
      jobName: '',
      divisionName: sessionManager.divisionName ?? '',
      status: 'PROSES',
      isPanelLocked: true,
      dailyTargetHours: 0,
      targetHoursRevised: 0,
      remainingHours: 0,
      taskDate: DateTime.now().toIso8601String().substring(0, 10),
      createdAt: TimeParser.formatIsoWithOffset(DateTime.now()),
      startedAt: startTime,
      taskCategory: '',
      jobDescription: '',
      instruction: '',
      ownerName: sessionManager.fullName ?? '',
      totalActualHours: 0,
      hasMonitoringRecord: false,
    );
  }

  @override
  Future<TaskModel> finishJobExecution(
    String plandailyId, {
    int breakDurationMinutes = 60,
    bool isV2 = false,
    String? commandId,
    int? expectedVersion,
  }) async {
    if (isV2) {
      final payload = _v2ExecutionPayload(
        planId: plandailyId,
        action: 'finish',
        commandId: commandId,
        expectedVersion: expectedVersion,
        timestampField: 'finishedAt',
      )..['manualBreakMinutes'] = breakDurationMinutes;
      final response = await apiClient.post(
        ApiEndpoints.jobPlanV2Execution(plandailyId),
        data: payload,
      );
      return TaskModel.fromJson({
        'planId': plandailyId,
        ..._responsePayload(response.data),
      });
    }

    final payload = <String, dynamic>{
      'action': 'submit',
      'plandailyId': plandailyId,
      'userId': sessionManager.userId ?? sessionManager.employeeId ?? '',
      'startTime': TimeParser.formatIsoWithOffset(DateTime.now()),
      'finishTime': TimeParser.formatIsoWithOffset(DateTime.now()),
      'breakDurationMinutes': breakDurationMinutes,
      'progressPercent': 100,
      'status': 'done',
    };

    final response = await apiClient.put(
      ApiEndpoints.taskSubmit,
      data: payload,
    );

    final data = response.data as Map<String, dynamic>? ?? {};

    return TaskModel(
      plandailyId: plandailyId,
      coreId: '',
      carId: '',
      unitName: '',
      panelName: '',
      jobName: '',
      divisionName: sessionManager.divisionName ?? '',
      status: _normalizeTaskStatus(data['status'] as String? ?? 'DONE'),
      isPanelLocked: false,
      dailyTargetHours: 0,
      targetHoursRevised: 0,
      remainingHours: 0,
      taskDate: DateTime.now().toIso8601String().substring(0, 10),
      createdAt: TimeParser.formatIsoWithOffset(DateTime.now()),
      completedAt: TimeParser.formatIsoWithOffset(DateTime.now()),
      taskCategory: '',
      jobDescription: '',
      instruction: '',
      ownerName: sessionManager.fullName ?? '',
      totalActualHours: (data['duration'] as num?)?.toDouble() ?? 0,
      hasMonitoringRecord: true,
    );
  }

  @override
  Future<TaskModel> submitTaskExecution(TaskExecutionLog log) async {
    final userId = sessionManager.userId ?? sessionManager.employeeId ?? '';
    final normalizedStatus = log.status.trim().toLowerCase();
    _assertRemotePhotoUrl(log.photoProcess, 'photoProcess1');
    _assertRemotePhotoUrl(log.photoAfter, 'photoAfter1');

    if (log.isV2) {
      final action = normalizedStatus == 'done' ? 'finish' : 'hold';
      final payload = _v2ExecutionPayload(
        planId: log.plandailyId,
        action: action,
        commandId: log.commandId,
        expectedVersion: log.expectedVersion,
        timestampField: action == 'finish' ? 'finishedAt' : 'heldAt',
        timestamp: log.finishTime,
      )..['manualBreakMinutes'] = log.breakDurationMinutes;
      if (log.dailyNotes != null) payload['note'] = log.dailyNotes;
      final response = await apiClient.post(
        ApiEndpoints.jobPlanV2Execution(log.plandailyId),
        data: payload,
      );
      return TaskModel.fromJson({
        'planId': log.plandailyId,
        ..._responsePayload(response.data),
      });
    }

    // Logic Suggestion: Always use PUT action=submit even for pending status
    // so the backend can record finishTime, duration, and close the session.
    // This solves "waktu masih berjalan" issue where the backend actual record
    // stays open without a finish_time.
    final payload = <String, dynamic>{
      'action': 'submit',
      'plandailyId': log.plandailyId,
      'userId': userId,
      'startTime': log.startTime,
      'finishTime': log.finishTime,
      'breakDurationMinutes': log.breakDurationMinutes,
      'progressPercent': log.progressPercent.toInt(),
      'status': normalizedStatus,
      if (log.dailyNotes != null) 'dailyNotes': log.dailyNotes,
      if (log.photoProcess != null && log.photoProcess!.isNotEmpty)
        'photoProcess1': log.photoProcess,
      if (log.photoAfter != null && log.photoAfter!.isNotEmpty)
        'photoAfter1': log.photoAfter,
      if (log.photoBefore != null && log.photoBefore!.isNotEmpty)
        'photoBefore1': log.photoBefore,
    };

    final response = await apiClient.put(
      ApiEndpoints.taskSubmit,
      data: payload,
    );

    final data = response.data as Map<String, dynamic>? ?? {};

    return TaskModel(
      plandailyId: log.plandailyId,
      coreId: '',
      carId: '',
      unitName: '',
      panelName: '',
      jobName: '',
      divisionName: sessionManager.divisionName ?? '',
      status: _normalizeTaskStatus(data['status'] as String? ?? log.status),
      isPanelLocked: false,
      dailyTargetHours: 0,
      targetHoursRevised: 0,
      remainingHours: 0,
      taskDate: DateTime.now().toIso8601String().substring(0, 10),
      createdAt: DateTime.now().toUtc().toIso8601String(),
      startedAt: log.startTime,
      completedAt: log.finishTime,
      taskCategory: '',
      jobDescription: '',
      instruction: '',
      ownerName: sessionManager.fullName ?? '',
      totalActualHours: (data['duration'] as num?)?.toDouble() ?? 0,
      submittedProgressPercent: log.progressPercent,
      hasMonitoringRecord: true,
    );
  }

  @override
  Future<TaskModel> recordBreak(
    String plandailyId, {
    required int breakDurationMinutes,
  }) async {
    return getTaskById(plandailyId);
  }

  @override
  Future<TaskModel> uploadProgressPhoto(
    String plandailyId, {
    required String photoUrl,
    String photoType = 'PROCESS',
  }) async {
    return getTaskById(plandailyId);
  }

  @override
  Future<String> getUploadTicket({required String filename}) async {
    final response = await apiClient.get(
      ApiEndpoints.tasksUploadTicket,
      queryParameters: {'filename': filename},
    );
    final rawData = response.data as Map<String, dynamic>? ?? {};
    final data = rawData['data'] as Map<String, dynamic>? ?? {};
    final uploadUrl = data['upload_url'] as String?;
    if (uploadUrl == null || uploadUrl.isEmpty) {
      throw DataFormatException(message: 'upload_url tidak ditemukan');
    }
    return uploadUrl;
  }

  String _normalizeTaskStatus(String raw) {
    final value = raw.trim().toUpperCase();
    switch (value) {
      case 'DONE':
      case 'QC_READY':
      case 'READY_QC':
        return 'DONE';
      case 'CANCEL':
      case 'CANCELLED':
        return 'CANCEL';
      case 'PENDING':
        return 'PENDING';
      case 'PLAN':
      case 'ASSIGNED':
        return 'PLAN';
      case 'SUBMITTED':
        return 'SUBMITTED';
      case 'PROSES':
      case 'IN_PROGRESS':
      case 'ON_PROGRESS':
      case 'ONPROGRESS':
      case 'CHECK_PROGRESS':
        return 'PROSES';
      default:
        return 'PLAN';
    }
  }

  /// Maps a ViewTask-style JSON from GET /tasks response to TaskModel.
  TaskModel _viewTaskJsonToTaskModel(Map<String, dynamic> json) {
    return TaskModel.fromTaskApiJson(json);
  }

  Map<String, dynamic> _responsePayload(dynamic raw) {
    if (raw is Map<String, dynamic>) {
      final data = raw['data'];
      if (data is Map<String, dynamic>) return data;
      return raw;
    }
    return const {};
  }

  Map<String, dynamic> _v2ExecutionPayload({
    required String planId,
    required String action,
    required String? commandId,
    required int? expectedVersion,
    required String timestampField,
    String? timestamp,
    int? plannedStartMinute,
    int? plannedWorkMinutes,
  }) {
    if (commandId == null || commandId.trim().isEmpty) {
      throw DataFormatException(message: 'commandId wajib untuk Job Plan V2.');
    }
    if (expectedVersion == null) {
      throw DataFormatException(
        message: 'expectedVersion wajib untuk Job Plan V2.',
      );
    }
    return {
      'action': action,
      'userId': sessionManager.userId ?? sessionManager.employeeId ?? '',
      'commandId': commandId,
      'expectedVersion': expectedVersion,
      timestampField:
          timestamp ?? TimeParser.formatIsoWithOffset(DateTime.now()),
      if (plannedStartMinute != null) 'plannedStartMinute': plannedStartMinute,
      if (plannedWorkMinutes != null) 'plannedWorkMinutes': plannedWorkMinutes,
    };
  }
}
