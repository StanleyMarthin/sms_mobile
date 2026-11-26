/*
Tujuan: Mengunci payload create Job Plan dari Countdown.
Caller: Flutter test runner.
Dependensi: RemoteJobPlanDataSource, ApiClient, SessionManager, fake Dio adapter.
Main Functions: main().
Side Effects: Tidak ada; HTTP ditangkap fake adapter in-memory.
*/

import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sm_system/core/network/api_client.dart';
import 'package:sm_system/core/session/session_manager.dart';
import 'package:sm_system/features/job_plan/data/datasources/remote_job_plan_datasource.dart';
import 'package:sm_system/features/job_plan/data/repositories/job_plan_repository_impl.dart';

class _MemoryStorage {
  final Map<String, String> values = {};
  Future<String?> read({required String key}) async => values[key];
  Future<void> write({required String key, required String value}) async {
    values[key] = value;
  }

  Future<void> delete({required String key}) async => values.remove(key);
}

ResponseBody? _draftFixtureResponse(RequestOptions options) {
  if (options.path.endsWith('/sm/job-plans') &&
      (options.method == 'GET' &&
              options.queryParameters['action'] == 'draft' ||
          options.method == 'POST' &&
              options.data is Map &&
              [
                'save_draft',
                'delete_draft',
              ].contains((options.data as Map)['action']))) {
    return ResponseBody.fromString(
      jsonEncode({
        'success': true,
        'data': {'items': <dynamic>[], 'sourceType': 'COUNTDOWN'},
      }),
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }
  return null;
}

class _CaptureAdapter implements HttpClientAdapter {
  RequestOptions? request;
  final requests = <RequestOptions>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    request = options;
    requests.add(options);
    final draft = _draftFixtureResponse(options);
    if (draft != null) return draft;
    final isApprovalMutation =
        options.method == 'PUT' && options.path.contains('/sm/job-plans/v2/');
    return ResponseBody.fromString(
      jsonEncode({
        'success': true,
        'data': isApprovalMutation
            ? {
                'planId': 'plan-v2-1',
                'version': 2,
                'approvalState': 'DIVISION_REVIEW',
              }
            : {
                'planId': 'plan-v2-1',
                'coreId': 'core-1',
                'version': 1,
                'approvalState': 'DRAFT',
              },
      }),
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

class _RejectedSubmitCaptureAdapter implements HttpClientAdapter {
  final requests = <RequestOptions>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    final draft = _draftFixtureResponse(options);
    if (draft != null) return draft;
    return ResponseBody.fromString(
      jsonEncode({
        'success': true,
        'data': {'planId': 'REJECTED-1', 'newStatus': 'PENDING_ADV'},
      }),
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

class _V2RejectedSubmitCaptureAdapter implements HttpClientAdapter {
  final requests = <RequestOptions>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    final draft = _draftFixtureResponse(options);
    if (draft != null) return draft;
    final payload = options.data is Map<String, dynamic>
        ? options.data as Map<String, dynamic>
        : <String, dynamic>{};
    return ResponseBody.fromString(
      jsonEncode({
        'success': true,
        'data': {
          'planId': 'PLAN-V2-REJECTED',
          'version': payload['action'] == 'edit_draft' ? 8 : 9,
          'approvalState': payload['action'] == 'edit_draft'
              ? 'DRAFT'
              : 'DIVISION_REVIEW',
        },
      }),
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

class _ApprovalQueueAdapter implements HttpClientAdapter {
  final requests = <RequestOptions>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    final isV2 = options.path.endsWith('/sm/job-plans/v2');
    final items = isV2
        ? [
            {
              'planId': 'plan-v2-approval-1',
              'urgent': true,
              'coreId': 'core-1',
              'carId': 'car-1',
              'unitName': 'JAGUAR XK120',
              'panelId': 7,
              'panelName': 'SPAREPART',
              'divisionId': 12,
              'employeeId': 'SM-11.004',
              'employeeName': 'AGUS RUSMAWAN',
              'taskDate': '2026-09-29',
              'planned_start_minute': 480,
              'planned_work_minutes': 99,
              'approvalState': 'DIVISION_REVIEW',
              'executionState': 'NOT_STARTED',
              'ledgerState': 'UNMATERIALIZED',
              'jobdescription': 'REPAIR',
              'note': 'REPAIR part',
              'createdBy': 'KD-1',
              'version': 2,
              'source': 'V2_REDIS',
            },
          ]
        : <Map<String, dynamic>>[];
    final type = options.queryParameters['unitId'] == null
        ? 'units'
        : options.queryParameters['divisionId'] == null
        ? 'divisions'
        : 'plans';
    return ResponseBody.fromString(
      jsonEncode({
        'success': true,
        'data': {'items': items, 'type': type, 'count': items.length},
      }),
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

class _LegacyApprovalQueueAdapter implements HttpClientAdapter {
  final requests = <RequestOptions>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    final isV2 = options.path.endsWith('/sm/job-plans/v2');
    final query = options.queryParameters;
    List<Map<String, dynamic>> items;
    if (isV2) {
      items = const [];
    } else if (query['unitId'] == null) {
      items = const [
        {
          'id': 'JAGUARXK120_MRJAMES',
          'unitName': 'JAGUAR XK120',
          'unit_name': 'JAGUAR XK120',
        },
      ];
    } else if (query['divisionId'] == null) {
      items = const [
        {
          'id': '12',
          'divisionId': '12',
          'name': 'INTERIOR',
          'divisionName': 'INTERIOR',
        },
      ];
    } else {
      items = const [
        {
          'planId': 'PLAN-LEGACY-1',
          'coreId': 'core-legacy-1',
          'taskDate': '2026-09-30',
          'sourceType': 'ADDITIONAL',
          'assignedUserId': 'SM-11.003',
          'assignedUserName': 'AGUS RUSMAWAN',
          'targetHours': 1.0,
          'startTime': 28800.0,
          'finishTime': 32400.0,
          'status': 'PENDING_ADV',
          'jobdescription': 'CLEANING',
          'carId': 'JAGUARXK120_MRJAMES',
          'panelName': 'BODY DEPAN',
          'unitName': 'JAGUAR XK120',
          'divisionId': 12,
          'divisionName': 'INTERIOR',
          'note': 'CLEANING - BODY DEPAN',
        },
      ];
    }

    return ResponseBody.fromString(
      jsonEncode({
        'success': true,
        'data': {'items': items, 'count': items.length},
      }),
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

class _StaticApprovalQueueAdapter implements HttpClientAdapter {
  _StaticApprovalQueueAdapter(this.items);

  final List<Map<String, dynamic>> items;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    return ResponseBody.fromString(
      jsonEncode({
        'success': true,
        'data': {
          'items': options.path.endsWith('/sm/job-plans/v2') ? items : [],
          'type': 'plans',
          'count': items.length,
        },
      }),
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  test(
    'compatibility create carries supplemental marker only when requested',
    () async {
      for (final urgent in [false, true]) {
        final adapter = _CaptureAdapter();
        final session = SessionManager(storage: _MemoryStorage());
        final source = RemoteJobPlanDataSource(
          apiClient: ApiClient(
            sessionManager: session,
            dio: Dio()..httpClientAdapter = adapter,
          ),
          sessionManager: session,
        );
        await source.createPlan(
          carId: 'car-1',
          panelId: 7,
          unitName: 'Unit',
          panelName: 'Panel',
          assignedDivision: '1',
          assignedUserId: 'EMP-1',
          assignedTo: 'Employee',
          description: 'Repair',
          targetHours: 1,
          workDate: '2026-11-14',
          startTime: '08:00',
          finishTime: '09:00',
          isOvertime: false,
          note: '[Tambahan] Prioritas baru',
          isUrgent: urgent,
        );
        final request = adapter.requests.singleWhere(
          (r) => r.method == 'POST' && r.path.endsWith('/sm/job-plans'),
        );
        final item = ((request.data as Map)['items'] as List).single as Map;
        expect(item['urgent'], urgent ? isTrue : isNull);
      }
    },
  );

  test(
    'createCountdownPlan posts Countdown-owned command to operational endpoint',
    () async {
      final adapter = _CaptureAdapter();
      final session = SessionManager(storage: _MemoryStorage());
      await session.login(
        token: 'token',
        refreshToken: 'refresh',
        userId: 'KD-1',
        employeeId: 'KD-1',
        fullName: 'KD',
        role: 'kd',
        divisionName: 'Interior',
        jabatan: 'KD',
        divisionId: 1,
        permissions: const [],
      );
      final dataSource = RemoteJobPlanDataSource(
        apiClient: ApiClient(
          sessionManager: session,
          dio: Dio()..httpClientAdapter = adapter,
        ),
        sessionManager: session,
      );

      await dataSource.createCountdownPlan(
        coreId: 'core-1',
        employeeId: 'emp-1',
        taskDate: '2026-09-15',
        plannedStartMinute: 480,
        plannedWorkMinutes: 240,
        jobDescription: 'Restore Dashboard',
        commandId: 'cmd-create-1',
        isPriority: true,
        isRework: false,
      );

      final payload = adapter.request!.data as Map<String, dynamic>;
      expect(adapter.request!.method, 'POST');
      expect(adapter.request!.path.endsWith('/sm/job-plans/v2'), isTrue);
      expect(payload['coreId'], 'core-1');
      expect(payload['userId'], 'KD-1');
      expect(payload['employeeId'], 'emp-1');
      expect(payload['plannedStartMinute'], 480);
      expect(payload['plannedWorkMinutes'], 240);
      expect(payload['commandId'], 'cmd-create-1');
      expect(payload.containsKey('panelId'), isFalse);
    },
  );

  test(
    'submitDraft sends Countdown draft items to operational V2 endpoint',
    () async {
      final adapter = _CaptureAdapter();
      final session = SessionManager(storage: _MemoryStorage());
      await session.login(
        token: 'token',
        refreshToken: 'refresh',
        userId: 'KD-1',
        employeeId: 'KD-1',
        fullName: 'KD',
        role: 'kd',
        divisionName: 'Interior',
        jabatan: 'KD',
        divisionId: 1,
        permissions: const [],
      );
      final dataSource = RemoteJobPlanDataSource(
        apiClient: ApiClient(
          sessionManager: session,
          dio: Dio()..httpClientAdapter = adapter,
        ),
        sessionManager: session,
      );

      final createdIds = await dataSource.submitDraft(
        userId: 'KD-1',
        sourceType: 'COUNTDOWN',
        items: [
          {
            'draftItemId': 'draft-1',
            'sourceType': 'COUNTDOWN',
            'coreId': 'core-1',
            'assignedUserId': 'emp-1',
            'taskDate': '2026-09-29',
            'startTime': '08:00',
            'targetHours': 1.65,
            'jobDescription': 'Repair',
            'note': 'Repair part',
            'isOvertime': false,
          },
        ],
      );

      final mutations = adapter.requests
          .where(
            (r) => r.path.contains('/sm/job-plans/v2') && r.method != 'GET',
          )
          .toList();
      final createPayload = mutations[0].data as Map<String, dynamic>;
      final submitPayload = mutations[1].data as Map<String, dynamic>;
      expect(createdIds, ['plan-v2-1']);
      expect(mutations, hasLength(2));
      expect(mutations[0].method, 'POST');
      expect(mutations[0].path.endsWith('/sm/job-plans/v2'), isTrue);
      expect(createPayload['action'], isNull);
      expect(createPayload['userId'], 'KD-1');
      expect(createPayload['coreId'], 'core-1');
      expect(createPayload['employeeId'], 'emp-1');
      expect(createPayload['plannedStartMinute'], 480);
      expect(createPayload['plannedWorkMinutes'], 99);
      expect(createPayload['jobDescription'], 'Repair');
      expect(createPayload['note'], 'Repair part');
      expect(
        createPayload['commandId'],
        startsWith('mobile-create-KD-1-draft-1-'),
      );
      expect(mutations[1].method, 'PUT');
      expect(mutations[1].path.endsWith('/sm/job-plans/v2/plan-v2-1'), isTrue);
      expect(submitPayload['action'], 'submit');
      expect(submitPayload['userId'], 'KD-1');
      expect(submitPayload['expectedVersion'], 1);
      expect(submitPayload['commandId'], 'mobile-submit-plan-v2-1-1');
    },
  );

  test(
    'submitDraft resubmits rejected draft instead of creating duplicate plan',
    () async {
      final adapter = _RejectedSubmitCaptureAdapter();
      final session = SessionManager(storage: _MemoryStorage());
      await session.login(
        token: 'token',
        refreshToken: 'refresh',
        userId: 'KD-1',
        employeeId: 'KD-1',
        fullName: 'KD',
        role: 'kd',
        divisionName: 'Interior',
        jabatan: 'KD',
        divisionId: 1,
        permissions: const [],
      );
      final dataSource = RemoteJobPlanDataSource(
        apiClient: ApiClient(
          sessionManager: session,
          dio: Dio()..httpClientAdapter = adapter,
        ),
        sessionManager: session,
      );

      final ids = await dataSource.submitDraft(
        userId: 'KD-1',
        sourceType: 'COUNTDOWN',
        items: [
          {
            'draftItemId': 'draft-rejected-1',
            'rejectedPlanId': 'REJECTED-1',
            'sourceType': 'COUNTDOWN',
            'coreId': 'core-1',
            'assignedUserId': 'EMP-1',
            'taskDate': '2026-09-30',
            'startTime': '08:00',
            'targetHours': 1.0,
            'jobDescription': 'Cleaning',
            'note': 'Cleaning panel',
          },
        ],
      );

      expect(ids, ['REJECTED-1']);
      final mutations = adapter.requests
          .where((r) => r.method == 'PUT')
          .toList();
      expect(mutations, hasLength(1));
      expect(mutations.single.path.endsWith('/sm/job-plans'), isTrue);
      final payload = mutations.single.data as Map<String, dynamic>;
      expect(payload['action'], 'resubmit');
      expect(payload['userId'], 'KD-1');
      expect(payload['planId'], 'REJECTED-1');
      final items = payload['items'] as List<dynamic>;
      expect(items.single, isA<Map<String, dynamic>>());
      expect(
        (items.single as Map<String, dynamic>)['rejectedPlanId'],
        'REJECTED-1',
      );
    },
  );

  test(
    'submitDraft resubmits V2 rejected draft through edit and submit',
    () async {
      final adapter = _V2RejectedSubmitCaptureAdapter();
      final session = SessionManager(storage: _MemoryStorage());
      await session.login(
        token: 'token',
        refreshToken: 'refresh',
        userId: 'KD-1',
        employeeId: 'KD-1',
        fullName: 'KD',
        role: 'kd',
        divisionName: 'Interior',
        jabatan: 'KD',
        divisionId: 1,
        permissions: const [],
      );
      final dataSource = RemoteJobPlanDataSource(
        apiClient: ApiClient(
          sessionManager: session,
          dio: Dio()..httpClientAdapter = adapter,
        ),
        sessionManager: session,
      );

      final ids = await dataSource.submitDraft(
        userId: 'KD-1',
        sourceType: 'COUNTDOWN',
        items: [
          {
            'draftItemId': 'draft-v2-rejected-1',
            'rejectedPlanId': 'PLAN-V2-REJECTED',
            'rejectedPlanVersion': 7,
            'rejectedReadSource': 'V2_REDIS',
            'sourceType': 'COUNTDOWN',
            'coreId': 'core-1',
            'assignedUserId': 'EMP-1',
            'taskDate': '2026-09-30',
            'startTime': '08:00',
            'targetHours': 1.0,
            'jobDescription': 'Cleaning revised',
            'note': 'Cleaning panel revised',
          },
        ],
      );

      expect(ids, ['PLAN-V2-REJECTED']);
      final mutations = adapter.requests
          .where((r) => r.method == 'PUT')
          .toList();
      expect(mutations, hasLength(2));
      expect(
        mutations.every(
          (r) => r.path.endsWith('/sm/job-plans/v2/PLAN-V2-REJECTED'),
        ),
        isTrue,
      );

      final editPayload = mutations[0].data as Map<String, dynamic>;
      expect(editPayload['action'], 'edit_draft');
      expect(editPayload['expectedVersion'], 7);
      expect(editPayload['plannedStartMinute'], 480);
      expect(editPayload['plannedWorkMinutes'], 60);
      expect(editPayload['jobDescription'], 'Cleaning revised');

      final submitPayload = mutations[1].data as Map<String, dynamic>;
      expect(submitPayload['action'], 'submit');
      expect(submitPayload['expectedVersion'], 8);
    },
  );

  test('operational detail request carries the current actor', () async {
    final adapter = _CaptureAdapter();
    final session = SessionManager(storage: _MemoryStorage());
    await session.login(
      token: 'token',
      refreshToken: 'refresh',
      userId: 'KD-1',
      employeeId: 'KD-1',
      fullName: 'KD',
      role: 'kd',
      divisionName: 'Interior',
      jabatan: 'KD',
      divisionId: 1,
      permissions: const [],
    );
    final dataSource = RemoteJobPlanDataSource(
      apiClient: ApiClient(
        sessionManager: session,
        dio: Dio()..httpClientAdapter = adapter,
      ),
      sessionManager: session,
    );

    await dataSource.getOperationalPlan('plan-1');

    expect(adapter.request!.queryParameters['userId'], 'KD-1');
  });

  test('approval queue includes submitted V2 draft for tracking', () async {
    final adapter = _ApprovalQueueAdapter();
    final session = SessionManager(storage: _MemoryStorage());
    await session.login(
      token: 'token',
      refreshToken: 'refresh',
      userId: 'KD-1',
      employeeId: 'KD-1',
      fullName: 'KD',
      role: 'kd',
      divisionName: 'INTERIOR',
      jabatan: 'KD',
      divisionId: 12,
      permissions: const [],
    );
    final dataSource = RemoteJobPlanDataSource(
      apiClient: ApiClient(
        sessionManager: session,
        dio: Dio()..httpClientAdapter = adapter,
      ),
      sessionManager: session,
    );

    final units = await dataSource.getApprovalRaw(taskDate: '2026-09-29');
    final divisions = await dataSource.getApprovalRaw(
      unitId: 'car-1',
      taskDate: '2026-09-29',
    );
    final plans = await dataSource.getApprovalQueue(
      unitId: 'car-1',
      divisionId: '12',
      taskDate: '2026-09-29',
    );

    expect((units['items'] as List).single['unitName'], 'JAGUAR XK120');
    expect((divisions['items'] as List).single['divisionName'], 'INTERIOR');
    expect(plans.single['planId'], 'plan-v2-approval-1');
    expect(plans.single['status'], 'PENDING_ADV');
    expect(plans.single['startTime'], '08:00');
    expect(plans.single['finishTime'], '09:39');
    expect(plans.single['targetHours'], closeTo(1.65, 0.001));
    expect(plans.single['approvalState'], 'DIVISION_REVIEW');
    expect(plans.single['createdBy'], 'KD-1');
    expect(plans.single['version'], 2);
    expect(plans.single['urgent'], isTrue);
    final result = await JobPlanRepositoryImpl(dataSource: dataSource)
        .getApprovalQueue(
          unitId: 'car-1',
          divisionId: '12',
          taskDate: '2026-09-29',
        );
    result.fold(
      (failure) => fail('$failure'),
      (plans) => expect(plans.single.urgent, isTrue),
    );
  });

  test(
    'approval queue flattens legacy unit division hierarchy into plans',
    () async {
      final adapter = _LegacyApprovalQueueAdapter();
      final session = SessionManager(storage: _MemoryStorage());
      await session.login(
        token: 'token',
        refreshToken: 'refresh',
        userId: 'KD-1',
        employeeId: 'KD-1',
        fullName: 'KD',
        role: 'kd',
        divisionName: 'INTERIOR',
        jabatan: 'KD',
        divisionId: 12,
        permissions: const [],
      );
      final dataSource = RemoteJobPlanDataSource(
        apiClient: ApiClient(
          sessionManager: session,
          dio: Dio()..httpClientAdapter = adapter,
        ),
        sessionManager: session,
      );

      final plans = await dataSource.getApprovalQueue(taskDate: '2026-09-30');

      expect(plans, hasLength(1));
      expect(plans.single['planId'], 'PLAN-LEGACY-1');
      expect(plans.single['unitName'], 'JAGUAR XK120');
      expect(plans.single['assignedTo'], 'AGUS RUSMAWAN');
      expect(plans.single['panelName'], 'BODY DEPAN');
      expect(plans.single['workDate'], '2026-09-30');
      expect(
        adapter.requests.where((r) => !r.path.endsWith('/v2')),
        hasLength(3),
      );
    },
  );

  test(
    'approval queue hides approved plans because they belong to execution',
    () async {
      final adapter = _ApprovalQueueAdapter();
      final session = SessionManager(storage: _MemoryStorage());
      await session.login(
        token: 'token',
        refreshToken: 'refresh',
        userId: 'ADV-1',
        employeeId: 'ADV-1',
        fullName: 'Advisor',
        role: 'advisor',
        divisionName: 'QA',
        jabatan: 'Advisor',
        divisionId: 12,
        permissions: const [],
      );
      final dataSource = RemoteJobPlanDataSource(
        apiClient: ApiClient(
          sessionManager: session,
          dio: Dio()..httpClientAdapter = adapter,
        ),
        sessionManager: session,
      );

      final plans = await dataSource.getApprovalQueue(taskDate: '2026-09-29');
      expect(plans, hasLength(1));

      final approved = Map<String, dynamic>.from(plans.single)
        ..['status'] = 'APPROVED'
        ..['approvalState'] = 'APPROVED';
      final hiddenAdapter = _StaticApprovalQueueAdapter([approved]);
      final hiddenSource = RemoteJobPlanDataSource(
        apiClient: ApiClient(
          sessionManager: session,
          dio: Dio()..httpClientAdapter = hiddenAdapter,
        ),
        sessionManager: session,
      );

      expect(
        await hiddenSource.getApprovalQueue(taskDate: '2026-09-29'),
        isEmpty,
      );
    },
  );
}
