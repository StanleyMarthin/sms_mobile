/*
Tujuan: Mengunci mapping read model QC V2 dari response backend.
Caller: Flutter test runner.
Dependensi: QcRepositoryImpl, QcDataSource, QcV2QueueItem.
Main Functions: main().
Side Effects: Tidak ada.
*/

import 'package:flutter_test/flutter_test.dart';
import 'package:sm_system/features/qc/data/datasources/qc_datasource.dart';
import 'package:sm_system/features/qc/data/repositories/qc_repository_impl.dart';

void main() {
  test(
    'normalizes returned QC result without changing command identity',
    () async {
      final result =
          await QcRepositoryImpl(
            dataSource: _QcV2DataSource(
              submission: {
                'qcId': 'Qc-Mixed',
                'result': ' pass ',
                'nextAction': ' rework ',
              },
            ),
          ).submitV2Qc(
            coreId: 'Core-Mixed',
            commandId: 'Command-Mixed',
            expectedVersion: 1,
            action: 'PASS',
          );
      expect(result.qcId, 'Qc-Mixed');
      expect(result.result, 'PASS');
      expect(result.nextAction, 'REWORK');
    },
  );

  test(
    'normalizes QC states and results without inventing an acceptance',
    () async {
      final repo = QcRepositoryImpl(
        dataSource: _QcV2DataSource(
          overrides: {
            'countdownStatus': ' ready_qc ',
            'qcState': ' waiting_qa ',
            'latestQcResult': ' lolos ',
            'latestQcLevel': ' qc_qa ',
          },
        ),
      );
      final item = (await repo.getV2Queue()).items.single;
      expect(item.countdownStatus, 'READY_QC');
      expect(item.qcState, 'WAITING_QA');
      expect(item.latestQcResult, 'LOLOS');
      expect(item.latestQcLevel, 'QC_QA');

      final unknown = (await QcRepositoryImpl(
        dataSource: _QcV2DataSource(overrides: {'qcState': 'future_state'}),
      ).getV2Queue()).items.single;
      expect(unknown.qcState, 'FUTURE_STATE');
      expect(unknown.latestQcResult, isNull);
    },
  );

  test(
    'normalizes QC legacy monitoring rows at the repository boundary',
    () async {
      final item = (await QcRepositoryImpl(
        dataSource: _QcV2DataSource(),
      ).getQcItems(divisionId: '10')).groups.single.jobdescs.single;
      expect(item.countdownStatus, 'DONE');
      expect(item.qcLevel, 'QC_QA');
      expect(item.qcLastStatus, 'LOLOS');
    },
  );

  test('maps QC V2 queue from backend ids and display snapshots', () async {
    final repo = QcRepositoryImpl(dataSource: _QcV2DataSource());

    final result = await repo.getV2Queue(unitId: 'CAR-1', page: 2);
    final item = result.items.single;

    expect(result.page, 2);
    expect(result.total, 1);
    expect(item.coreId, 'CORE-1');
    expect(item.carId, 'CAR-1');
    expect(item.unitName, 'MB 220S');
    expect(item.panelId, 'PANEL-1');
    expect(item.panelName, 'Door RH');
    expect(item.countdownName, 'Painting Door RH');
    expect(item.qcState, 'WAITING_QA');
    expect(item.validatedPlanIds, ['PLAN-1', 'PLAN-2']);
    expect(item.version, 3);
  });
}

class _QcV2DataSource implements QcDataSource {
  _QcV2DataSource({this.overrides = const {}, this.submission = const {}});

  final Map<String, dynamic> overrides;
  final Map<String, dynamic> submission;

  @override
  Future<Map<String, dynamic>> getQcItemsByDivisionId({
    required String divisionId,
    String? unitId,
    String? search,
    int page = 1,
    int pageSize = 20,
  }) async => {
    'groups': [
      {
        'unitId': 'CAR-1',
        'unitName': 'MB 220S',
        'jobdescs': [
          {
            'coreId': 'CORE-1',
            'countdownStatus': ' done ',
            'qcLevel': ' qc_qa ',
            'qcLastStatus': ' lolos ',
          },
        ],
      },
    ],
    'hasMore': false,
    'total': 1,
  };

  @override
  Future<Map<String, dynamic>> getV2Queue({
    String? divisionId,
    String? unitId,
    String? panelId,
    int page = 1,
    int pageSize = 20,
  }) async {
    return {
      'page': page,
      'pageSize': pageSize,
      'total': 1,
      'hasMore': false,
      'items': [
        {
          'coreId': 'CORE-1',
          'carId': unitId,
          'unitName': 'MB 220S',
          'panelId': 'PANEL-1',
          'panelName': 'Door RH',
          'countdownName': 'Painting Door RH',
          'countdownStatus': 'READY_QC',
          'remainingHours': 2.5,
          'qcState': 'WAITING_QA',
          'latestQcResult': null,
          'latestQcLevel': null,
          'validatedPlanCount': 2,
          'validatedPlanIds': ['PLAN-1', 'PLAN-2'],
          'version': 3,
          ...overrides,
        },
      ],
    };
  }

  @override
  Future<Map<String, dynamic>> submitV2Qc({
    required String coreId,
    required String commandId,
    required int expectedVersion,
    required String action,
    String? notes,
    List<String>? photos,
    int? inspectionDurationMinutes,
  }) async => submission;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
