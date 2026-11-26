/*
Tujuan: Implementasi HTTP datasource task execution untuk mobile.
Caller: TaskRepositoryImpl.
Dependensi: ApiClient, ApiEndpoints, SessionManager, TimeParser.
Main Functions: getTodaysTasks, startJobExecution, submitTaskExecution.
Side Effects: HTTP GET task/unggahan dan POST eksekusi ke runtime Job Plan.
*/
import '../../../../core/network/api_client.dart';
import '../../../../core/network/api_endpoints.dart';
import '../../../../core/session/session_manager.dart';
import '../../../../core/utils/time_parser.dart';
import '../../domain/entities/task_execution_log.dart';
import '../models/task_model.dart';
import 'remote_task_datasource.dart';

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
    if (!isV2) {
      throw ClientException(
        statusCode: 409,
        message:
            'Plan historis hanya dapat dibaca. Buat penugasan baru dari Countdown.',
      );
    }
    _assertRemotePhotoUrl(photoBefore1Path, 'photoBefore1');
    _assertRemotePhotoUrl(photoBefore2Path, 'photoBefore2');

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
    final before = [
      photoBefore1Path,
      photoBefore2Path,
    ].whereType<String>().where((url) => url.isNotEmpty).toList();
    if (before.isNotEmpty) payload['photos'] = {'before': before};
    final response = await apiClient.post(
      ApiEndpoints.jobPlanV2Execution(plandailyId),
      data: payload,
    );
    return TaskModel.fromJson({
      'planId': plandailyId,
      ..._responsePayload(response.data),
    });
  }

  @override
  Future<TaskModel> finishJobExecution(
    String plandailyId, {
    int breakDurationMinutes = 60,
    bool isV2 = false,
    String? commandId,
    int? expectedVersion,
  }) async {
    if (!isV2) {
      throw ClientException(
        statusCode: 409,
        message:
            'Plan historis hanya dapat dibaca. Buat penugasan baru dari Countdown.',
      );
    }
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

  @override
  Future<TaskModel> submitTaskExecution(TaskExecutionLog log) async {
    if (!log.isV2) {
      throw ClientException(
        statusCode: 409,
        message:
            'Plan historis hanya dapat dibaca. Buat penugasan baru dari Countdown.',
      );
    }
    final normalizedStatus = log.status.trim().toLowerCase();
    _assertRemotePhotoUrl(log.photoProcess, 'photoProcess1');
    _assertRemotePhotoUrl(log.photoAfter, 'photoAfter1');

    final action = log.v2Action ?? 'finish';
    final payload = _v2ExecutionPayload(
      planId: log.plandailyId,
      action: action,
      commandId: log.commandId,
      expectedVersion: log.expectedVersion,
      timestampField: action == 'finish' ? 'finishedAt' : 'heldAt',
      timestamp: log.finishTime,
    )..['manualBreakMinutes'] = log.breakDurationMinutes;
    payload['progressPercent'] = log.progressPercent;
    if (action == 'finish') payload['status'] = normalizedStatus;
    if (log.dailyNotes != null) payload['note'] = log.dailyNotes;
    final photos = {
      if (log.photoBefore != null && log.photoBefore!.isNotEmpty)
        'before': [log.photoBefore],
      if (log.photoProcess != null && log.photoProcess!.isNotEmpty)
        'process': [log.photoProcess],
      if (log.photoAfter != null && log.photoAfter!.isNotEmpty)
        'after': [log.photoAfter],
    };
    if (photos.isNotEmpty) payload['photos'] = photos;
    final response = await apiClient.post(
      ApiEndpoints.jobPlanV2Execution(log.plandailyId),
      data: payload,
    );
    return TaskModel.fromJson({
      'planId': log.plandailyId,
      ..._responsePayload(response.data),
    });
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
      if (action == 'resume')
        'taskDate': DateTime.now().toIso8601String().substring(0, 10),
    };
  }
}
