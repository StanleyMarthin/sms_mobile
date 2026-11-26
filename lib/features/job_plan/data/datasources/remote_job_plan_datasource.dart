/*
Tujuan: Datasource remote job plan untuk draft, browse, submit, dan approval via API.
Caller: JobPlanRepositoryImpl.
Dependensi: ApiClient, ApiEndpoints, SessionManager, cryptography SHA-256.
Main Functions: saveDraft, getDraft, submitDraft, browsePlans, createPlan.
Side Effects: HTTP GET/POST/PUT ke service sm_job_plan.
*/
library;

import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show mapEquals;

import '../../../../core/network/api_client.dart';
import '../../../../core/network/api_endpoints.dart';
import '../../../../core/session/session_manager.dart';
import '../../domain/entities/job_plan.dart';
import 'job_plan_datasource.dart';

class RemoteJobPlanDataSource implements JobPlanDataSource {
  static final Map<String, String> _statusOverrides = {};
  static final RegExp _legacyPokPattern = RegExp(
    r'(?:^|\|)\s*POK:\s*(.+)$',
    caseSensitive: false,
  );

  RemoteJobPlanDataSource({
    required this.apiClient,
    required this.sessionManager,
  });

  final ApiClient apiClient;
  final SessionManager sessionManager;

  String get _roleCode {
    return switch ((sessionManager.accessBucket ?? '').trim().toUpperCase()) {
      'ADV' => 'ADV',
      'KP' => 'KP',
      'KD' => 'KD',
      'GLOBAL' => 'MP',
      'FIELD' => 'OP',
      'WAREHOUSE' => 'WAREHOUSE',
      _ => (sessionManager.role ?? '').trim().toUpperCase(),
    };
  }

  String _resolveNote({
    String? note,
    String? jobDescription,
    String? panelName,
  }) {
    final raw = (note ?? '').trim();
    if (raw.isNotEmpty) {
      final pokMatch = _legacyPokPattern.firstMatch(raw);
      final pokValue = pokMatch?.group(1)?.trim() ?? '';
      if (pokValue.isNotEmpty) return pokValue;

      final upper = raw.toUpperCase();
      final looksLegacyMeta =
          upper.contains('SUMBER:') ||
          upper.contains('LEMBUR:') ||
          upper.contains('URGENT:');
      if (!looksLegacyMeta) return raw;
    }

    final parts = <String>[
      if ((jobDescription ?? '').trim().isNotEmpty) jobDescription!.trim(),
      if ((panelName ?? '').trim().isNotEmpty) panelName!.trim(),
    ];
    return parts.join(' - ');
  }

  String _itemPanelName(Map<String, dynamic> item) =>
      (item['panelName'] ??
              item['panel_name'] ??
              item['sectionName'] ??
              item['panelCustomNote'] ??
              item['panel_custom_note'] ??
              '')
          .toString();

  String _itemJobDescription(Map<String, dynamic> item) =>
      (item['jobDescription'] ?? item['jobdescription'] ?? '').toString();

  String _firstText(Iterable<Object?> values) {
    for (final value in values) {
      final text = value?.toString().trim() ?? '';
      if (text.isNotEmpty && text.toLowerCase() != 'null') return text;
    }
    return '';
  }

  Map<String, dynamic> _normalizeDropdownJobType(Map<String, dynamic> item) {
    final normalized = Map<String, dynamic>.from(item);
    final name =
        (normalized['name'] ??
                normalized['job_name'] ??
                normalized['jobName'] ??
                '')
            .toString()
            .trim();
    if (name.isNotEmpty && name.toLowerCase() != 'null') {
      normalized['name'] = name;
      normalized['job_name'] ??= name;
      normalized['jobName'] ??= name;
    }

    final divisionId = normalized['divisionId'] ?? normalized['division_id'];
    if (divisionId != null) {
      normalized['divisionId'] = divisionId;
      normalized['division_id'] = divisionId;
    }
    return normalized;
  }

  Map<String, dynamic> _normalizeDraftItem(
    Map<String, dynamic> item, {
    String? draftNote,
  }) {
    final normalized = Map<String, dynamic>.from(item);
    normalized['note'] = _resolveNote(
      note: normalized['note']?.toString() ?? draftNote,
      jobDescription: _itemJobDescription(normalized),
      panelName: _itemPanelName(normalized),
    );
    return normalized;
  }

  String? _resolveSharedSourceRefId(List<Map<String, dynamic>> items) {
    final sourceRefs = items
        .map((item) => item['sourceRefId']?.toString().trim() ?? '')
        .where((value) => value.isNotEmpty)
        .toSet();
    if (sourceRefs.length == 1) return sourceRefs.first;
    return null;
  }

  bool _isCountdownDraftItem(Map<String, dynamic> item) {
    final sourceType = '${item['sourceType'] ?? item['source_type'] ?? ''}'
        .trim()
        .toUpperCase();
    final coreId = '${item['coreId'] ?? item['core_id'] ?? ''}'.trim();
    return sourceType == 'COUNTDOWN' && coreId.isNotEmpty;
  }

  String _rejectedPlanId(Map<String, dynamic> item) {
    return '${item['rejectedPlanId'] ?? item['rejected_plan_id'] ?? ''}'.trim();
  }

  bool _isRejectedDraftItem(Map<String, dynamic> item) {
    return _rejectedPlanId(item).isNotEmpty;
  }

  bool _isV2RejectedDraftItem(Map<String, dynamic> item) {
    final readSource =
        '${item['rejectedReadSource'] ?? item['readSource'] ?? ''}'
            .trim()
            .toUpperCase();
    final version = _intValue(
      item['rejectedPlanVersion'] ??
          item['version'] ??
          item['rejected_version'],
    );
    return readSource.startsWith('V2') || version != null;
  }

  String _draftCommandId(
    String userId,
    Map<String, dynamic> item,
    String action,
  ) {
    final draftId = '${item['draftItemId'] ?? ''}'.trim();
    if (draftId.isNotEmpty) return 'mobile-$action-$userId-$draftId';
    final coreId = '${item['coreId'] ?? item['core_id'] ?? ''}'.trim();
    final employeeId = '${item['assignedUserId'] ?? item['employeeId'] ?? ''}'
        .trim();
    final taskDate = '${item['taskDate'] ?? item['workDate'] ?? ''}'.trim();
    final startTime = '${item['startTime'] ?? ''}'.trim();
    return 'mobile-$action-$userId-$coreId-$employeeId-$taskDate-$startTime';
  }

  int _clockToMinutes(Object? value) {
    final raw = '$value'.trim();
    final parts = raw.split(':');
    if (parts.length < 2) {
      throw ArgumentError('Jam mulai draft tidak valid.');
    }
    final hours = int.tryParse(parts[0]);
    final minutes = int.tryParse(parts[1]);
    if (hours == null || minutes == null || hours < 0 || minutes < 0) {
      throw ArgumentError('Jam mulai draft tidak valid.');
    }
    return (hours * 60) + minutes;
  }

  int _draftStartMinute(Map<String, dynamic> item) {
    final value = _intValue(
      item['plannedStartMinute'] ??
          item['planned_start_minute'] ??
          item['startMinute'],
    );
    if (value != null) return value;
    final clock = _firstText([item['startTime'], item['targetStartHours']]);
    if (clock.isEmpty) {
      return _toBool(item['isOvertime'] ?? item['is_overtime']) ? 1020 : 480;
    }
    return _clockToMinutes(clock);
  }

  int _draftWorkMinutes(Map<String, dynamic> item) {
    final value = _intValue(
      item['plannedWorkMinutes'] ??
          item['planned_work_minutes'] ??
          item['durationMinutes'],
    );
    if (value != null && value > 0) return value;
    final hours = _parseHours(item['targetHours'] ?? item['dailyTargetHours']);
    final minutes = (hours * 60).round();
    if (minutes <= 0) {
      throw ArgumentError('Target jam draft wajib lebih dari 0.');
    }
    return minutes;
  }

  Map<String, dynamic> _normalizeDraftPayloadMap(Map<String, dynamic> payload) {
    final items = (payload['items'] as List<dynamic>? ?? <dynamic>[])
        .whereType<Map<String, dynamic>>()
        .map(Map<String, dynamic>.from)
        .toList();
    final firstItem = items.isNotEmpty ? items.first : <String, dynamic>{};
    final normalizedNote = _resolveNote(
      note: payload['note']?.toString(),
      jobDescription: _itemJobDescription(firstItem),
      panelName: _itemPanelName(firstItem),
    );
    return {
      ...payload,
      'note': normalizedNote,
      'items': items
          .map((item) => _normalizeDraftItem(item, draftNote: normalizedNote))
          .toList(),
    };
  }

  List<Map<String, dynamic>> _itemsFromPayload(Object? payload) {
    final data = payload is Map<String, dynamic> ? payload['data'] : null;
    final source = data is Map<String, dynamic> ? data : payload;
    final rawItems = source is Map<String, dynamic>
        ? (source['items'] as List<dynamic>? ?? <dynamic>[])
        : source is List<dynamic>
        ? source
        : <dynamic>[];
    return rawItems.whereType<Map<String, dynamic>>().toList();
  }

  Future<List<Map<String, dynamic>>> _fetchV2ApprovalQueue({
    String? divisionId,
    String? unitId,
    String? taskDate,
    int limit = 200,
    int offset = 0,
  }) async {
    final response = await apiClient.get(
      ApiEndpoints.jobPlansV2,
      queryParameters: {
        'userId': sessionManager.employeeId ?? '',
        'view': 'approval_queue',
        'page': (offset ~/ limit) + 1,
        'limit': limit,
        if ((unitId ?? '').isNotEmpty) 'unitId': unitId,
        if ((divisionId ?? '').isNotEmpty) 'divisionId': divisionId,
        if ((taskDate ?? '').isNotEmpty) 'date': taskDate,
      },
    );
    return _itemsFromPayload(response.data).map(_v2PlanAsLegacy).toList();
  }

  List<Map<String, dynamic>> _mergeApprovalPlans(
    List<Map<String, dynamic>> legacyItems,
    List<Map<String, dynamic>> v2Items,
  ) {
    final merged = <String, Map<String, dynamic>>{};
    for (final item in legacyItems) {
      final plan = _isApprovalPlanRow(item)
          ? _normalizePlan(item)
          : Map<String, dynamic>.from(item);
      if (!_isVisibleInApprovalQueue(plan)) continue;
      final id = '${plan['planId'] ?? plan['id'] ?? ''}'.trim();
      if (id.isNotEmpty) merged[id] = plan;
    }
    for (final item in v2Items) {
      final plan = _normalizePlan(item);
      if (!_isVisibleInApprovalQueue(plan)) continue;
      final id = '${plan['planId'] ?? plan['id'] ?? ''}'.trim();
      if (id.isNotEmpty) merged[id] = plan;
    }
    return merged.values.toList();
  }

  bool _isVisibleInApprovalQueue(Map<String, dynamic> plan) {
    final status = _normalizeApprovalStatus(
      _firstText([
        plan['status'],
        plan['approvalState'],
        plan['approval_state'],
      ]),
    );
    return const {
      'PENDING_ADV',
      'PENDING_KP',
      'PENDING_MP',
      'PENDING_PM',
      'REJECTED',
    }.contains(status);
  }

  List<Map<String, dynamic>> _v2ApprovalUnits(
    List<Map<String, dynamic>> plans,
  ) {
    final byUnit = <String, Map<String, dynamic>>{};
    for (final plan in plans) {
      final id = '${plan['carId'] ?? plan['car_id'] ?? plan['unitId'] ?? ''}'
          .trim();
      if (id.isEmpty) continue;
      byUnit.putIfAbsent(id, () {
        final name =
            '${plan['unitName'] ?? plan['unit_name'] ?? plan['name'] ?? id}'
                .trim();
        return {
          'id': id,
          'unitId': id,
          'name': name.isEmpty ? id : name,
          'unitName': name.isEmpty ? id : name,
          'unit_name': name.isEmpty ? id : name,
        };
      });
    }
    return byUnit.values.toList();
  }

  List<Map<String, dynamic>> _v2ApprovalDivisions(
    List<Map<String, dynamic>> plans,
  ) {
    final byDivision = <String, Map<String, dynamic>>{};
    for (final plan in plans) {
      final id =
          '${plan['divisionId'] ?? plan['division_id'] ?? plan['assignedDivision'] ?? ''}'
              .trim();
      if (id.isEmpty) continue;
      byDivision.putIfAbsent(id, () {
        final sessionDivisionId = sessionManager.divisionId?.toString();
        final roleDivision = RegExp(
          r'divisi\s+(.+)$',
          caseSensitive: false,
        ).firstMatch(sessionManager.roleLabel)?.group(1);
        final fallbackName = sessionDivisionId == id
            ? _firstText([sessionManager.divisionName, roleDivision])
            : '';
        final backendName = _firstText([
          plan['divisionName'],
          plan['division_name'],
        ]);
        final name = _firstText([fallbackName, backendName]);
        return {
          'id': id,
          'divisionId': id,
          'name': name.isEmpty ? 'Divisi $id' : name,
          'divisionName': name.isEmpty ? 'Divisi $id' : name,
        };
      });
    }
    return byDivision.values.toList();
  }

  List<Map<String, dynamic>> _mergeNavigationItems(
    List<Map<String, dynamic>> legacyItems,
    List<Map<String, dynamic>> v2Items,
  ) {
    final merged = <String, Map<String, dynamic>>{};
    for (final item in [...legacyItems, ...v2Items]) {
      final id =
          '${item['id'] ?? item['unitId'] ?? item['divisionId'] ?? item['name'] ?? ''}'
              .trim();
      if (id.isEmpty) continue;
      merged[id] = Map<String, dynamic>.from(item);
    }
    return merged.values.toList();
  }

  // ─── GET /sm/job-plans  (action=queue, default) ──────────────────
  // Returns { items: [...], count: N }
  @override
  Future<List<Map<String, dynamic>>> getPlans() async {
    final merged = <String, Map<String, dynamic>>{};

    final legacyResponse = await apiClient.get(
      ApiEndpoints.jobPlans,
      queryParameters: {
        'userId': sessionManager.employeeId ?? '',
        if (sessionManager.divisionId != null)
          'divisionId': '${sessionManager.divisionId}',
        'limit': 200,
        'offset': 0,
      },
    );
    final legacyPayload = legacyResponse.data;
    final legacyItems = legacyPayload is Map<String, dynamic>
        ? (legacyPayload['items'] as List<dynamic>? ?? [])
        : legacyPayload is List<dynamic>
        ? legacyPayload
        : <dynamic>[];

    for (final item in legacyItems.whereType<Map<String, dynamic>>()) {
      final normalizedItem = Map<String, dynamic>.from(item);
      final id = '${normalizedItem['planId'] ?? ''}';
      if (id.isEmpty) continue;
      if (_statusOverrides.containsKey(id)) {
        normalizedItem['status'] = _statusOverrides[id];
      }
      merged[id] = normalizedItem;
    }

    try {
      final v2Response = await apiClient.get(
        ApiEndpoints.jobPlansV2,
        queryParameters: {
          'userId': sessionManager.employeeId ?? '',
          'view': 'browse',
          'page': 1,
          'limit': 200,
          if (sessionManager.divisionId != null)
            'divisionId': '${sessionManager.divisionId}',
        },
      );
      final v2Payload = v2Response.data;
      final v2Items = v2Payload is Map<String, dynamic>
          ? (v2Payload['items'] as List<dynamic>? ?? [])
          : v2Payload is List<dynamic>
          ? v2Payload
          : <dynamic>[];

      for (final item in v2Items.whereType<Map<String, dynamic>>()) {
        final normalizedItem = _v2PlanAsLegacy(item);
        final id = '${normalizedItem['planId'] ?? ''}';
        if (id.isEmpty) continue;
        if (_statusOverrides.containsKey(id)) {
          normalizedItem['status'] = _statusOverrides[id];
        }
        merged[id] = normalizedItem;
      }
    } catch (_) {
      // Legacy endpoint remains the fallback while V2 is rolled out.
    }

    final normalized = merged.values.map(_normalizePlan).toList();
    normalized.sort((a, b) {
      final byDate = b['workDate'].toString().compareTo(
        a['workDate'].toString(),
      );
      if (byDate != 0) return byDate;
      return b['planId'].toString().compareTo(a['planId'].toString());
    });
    return normalized;
  }

  @override
  Future<List<Map<String, dynamic>>> getApprovalQueue({
    String? divisionId,
    String? unitId,
    String? taskDate,
    int limit = 100,
    int offset = 0,
  }) async {
    Object? legacyError;
    var legacyItems = <Map<String, dynamic>>[];
    try {
      final response = await apiClient.get(
        ApiEndpoints.jobPlans,
        queryParameters: {
          'action': 'approval_queue',
          'userId': sessionManager.employeeId ?? '',
          if (divisionId != null) 'divisionId': divisionId,
          if (unitId != null) 'unitId': unitId,
          if (taskDate != null) 'taskDate': taskDate,
          'limit': limit,
          'offset': offset,
        },
      );
      legacyItems = await _flattenLegacyApprovalQueue(
        _itemsFromPayload(response.data),
        divisionId: divisionId,
        unitId: unitId,
        taskDate: taskDate,
        limit: limit,
        offset: offset,
      );
    } catch (error) {
      legacyError = error;
    }

    var v2Items = <Map<String, dynamic>>[];
    try {
      v2Items = await _fetchV2ApprovalQueue(
        divisionId: divisionId,
        unitId: unitId,
        taskDate: taskDate,
        limit: limit,
        offset: offset,
      );
    } catch (_) {
      // Legacy endpoint remains the fallback while V2 approval queue is rolled out.
    }

    if (legacyError != null && v2Items.isEmpty) throw legacyError;
    return _mergeApprovalPlans(legacyItems, v2Items);
  }

  Future<List<Map<String, dynamic>>> _flattenLegacyApprovalQueue(
    List<Map<String, dynamic>> items, {
    String? divisionId,
    String? unitId,
    String? taskDate,
    int limit = 100,
    int offset = 0,
  }) async {
    if (items.isEmpty || items.any(_isApprovalPlanRow)) {
      return items.where(_isApprovalPlanRow).toList();
    }

    if ((unitId ?? '').isEmpty) {
      final plans = <Map<String, dynamic>>[];
      for (final unit in items) {
        final resolvedUnitId = _firstText([
          unit['unitId'],
          unit['id'],
          unit['carId'],
        ]);
        if (resolvedUnitId.isEmpty) continue;
        final divisions = await _fetchLegacyApprovalItems(
          unitId: resolvedUnitId,
          taskDate: taskDate,
          limit: limit,
          offset: offset,
        );
        plans.addAll(
          await _flattenLegacyApprovalQueue(
            divisions,
            unitId: resolvedUnitId,
            taskDate: taskDate,
            limit: limit,
            offset: offset,
          ),
        );
      }
      return plans;
    }

    if ((divisionId ?? '').isEmpty) {
      final plans = <Map<String, dynamic>>[];
      for (final division in items) {
        final resolvedDivisionId = _firstText([
          division['divisionId'],
          division['id'],
        ]);
        if (resolvedDivisionId.isEmpty) continue;
        plans.addAll(
          (await _fetchLegacyApprovalItems(
            unitId: unitId,
            divisionId: resolvedDivisionId,
            taskDate: taskDate,
            limit: limit,
            offset: offset,
          )).where(_isApprovalPlanRow),
        );
      }
      return plans;
    }

    return const <Map<String, dynamic>>[];
  }

  Future<List<Map<String, dynamic>>> _fetchLegacyApprovalItems({
    String? unitId,
    String? divisionId,
    String? taskDate,
    int limit = 100,
    int offset = 0,
  }) async {
    final response = await apiClient.get(
      ApiEndpoints.jobPlans,
      queryParameters: {
        'action': 'approval_queue',
        'userId': sessionManager.employeeId ?? '',
        if ((divisionId ?? '').isNotEmpty) 'divisionId': divisionId,
        if ((unitId ?? '').isNotEmpty) 'unitId': unitId,
        if ((taskDate ?? '').isNotEmpty) 'taskDate': taskDate,
        'limit': limit,
        'offset': offset,
      },
    );
    return _itemsFromPayload(response.data);
  }

  bool _isApprovalPlanRow(Map<String, dynamic> item) {
    return _firstText([
      item['planId'],
      item['plan_id'],
      item['coreId'],
      item['core_id'],
      item['assignedUserId'],
      item['assigned_user_id'],
      item['employeeId'],
      item['employee_id'],
      item['jobdescription'],
      item['jobDescription'],
    ]).isNotEmpty;
  }

  @override
  Future<Map<String, dynamic>> getApprovalRaw({
    String? divisionId,
    String? unitId,
    String? taskDate,
    int limit = 100,
    int offset = 0,
  }) async {
    Object? legacyError;
    var legacyRaw = <String, dynamic>{};
    try {
      final response = await apiClient.get(
        ApiEndpoints.jobPlans,
        queryParameters: {
          'action': 'approval_queue',
          'userId': sessionManager.employeeId ?? '',
          if (divisionId != null) 'divisionId': divisionId,
          if (unitId != null) 'unitId': unitId,
          if (taskDate != null) 'taskDate': taskDate,
          'limit': limit,
          'offset': offset,
        },
      );
      final payload = response.data;
      if (payload is Map<String, dynamic>) {
        legacyRaw = Map<String, dynamic>.from(payload);
      }
    } catch (error) {
      legacyError = error;
    }

    var v2Plans = <Map<String, dynamic>>[];
    try {
      v2Plans = await _fetchV2ApprovalQueue(
        unitId: unitId,
        divisionId: divisionId,
        taskDate: taskDate,
        limit: 200,
      );
    } catch (_) {
      // Legacy endpoint remains the fallback while V2 approval queue is rolled out.
    }

    if (legacyError != null && v2Plans.isEmpty) throw legacyError;

    final type = divisionId != null
        ? 'plans'
        : unitId != null
        ? 'divisions'
        : 'units';
    final legacyItems = _itemsFromPayload(legacyRaw);
    final v2Items = type == 'units'
        ? _v2ApprovalUnits(v2Plans)
        : type == 'divisions'
        ? _v2ApprovalDivisions(v2Plans)
        : v2Plans;

    return {
      ...legacyRaw,
      'type': legacyRaw['type'] ?? type,
      'items': type == 'plans'
          ? _mergeApprovalPlans(legacyItems, v2Items)
          : _mergeNavigationItems(legacyItems, v2Items),
    };
  }

  // ─── GET /sm/job-plans?action=browse ────────────────────────────
  // Returns List (for KD) or List (division/unit steps)
  @override
  Future<List<Map<String, dynamic>>> browsePlans({
    String? divisionId,
    String? unitId,
    String? role,
    String? taskDate,
    int limit = 100,
    int offset = 0,
  }) async {
    final response = await apiClient.get(
      ApiEndpoints.jobPlans,
      queryParameters: {
        'action': 'browse',
        'userId': sessionManager.employeeId ?? '',
        if (divisionId != null) 'divisionId': divisionId,
        if (unitId != null) 'unitId': unitId,
        if (taskDate != null) 'taskDate': taskDate,
        'limit': limit,
        'offset': offset,
      },
    );
    final payload = response.data;
    if (payload is List) {
      return payload.whereType<Map<String, dynamic>>().toList();
    }
    if (payload is Map<String, dynamic>) {
      return (payload['items'] as List<dynamic>? ?? [])
          .whereType<Map<String, dynamic>>()
          .toList();
    }
    return <Map<String, dynamic>>[];
  }

  @override
  Future<Map<String, dynamic>> getOperationalPlan(String planId) async {
    final response = await apiClient.get(
      ApiEndpoints.jobPlanV2(planId),
      queryParameters: {'userId': sessionManager.employeeId ?? ''},
    );
    final payload = response.data;
    if (payload is Map<String, dynamic>) return payload;
    return <String, dynamic>{};
  }

  @override
  Future<List<Map<String, dynamic>>> listOperationalPlans({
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
    final response = await apiClient.get(
      ApiEndpoints.jobPlansV2,
      queryParameters: {
        'userId': sessionManager.employeeId ?? '',
        'view': view,
        'page': page,
        'limit': limit,
        if ((unitId ?? '').isNotEmpty) 'unitId': unitId,
        if ((employeeId ?? '').isNotEmpty) 'employeeId': employeeId,
        if ((date ?? '').isNotEmpty) 'date': date,
        if ((divisionId ?? '').isNotEmpty) 'divisionId': divisionId,
        if ((approvalState ?? '').isNotEmpty) 'approvalState': approvalState,
        if ((executionState ?? '').isNotEmpty) 'executionState': executionState,
      },
    );
    final payload = response.data;
    if (payload is List) {
      return payload.whereType<Map<String, dynamic>>().toList();
    }
    if (payload is Map<String, dynamic>) {
      return (payload['items'] as List<dynamic>? ?? [])
          .whereType<Map<String, dynamic>>()
          .toList();
    }
    return <Map<String, dynamic>>[];
  }

  @override
  Future<Map<String, dynamic>> createCountdownPlan({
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
    final response = await apiClient.post(
      ApiEndpoints.jobPlansV2,
      data: {
        'userId': sessionManager.employeeId ?? '',
        'coreId': coreId,
        'employeeId': employeeId,
        'taskDate': taskDate,
        'plannedStartMinute': plannedStartMinute,
        'plannedWorkMinutes': plannedWorkMinutes,
        'jobDescription': jobDescription,
        'commandId': commandId,
        'isPriority': isPriority,
        'isRework': isRework,
      },
    );
    final payload = response.data;
    if (payload is Map<String, dynamic>) return payload;
    return {'planId': payload?.toString() ?? ''};
  }

  @override
  Future<Map<String, dynamic>> mutateApproval({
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
    final response = await apiClient.put(
      ApiEndpoints.jobPlanV2(planId),
      data: {
        'action': action,
        'userId': sessionManager.employeeId ?? '',
        'commandId': metadata.commandId,
        'expectedVersion': metadata.expectedVersion,
        if ((employeeId ?? '').isNotEmpty) 'employeeId': employeeId,
        if ((taskDate ?? '').isNotEmpty) 'taskDate': taskDate,
        if (plannedStartMinute != null)
          'plannedStartMinute': plannedStartMinute,
        if (plannedWorkMinutes != null)
          'plannedWorkMinutes': plannedWorkMinutes,
        if ((note ?? '').isNotEmpty) 'note': note,
        if ((rejectReason ?? '').isNotEmpty) 'rejectReason': rejectReason,
      },
    );
    final payload = response.data;
    if (payload is Map<String, dynamic>) return payload;
    return {'planId': planId};
  }

  @override
  Future<Map<String, dynamic>> monitorPlan({
    required String planId,
    required CommandMetadata metadata,
    int? verifiedTotalMinutes,
    int? progressSeen,
    String? note,
    String? actualStart,
    String? actualFinish,
  }) async {
    final response = await apiClient.post(
      ApiEndpoints.jobPlanV2Monitor(planId),
      data: {
        'userId': sessionManager.employeeId ?? '',
        'commandId': metadata.commandId,
        'expectedVersion': metadata.expectedVersion,
        if (verifiedTotalMinutes != null)
          'verifiedTotalMinutes': verifiedTotalMinutes,
        if (actualStart != null) 'actualStart': actualStart,
        if (actualFinish != null) 'actualFinish': actualFinish,
        if (progressSeen != null) 'progressSeen': progressSeen,
        if ((note ?? '').isNotEmpty) 'note': note,
      },
    );
    final payload = response.data;
    if (payload is Map<String, dynamic>) return payload;
    return {'planId': planId};
  }

  @override
  Future<Map<String, dynamic>> validatePlan({
    required String planId,
    required CommandMetadata metadata,
    int? verifiedTotalMinutes,
    int? progressSeen,
    String? note,
  }) async {
    final response = await apiClient.post(
      ApiEndpoints.jobPlanV2Validate(planId),
      data: {
        'userId': sessionManager.employeeId ?? '',
        'commandId': metadata.commandId,
        'expectedVersion': metadata.expectedVersion,
        if (verifiedTotalMinutes != null)
          'verifiedTotalMinutes': verifiedTotalMinutes,
        if (progressSeen != null) 'progressSeen': progressSeen,
        if ((note ?? '').isNotEmpty) 'note': note,
      },
    );
    final payload = response.data;
    if (payload is Map<String, dynamic>) return payload;
    return {'planId': planId};
  }

  // ─── GET /sm/job-plans/dropdowns ───────────────────────────────
  // Returns { divisions, panels, units, users, jobTypes }
  @override
  Future<Map<String, List<Map<String, dynamic>>>> getDropdowns({
    String? divisionId,
    String? carId,
    String? coreId,
    String? searchUser,
    int userLimit = 200,
  }) async {
    String? resolvedDivId;
    if ((divisionId ?? '').isNotEmpty) {
      resolvedDivId = int.tryParse(divisionId!) != null
          ? divisionId
          : await _resolveNumericDivisionId(divisionId);
    }

    final response = await apiClient.get(
      ApiEndpoints.jobPlanDropdowns,
      queryParameters: {
        'userId': sessionManager.employeeId ?? '',
        if ((resolvedDivId ?? '').isNotEmpty) 'divisionId': resolvedDivId,
        if ((carId ?? '').trim().isNotEmpty) 'carId': carId,
        if ((coreId ?? '').trim().isNotEmpty) 'coreId': coreId,
      },
      options: Options(
        extra: {'useCache': true, 'cacheDuration': Duration(minutes: 5)},
      ),
    );
    // response.data is already inner payload: { divisions, panels, units, users, jobTypes }
    final payload = response.data as Map<String, dynamic>? ?? {};
    return {
      'cars': _asMapList(payload['cars']), // BE key: "cars"
      'panels': _asMapList(payload['panels']),
      'countdowns': _asMapList(payload['countdowns'] ?? payload['cores']),
      'jobTypes': _asMapList(
        payload['jobTypes'],
      ).map(_normalizeDropdownJobType).toList(),
      'divisions': _asMapList(payload['divisions']),
      'users': _asMapList(
        payload['users'],
      ).map(_normalizeDropdownUser).toList(),
    };
  }

  // ─── GET /sm/job-plans/dropdowns (for additional form) ─────────
  @override
  Future<Map<String, dynamic>> getAdditionalDropdowns({
    String? divisionId,
  }) async {
    String? resolvedDivId;
    if ((divisionId ?? '').isNotEmpty) {
      resolvedDivId = int.tryParse(divisionId!) != null
          ? divisionId
          : await _resolveNumericDivisionId(divisionId);
    }
    final response = await apiClient.get(
      ApiEndpoints.jobPlanDropdowns,
      queryParameters: {
        'userId': sessionManager.employeeId ?? '',
        if ((resolvedDivId ?? '').isNotEmpty) 'divisionId': resolvedDivId,
      },
      options: Options(
        extra: {'useCache': true, 'cacheDuration': Duration(minutes: 5)},
      ),
    );
    final payload = response.data as Map<String, dynamic>? ?? {};
    return {
      ...payload,
      'jobTypes': _asMapList(
        payload['jobTypes'],
      ).map(_normalizeDropdownJobType).toList(),
      'users': _asMapList(
        payload['users'],
      ).map(_normalizeDropdownUser).toList(),
    };
  }

  // ─── Dropdown users — reuse /dropdowns endpoint ─────────────────
  // BE does not have a separate /dropdowns/users endpoint
  @override
  Future<List<Map<String, dynamic>>> getDropdownUsers({
    required String divisionId,
    String? search,
    int limit = 200,
  }) async {
    final resolvedDivId = int.tryParse(divisionId) != null
        ? divisionId
        : await _resolveNumericDivisionId(divisionId);
    final response = await apiClient.get(
      ApiEndpoints.jobPlanDropdowns,
      queryParameters: {
        'userId': sessionManager.employeeId ?? '',
        'divisionId': resolvedDivId ?? divisionId,
      },
      options: Options(
        extra: {'useCache': true, 'cacheDuration': Duration(minutes: 5)},
      ),
    );
    final payload = response.data as Map<String, dynamic>? ?? {};
    return _asMapList(payload['users']).map(_normalizeDropdownUser).toList();
  }

  // ─── GET /sm/job-plans?action=draft ────────────────────────────
  @override
  Future<Map<String, dynamic>?> getDraft({required String userId}) =>
      _readDraft(userId);

  Map<String, dynamic> _responseMap(Object? payload) {
    if (payload is! Map<String, dynamic>) {
      throw const FormatException('Respons Job Plan tidak valid.');
    }
    final data = payload['data'];
    return data is Map<String, dynamic> ? data : payload;
  }

  Future<Map<String, dynamic>> _readDraft(String userId) async {
    final response = await apiClient.get(
      ApiEndpoints.jobPlans,
      queryParameters: {'action': 'draft', 'userId': userId},
    );
    final payload = _responseMap(response.data);
    if (payload['items'] is! List) {
      throw const FormatException('Respons draft tidak valid.');
    }
    return _normalizeDraftPayloadMap(payload);
  }

  String _draftIdentity(Map<String, dynamic> item) =>
      _draftCommandId('', item, 'identity');

  Map<String, dynamic> _retainDraftLink(
    Map<String, dynamic> item,
    Map<String, dynamic>? old,
  ) => {
    ...?old,
    ...item,
    for (final key in [
      'operationalPlanId',
      'operationalCreatePayload',
      'operationalDraftPayload',
      'operationalCreateRevision',
    ])
      if (old?.containsKey(key) == true) key: old![key],
  };

  List<Map<String, dynamic>> _draftRows(Map<String, dynamic> draft) =>
      (draft['items'] as List)
          .map((row) => Map<String, dynamic>.from(row as Map))
          .toList();

  Future<void> _writeDraft(
    String userId,
    Map<String, dynamic> draft,
    List<Map<String, dynamic>> items,
  ) async {
    await apiClient.post(
      ApiEndpoints.jobPlans,
      data: {
        'action': 'save_draft',
        'userId': userId,
        'sourceType': draft['sourceType'] ?? 'COUNTDOWN',
        'replaceItems': true,
        'note': draft['note'],
        if (draft['sourceRefId'] != null) 'sourceRefId': draft['sourceRefId'],
        'items': items,
      },
    );
  }

  Future<void> _persistSubmissionItem(
    String userId,
    Map<String, dynamic> item,
  ) async {
    final draft = await _readDraft(userId);
    final rows = _draftRows(draft);
    final index = rows.indexWhere(
      (row) => _draftIdentity(row) == _draftIdentity(item),
    );
    if (index < 0) {
      rows.add(item);
    } else {
      rows[index] = Map<String, dynamic>.from(item);
    }
    await _writeDraft(userId, draft, rows);
  }

  Future<void> _removeSubmittedItem(
    String userId,
    Map<String, dynamic> item,
  ) async {
    final draft = await _readDraft(userId);
    final rows = _draftRows(draft);
    rows.removeWhere((row) => _draftIdentity(row) == _draftIdentity(item));
    await _writeDraft(userId, draft, rows);
  }

  Map<String, dynamic> _countdownCreatePayload(
    String userId,
    Map<String, dynamic> item,
  ) => {
    'userId': userId,
    if (_firstText([item['draftItemId']]).isNotEmpty)
      'draftItemId': item['draftItemId'],
    'coreId': '${item['coreId'] ?? item['core_id'] ?? ''}'.trim(),
    'employeeId':
        '${item['assignedUserId'] ?? item['employeeId'] ?? item['employee_id'] ?? ''}'
            .trim(),
    'taskDate':
        '${item['taskDate'] ?? item['task_date'] ?? item['workDate'] ?? ''}'
            .trim(),
    'plannedStartMinute': _draftStartMinute(item),
    'plannedWorkMinutes': _draftWorkMinutes(item),
    'jobDescription': _itemJobDescription(item),
    'note': item['note']?.toString(),
    'isOvertime': _toBool(item['isOvertime'] ?? item['is_overtime']),
    'isRework': _toBool(item['isRework'] ?? item['is_rework']),
    'isPriority': _toBool(item['isPriority'] ?? item['is_priority']),
    if (_toBool(item['urgent'] ?? item['isUrgent'])) 'urgent': true,
    if (_firstText([
      item['replacesPlanId'],
      item['replaces_plan_id'],
    ]).isNotEmpty)
      'replacesPlanId': _firstText([
        item['replacesPlanId'],
        item['replaces_plan_id'],
      ]),
  };

  Future<String> _semanticCommandId(
    String prefix,
    Map<String, dynamic> payload,
  ) async {
    final hash = await Sha256().hash(utf8.encode(jsonEncode(payload)));
    return '$prefix-${hash.bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join()}';
  }

  Future<Map<String, dynamic>> _linkedPlan(
    String userId,
    Map<String, dynamic> item,
  ) async {
    final draftId = _firstText([item['draftItemId']]);
    if (draftId.startsWith('qc-rework:')) {
      final payload = _countdownCreatePayload(userId, item);
      final response = await apiClient.post(
        ApiEndpoints.jobPlansV2,
        data: {
          ...payload,
          'commandId': await _semanticCommandId('mobile-qc-draft', payload),
        },
      );
      final data = _responseMap(response.data);
      final planId = _firstText([data['planId'], data['plan_id']]);
      if (planId.isEmpty) {
        throw const FormatException('Plan hasil create tidak ditemukan.');
      }
      item['operationalPlanId'] = planId;
      return _responseMap(
        (await apiClient.get(
          ApiEndpoints.jobPlanV2(planId),
          queryParameters: {'userId': userId},
        )).data,
      );
    }
    var planId = _firstText([item['linkedPlanId'], item['operationalPlanId']]);
    if (planId.isNotEmpty) item['operationalPlanId'] = planId;
    if (planId.isEmpty) {
      var saved = item['operationalCreatePayload'];
      if (saved is! Map) {
        final payload = _countdownCreatePayload(userId, item);
        saved = {
          ...payload,
          'commandId': await _semanticCommandId(
            '${_draftCommandId(userId, item, 'create')}-r${item['operationalCreateRevision'] ?? 0}',
            payload,
          ),
        };
        item['operationalCreatePayload'] = saved;
        await _persistSubmissionItem(userId, item);
      }
      final response = await apiClient.post(
        ApiEndpoints.jobPlansV2,
        data: saved,
      );
      final data = _responseMap(response.data);
      planId = _firstText([data['planId'], data['plan_id']]);
      if (planId.isEmpty) {
        throw const FormatException('Plan hasil create tidak ditemukan.');
      }
      item['operationalPlanId'] = planId;
      await _persistSubmissionItem(userId, item);
    }
    return _responseMap(
      (await apiClient.get(
        ApiEndpoints.jobPlanV2(planId),
        queryParameters: {'userId': userId},
      )).data,
    );
  }

  Future<void> _cancelLinkedDraft(
    String userId,
    Map<String, dynamic> item,
  ) async {
    if (_firstText([item['linkedPlanId'], item['operationalPlanId']]).isEmpty &&
        item['operationalCreatePayload'] is! Map) {
      return;
    }
    late Map<String, dynamic> plan;
    try {
      plan = await _linkedPlan(userId, item);
    } on DioException catch (error) {
      final status = error.response?.statusCode;
      if (_firstText([item['operationalPlanId']]).isEmpty &&
          error.requestOptions.method == 'POST' &&
          error.requestOptions.path.endsWith('/sm/job-plans/v2') &&
          {400, 403, 404, 409, 422}.contains(status)) {
        return;
      }
      rethrow;
    }
    final state = _firstText([plan['approvalState'], plan['approval_state']]);
    if (state == 'CANCELLED') return;
    final planId = item['operationalPlanId'] as String;
    final version = _intValue(plan['version']);
    if (version == null) {
      throw const FormatException('Versi plan tidak tersedia.');
    }
    await apiClient.put(
      ApiEndpoints.jobPlanV2(planId),
      data: {
        'action': 'cancel',
        'userId': userId,
        'commandId': 'mobile-cancel-$planId-$version',
        'expectedVersion': version,
        'rejectReason': 'Dihapus oleh pengaju',
      },
    );
  }

  Future<String> _submitCountdownDraft(
    String userId,
    Map<String, dynamic> item,
  ) async {
    var plan = await _linkedPlan(userId, item);
    final desired = _countdownCreatePayload(userId, item);
    final qcRework = _firstText([item['draftItemId']]).startsWith('qc-rework:');
    var stored = Map<String, dynamic>.from(
      (qcRework
              ? _countdownCreatePayload(userId, {
                  ...plan,
                  'draftItemId': item['draftItemId'],
                })
              : item['operationalDraftPayload'] ??
                    item['operationalCreatePayload'] ??
                    _countdownCreatePayload(userId, {
                      ...plan,
                      'draftItemId': item['draftItemId'],
                    }))
          as Map,
    );
    stored.remove('commandId');
    var state = _firstText([plan['approvalState'], plan['approval_state']]);
    final needsReplacement =
        stored['coreId'] != desired['coreId'] ||
        stored['isOvertime'] != desired['isOvertime'] ||
        _toBool(stored['urgent']) != _toBool(desired['urgent']) ||
        stored['replacesPlanId'] != desired['replacesPlanId'];
    if (state == 'CANCELLED') {
      if (qcRework) {
        throw StateError(
          'Draft rework sudah dihapus. Muat ulang daftar draft.',
        );
      }
      final currentRows = _draftRows(await _readDraft(userId));
      if (!currentRows.any(
        (row) => _draftIdentity(row) == _draftIdentity(item),
      )) {
        throw StateError('Draft sudah dihapus. Muat ulang daftar draft.');
      }
    }
    if (state == 'CANCELLED' || needsReplacement && state == 'DRAFT') {
      if (state == 'DRAFT') await _cancelLinkedDraft(userId, item);
      item.remove('operationalPlanId');
      item.remove('operationalCreatePayload');
      item.remove('operationalDraftPayload');
      item['operationalCreateRevision'] =
          (_intValue(item['operationalCreateRevision']) ?? 0) + 1;
      await _persistSubmissionItem(userId, item);
      return _submitCountdownDraft(userId, item);
    }
    if (state != 'DRAFT') {
      if (!{
            'DIVISION_REVIEW',
            'UNIT_REVIEW',
            'MANAGEMENT_REVIEW',
            'APPROVED',
          }.contains(state) ||
          !mapEquals(stored, desired)) {
        throw StateError(
          'Plan sudah berubah. Muat ulang antrean sebelum mengubah draft.',
        );
      }
    } else {
      if (!mapEquals(stored, desired)) {
        final version = _intValue(plan['version']);
        if (version == null) {
          throw const FormatException('Versi plan tidak tersedia.');
        }
        final edits = {...desired}
          ..remove('coreId')
          ..remove('isOvertime')
          ..remove('urgent');
        final response = await apiClient.put(
          ApiEndpoints.jobPlanV2(item['operationalPlanId'] as String),
          data: {
            ...edits,
            'action': 'edit_draft',
            'expectedVersion': version,
            'commandId': await _semanticCommandId(
              'mobile-edit-${item['operationalPlanId']}-$version',
              desired,
            ),
          },
        );
        plan = _responseMap(response.data);
        item['operationalDraftPayload'] = desired;
        await _persistSubmissionItem(userId, item);
      }
      final version = _intValue(plan['version']);
      if (version == null) {
        throw const FormatException('Versi plan tidak tersedia.');
      }
      await apiClient.put(
        ApiEndpoints.jobPlanV2(item['operationalPlanId'] as String),
        data: {
          'action': 'submit',
          'userId': userId,
          'commandId': 'mobile-submit-${item['operationalPlanId']}-$version',
          'expectedVersion': version,
        },
      );
    }
    final id = item['operationalPlanId'] as String;
    await _removeSubmittedItem(userId, item);
    return id;
  }

  // ─── POST /sm/job-plans  action=save_draft ─────────────────────
  @override
  Future<void> saveDraft({
    required String userId,
    required List<Map<String, dynamic>> items,
    required String sourceType,
    bool replaceItems = true,
    String? note,
  }) async {
    final previous = _draftRows(await _readDraft(userId));
    final normalizedItems = items.map((item) {
      final old = previous
          .where((row) => _draftIdentity(row) == _draftIdentity(item))
          .firstOrNull;
      return _normalizeDraftItem(_retainDraftLink(item, old), draftNote: note);
    }).toList();
    if (replaceItems) {
      final retained = normalizedItems.map(_draftIdentity).toSet();
      for (final old in previous.where(
        (row) => !retained.contains(_draftIdentity(row)),
      )) {
        await _cancelLinkedDraft(userId, old);
      }
    }
    final firstItem = normalizedItems.isNotEmpty
        ? normalizedItems.first
        : <String, dynamic>{};
    final sourceRefId = _resolveSharedSourceRefId(normalizedItems);
    final normalizedNote = _resolveNote(
      note: note,
      jobDescription: _itemJobDescription(firstItem),
      panelName: _itemPanelName(firstItem),
    );
    await apiClient.post(
      ApiEndpoints.jobPlans,
      data: {
        'action': 'save_draft',
        'userId': userId,
        'sourceType': sourceType,
        if (sourceRefId != null) 'sourceRefId': sourceRefId,
        'replaceItems': replaceItems,
        'note': normalizedNote,
        'items': normalizedItems,
      },
    );
  }

  // ─── POST /sm/job-plans  action=delete_draft ───────────────────
  @override
  Future<void> deleteDraft({required String userId}) async {
    for (final item in _draftRows(await _readDraft(userId))) {
      await _cancelLinkedDraft(userId, item);
    }
    await apiClient.post(
      ApiEndpoints.jobPlans,
      data: {'action': 'delete_draft', 'userId': userId},
    );
  }

  // ─── POST /sm/job-plans  action=submit ─────────────────────────
  // BE DraftPlanItem fields: coreId, carId, divisionId, panelId, panelCustomNote,
  //   jobTypeId, assignedUserId, taskDate, startTime, finishTime, targetHours,
  //   isOvertime, jobDescription
  // BE returns: { "createdIds": [...] }
  @override
  Future<List<String>> submitDraft({
    required String userId,
    required List<Map<String, dynamic>> items,
    required String sourceType,
    String? note,
  }) async {
    if (items.isEmpty) return <String>[];
    final previous = _draftRows(await _readDraft(userId));
    final normalizedItems = items.map((item) {
      final old = previous
          .where((row) => _draftIdentity(row) == _draftIdentity(item))
          .firstOrNull;
      return _normalizeDraftItem(_retainDraftLink(item, old), draftNote: note);
    }).toList();

    final rejectedItems = normalizedItems.where(_isRejectedDraftItem).toList();
    final v2RejectedItems = rejectedItems
        .where(_isV2RejectedDraftItem)
        .toList();
    final legacyRejectedItems = rejectedItems
        .where((item) => !_isV2RejectedDraftItem(item))
        .toList();
    final freshItems = normalizedItems
        .where((item) => !_isRejectedDraftItem(item))
        .toList();
    final countdownItems = normalizedItems
        .where((item) => !_isRejectedDraftItem(item))
        .where(_isCountdownDraftItem)
        .toList();
    final legacyItems = freshItems
        .where((item) => !_isCountdownDraftItem(item))
        .toList();
    final createdIds = <String>[];

    for (final item in v2RejectedItems) {
      final rejectedPlanId = _rejectedPlanId(item);
      final editResponse = await apiClient.put(
        ApiEndpoints.jobPlanV2(rejectedPlanId),
        data: {
          'action': 'edit_draft',
          'userId': userId,
          'commandId': _draftCommandId(userId, item, 'edit-rejected'),
          'expectedVersion':
              _intValue(item['rejectedPlanVersion'] ?? item['version']) ?? 1,
          'employeeId': '${item['assignedUserId'] ?? item['employeeId'] ?? ''}'
              .trim(),
          'taskDate': '${item['taskDate'] ?? item['workDate'] ?? ''}'.trim(),
          'plannedStartMinute': _draftStartMinute(item),
          'plannedWorkMinutes': _draftWorkMinutes(item),
          'jobDescription': _itemJobDescription(item),
          'note': item['note']?.toString(),
        },
      );
      final editPayload = editResponse.data;
      final editData = editPayload is Map<String, dynamic>
          ? editPayload['data']
          : null;
      final nextVersion =
          _intValue(
            editData is Map<String, dynamic>
                ? editData['version']
                : (editPayload is Map<String, dynamic>
                      ? editPayload['version']
                      : null),
          ) ??
          ((_intValue(item['rejectedPlanVersion'] ?? item['version']) ?? 1) +
              1);

      await apiClient.put(
        ApiEndpoints.jobPlanV2(rejectedPlanId),
        data: {
          'action': 'submit',
          'userId': userId,
          'commandId': _draftCommandId(userId, item, 'resubmit'),
          'expectedVersion': nextVersion,
        },
      );
      createdIds.add(rejectedPlanId);
      await _removeSubmittedItem(userId, item);
    }

    for (final item in legacyRejectedItems) {
      final rejectedPlanId = _rejectedPlanId(item);
      final response = await apiClient.put(
        ApiEndpoints.jobPlans,
        data: {
          'action': 'resubmit',
          'userId': userId,
          'planId': rejectedPlanId,
          'items': [item],
        },
      );
      final payload = response.data;
      if (payload is Map<String, dynamic>) {
        final data = payload['data'];
        final planId = data is Map<String, dynamic>
            ? data['planId'] ?? data['plan_id']
            : payload['planId'] ?? payload['plan_id'];
        createdIds.add((planId ?? rejectedPlanId).toString());
      } else {
        createdIds.add(rejectedPlanId);
      }
      await _removeSubmittedItem(userId, item);
    }

    for (final item in countdownItems) {
      createdIds.add(await _submitCountdownDraft(userId, item));
    }

    if (legacyItems.isEmpty) return createdIds;

    final firstItem = legacyItems.isNotEmpty
        ? legacyItems.first
        : <String, dynamic>{};
    final sourceRefId = _resolveSharedSourceRefId(legacyItems);
    final normalizedNote = _resolveNote(
      note: note,
      jobDescription: _itemJobDescription(firstItem),
      panelName: _itemPanelName(firstItem),
    );
    final response = await apiClient.post(
      ApiEndpoints.jobPlans,
      data: {
        'action': 'submit',
        'userId': userId,
        'sourceType': sourceType,
        if (sourceRefId != null) 'sourceRefId': sourceRefId,
        'note': normalizedNote,
        'items': legacyItems,
      },
    );
    final payload = response.data;
    List<dynamic> ids = [];
    if (payload is Map<String, dynamic>) {
      ids = payload['createdIds'] as List<dynamic>? ?? [];
    }
    createdIds.addAll(ids.map((e) => e.toString()));
    for (final item in legacyItems) {
      await _removeSubmittedItem(userId, item);
    }
    return createdIds;
  }

  // ─── POST /sm/job-plans  action=submit (shortcut for createPlan) ─
  @override
  Future<Map<String, dynamic>> createPlan({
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
    final normalizedSourceType = sourceType.trim().toUpperCase();
    final requiresPanelId =
        coreId.trim().isEmpty && normalizedSourceType != 'WO';
    if (requiresPanelId && panelId == null) {
      throw ArgumentError('panelId master wajib diisi untuk membuat Job Plan.');
    }
    final divisionId = await _resolveDivisionId(assignedDivision);
    final jobTypeId = await _resolveJobTypeId(description, assignedDivision);
    final normalizedNote = _resolveNote(
      note: note,
      jobDescription: description,
      panelName: panelName,
    );

    final item = <String, dynamic>{
      if (coreId.trim().isNotEmpty) 'coreId': coreId,
      if (carId.trim().isNotEmpty) 'carId': carId,
      if (sourceRefId.trim().isNotEmpty) 'sourceRefId': sourceRefId,
      'divisionId': divisionId,
      if (panelId != null) 'panelId': panelId,
      'panelCustomNote': panelName,
      'jobTypeId': jobTypeId,
      'assignedUserId': assignedUserId,
      'taskDate': workDate,
      'startTime': startTime,
      'finishTime': finishTime,
      'targetHours': targetHours,
      if (totalProjectHours != null) 'totalProjectHours': totalProjectHours,
      if ((startDate ?? '').trim().isNotEmpty) 'startDate': startDate,
      if ((deadlineDate ?? '').trim().isNotEmpty) 'deadlineDate': deadlineDate,
      'isOvertime': isOvertime,
      'isNonTechnicalJob': isNonTechnicalJob,
      if (isUrgent) 'urgent': true,
      'jobDescription': description,
    };

    final response = await apiClient.post(
      ApiEndpoints.jobPlans,
      data: {
        'action': 'submit',
        'userId': sessionManager.employeeId ?? '',
        'sourceType': normalizedSourceType,
        if (sourceRefId.trim().isNotEmpty) 'sourceRefId': sourceRefId,
        'note': normalizedNote,
        'items': [item],
      },
    );

    final payload = response.data;
    List<dynamic> createdIds = [];
    if (payload is Map<String, dynamic>) {
      createdIds = payload['createdIds'] as List<dynamic>? ?? [];
    }

    if (createdIds.isNotEmpty) {
      final plans = await getPlans();
      final matched = plans
          .where((p) => createdIds.contains(p['planId']))
          .toList();
      if (matched.isNotEmpty) return matched.first;
    }

    return {
      'planId': createdIds.isNotEmpty ? createdIds.first : 'pending',
      'coreId': coreId,
      'carId': carId,
      'sourceType': sourceType,
      'urgent': isUrgent,
      'sourceRefId': sourceRefId,
      'unitName': unitName,
      'panelName': panelName,
      'assignedDivision': assignedDivision,
      'assignedUserId': assignedUserId,
      'assignedTo': assignedTo,
      'description': description,
      'targetHours': targetHours,
      'totalProjectHours': totalProjectHours ?? targetHours,
      'workDate': workDate,
      'startTime': startTime,
      'finishTime': finishTime,
      'isOvertime': isOvertime,
      'deadline': deadlineDate ?? workDate,
      'status': initialStatus ?? 'PLAN',
      'note': note,
    };
  }

  // ─── PUT /sm/job-plans  action=approve ─────────────────────────
  // BE req: { action, userId, planId }
  // BE res: { "planId": "..." }
  @override
  Future<Map<String, dynamic>> approvePlan({
    required String planId,
    required String userId,
  }) async {
    final response = await apiClient.put(
      ApiEndpoints.jobPlans,
      data: {'action': 'approve', 'userId': userId, 'planId': planId},
    );
    final payload = response.data;
    if (payload is Map<String, dynamic>) return payload;
    return {'planId': planId};
  }

  // ─── PUT /sm/job-plans  action=reject ──────────────────────────
  // BE req: { action, userId, planId, rejectNote }
  @override
  Future<Map<String, dynamic>> rejectPlan({
    required String planId,
    required String userId,
    required String rejectNote,
  }) async {
    final response = await apiClient.put(
      ApiEndpoints.jobPlans,
      data: {
        'action': 'reject',
        'userId': userId,
        'planId': planId,
        'rejectNote': rejectNote, // BE field: rejectNote (bukan rejectNotes)
      },
    );
    final payload = response.data;
    if (payload is Map<String, dynamic>) return payload;
    return {'planId': planId};
  }

  // ─── PUT /sm/job-plans  action=resubmit ────────────────────────
  // BE req: { action, userId, planId, items: [{startTime, finishTime, targetHours}] }
  @override
  Future<Map<String, dynamic>> resubmitPlan({
    required String planId,
    required String userId,
    required List<Map<String, dynamic>> items,
  }) async {
    final response = await apiClient.put(
      ApiEndpoints.jobPlans,
      data: {
        'action': 'resubmit',
        'userId': userId,
        'planId': planId,
        'items': items,
      },
    );
    final payload = response.data;
    if (payload is Map<String, dynamic>) return payload;
    return {'planId': planId};
  }

  // ─── PUT /sm/job-plans  action=delete ──────────────────────────
  @override
  Future<void> deleteRejectedPlan({
    required String planId,
    required String userId,
  }) async {
    await apiClient.put(
      ApiEndpoints.jobPlans,
      data: {'action': 'delete', 'userId': userId, 'planId': planId},
    );
  }

  // ─── reviewPlan → maps to approve/reject ───────────────────────
  @override
  Future<Map<String, dynamic>> reviewPlan({
    required String planId,
    required bool approved,
  }) async {
    if (approved) {
      await approvePlan(
        planId: planId,
        userId: sessionManager.employeeId ?? '',
      );
      if (_roleCode == 'ADV') {
        _statusOverrides[planId] = 'PENDING_KP';
      } else if (_roleCode == 'KP') {
        _statusOverrides[planId] = 'PENDING_MP';
      } else {
        _statusOverrides[planId] = 'PLAN';
      }
    } else {
      await rejectPlan(
        planId: planId,
        userId: sessionManager.employeeId ?? '',
        rejectNote: 'Ditolak via mobile',
      );
      _statusOverrides[planId] = 'REJECTED';
    }

    final plans = await getPlans();
    return plans.firstWhere(
      (item) => item['planId'] == planId,
      orElse: () => ({
        'planId': planId,
        'coreId': '',
        'carId': '',
        'sourceType': 'ADDITIONAL',
        'sourceRefId': '',
        'unitName': '-',
        'panelName': '-',
        'assignedDivision': '',
        'assignedUserId': '',
        'assignedTo': '-',
        'description': '-',
        'targetHours': 0.0,
        'workDate': '',
        'startTime': '08:00',
        'finishTime': '12:00',
        'isOvertime': false,
        'deadline': '',
        'status': approved ? 'PLAN' : 'REJECTED',
        'note': approved ? '' : 'Ditolak via mobile',
      }),
    );
  }

  // ─── updatePlan → maps to resubmit ─────────────────────────────
  // BE tidak punya action=update; gunakan resubmit dengan 1 item
  @override
  Future<Map<String, dynamic>> updatePlan({
    required String planId,
    required double targetHours,
    required String deadline,
  }) async {
    await resubmitPlan(
      planId: planId,
      userId: sessionManager.employeeId ?? '',
      items: [
        {
          'targetHours': targetHours,
          'taskDate': deadline,
          'startTime': '08:00',
          'finishTime': '16:00',
        },
      ],
    );

    final plans = await getPlans();
    return plans.firstWhere(
      (item) => item['planId'] == planId,
      orElse: () => ({
        'planId': planId,
        'coreId': '',
        'carId': '',
        'sourceType': 'ADDITIONAL',
        'sourceRefId': '',
        'unitName': '-',
        'panelName': '-',
        'assignedDivision': '',
        'assignedUserId': '',
        'assignedTo': '-',
        'description': '-',
        'targetHours': targetHours,
        'workDate': deadline,
        'startTime': '08:00',
        'finishTime': '16:00',
        'isOvertime': false,
        'deadline': deadline,
        'status': 'PLAN',
        'note': '',
      }),
    );
  }

  // ─── Response normalization ─────────────────────────────────────
  Map<String, dynamic> _v2PlanAsLegacy(Map<String, dynamic> item) {
    final plannedStartMinute = _intValue(
      item['plannedStartMinute'] ??
          item['planned_start_minute'] ??
          item['startMinute'] ??
          item['start_minute'],
    );
    final plannedWorkMinutes = _intValue(
      item['plannedWorkMinutes'] ??
          item['planned_work_minutes'] ??
          item['durationMinutes'] ??
          item['duration_minutes'],
    );
    final startTime = plannedStartMinute == null
        ? (item['startTime'] ?? item['targetStartHours'])
        : _minutesToClock(plannedStartMinute);
    final finishMinute = _intValue(
      item['plannedFinishMinute'] ?? item['planned_finish_minute'],
    );
    final finishTime = finishMinute != null
        ? _minutesToClock(finishMinute)
        : plannedStartMinute == null || plannedWorkMinutes == null
        ? (item['finishTime'] ?? item['targetFinishHours'])
        : _minutesToClock(plannedStartMinute + plannedWorkMinutes);

    return {
      'planId': item['planId'] ?? item['plan_id'] ?? '',
      'coreId': item['coreId'] ?? item['core_id'] ?? '',
      'carId': item['carId'] ?? item['car_id'] ?? item['unitId'] ?? '',
      'unitId':
          item['unitId'] ??
          item['unit_id'] ??
          item['carId'] ??
          item['car_id'] ??
          '',
      'divisionId': item['divisionId'] ?? item['division_id'] ?? '',
      'panelId': item['panelId'] ?? item['panel_id'] ?? '',
      'sourceType': item['sourceType'] ?? item['source_type'] ?? 'COUNTDOWN',
      'sourceRefId': item['sourceRefId'] ?? item['source_ref_id'] ?? '',
      'unitName': item['unitName'] ?? item['unit_name'] ?? '',
      'panelName': item['panelName'] ?? item['panel_name'] ?? '',
      'divisionName': item['divisionName'] ?? item['division_name'] ?? '',
      'assignedUserId':
          item['employeeId'] ?? item['employee_id'] ?? item['assignedUserId'],
      'assignedUserName':
          item['employeeName'] ??
          item['employee_name'] ??
          item['assignedUserName'],
      'jobdescription':
          item['jobDescription'] ??
          item['jobdescription'] ??
          item['description'] ??
          item['countdownName'] ??
          '',
      'targetHours': plannedWorkMinutes == null
          ? (item['targetHours'] ?? item['dailyTargetHours'])
          : plannedWorkMinutes / 60,
      'taskDate': item['taskDate'] ?? item['task_date'] ?? item['workDate'],
      'startTime': startTime,
      'finishTime': finishTime,
      'isOvertime': item['isOvertime'] ?? item['is_overtime'] ?? false,
      'availableActions':
          item['availableActions'] ?? item['available_actions'] ?? const [],
      'urgent': _toBool(item['urgent'] ?? item['isUrgent']),
      'replacesPlanId': item['replacesPlanId'] ?? item['replaces_plan_id'],
      'replacedByPlanId':
          item['replacedByPlanId'] ?? item['replaced_by_plan_id'],
      'accumulatedMinutes':
          item['accumulatedMinutes'] ?? item['accumulated_work_minutes'] ?? 0,
      'deadlineDate':
          item['deadlineDate'] ?? item['deadline_date'] ?? item['deadline'],
      'status':
          item['status'] ??
          item['approvalState'] ??
          item['approval_state'] ??
          item['planStatus'] ??
          'PLAN',
      'approvalState': item['approvalState'] ?? item['approval_state'],
      'executionState': item['executionState'] ?? item['execution_state'],
      'ledgerState': item['ledgerState'] ?? item['ledger_state'],
      'createdBy': item['createdBy'] ?? item['created_by'],
      'version': item['version'],
      'source': item['source'],
      'readOnly': item['readOnly'] ?? item['read_only'] ?? false,
      'note': item['note'] ?? item['remarks'] ?? '',
    };
  }

  Map<String, dynamic> _normalizePlan(Map<String, dynamic> item) {
    final assignedUserId = _firstText([
      item['assignedUserId'],
      item['assigned_user_id'],
      item['employeeId'],
      item['employee_id'],
    ]);
    final assignedTo = _firstText([
      item['assignedUserName'],
      item['assigned_user_name'],
      item['employeeName'],
      item['employee_name'],
      item['full_name'],
      item['assignedTo'],
      item['assigned_to'],
      if (assignedUserId.isNotEmpty) assignedUserId,
    ]);
    final assignedDivision = _firstText([
      item['assignedDivision'],
      item['assigned_division'],
      item['divisionName'],
      item['division_name'],
      item['division'],
    ]);
    final plannedWorkMinutes = _intValue(
      item['plannedWorkMinutes'] ??
          item['planned_work_minutes'] ??
          item['durationMinutes'] ??
          item['duration_minutes'],
    );
    final dailyTarget = _parseHours(
      plannedWorkMinutes != null
          ? plannedWorkMinutes / 60
          : item['targetHours'] ?? item['dailyTargetHours'],
    );
    final plannedStartMinute = _intValue(
      item['plannedStartMinute'] ??
          item['planned_start_minute'] ??
          item['startMinute'] ??
          item['start_minute'],
    );
    final plannedFinishMinute = _intValue(
      item['plannedFinishMinute'] ?? item['planned_finish_minute'],
    );
    final startTime =
        (plannedStartMinute == null
            ? null
            : _minutesToClock(plannedStartMinute)) ??
        _normalizeTime(item['startTime'] ?? item['targetStartHours']) ??
        '08:00';
    final finishTime =
        (plannedFinishMinute == null
            ? null
            : _minutesToClock(plannedFinishMinute)) ??
        _normalizeTime(item['finishTime'] ?? item['targetFinishHours']) ??
        _addHours(startTime, dailyTarget);
    final taskDate = _toDate(
      item['taskDate'] ??
          item['task_date'] ??
          item['workDate'] ??
          item['work_date'],
    );
    final normalizedStatus = _normalizeApprovalStatus(_pickStatusValue(item));

    return {
      'planId': _firstText([item['planId'], item['plan_id'], item['id']]),
      'coreId': _firstText([item['coreId'], item['core_id']]),
      'carId': _firstText([item['carId'], item['car_id']]),
      'unitId': '${item['unitId'] ?? item['carId'] ?? ''}',
      'divisionId': '${item['divisionId'] ?? item['division_id'] ?? ''}',
      'panelId': '${item['panelId'] ?? item['panel_id'] ?? ''}',
      'sourceType': '${item['sourceType'] ?? 'ADDITIONAL'}',
      'sourceRefId': '${item['sourceRefId'] ?? ''}',
      'unitName': _firstText([
        item['unitName'],
        item['unit_name'],
        item['carName'],
        item['car_name'],
        item['carId'],
        item['car_id'],
      ]),
      'panelName': _firstText([
        item['panelName'],
        item['panel_name'],
        item['sectionName'],
        item['section_name'],
        item['panelCustomNote'],
        item['panel_custom_note'],
      ]),
      'assignedDivision': assignedDivision,
      'assignedUserId': assignedUserId,
      'assignedTo': assignedTo,
      'description':
          '${item['jobdescription'] ?? item['jobDescription'] ?? item['description'] ?? ''}',
      'targetHours': dailyTarget,
      'workDate': taskDate,
      'startTime': startTime,
      'finishTime': finishTime,
      'isOvertime': _toBool(item['isOvertime']),
      'availableActions':
          item['availableActions'] ?? item['available_actions'] ?? const [],
      'urgent': _toBool(item['urgent'] ?? item['isUrgent']),
      'replacesPlanId': item['replacesPlanId'] ?? item['replaces_plan_id'],
      'replacedByPlanId':
          item['replacedByPlanId'] ?? item['replaced_by_plan_id'],
      'accumulatedMinutes':
          item['accumulatedMinutes'] ?? item['accumulated_work_minutes'] ?? 0,
      'deadline': _toDate(item['deadlineDate']) == ''
          ? taskDate
          : _toDate(item['deadlineDate']),
      'status': normalizedStatus,
      'approvalState':
          '${item['approvalState'] ?? item['approval_state'] ?? ''}',
      'executionState':
          '${item['executionState'] ?? item['execution_state'] ?? ''}',
      'ledgerState': '${item['ledgerState'] ?? item['ledger_state'] ?? ''}',
      'createdBy': '${item['createdBy'] ?? item['created_by'] ?? ''}',
      'version': _intValue(item['version']) ?? 0,
      'source': '${item['source'] ?? ''}',
      'readOnly': _toBool(item['readOnly'] ?? item['read_only']),
      'note': _resolveNote(
        note: item['note']?.toString(),
        jobDescription:
            '${item['jobdescription'] ?? item['description'] ?? ''}',
        panelName: '${item['panelName'] ?? item['panel_name'] ?? '-'}',
      ),
    };
  }

  String _pickStatusValue(Map<String, dynamic> item) {
    for (final key in [
      'status',
      'approvalStatus',
      'planStatus',
      'currentStatus',
    ]) {
      final value = item[key];
      if (value == null) continue;
      final raw = '$value'.trim();
      if (raw.isNotEmpty && raw.toLowerCase() != 'null') return raw;
    }
    return 'PLAN';
  }

  String _normalizeApprovalStatus(String rawStatus) {
    return switch (rawStatus.trim().toUpperCase()) {
      'PENDING_PM' ||
      'PENDING_MANAGER' ||
      'PENDING_MP_APPROVAL' => 'PENDING_MP',
      'PENDING_PROJECT_HEAD' ||
      'PENDING_KEPALA_PROJECT' ||
      'PENDING_KP_APPROVAL' => 'PENDING_KP',
      'PENDING_ADVISOR' || 'PENDING_ADVISOR_APPROVAL' => 'PENDING_ADV',
      'DIVISION_REVIEW' => 'PENDING_ADV',
      'UNIT_REVIEW' => 'PENDING_KP',
      'MANAGEMENT_REVIEW' => 'PENDING_MP',
      'APPROVED' => 'PLAN',
      'CANCELLED' => 'CANCEL',
      final s => s,
    };
  }

  // ─── Dropdown resolvers ─────────────────────────────────────────

  Future<Map<String, List<Map<String, dynamic>>>> _getOrFetchDropdowns() async {
    return getDropdowns();
  }

  Future<String?> _resolveNumericDivisionId(String divisionName) async {
    try {
      final response = await apiClient.get(
        ApiEndpoints.jobPlanDropdowns,
        queryParameters: {'userId': sessionManager.employeeId ?? ''},
      );
      final payload = response.data as Map<String, dynamic>? ?? {};
      final divisions = _asMapList(payload['divisions']);
      final dName = divisionName.trim().toUpperCase();
      for (final d in divisions) {
        if (d['name']?.toString().toUpperCase() == dName) {
          return d['id']?.toString();
        }
      }
    } catch (_) {}
    return null;
  }

  Future<String> _resolveDivisionId(String divisionName) async {
    final dropdowns = await _getOrFetchDropdowns();
    final dName = divisionName.trim().toUpperCase();
    for (final d in (dropdowns['divisions'] ?? [])) {
      if (d['name']?.toString().toUpperCase() == dName) {
        return d['id'].toString();
      }
    }
    return await _resolveNumericDivisionId(divisionName) ?? '1';
  }

  Future<String> _resolveJobTypeId(
    String description,
    String divisionName,
  ) async {
    final dropdowns = await _getOrFetchDropdowns();
    final dName = divisionName.toUpperCase();
    String divId = '';
    for (final d in dropdowns['divisions'] ?? []) {
      if (d['name']?.toString().toUpperCase() == dName) {
        divId = d['id'].toString();
        break;
      }
    }
    final jTypes = (dropdowns['jobTypes'] ?? [])
        .where((jt) => jt['division_id']?.toString() == divId)
        .toList();
    final descUpper = description.toUpperCase();
    for (final jt in jTypes) {
      if (descUpper.contains(jt['job_name']?.toString().toUpperCase() ?? '')) {
        return jt['id'].toString();
      }
    }
    if (jTypes.isNotEmpty) return jTypes.first['id'].toString();
    return '1';
  }

  // ─── Type helpers ───────────────────────────────────────────────
  String _toDate(Object? value) {
    if (value == null) return '';
    final raw = '$value';
    if (raw.contains('T')) return raw.split('T').first;
    if (raw.length >= 10) return raw.substring(0, 10);
    return raw;
  }

  String? _normalizeTime(Object? value) {
    if (value is num) return _secondsToTime(value.toDouble());
    final raw = '$value';
    if (raw == 'null' || raw.isEmpty) return null;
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

  int? _intValue(Object? value) {
    if (value == null) return null;
    if (value is int) return value;
    if (value is num) return value.round();
    final raw = '$value'.trim();
    if (raw.isEmpty || raw.toLowerCase() == 'null') return null;
    return int.tryParse(raw);
  }

  String _minutesToClock(int minutes) {
    final normalizedMinutes = minutes % (24 * 60);
    final h = '${normalizedMinutes ~/ 60}'.padLeft(2, '0');
    final m = '${normalizedMinutes % 60}'.padLeft(2, '0');
    return '$h:$m';
  }

  bool _toBool(Object? value) {
    if (value is bool) return value;
    if (value is num) return value != 0;
    return '$value'.toLowerCase() == 'true' || '$value' == '1';
  }

  double _parseHours(Object? value) {
    if (value == null) return 0.0;
    if (value is num) return _normalizeHourNumber(value.toDouble());
    final raw = '$value';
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

  double _normalizeHourNumber(double v) {
    if (v <= 24) return v;
    if (v <= 24 * 60) return v / 60;
    return v / 3600;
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

  List<Map<String, dynamic>> _asMapList(Object? value) {
    if (value is! List) return <Map<String, dynamic>>[];
    return value
        .whereType<Map<String, dynamic>>()
        .map(Map<String, dynamic>.from)
        .toList();
  }

  Map<String, dynamic> _normalizeDropdownUser(Map<String, dynamic> item) {
    final normalized = Map<String, dynamic>.from(item);
    final fullName = (normalized['full_name'] ?? normalized['name'] ?? '')
        .toString();
    normalized['full_name'] = fullName;
    normalized['name'] = fullName;
    return normalized;
  }
}
