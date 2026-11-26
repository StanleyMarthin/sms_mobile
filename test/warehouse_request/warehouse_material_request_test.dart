/*
Tujuan: Memastikan bahan tanpa jobdesc tetap memerlukan unit, barang dan alasan.
Caller: Flutter test runner.
Dependensi: WarehouseRequestSheet, WarehouseRequestPage, ApiClient dan repository fake.
Main Functions: main.
Side Effects: HTTP dan pengajuan hanya in-memory.
*/
import 'dart:async';
import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:sm_system/core/di/injection.dart';
import 'package:sm_system/core/network/api_client.dart';
import 'package:sm_system/core/session/session_manager.dart';
import 'package:sm_system/features/warehouse_request/domain/entities/warehouse_item_suggestion.dart';
import 'package:sm_system/features/warehouse_request/domain/entities/warehouse_log.dart';
import 'package:sm_system/features/warehouse_request/domain/repositories/warehouse_repository.dart';
import 'package:sm_system/features/warehouse_request/presentation/pages/warehouse_request_page.dart';
import 'package:sm_system/features/warehouse_request/presentation/widgets/warehouse_request_sheet.dart';

class _Storage {
  final values = <String, String>{};
  Future<String?> read({required String key}) async => values[key];
  Future<void> write({required String key, required String value}) async {
    values[key] = value;
  }

  Future<void> delete({required String key}) async {
    values.remove(key);
  }
}

class _Http implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? body,
    Future<void>? cancelFuture,
  ) async => ResponseBody.fromString(
    jsonEncode({
      'success': true,
      'data': options.path.endsWith('/dropdowns')
          ? {
              'cars': [
                {'id': 'UNIT-1', 'unit_name': 'Unit fixture'},
              ],
            }
          : [],
    }),
    200,
    headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
    },
  );
  @override
  void close({bool force = false}) {}
}

class _Repo implements WarehouseRepository {
  final requests = <Map<Symbol, dynamic>>[];
  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.memberName == #createTransaction) {
      requests.add(invocation.namedArguments);
      return Future<void>.value();
    }
    if (invocation.memberName == #searchItems) {
      return Future.value(<WarehouseItemSuggestion>[]);
    }
    if (invocation.memberName == #getStorageLocations ||
        invocation.memberName == #getStockCard) {
      return Future.value(<Map<String, dynamic>>[]);
    }
    return Future.value(<WarehouseLog>[]);
  }
}

Future<_Repo> _setup() async {
  final session = SessionManager(storage: _Storage());
  await session.login(
    token: 'session:fixture',
    refreshToken: 'refresh',
    userId: 'EMP',
    employeeId: 'EMP',
    fullName: 'Pengaju fixture',
    role: 'kd',
    divisionName: 'Interior',
    jabatan: 'KD',
    divisionId: 12,
    mobileEnabled: true,
    permissions: ['WAREHOUSE_VIEW', 'WAREHOUSE_REQUEST'],
  );
  final repo = _Repo();
  sl.registerSingleton<SessionManager>(session);
  sl.registerSingleton<WarehouseRepository>(repo);
  sl.registerSingleton<ApiClient>(
    ApiClient(sessionManager: session, dio: Dio()..httpClientAdapter = _Http()),
  );
  return repo;
}

void main() {
  setUpAll(() => initializeDateFormatting('id_ID'));
  tearDown(sl.reset);
  testWidgets('warehouse menu opens the material request flow', (tester) async {
    await _setup();
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: WarehouseRequestPage())),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ajukan'));
    await tester.pumpAndSettle();
    expect(find.text('Permintaan Bahan'), findsOneWidget);
    await tester.tap(find.text('Permintaan Bahan'));
    await tester.pumpAndSettle();
    expect(find.text('Lanjut tanpa memilih pekerjaan'), findsOneWidget);
  });
  testWidgets(
    'skipping job requires unit and reason then sends material request',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 844);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final repo = await _setup();
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => WarehouseRequestSheet.show(
                  context: context,
                  transactionType: 'PENGAMBILAN',
                  itemCategory: 'BAHAN',
                ),
                child: const Text('Buka'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Buka'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Lanjut tanpa memilih pekerjaan'));
      await tester.pumpAndSettle();
      final submit = find.byKey(const Key('warehouse-submit'));
      await tester.ensureVisible(submit);
      await tester.tap(submit);
      await tester.pumpAndSettle();
      expect(repo.requests, isEmpty);
      expect(find.text('Pilih unit terlebih dahulu.'), findsOneWidget);
      final units = find.byKey(const Key('warehouse-unit'));
      await Scrollable.ensureVisible(tester.element(units), alignment: .2);
      await tester.pumpAndSettle();
      await tester.tap(units);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Unit fixture').last);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('warehouse-item-name')),
        'Amplas',
      );
      await tester.ensureVisible(submit);
      await tester.tap(submit);
      await tester.pumpAndSettle();
      expect(repo.requests, isEmpty);
      expect(
        find.text('Isi alasan permintaan tanpa pekerjaan.'),
        findsOneWidget,
      );
      await tester.enterText(
        find.byKey(const Key('warehouse-request-reason')),
        'Persiapan perbaikan interior',
      );
      await tester.ensureVisible(submit);
      await tester.tap(submit);
      await tester.pumpAndSettle();
      expect(repo.requests, hasLength(1));
      expect(repo.requests.single[#carId], 'UNIT-1');
      expect(repo.requests.single[#coreId], isNull);
      expect(repo.requests.single[#itemCategory], 'BAHAN');
      expect(repo.requests.single[#itemName], 'Amplas');
      expect(repo.requests.single[#notes], 'Persiapan perbaikan interior');
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );
}
