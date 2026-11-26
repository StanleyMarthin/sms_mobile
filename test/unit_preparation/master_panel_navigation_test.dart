/*
Tujuan: Membuktikan Master Panel berada di Pendataan dan Countdown langsung ke pekerjaan.
Caller: Flutter test runner.
Dependensi: UnitPreparationPage, GroupedUnitMonitoringPage, fake repository dan HTTP client.
Main Functions: main.
Side Effects: Tidak ada server atau penyimpanan nyata.
*/
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sm_system/core/di/injection.dart';
import 'package:sm_system/core/network/api_client.dart';
import 'package:sm_system/core/services/upload_service.dart';
import 'package:sm_system/core/session/session_manager.dart';
import 'package:sm_system/features/countdown/domain/entities/countdown_entities.dart';
import 'package:sm_system/features/countdown/domain/repositories/countdown_repository.dart';
import 'package:sm_system/features/countdown/presentation/pages/grouped_monitoring_pages.dart';
import 'package:sm_system/features/countdown/presentation/pages/master_panel_tracking_view.dart';
import 'package:sm_system/features/unit_preparation/presentation/pages/unit_preparation_page.dart';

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

class _Client implements ApiClient {
  @override
  Future<ApiResponse<dynamic>> get(
    String path, {
    Map<String, dynamic>? queryParameters,
    CancelToken? cancelToken,
    Options? options,
  }) async => ApiResponse(success: true, message: '', data: []);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Uploads implements UploadService {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Repository implements CountdownRepository {
  var trackingCalls = 0;
  bool failFirstTracking = false;
  var divisionCalls = 0;
  @override
  Future<MasterPanelTracking> getMasterPanelTracking(String unitId) async {
    trackingCalls++;
    if (failFirstTracking && trackingCalls == 1) throw Exception('offline');
    return MasterPanelTracking(
      summary: MasterPanelTrackingSummary(
        total: 0,
        pending: 0,
        progress: 0,
        order: 0,
        done: 0,
      ),
      components: [],
    );
  }

  @override
  Future<List<CountdownDivision>> getDivisions(String carId) async {
    divisionCalls++;
    return [
      CountdownDivision(
        divisionId: 1,
        divisionName: 'BODY',
        code: 'BD',
        divisionProgress: 0,
      ),
    ];
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late _Repository repository;
  setUp(() async {
    await sl.reset();
    final session = SessionManager(storage: _Storage());
    await session.login(
      token: 'test',
      refreshToken: 'test',
      userId: 'KD-1',
      employeeId: 'KD-1',
      fullName: 'Tester',
      role: 'kd',
      divisionName: 'BODY',
      jabatan: 'KD',
      divisionId: 1,
      permissions: ['UNIT_CATALOG_VIEW', 'unit_panel.manage'],
      mobileEnabled: true,
    );
    repository = _Repository();
    sl.registerSingleton<SessionManager>(session);
    sl.registerSingleton<ApiClient>(_Client());
    sl.registerSingleton<UploadService>(_Uploads());
    sl.registerSingleton<CountdownRepository>(repository);
  });
  tearDown(() async => sl.reset());

  testWidgets('Pendataan switches Catalog to Master Panel and back', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: UnitPreparationPage(
            initialUnitId: 'UNIT-1',
            initialUnitName: 'Mobil Satu',
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Catalog'), findsOneWidget);
    expect(find.text('Master Panel'), findsOneWidget);
    expect(repository.trackingCalls, 0);
    await tester.tap(find.text('Master Panel'));
    await tester.pumpAndSettle();
    expect(find.byType(MasterPanelTrackingView), findsOneWidget);
    expect(repository.trackingCalls, 1);
    expect(find.text('Tambah Panel / Part'), findsOneWidget);
    await tester.tap(find.text('Catalog'));
    await tester.pumpAndSettle();
    expect(find.byType(MasterPanelTrackingView), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Master Panel failure can retry without leaving Pendataan', (
    tester,
  ) async {
    repository.failFirstTracking = true;
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: UnitPreparationPage(
            initialUnitId: 'UNIT-1',
            initialUnitName: 'Mobil Satu',
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Master Panel'));
    await tester.pumpAndSettle();
    expect(find.text('Coba lagi'), findsOneWidget);
    expect(find.text('Belum ada Master Panel untuk unit ini.'), findsNothing);
    expect(
      tester
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Tambah Panel / Part'),
          )
          .onPressed,
      isNull,
    );
    await tester.tap(find.text('Coba lagi'));
    await tester.pumpAndSettle();
    expect(repository.trackingCalls, 2);
    expect(find.text('Belum ada Master Panel untuk unit ini.'), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Tambah Panel / Part'),
          )
          .onPressed,
      isNotNull,
    );
  });

  testWidgets(
    'Countdown opens divisions without the Panel mode or tracking query',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: GroupedUnitMonitoringPage(
            unit: CountdownUnit(
              carId: 'UNIT-1',
              unitName: 'Mobil Satu',
              owner: '',
              progress: 0,
              status: 'PLAN',
              division: 'BODY',
            ),
            repository: repository,
            effectiveUnitStatus: 'PLAN',
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(repository.divisionCalls, 1);
      expect(repository.trackingCalls, 0);
      expect(find.text('BODY'), findsOneWidget);
      expect(find.text('Panel'), findsNothing);
      expect(find.byType(MasterPanelTrackingView), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}
