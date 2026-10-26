/*
Tujuan: Verifikasi riwayat QC dan kombinasi filter mobile.
Caller: Flutter test runner.
Dependensi: QcHistoryPage, RemoteQcDataSource, get_it.
Main Functions: main.
Side Effects: Tidak ada HTTP; datasource diganti fake.
*/
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sm_system/core/di/injection.dart';
import 'package:sm_system/features/qc/data/datasources/remote_qc_datasource.dart';
import 'package:sm_system/features/qc/presentation/pages/qc_history_page.dart';

void main() {
  testWidgets(
    'history groups one jobdesc and applies unit and division together',
    (tester) async {
    final source = _HistorySource();
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
      sl.registerSingleton<RemoteQcDataSource>(source);
      addTearDown(sl.reset);
      await tester.pumpWidget(const MaterialApp(home: QcHistoryPage()));
      await tester.pumpAndSettle();
      expect(find.text('QC QA · Lolos'), findsOneWidget);
      expect(find.text('QC QA · Tidak lolos'), findsNothing);
      await tester.tap(find.text('Semua unit'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('JAGUAR').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Semua divisi'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('INTERIOR').last);
      await tester.pumpAndSettle();
      expect(source.unit, 'CAR-1');
      expect(source.division, '12');
      expect(tester.takeException(), isNull);
    },
  );
}

class _HistorySource implements RemoteQcDataSource {
  String? unit;
  String? division;
  @override
  Future<Map<String, dynamic>> getHistory({
    String? unitId,
    String? divisionId,
    String? dateFrom,
    String? dateTo,
    String? resultStatus,
    int page = 1,
  }) async {
    unit = unitId;
    division = divisionId;
    return {
      'hasMore': false,
      'units': [
        {'value': 'CAR-1', 'label': 'JAGUAR'},
      ],
      'divisions': [
        {'value': '12', 'label': 'INTERIOR'},
      ],
      'items': [
        for (final result in ['LOLOS', 'TIDAK_LOLOS'])
          {
            'qcId': result,
            'unitName': 'JAGUAR',
            'divisionName': 'INTERIOR',
            'panelName': 'BODY',
            'jobName': 'CLEANING',
            'resultStatus': result,
            'qcLevel': 'QC_QA',
            'inspectionDate': '2026-10-02 09:00:00',
            'inspectorName': 'AGUS',
            'inspectionDurationMinutes': 5,
          },
      ],
    };
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
