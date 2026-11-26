/*
Tujuan: Mengunci mapping dan payload Tracking Master Panel di modul Countdown.
Caller: flutter test.
Dependensi: CountdownRepositoryImpl, ApiClient, RemoteWovDataSource, dan entity countdown.
Main Functions: main().
Side Effects: Tidak ada; memakai fake datasource.
*/

import 'package:flutter_test/flutter_test.dart';
import 'package:dio/dio.dart';
import 'package:sm_system/core/network/api_client.dart';
import 'package:sm_system/features/countdown/data/datasources/countdown_datasource.dart';
import 'package:sm_system/features/countdown/data/repositories/countdown_repository_impl.dart';
import 'package:sm_system/features/countdown/presentation/pages/master_panel_tracking_view.dart';
import 'package:sm_system/core/session/session_manager.dart';
import 'package:sm_system/features/wov/data/datasources/remote_wov_datasource.dart';

class _MemoryStorage {
  final Map<String, String> _values = {};

  Future<String?> read({required String key}) async => _values[key];

  Future<void> write({required String key, required String value}) async {
    _values[key] = value;
  }

  Future<void> delete({required String key}) async {
    _values.remove(key);
  }
}

class _CapturePostAdapter implements HttpClientAdapter {
  Object? data;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    data = options.data;
    return ResponseBody.fromString(
      '{"success":true,"data":{"reqId":"wov-1","reused":false}}',
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

class _FakeCountdownDataSource implements CountdownDataSource {
  Map<String, dynamic>? lastCreatePayload;
  int createCalls = 0;

  @override
  Future<Map<String, dynamic>> getMasterPanelTracking(String unitId) async => {
    'summary': {'total': 2, 'pending': 1, 'progress': 1, 'order': 1, 'done': 0},
    'components': [
      {
        'componentId': 4,
        'componentName': 'BODY',
        'totalPanels': 1,
        'totalParts': 2,
        'pendingCount': 1,
        'progressCount': 1,
        'orderCount': 1,
        'panels': [
          {
            'panelId': null,
            'panelName': 'CUSTOM FOG LAMP AREA',
            'totalParts': 2,
            'activityCount': 1,
            'progressPercent': 50,
            'parts': [
              {
                'masterPanelId': 10,
                'componentName': 'BODY',
                'panelName': 'CUSTOM FOG LAMP AREA',
                'namePart': 'Bracket Fog Lamp',
                'aliasName': null,
                'partNumber': null,
                'qty': 1,
                'initialCondition': 'RESTORE',
                'currentStatus': 'WAITING',
                'trackingStatus': 'PENDING',
                'photoCount': 0,
                'activitySummary': {
                  'countdownCount': 0,
                  'activeCountdownCount': 0,
                  'jobPlanCount': 0,
                  'prCount': 0,
                  'woCount': 0,
                  'wovCount': 0,
                },
              },
              {
                'masterPanelId': 11,
                'parentId': 10,
                'parentName': 'Bracket Fog Lamp',
                'componentName': 'BODY',
                'panelName': 'CUSTOM FOG LAMP AREA',
                'namePart': 'Harness Fog Lamp',
                'aliasName': 'Harness kiri',
                'partNumber': 'A-11',
                'qty': 1,
                'initialCondition': 'RESTORE',
                'currentStatus': 'WAITING',
                'trackingStatus': 'PROGRESS_ORDER',
                'photoCount': 2,
                'activitySummary': {
                  'countdownCount': 1,
                  'activeCountdownCount': 1,
                  'jobPlanCount': 1,
                  'prCount': 1,
                  'woCount': 0,
                  'wovCount': 0,
                },
              },
            ],
          },
        ],
      },
    ],
  };

  @override
  Future<Map<String, dynamic>> getMasterPanelDetail({
    required String unitId,
    required int panelId,
  }) async => {
    'id': panelId,
    'name': 'Harness Fog Lamp',
    'component_name': 'BODY',
    'panel_name': 'CUSTOM FOG LAMP AREA',
    'part_number': 'A-11',
    'qty_normal': 1,
    'initial_condition': 'RESTORE',
    'current_status': 'WAITING',
    'media': [
      {'id': 1, 'file_url': 'https://cdn.example.com/master.jpg'},
    ],
    'prs': [
      {
        'req_id': 'pr-1',
        'pr_number': 'PR/INT/001/09/2026',
        'acc_tracking': 'PENDING_ADV',
        'status': null,
        'priority': 'NORMAL',
        'target_date': '2026-09-20',
        'qty': 1,
        'division_id': 12,
        'division_name': 'Interior',
        'can_open': true,
        'blocked_reason': null,
      },
    ],
    'jobdescs': [
      {
        'countdown_id': 'cd-1',
        'job_name': 'Restorasi Karpet',
        'status': 'PLAN',
        'division_id': 12,
        'division_name': 'Interior',
        'can_open': false,
        'blocked_reason': 'Divisi lain',
      },
    ],
    'wos': [
      {
        'req_id': 'wo-1',
        'wo_number': 'WO/001/09/2026',
        'status': 'OPEN',
        'job_detail': 'Repair bracket',
      },
    ],
    'wovs': [
      {
        'req_id': 'wov-1',
        'wov_number': 'WOV/001/09/2026',
        'status': null,
        'acc_tracking': 'PENDING_ADV',
        'vendor_name': 'Vendor A',
        'item_name': 'Karpets',
        'division_id': 3,
        'division_name': 'Body',
        'can_open': false,
        'blocked_reason': 'Divisi lain',
      },
    ],
  };

  @override
  Future<Map<String, dynamic>> getCountdownCreateOptions(String unitId) async =>
      {
        'divisions': [
          {'id': 3, 'name': 'INTERIOR'},
        ],
        'jobTypes': [
          {'id': 9, 'job_name': 'Restorasi Karpet', 'division_id': 3},
        ],
        'users': [
          {'id': 'SM-08.001', 'name': 'Budi', 'divisionId': 3},
        ],
      };

  @override
  Future<List<Map<String, dynamic>>> createMasterPanelCountdown({
    required String unitId,
    required int masterPanelId,
    required String idempotencyKey,
    required int divisionId,
    required String jobTypeId,
    required String description,
    required double targetHours,
    required String picPlan,
    String? startDate,
    String? deadlineDate,
    String taskCategory = 'MAIN',
  }) async {
    createCalls += 1;
    lastCreatePayload = {
      'unitId': unitId,
      'masterPanelId': masterPanelId,
      'idempotencyKey': idempotencyKey,
      'divisionId': divisionId,
      'jobTypeId': jobTypeId,
      'description': description,
      'targetHours': targetHours,
      'picPlan': picPlan,
      'startDate': startDate,
      'deadlineDate': deadlineDate,
      'taskCategory': taskCategory,
    };
    return [
      {
        'countdown_id': idempotencyKey,
        'panel_id': masterPanelId,
        'division_id': divisionId,
        'job_type_id': jobTypeId,
        'task_category': taskCategory,
      },
    ];
  }

  @override
  Future<List<Map<String, dynamic>>> getDetails(String countdownId) async => [];

  @override
  Future<List<Map<String, dynamic>>> getDivisions(String carId) async => [];

  @override
  Future<List<Map<String, dynamic>>> getJobdescs({
    required String carId,
    required int divisionId,
    required int panelId,
    String? search,
    String? status,
    bool plannable = false,
  }) async => [];

  @override
  Future<List<Map<String, dynamic>>> getRevisionRequests({
    String? carId,
  }) async => [];

  @override
  Future<List<Map<String, dynamic>>> getSections({
    required String carId,
    required int divisionId,
    String? search,
    String? status,
    bool plannable = false,
  }) async => [];

  @override
  Future<List<Map<String, dynamic>>> getUnits() async => [];

  @override
  Future<void> markAsQcReady(String countdownId) async {}

  @override
  Future<void> moApproveRevision({
    required String requestId,
    required bool approved,
    String? note,
  }) async {}

  @override
  Future<void> processRevisionRequest({
    required String requestId,
    required bool approved,
    required double approvedHours,
    required String approvedDeadline,
  }) async {}

  @override
  Future<void> requestRevision({
    required String countdownId,
    required double requestedHours,
    required String requestedDeadline,
    required String reason,
    String? sourceType,
    String? referenceId,
  }) async {}

  @override
  Future<void> submitRevisionToApproval(String requestId) async {}
}

void main() {
  test(
    'tracking maps master panels without countdown and additional snapshot panel',
    () async {
      final repository = CountdownRepositoryImpl(
        dataSource: _FakeCountdownDataSource(),
      );

      final tracking = await repository.getMasterPanelTracking('220S');

      expect(tracking.summary.total, 2);
      expect(tracking.components.single.panels.single.parts.last.parentId, 10);
      expect(
        tracking.components.single.panels.single.parts.last.parentName,
        'Bracket Fog Lamp',
      );
      expect(tracking.components.single.componentName, 'BODY');
      expect(tracking.components.single.panels.single.panelId, isNull);
      expect(
        tracking.components.single.panels.single.panelName,
        'CUSTOM FOG LAMP AREA',
      );
      expect(
        tracking.components.single.panels.single.parts.first.trackingStatus,
        'PENDING',
      );
      expect(
        tracking
            .components
            .single
            .panels
            .single
            .parts
            .last
            .activitySummary
            .prCount,
        1,
      );
      expect(
        tracking.components.single.panels.single.parts.last.trackingStatus,
        'PROGRESS_ORDER',
      );
    },
  );

  test('master panel detail reads media from master panel payload', () async {
    final repository = CountdownRepositoryImpl(
      dataSource: _FakeCountdownDataSource(),
    );

    final detail = await repository.getMasterPanelDetail(
      unitId: '220S',
      panelId: 11,
    );

    expect(detail.id, 11);
    expect(detail.images.single.fileUrl, 'https://cdn.example.com/master.jpg');
    expect(detail.countdownActivities.single.id, 'cd-1');
    expect(detail.countdownActivities.single.divisionId, 12);
    expect(detail.countdownActivities.single.divisionName, 'Interior');
    expect(detail.countdownActivities.single.canOpen, isFalse);
    expect(detail.countdownActivities.single.blockedReason, 'Divisi lain');
    expect(detail.prActivities.single.reqId, 'pr-1');
    expect(detail.prActivities.single.divisionId, 12);
    expect(detail.prActivities.single.divisionName, 'Interior');
    expect(detail.prActivities.single.canOpen, isTrue);
    expect(detail.prActivities.single.prNumber, 'PR/INT/001/09/2026');
    expect(detail.woActivities.single.reqId, 'wo-1');
    expect(detail.wovActivities.single.reqId, 'wov-1');
    expect(detail.wovActivities.single.divisionId, 3);
    expect(detail.wovActivities.single.canOpen, isFalse);
    expect(detail.wovActivities.single.blockedReason, 'Divisi lain');
  });

  test('create countdown keeps selected master panel id fixed', () async {
    final fake = _FakeCountdownDataSource();
    final repository = CountdownRepositoryImpl(dataSource: fake);

    final created = await repository.createMasterPanelCountdown(
      unitId: '220S',
      masterPanelId: 11,
      idempotencyKey: '089c75f0-1111-4222-8333-123456789abc',
      divisionId: 3,
      jobTypeId: '9',
      description: 'Restorasi Karpet',
      targetHours: 8,
      picPlan: 'SM-08.001',
      deadlineDate: '2026-09-11',
    );

    expect(fake.createCalls, 1);
    expect(fake.lastCreatePayload?['masterPanelId'], 11);
    expect(
      fake.lastCreatePayload?['idempotencyKey'],
      '089c75f0-1111-4222-8333-123456789abc',
    );
    expect(fake.lastCreatePayload?['picPlan'], 'SM-08.001');
    expect(fake.lastCreatePayload?['taskCategory'], 'MAIN');
    expect(created.single['panel_id'], 11);
  });

  test('permission helper shows create only for permission code', () {
    expect(
      canCreateMasterPanelCountdown({'UNIT_CATALOG_CREATE_JOBDESC'}),
      true,
    );
    expect(canCreateMasterPanelCountdown({'CREATE_TASK'}), false);
    expect(canCreateMasterPanelPr({'PR_CREATE'}), true);
    expect(canCreateMasterPanelPr({'PR_VIEW'}), false);
    expect(canCreateMasterPanelWo({'WO_CREATE'}), true);
    expect(canCreateMasterPanelWo({'WO_VIEW'}), false);
    expect(canCreateMasterPanelWov({'WOV_CREATE'}), true);
    expect(canCreateMasterPanelWov({'VENDOR_CREATE'}), true);
    expect(canCreateMasterPanelWov({'WOV_VIEW'}), false);
  });

  test('countdown command id is uuid shaped', () {
    final first = newCountdownCommandId();
    final second = newCountdownCommandId();

    expect(
      first,
      matches(
        RegExp(
          r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
        ),
      ),
    );
    expect(first, isNot(second));
  });

  test(
    'direct WOV payload uses master panel without required parent',
    () async {
      final adapter = _CapturePostAdapter();
      final dio = Dio()..httpClientAdapter = adapter;
      final session = SessionManager(storage: _MemoryStorage());
      await session.login(
        token: 'token',
        refreshToken: 'refresh',
        userId: 'SM-08.001',
        employeeId: 'SM-08.001',
        fullName: 'Budi',
        role: 'kepala_divisi',
        divisionName: 'INTERIOR',
        jabatan: 'Kepala Divisi',
        divisionId: 3,
        permissions: const ['WOV_CREATE'],
      );
      final ds = RemoteWovDataSource(
        apiClient: ApiClient(sessionManager: session, dio: dio),
        sessionManager: session,
      );

      await ds.createWov(
        commandId: '665f1c30-1111-4222-8333-123456789abc',
        carId: '220S',
        masterPanelId: 539,
        vendorName: 'ABC Chrome',
        itemName: 'Chrome bumper',
        quantity: 1,
        uom: 'PCS',
      );

      final payload = adapter.data as Map<String, dynamic>;
      expect(payload['commandId'], '665f1c30-1111-4222-8333-123456789abc');
      expect(payload['masterPanelId'], 539);
      expect(payload.containsKey('coreId'), false);
      expect(payload.containsKey('prId'), false);
    },
  );
}
