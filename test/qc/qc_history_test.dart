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
      expect(find.text('Semua unit'), findsNothing);
      final filter = find.byTooltip('Filter riwayat QC');
      expect(tester.getSize(filter).width, greaterThanOrEqualTo(44));
      await tester.tap(filter);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Semua unit'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('JAGUAR').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Semua divisi'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('INTERIOR').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Semua hasil'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Tidak lolos').last);
      await tester.pumpAndSettle();
      expect(source.calls, 1);
      await tester.tap(find.text('Terapkan'));
      await tester.pumpAndSettle();
      expect(find.text('Semua unit'), findsNothing);
      expect(source.calls, 2);
      expect(source.result, 'TIDAK_LOLOS');
      expect(source.unit, 'CAR-1');
      expect(source.division, '12');
      await tester.tap(filter);
      await tester.pumpAndSettle();
      expect(find.text('JAGUAR'), findsWidgets);
      expect(find.text('INTERIOR'), findsWidgets);
      await tester.tap(find.byTooltip('Reset filter'));
      await tester.pumpAndSettle();
      expect(find.text('Semua unit'), findsOneWidget);
      await tester.tap(find.byTooltip('Tutup filter'));
      await tester.pumpAndSettle();
      expect(source.calls, 2);
      await tester.tap(filter);
      await tester.pumpAndSettle();
      expect(find.text('Semua unit'), findsNothing);
      await tester.tap(find.byTooltip('Reset filter'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Terapkan'));
      await tester.pumpAndSettle();
      expect(source.unit, isNull);
      expect(source.division, isNull);
      expect(source.result, isNull);
      expect(source.calls, 3);
      expect(tester.takeException(), isNull);
    },
  );
  for (final dark in [false, true]) {
    testWidgets(
      'filter popup scrolls on 320px and preserves dates, dark=$dark',
      (tester) async {
        final source = _HistorySource();
        tester.view.physicalSize = const Size(320, 568);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        sl.registerSingleton<RemoteQcDataSource>(source);
        addTearDown(sl.reset);
        await tester.pumpWidget(
          MaterialApp(
            theme: dark ? ThemeData.dark() : ThemeData.light(),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: TextScaler.linear(1.3)),
              child: child!,
            ),
            home: const QcHistoryPage(),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Filter riwayat QC'));
        await tester.pumpAndSettle();
        expect(find.byType(DropdownButtonFormField<String>), findsNWidgets(3));
        await tester.tap(find.byIcon(Icons.date_range));
        await tester.pumpAndSettle();
        final picker = tester.widget<DateRangePickerDialog>(
          find.byType(DateRangePickerDialog),
        );
        expect(
          picker.initialDateRange!.start,
          DateTime.parse(source.dateFrom!),
        );
        expect(picker.initialDateRange!.end, DateTime.parse(source.dateTo!));
        await tester.tap(
          find.descendant(
            of: find.byType(DateRangePickerDialog),
            matching: find.byIcon(Icons.close),
          ),
        );
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('Terapkan'));
        await tester.tap(find.text('Terapkan'));
        await tester.pumpAndSettle();
        expect(source.calls, 2);
        expect(find.byType(DropdownButtonFormField<String>), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  }
}

class _HistorySource implements RemoteQcDataSource {
  String? unit;
  String? division;
  String? result;
  String? dateFrom;
  String? dateTo;
  int calls = 0;
  @override
  Future<Map<String, dynamic>> getHistory({
    String? unitId,
    String? divisionId,
    String? dateFrom,
    String? dateTo,
    String? resultStatus,
    int page = 1,
  }) async {
    calls++;
    this.dateFrom = dateFrom;
    this.dateTo = dateTo;
    result = resultStatus;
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
