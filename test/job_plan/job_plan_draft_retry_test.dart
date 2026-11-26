/*
Tujuan: Menjaga retry, hapus, dan hasil submit parsial draft Job Plan.
Caller: Flutter test runner.
Dependensi: RemoteJobPlanDataSource, fake Dio state, SessionManager.
Main Functions: main.
Side Effects: HTTP hanya di adapter in-memory; tidak memakai server atau perangkat.
*/
import 'dart:async';
import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sm_system/core/network/api_client.dart';
import 'package:sm_system/core/session/session_manager.dart';
import 'package:sm_system/features/job_plan/data/datasources/remote_job_plan_datasource.dart';

class _MemoryStorage {
  final values = <String, String>{};
  Future<String?> read({required String key}) async => values[key];
  Future<void> write({required String key, required String value}) async =>
      values[key] = value;
  Future<void> delete({required String key}) async => values.remove(key);
}

Map<String, dynamic> _item(String id, {double hours = 2}) => {
  'draftItemId': id,
  'sourceType': 'COUNTDOWN',
  'coreId': 'core-$id',
  'assignedUserId': 'EMP-1',
  'taskDate': '2026-11-02',
  'startTime': id == 'A' ? '08:00' : '10:00',
  'targetHours': hours,
  'jobDescription': 'Repair $id',
  'note': 'Repair $id',
};

class _DraftServer implements HttpClientAdapter {
  Map<String, dynamic> stash = {
    'items': [_item('A'), _item('B')],
    'sourceType': 'COUNTDOWN',
  };
  final plans = <String, Map<String, dynamic>>{};
  final requests = <Map<String, dynamic>>[];
  final createCommands = <String, String>{};
  bool blockB = true;
  bool blockAll = false;
  bool loseSubmitAck = false;
  bool loseCreateAck = false;
  bool failStashRead = false;
  bool denyCancel = false;
  bool loseLinkedStashAck = false;
  bool loseCancelAck = false;
  bool failReplacementSave = false;
  bool loseReplacementSaveAck = false;
  bool rejectCreateOnHold = false;
  int successfulSubmits = 0;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final data = options.data is Map
        ? Map<String, dynamic>.from(options.data as Map)
        : <String, dynamic>{};
    requests.add(
      jsonDecode(
            jsonEncode({
              'method': options.method,
              'path': options.path,
              'data': data,
              'query': options.queryParameters,
            }),
          )
          as Map<String, dynamic>,
    );
    ResponseBody reply(Object value, [int status = 200]) =>
        ResponseBody.fromString(
          jsonEncode(value),
          status,
          headers: {
            Headers.contentTypeHeader: [Headers.jsonContentType],
          },
        );
    if (options.path.endsWith('/sm/job-plans')) {
      if (options.method == 'GET') {
        if (failStashRead) return reply({'error': 'unavailable'}, 503);
        return reply({'success': true, 'data': stash});
      }
      switch (data['action']) {
        case 'save_draft':
          final replacement = (data['items'] as List).any(
            (row) =>
                (row['operationalCreateRevision'] as int? ?? 0) > 0 &&
                row['operationalPlanId'] == null &&
                row['operationalCreatePayload'] == null,
          );
          if (replacement && failReplacementSave) {
            failReplacementSave = false;
            throw DioException(
              requestOptions: options,
              type: DioExceptionType.receiveTimeout,
            );
          }
          stash = jsonDecode(jsonEncode(data)) as Map<String, dynamic>;
          if (replacement && loseReplacementSaveAck) {
            loseReplacementSaveAck = false;
            throw DioException(
              requestOptions: options,
              type: DioExceptionType.receiveTimeout,
            );
          }
          if (loseLinkedStashAck &&
              (stash['items'] as List).any(
                (row) => row['operationalPlanId'] != null,
              )) {
            loseLinkedStashAck = false;
            throw DioException(
              requestOptions: options,
              type: DioExceptionType.receiveTimeout,
            );
          }
          return reply({'success': true});
        case 'delete_draft':
          stash = {'items': <dynamic>[], 'sourceType': 'COUNTDOWN'};
          return reply({'success': true});
      }
    }
    if (options.path.endsWith('/sm/job-plans/v2') && options.method == 'POST') {
      if (rejectCreateOnHold) {
        return reply({'errorCode': 'ERR_UNIT_ON_HOLD'}, 409);
      }
      final command = data['commandId'] as String;
      final draftId = '${data['draftItemId'] ?? ''}';
      if (draftId.startsWith('qc-rework:')) {
        final drafts = (stash['items'] as List).whereType<Map>();
        final source = drafts
            .where((row) => row['draftItemId'] == draftId)
            .firstOrNull;
        if (source == null) {
          return reply({'errorCode': 'ERR_DRAFT_NOT_FOUND'}, 404);
        }
        final linked = plans[source['linkedPlanId']];
        if (linked != null) {
          if (linked['approvalState'] == 'CANCELLED') {
            return reply({'errorCode': 'ERR_DRAFT_NOT_FOUND'}, 404);
          }
          if (linked['approvalState'] == 'DRAFT') linked.addAll(data);
          return reply({'success': true, 'data': linked});
        }
      }
      final id = createCommands.putIfAbsent(
        command,
        () => 'PLAN-${plans.length + 1}',
      );
      plans.putIfAbsent(
        id,
        () => {...data, 'planId': id, 'version': 1, 'approvalState': 'DRAFT'},
      );
      if (loseCreateAck) {
        loseCreateAck = false;
        throw DioException(
          requestOptions: options,
          type: DioExceptionType.receiveTimeout,
        );
      }
      return reply({
        'success': true,
        'data': {'planId': id, 'version': 1},
      });
    }
    final id = options.path.split('/').last;
    final plan = plans[id];
    if (plan == null) return reply({'error': 'not found'}, 404);
    if (options.method == 'GET') return reply({'success': true, 'data': plan});
    if (data['action'] == 'cancel' &&
        (denyCancel || plan['approvalState'] == 'APPROVED')) {
      return reply({'errorCode': 'ERR_INVALID_TRANSITION'}, 409);
    }
    if (data['action'] == 'submit' &&
        (blockAll || blockB && plan['coreId'] == 'core-B')) {
      return reply({'errorCode': 'ERR_COUNTDOWN_CAPACITY'}, 409);
    }
    if (data['expectedVersion'] != plan['version']) {
      return reply({'errorCode': 'ERR_STALE_PLAN'}, 409);
    }
    switch (data['action']) {
      case 'edit_draft':
        plan.addAll(data);
        plan['approvalState'] = 'DRAFT';
      case 'submit':
        plan['approvalState'] = 'DIVISION_REVIEW';
        successfulSubmits++;
      case 'cancel':
        plan['approvalState'] = 'CANCELLED';
    }
    plan['version'] = (plan['version'] as int) + 1;
    if (data['action'] == 'submit' && loseSubmitAck) {
      loseSubmitAck = false;
      throw DioException(
        requestOptions: options,
        type: DioExceptionType.receiveTimeout,
      );
    }
    if (data['action'] == 'cancel' && loseCancelAck) {
      loseCancelAck = false;
      throw DioException(
        requestOptions: options,
        type: DioExceptionType.receiveTimeout,
      );
    }
    return reply({'success': true, 'data': plan});
  }

  @override
  void close({bool force = false}) {}
}

Future<RemoteJobPlanDataSource> _source(_DraftServer server) async {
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
  return RemoteJobPlanDataSource(
    apiClient: ApiClient(
      sessionManager: session,
      dio: Dio()..httpClientAdapter = server,
    ),
    sessionManager: session,
  );
}

void main() {
  test(
    'supplemental Countdown retry retains marker and ordinary drafts',
    () async {
      final draft = {
        ..._item('A'),
        'urgent': true,
        'note': '[Penggantian] sparepart tertunda',
        'replacesPlanId': 'SOURCE-TASK',
      };
      final server = _DraftServer()
        ..loseCreateAck = true
        ..stash = {
          'items': [draft, _item('B')],
          'sourceType': 'COUNTDOWN',
        };
      final source = await _source(server);
      await expectLater(
        source.submitDraft(
          userId: 'KD-1',
          items: [draft],
          sourceType: 'COUNTDOWN',
        ),
        throwsA(isA<DioException>()),
      );
      final persisted = Map<String, dynamic>.from(
        (server.stash['items'] as List).first as Map,
      );
      await source.submitDraft(
        userId: 'KD-1',
        items: [persisted],
        sourceType: 'COUNTDOWN',
      );
      final creates = server.requests
          .where(
            (request) =>
                request['method'] == 'POST' &&
                (request['path'] as String).endsWith('/sm/job-plans/v2'),
          )
          .map((request) => request['data'] as Map)
          .toList();
      expect(creates, hasLength(2));
      expect(creates.first['urgent'], isTrue);
      expect(creates.first['replacesPlanId'], 'SOURCE-TASK');
      expect(creates.last, creates.first);
      expect(server.plans, hasLength(1));
      expect((server.stash['items'] as List).single['draftItemId'], 'B');
    },
  );

  test(
    'changing workflow on linked draft recreates rather than silently retaining normal approval',
    () async {
      final original = _item('A');
      final server = _DraftServer()
        ..blockAll = true
        ..stash = {
          'items': [original],
          'sourceType': 'COUNTDOWN',
        };
      final source = await _source(server);
      await expectLater(
        source.submitDraft(
          userId: 'KD-1',
          items: [original],
          sourceType: 'COUNTDOWN',
        ),
        throwsA(isA<DioException>()),
      );
      final changed = {
        ...Map<String, dynamic>.from(
          (server.stash['items'] as List).single as Map,
        ),
        'urgent': true,
      };
      await source.saveDraft(
        userId: 'KD-1',
        items: [changed],
        sourceType: 'COUNTDOWN',
        replaceItems: true,
      );
      server.blockAll = false;
      final ids = await source.submitDraft(
        userId: 'KD-1',
        items: [changed],
        sourceType: 'COUNTDOWN',
      );
      expect(server.plans['PLAN-1']!['approvalState'], 'CANCELLED');
      expect(server.plans[ids.single]!['urgent'], isTrue);
    },
  );

  test('QC rework create preserves draft identity and rework flags', () async {
    final draft = {
      ..._item('qc-rework:QC-1'),
      'isRework': true,
      'isPriority': true,
      'startTime': null,
    };
    final server = _DraftServer()
      ..blockB = false
      ..stash = {
        'items': [draft],
        'sourceType': 'COUNTDOWN',
      };
    final source = await _source(server);
    await source.submitDraft(
      userId: 'KD-1',
      items: [draft],
      sourceType: 'COUNTDOWN',
    );
    final create =
        server.requests.singleWhere(
              (request) =>
                  request['method'] == 'POST' &&
                  (request['path'] as String).endsWith('/sm/job-plans/v2'),
            )['data']
            as Map;
    expect(create['draftItemId'], 'qc-rework:QC-1');
    expect(create['isRework'], isTrue);
    expect(create['isPriority'], isTrue);
    expect(create['plannedStartMinute'], 480);
    expect(server.successfulSubmits, 1);
    expect(server.stash['items'], isEmpty);
  });

  test(
    'QC draft loaded with web link submits existing plan without creating another',
    () async {
      final draft = {
        ..._item('qc-rework:QC-1'),
        'isRework': true,
        'linkedPlanId': 'PLAN-WEB',
        'linkedPlanVersion': 1,
      };
      final server = _DraftServer()
        ..blockB = false
        ..stash = {
          'items': [draft],
          'sourceType': 'COUNTDOWN',
        };
      server.plans['PLAN-WEB'] = {
        'planId': 'PLAN-WEB',
        'coreId': draft['coreId'],
        'employeeId': 'EMP-1',
        'taskDate': draft['taskDate'],
        'plannedStartMinute': 600,
        'plannedWorkMinutes': 120,
        'jobDescription': draft['jobDescription'],
        'note': draft['note'],
        'isRework': true,
        'isOvertime': false,
        'isPriority': false,
        'version': 1,
        'approvalState': 'DRAFT',
      };
      final source = await _source(server);
      final ids = await source.submitDraft(
        userId: 'KD-1',
        items: [draft],
        sourceType: 'COUNTDOWN',
      );
      expect(ids, ['PLAN-WEB']);
      expect(server.plans, hasLength(1));
      expect(server.createCommands, isEmpty);
      expect(server.successfulSubmits, 1);
      expect(server.stash['items'], isEmpty);
    },
  );

  test(
    'QC linked draft can change overtime without cancelling its intent',
    () async {
      final draft = {
        ..._item('qc-rework:QC-1'),
        'isRework': true,
        'isOvertime': true,
        'startTime': '17:00',
        'linkedPlanId': 'PLAN-WEB',
        'linkedPlanVersion': 1,
      };
      final server = _DraftServer()
        ..blockB = false
        ..stash = {
          'items': [draft],
          'sourceType': 'COUNTDOWN',
        };
      server.plans['PLAN-WEB'] = {
        'planId': 'PLAN-WEB',
        'coreId': draft['coreId'],
        'employeeId': 'EMP-1',
        'taskDate': draft['taskDate'],
        'plannedStartMinute': 600,
        'plannedWorkMinutes': 120,
        'jobDescription': draft['jobDescription'],
        'note': draft['note'],
        'isRework': true,
        'isOvertime': false,
        'isPriority': false,
        'version': 1,
        'approvalState': 'DRAFT',
      };
      final source = await _source(server);
      expect(
        await source.submitDraft(
          userId: 'KD-1',
          items: [draft],
          sourceType: 'COUNTDOWN',
        ),
        ['PLAN-WEB'],
      );
      expect(server.plans, hasLength(1));
      expect(server.plans['PLAN-WEB']!['isOvertime'], isTrue);
      expect(
        server.requests.where(
          (request) => (request['data'] as Map)['action'] == 'cancel',
        ),
        isEmpty,
      );
      expect(server.successfulSubmits, 1);
    },
  );

  test(
    'already submitted QC link only cleans stash without submitting twice',
    () async {
      final draft = {
        ..._item('qc-rework:QC-1'),
        'isRework': true,
        'linkedPlanId': 'PLAN-WEB',
        'linkedPlanVersion': 2,
      };
      final server = _DraftServer()
        ..blockB = false
        ..stash = {
          'items': [draft],
          'sourceType': 'COUNTDOWN',
        };
      server.plans['PLAN-WEB'] = {
        'planId': 'PLAN-WEB',
        'coreId': draft['coreId'],
        'employeeId': 'EMP-1',
        'taskDate': draft['taskDate'],
        'plannedStartMinute': 600,
        'plannedWorkMinutes': 120,
        'jobDescription': draft['jobDescription'],
        'note': draft['note'],
        'isRework': true,
        'isOvertime': false,
        'isPriority': false,
        'version': 2,
        'approvalState': 'DIVISION_REVIEW',
      };
      final source = await _source(server);
      expect(
        await source.submitDraft(
          userId: 'KD-1',
          items: [draft],
          sourceType: 'COUNTDOWN',
        ),
        ['PLAN-WEB'],
      );
      expect(server.successfulSubmits, 0);
      expect(server.plans, hasLength(1));
      expect(server.stash['items'], isEmpty);
    },
  );

  test(
    'cancelled QC rework cannot be recreated from stale mobile draft',
    () async {
      final draft = {
        ..._item('qc-rework:QC-1'),
        'isRework': true,
        'linkedPlanId': 'PLAN-WEB',
      };
      final server = _DraftServer()
        ..stash = {
          'items': [draft],
          'sourceType': 'COUNTDOWN',
        };
      server.plans['PLAN-WEB'] = {
        'planId': 'PLAN-WEB',
        'version': 2,
        'approvalState': 'CANCELLED',
      };
      final source = await _source(server);
      await expectLater(
        source.submitDraft(
          userId: 'KD-1',
          items: [draft],
          sourceType: 'COUNTDOWN',
        ),
        throwsA(isA<DioException>()),
      );
      expect(server.plans, hasLength(1));
      expect(server.createCommands, isEmpty);
      expect(server.successfulSubmits, 0);
    },
  );

  test(
    'deleting QC draft linked by web cancels canonical draft first',
    () async {
      final draft = {..._item('qc-rework:QC-1'), 'linkedPlanId': 'PLAN-WEB'};
      final server = _DraftServer()
        ..stash = {
          'items': [draft],
          'sourceType': 'COUNTDOWN',
        };
      server.plans['PLAN-WEB'] = {
        'planId': 'PLAN-WEB',
        'version': 1,
        'approvalState': 'DRAFT',
      };
      final source = await _source(server);
      await source.deleteDraft(userId: 'KD-1');
      expect(server.plans['PLAN-WEB']!['approvalState'], 'CANCELLED');
      expect(server.stash['items'], isEmpty);
      expect(server.createCommands, isEmpty);
    },
  );

  test(
    'partial submit removes successful item and keeps failed item linked for retry',
    () async {
      final server = _DraftServer();
      final source = await _source(server);
      await expectLater(
        source.submitDraft(
          userId: 'KD-1',
          items: [_item('A'), _item('B')],
          sourceType: 'COUNTDOWN',
        ),
        throwsA(isA<DioException>()),
      );
      final rows = List<Map<String, dynamic>>.from(
        server.stash['items'] as List,
      );
      expect(rows.map((e) => e['draftItemId']), ['B']);
      expect(rows.single['operationalPlanId'], 'PLAN-2');
      expect(server.plans['PLAN-1']!['approvalState'], 'DIVISION_REVIEW');
      server.blockB = false;
      final retried = await source.submitDraft(
        userId: 'KD-1',
        items: rows,
        sourceType: 'COUNTDOWN',
      );
      expect(retried, ['PLAN-2']);
      expect(server.plans, hasLength(2));
      expect(server.successfulSubmits, 2);
      expect(server.stash['items'], isEmpty);
    },
  );

  test(
    'delete failed linked draft cancels canonical plan before clearing stash',
    () async {
      final server = _DraftServer();
      final source = await _source(server);
      await expectLater(
        source.submitDraft(
          userId: 'KD-1',
          items: [_item('B')],
          sourceType: 'COUNTDOWN',
        ),
        throwsA(isA<DioException>()),
      );
      await source.deleteDraft(userId: 'KD-1');
      expect(server.plans.values.single['approvalState'], 'CANCELLED');
      expect(server.stash['items'], isEmpty);
      final cancel = server.requests.indexWhere(
        (r) => (r['data'] as Map)['action'] == 'cancel',
      );
      final clear = server.requests.lastIndexWhere(
        (r) => (r['data'] as Map)['action'] == 'delete_draft',
      );
      expect(cancel, lessThan(clear));
    },
  );

  test(
    'ambiguous submit ack retry reconciles submitted plan without duplicate or cancel',
    () async {
      final server = _DraftServer()
        ..blockB = false
        ..loseSubmitAck = true;
      final source = await _source(server);
      await expectLater(
        source.submitDraft(
          userId: 'KD-1',
          items: [_item('A')],
          sourceType: 'COUNTDOWN',
        ),
        throwsA(isA<DioException>()),
      );
      final rows = List<Map<String, dynamic>>.from(
        server.stash['items'] as List,
      );
      expect(rows.first['operationalPlanId'], 'PLAN-1');
      await source.submitDraft(
        userId: 'KD-1',
        items: rows.where((row) => row['draftItemId'] == 'A').toList(),
        sourceType: 'COUNTDOWN',
      );
      expect((server.stash['items'] as List).single['draftItemId'], 'B');
      await source.deleteDraft(userId: 'KD-1');
      expect(server.plans, hasLength(1));
      expect(server.successfulSubmits, 1);
      expect(server.plans.values.single['approvalState'], 'DIVISION_REVIEW');
      expect(
        server.requests.where((r) => (r['data'] as Map)['action'] == 'cancel'),
        isEmpty,
      );
    },
  );

  test(
    'editing failed draft retains canonical link and edits before submit',
    () async {
      final server = _DraftServer();
      final source = await _source(server);
      await expectLater(
        source.submitDraft(
          userId: 'KD-1',
          items: [_item('B')],
          sourceType: 'COUNTDOWN',
        ),
        throwsA(isA<DioException>()),
      );
      await source.saveDraft(
        userId: 'KD-1',
        items: [_item('B', hours: 1)],
        sourceType: 'COUNTDOWN',
      );
      server.blockB = false;
      await source.submitDraft(
        userId: 'KD-1',
        items: List<Map<String, dynamic>>.from(server.stash['items'] as List),
        sourceType: 'COUNTDOWN',
      );
      expect(server.plans, hasLength(1));
      expect(server.plans.values.single['plannedWorkMinutes'], 60);
      expect(
        server.requests.where(
          (r) => (r['data'] as Map)['action'] == 'edit_draft',
        ),
        hasLength(1),
      );
    },
  );

  test(
    'removed linked row is cancelled, retained row and unrelated drafts survive',
    () async {
      final server = _DraftServer();
      final source = await _source(server);
      await expectLater(
        source.submitDraft(
          userId: 'KD-1',
          items: [_item('B')],
          sourceType: 'COUNTDOWN',
        ),
        throwsA(isA<DioException>()),
      );
      await source.saveDraft(
        userId: 'KD-1',
        items: [_item('A')],
        sourceType: 'COUNTDOWN',
      );
      expect(server.plans.values.single['approvalState'], 'CANCELLED');
      expect((server.stash['items'] as List).single['draftItemId'], 'A');
    },
  );

  test(
    'failed cancellation preserves stash instead of claiming draft was deleted',
    () async {
      final server = _DraftServer();
      final source = await _source(server);
      await expectLater(
        source.submitDraft(
          userId: 'KD-1',
          items: [_item('B')],
          sourceType: 'COUNTDOWN',
        ),
        throwsA(isA<DioException>()),
      );
      server.denyCancel = true;
      await expectLater(
        source.deleteDraft(userId: 'KD-1'),
        throwsA(isA<DioException>()),
      );
      expect(server.stash['items'], isNotEmpty);
    },
  );

  test(
    'ambiguous create ack replays same semantic identity and creates only once',
    () async {
      final server = _DraftServer()
        ..blockB = false
        ..loseCreateAck = true;
      final source = await _source(server);
      await expectLater(
        source.submitDraft(
          userId: 'KD-1',
          items: [_item('A')],
          sourceType: 'COUNTDOWN',
        ),
        throwsA(isA<DioException>()),
      );
      await source.submitDraft(
        userId: 'KD-1',
        items: [_item('A')],
        sourceType: 'COUNTDOWN',
      );
      expect(server.plans, hasLength(1));
      final commands = server.requests
          .where(
            (r) =>
                r['method'] == 'POST' && (r['path'] as String).endsWith('/v2'),
          )
          .map((r) => (r['data'] as Map)['commandId'])
          .toSet();
      expect(commands, hasLength(1));
    },
  );

  test(
    'lost link persistence acknowledgement never submits until retry resolves it',
    () async {
      final server = _DraftServer()
        ..blockB = false
        ..loseLinkedStashAck = true;
      final source = await _source(server);
      await expectLater(
        source.submitDraft(
          userId: 'KD-1',
          items: [_item('A')],
          sourceType: 'COUNTDOWN',
        ),
        throwsA(isA<DioException>()),
      );
      expect(server.plans, hasLength(1));
      expect(server.plans.values.single['approvalState'], 'DRAFT');
      expect(server.successfulSubmits, 0);
      final rows = List<Map<String, dynamic>>.from(
        server.stash['items'] as List,
      );
      await source.submitDraft(
        userId: 'KD-1',
        items: rows.where((row) => row['draftItemId'] == 'A').toList(),
        sourceType: 'COUNTDOWN',
      );
      expect(server.plans, hasLength(1));
      expect(server.successfulSubmits, 1);
    },
  );

  test(
    'editing after ambiguous create ack recovers original plan before editing',
    () async {
      final server = _DraftServer()
        ..blockB = false
        ..loseCreateAck = true;
      final source = await _source(server);
      await expectLater(
        source.submitDraft(
          userId: 'KD-1',
          items: [_item('A')],
          sourceType: 'COUNTDOWN',
        ),
        throwsA(isA<DioException>()),
      );
      await source.saveDraft(
        userId: 'KD-1',
        items: [_item('A', hours: 1), _item('B')],
        sourceType: 'COUNTDOWN',
      );
      await source.submitDraft(
        userId: 'KD-1',
        items: [_item('A', hours: 1)],
        sourceType: 'COUNTDOWN',
      );
      expect(server.plans, hasLength(1));
      expect(server.plans.values.single['plannedWorkMinutes'], 60);
      expect(server.successfulSubmits, 1);
    },
  );

  test(
    'approved linked plan cannot disappear through draft deletion',
    () async {
      final server = _DraftServer()
        ..blockB = false
        ..loseSubmitAck = true;
      final source = await _source(server);
      await expectLater(
        source.submitDraft(
          userId: 'KD-1',
          items: [_item('A')],
          sourceType: 'COUNTDOWN',
        ),
        throwsA(isA<DioException>()),
      );
      server.plans.values.single['approvalState'] = 'APPROVED';
      await expectLater(
        source.deleteDraft(userId: 'KD-1'),
        throwsA(isA<DioException>()),
      );
      expect(server.stash['items'], isNotEmpty);
      expect(server.plans.values.single['approvalState'], 'APPROVED');
    },
  );

  test(
    'new create identity changes with semantic input and stays stable on retry',
    () async {
      final first = _DraftServer()..blockB = false;
      final second = _DraftServer()..blockB = false;
      await (await _source(first)).submitDraft(
        userId: 'KD-1',
        items: [_item('A')],
        sourceType: 'COUNTDOWN',
      );
      await (await _source(second)).submitDraft(
        userId: 'KD-1',
        items: [_item('A', hours: 1)],
        sourceType: 'COUNTDOWN',
      );
      expect(
        first.createCommands.keys.single,
        isNot(second.createCommands.keys.single),
      );
    },
  );

  test(
    'changing Countdown back to its original value creates a new uncancelled plan',
    () async {
      final server = _DraftServer()..blockAll = true;
      final source = await _source(server);
      await expectLater(
        source.submitDraft(
          userId: 'KD-1',
          items: [_item('B')],
          sourceType: 'COUNTDOWN',
        ),
        throwsA(isA<DioException>()),
      );
      final changed = {..._item('B'), 'coreId': 'core-C'};
      await source.saveDraft(
        userId: 'KD-1',
        items: [changed],
        sourceType: 'COUNTDOWN',
      );
      await expectLater(
        source.submitDraft(
          userId: 'KD-1',
          items: [changed],
          sourceType: 'COUNTDOWN',
        ),
        throwsA(isA<DioException>()),
      );
      await source.saveDraft(
        userId: 'KD-1',
        items: [_item('B')],
        sourceType: 'COUNTDOWN',
      );
      server.blockAll = false;
      server.blockB = false;
      await source.submitDraft(
        userId: 'KD-1',
        items: [_item('B')],
        sourceType: 'COUNTDOWN',
      );
      expect(server.plans, hasLength(3));
      expect(server.plans.values.map((p) => p['approvalState']), [
        'CANCELLED',
        'CANCELLED',
        'DIVISION_REVIEW',
      ]);
    },
  );

  for (final changeCore in [true, false]) {
    test(
      'retry resolves lost cancel acknowledgement while changing ${changeCore ? 'Countdown' : 'overtime'}',
      () async {
        final server = _DraftServer();
        final source = await _source(server);
        await expectLater(
          source.submitDraft(
            userId: 'KD-1',
            items: [_item('B')],
            sourceType: 'COUNTDOWN',
          ),
          throwsA(isA<DioException>()),
        );
        final changed = {
          ..._item('B'),
          if (changeCore) 'coreId': 'core-C' else 'isOvertime': true,
        };
        await source.saveDraft(
          userId: 'KD-1',
          items: [changed],
          sourceType: 'COUNTDOWN',
        );
        server.loseCancelAck = true;
        server.blockB = false;
        await expectLater(
          source.submitDraft(
            userId: 'KD-1',
            items: [changed],
            sourceType: 'COUNTDOWN',
          ),
          throwsA(isA<DioException>()),
        );
        expect(server.plans.values.single['approvalState'], 'CANCELLED');
        final ids = await source.submitDraft(
          userId: 'KD-1',
          items: [changed],
          sourceType: 'COUNTDOWN',
        );
        expect(ids, ['PLAN-2']);
        expect(server.plans, hasLength(2));
        expect(server.plans['PLAN-2']!['approvalState'], 'DIVISION_REVIEW');
        expect(server.successfulSubmits, 1);
      },
    );
  }

  for (final applied in [true, false]) {
    test(
      'retry recovers replacement stash failure after cancel (save applied=$applied)',
      () async {
        final server = _DraftServer();
        final source = await _source(server);
        await expectLater(
          source.submitDraft(
            userId: 'KD-1',
            items: [_item('B')],
            sourceType: 'COUNTDOWN',
          ),
          throwsA(isA<DioException>()),
        );
        final changed = {..._item('B'), 'coreId': 'core-C'};
        await source.saveDraft(
          userId: 'KD-1',
          items: [changed],
          sourceType: 'COUNTDOWN',
        );
        server.loseReplacementSaveAck = applied;
        server.failReplacementSave = !applied;
        server.blockB = false;
        await expectLater(
          source.submitDraft(
            userId: 'KD-1',
            items: [changed],
            sourceType: 'COUNTDOWN',
          ),
          throwsA(isA<DioException>()),
        );
        expect(server.plans.values.single['approvalState'], 'CANCELLED');
        final ids = await source.submitDraft(
          userId: 'KD-1',
          items: [changed],
          sourceType: 'COUNTDOWN',
        );
        expect(ids, ['PLAN-2']);
        expect(server.plans, hasLength(2));
        expect(server.successfulSubmits, 1);
      },
    );
  }

  test(
    'stale cancelled row removed from stash is never recreated by retry',
    () async {
      final server = _DraftServer();
      final source = await _source(server);
      await expectLater(
        source.submitDraft(
          userId: 'KD-1',
          items: [_item('B')],
          sourceType: 'COUNTDOWN',
        ),
        throwsA(isA<DioException>()),
      );
      server.plans.values.single['approvalState'] = 'CANCELLED';
      final stale = List<Map<String, dynamic>>.from(
        server.stash['items'] as List,
      ).where((row) => row['draftItemId'] == 'B').single;
      server.stash['items'] = <dynamic>[];
      await expectLater(
        source.submitDraft(
          userId: 'KD-1',
          items: [stale],
          sourceType: 'COUNTDOWN',
        ),
        throwsA(isA<StateError>()),
      );
      expect(server.plans, hasLength(1));
      expect(server.plans.values.single['approvalState'], 'CANCELLED');
      expect(server.successfulSubmits, 0);
    },
  );

  test(
    'held unit create conflict leaves a deletable payload-only draft',
    () async {
      final server = _DraftServer()..rejectCreateOnHold = true;
      final source = await _source(server);
      await expectLater(
        source.submitDraft(
          userId: 'KD-1',
          items: [_item('B')],
          sourceType: 'COUNTDOWN',
        ),
        throwsA(isA<DioException>()),
      );
      final row = (server.stash['items'] as List)
          .where((row) => row['draftItemId'] == 'B')
          .single;
      expect(row['operationalPlanId'], isNull);
      expect(row['operationalCreatePayload'], isNotNull);
      await source.deleteDraft(userId: 'KD-1');
      expect(server.stash['items'], isEmpty);
      expect(server.plans, isEmpty);
      expect(server.successfulSubmits, 0);
    },
  );

  test(
    'explicit resubmit recovers cancelled stashed row after reverting Countdown',
    () async {
      final server = _DraftServer();
      final source = await _source(server);
      await expectLater(
        source.submitDraft(
          userId: 'KD-1',
          items: [_item('B')],
          sourceType: 'COUNTDOWN',
        ),
        throwsA(isA<DioException>()),
      );
      final changed = {..._item('B'), 'coreId': 'core-C'};
      await source.saveDraft(
        userId: 'KD-1',
        items: [changed],
        sourceType: 'COUNTDOWN',
      );
      server.loseCancelAck = true;
      await expectLater(
        source.submitDraft(
          userId: 'KD-1',
          items: [changed],
          sourceType: 'COUNTDOWN',
        ),
        throwsA(isA<DioException>()),
      );
      await source.saveDraft(
        userId: 'KD-1',
        items: [_item('B')],
        sourceType: 'COUNTDOWN',
      );
      server.blockB = false;
      final ids = await source.submitDraft(
        userId: 'KD-1',
        items: [_item('B')],
        sourceType: 'COUNTDOWN',
      );
      expect(ids, ['PLAN-2']);
      expect(server.createCommands, hasLength(2));
      expect(server.plans['PLAN-1']!['approvalState'], 'CANCELLED');
      expect(server.plans['PLAN-2']!['approvalState'], 'DIVISION_REVIEW');
    },
  );

  test('failed stash read prevents canonical creation', () async {
    final server = _DraftServer()..failStashRead = true;
    final source = await _source(server);
    await expectLater(
      source.submitDraft(
        userId: 'KD-1',
        items: [_item('A')],
        sourceType: 'COUNTDOWN',
      ),
      throwsA(isA<DioException>()),
    );
    expect(server.plans, isEmpty);
  });
}
