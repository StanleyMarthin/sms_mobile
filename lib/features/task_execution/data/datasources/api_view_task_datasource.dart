/*
Tujuan: Membaca task management dan menjaga checkpoint historis tetap read-only.
Caller: ViewTaskRepositoryImpl.
Dependensi: ApiClient, ApiEndpoints, SessionManager, ViewTaskModel.
Main Functions: getViewTasks, saveCheckpoint, updateCheckpointSession, validateCheckpointSession.
Side Effects: HTTP GET ke service task; mutasi checkpoint lama ditolak sebelum HTTP.
*/
import '../../../../core/network/api_client.dart';
import '../../../../core/network/api_endpoints.dart';
import '../../../../core/session/session_manager.dart';
import '../../domain/entities/task_filter.dart';
import '../models/view_task_model.dart';
import 'remote_task_datasource.dart' show ClientException;
import 'view_task_datasource.dart';

/// Real API implementation of [ViewTaskDataSource].
///
/// Calls GET /tasks with query parameters from [TaskFilter].
/// Backend automatically filters data based on JWT role.
class ApiViewTaskDataSource implements ViewTaskDataSource {
  final ApiClient apiClient;
  final SessionManager sessionManager;

  ApiViewTaskDataSource({
    required this.apiClient,
    required this.sessionManager,
  });

  @override
  Future<List<ViewTaskModel>> getViewTasks(TaskFilter filter) async {
    final date =
        '${filter.date.year}-${filter.date.month.toString().padLeft(2, '0')}-${filter.date.day.toString().padLeft(2, '0')}';
    final userId = sessionManager.userId ?? sessionManager.employeeId ?? '';
    final params = <String, dynamic>{
      'userId': userId,
      'date': date,
      if (filter.divisionId != null) 'divisionID': filter.divisionId,
      if (filter.unitId != null) 'unitID': filter.unitId,
    };

    if (filter.type == TaskType.overtime) {
      params['isOvertime'] = 1;
    } else if (filter.type == TaskType.daily) {
      params['isOvertime'] = 0;
    } else if (filter.type == TaskType.plan) {
      params['status'] = 'PLAN';
    }

    final response = await apiClient.get(
      ApiEndpoints.tasks,
      queryParameters: params,
    );

    final rawData = response.data;
    final List<dynamic> items;
    if (rawData is List) {
      items = rawData;
    } else if (rawData is Map) {
      final inner = rawData['data'];
      if (inner is List) {
        items = inner;
      } else if (inner is Map) {
        items = (inner['data'] as List<dynamic>?) ?? [];
      } else {
        items = [];
      }
    } else {
      items = [];
    }

    return items
        .whereType<Map<String, dynamic>>()
        .map((json) => ViewTaskModel.fromJson(json))
        .toList();
  }

  @override
  Future<ViewTaskModel> saveCheckpoint({
    required String planDailyId,
    required String startWorkTime,
    required String finishWorkTime,
    required int progress,
    required String checkpointTime,
    required String jobStatus,
    String? note,
  }) async {
    throw ClientException(
      statusCode: 409,
      message:
          'Checkpoint historis hanya dapat dibaca. Input monitoring tersedia pada detail tugas aktif.',
    );
  }

  @override
  Future<ViewTaskModel> updateCheckpointSession({
    required String planDailyId,
    required int sessionNumber,
    required String startWorkTime,
    required String finishWorkTime,
    required int progress,
    required String checkpointTime,
    required String jobStatus,
    String? note,
  }) async {
    throw ClientException(
      statusCode: 409,
      message:
          'Checkpoint historis hanya dapat dibaca. Input monitoring tersedia pada detail tugas aktif.',
    );
  }

  @override
  Future<ViewTaskModel> validateCheckpointSession({
    required String planDailyId,
    required int sessionNumber,
  }) async {
    throw ClientException(
      statusCode: 409,
      message:
          'Checkpoint historis hanya dapat dibaca. Input monitoring tersedia pada detail tugas aktif.',
    );
  }

  @override
  Future<ViewTaskModel> validateTask({
    required String planDailyId,
    required bool approved,
    required String note,
  }) async {
    throw ClientException(
      statusCode: 409,
      message:
          'Checkpoint historis hanya dapat dibaca. Input monitoring tersedia pada detail tugas aktif.',
    );
  }
}
