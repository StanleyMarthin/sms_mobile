/*
Tujuan: Memastikan daftar dan form PR/WOV tetap menyimpan sesi saat dimuat.
Caller: Flutter test runner.
Dependensi: PrPage, WovPage, ApiClient, SessionManager, adapter Dio lokal.
Main Functions: main.
Side Effects: Storage dan HTTP in-memory, tanpa koneksi VPS.
*/
import 'dart:async';
import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sm_system/core/di/injection.dart';
import 'package:sm_system/core/network/api_client.dart';
import 'package:sm_system/core/session/session_manager.dart';
import 'package:sm_system/core/services/upload_service.dart';
import 'package:sm_system/features/pr/presentation/pages/pr_page.dart';
import 'package:sm_system/features/pr/presentation/pages/pr_form_page.dart';
import 'package:sm_system/features/pr/presentation/widgets/pr_master_part_picker.dart';
import 'package:sm_system/features/countdown/domain/entities/countdown_entities.dart';
import 'package:sm_system/features/countdown/data/datasources/remote_countdown_datasource.dart';
import 'package:sm_system/features/countdown/data/repositories/countdown_repository_impl.dart';
import 'package:sm_system/features/countdown/domain/repositories/countdown_repository.dart';
import 'package:sm_system/features/wov/presentation/pages/wov_page.dart';
import 'package:sm_system/features/wov/presentation/pages/wov_form_page.dart';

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

class _Adapter implements HttpClientAdapter {
  final requests = <RequestOptions>[];
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? body,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    final items = List.generate(
      35,
      (index) => {
        'reqId': 'record-$index',
        'prNumber': 'PR-$index',
        'wov_number': 'WOV-$index',
        'acc_tracking': 'PENDING_ADV',
        'car_name': 'Unit fixture',
        'vendor_name': 'Vendor fixture',
        'item_name': 'Part fixture $index',
        'requested_by_name': 'Pekerja fixture',
      },
    );
    return ResponseBody.fromString(
      jsonEncode({'success': true, 'data': items}),
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

class _FormAdapter implements HttpClientAdapter {
  _FormAdapter({this.empty = false, this.fail = false});
  bool empty;
  bool fail;
  final requests = <RequestOptions>[];
  final createdParts = <Map<String, dynamic>>[];
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? body,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    if (options.method == 'POST' && options.path.endsWith('/master-panels')) {
      final input = Map<String, dynamic>.from(options.data as Map);
      final record = {'id': 55, ...input};
      createdParts.add(record);
      return ResponseBody.fromString(
        jsonEncode({'success': true, 'data': record}),
        201,
        headers: {
          Headers.contentTypeHeader: [Headers.jsonContentType],
        },
      );
    }
    if (fail && !options.path.endsWith('/vendors')) {
      return ResponseBody.fromString(
        jsonEncode({'success': false, 'message': 'Unit belum bisa dimuat.'}),
        503,
        headers: {
          Headers.contentTypeHeader: [Headers.jsonContentType],
        },
      );
    }
    final authenticated =
        options.headers['Authorization'] == 'Bearer session:EMP-FIXTURE';
    if (options.path.endsWith('/master-panels/tracking')) {
      return ResponseBody.fromString(
        jsonEncode({
          'success': true,
          'data': {
            'summary': {},
            'components': [
              {
                'componentName': 'BODY',
                'panels': [
                  {
                    'panelName': 'BUMPER',
                    'parts': [
                      {
                        'masterPanelId': 44,
                        'namePart': 'Bracket fixture',
                        'componentName': 'BODY',
                        'panelName': 'BUMPER',
                        'qty': 1,
                      },
                      ...createdParts.map(
                        (part) => {
                          'masterPanelId': part['id'],
                          'parentId': part['parentId'],
                          'parentName': 'Bracket fixture',
                          'namePart': part['name'],
                          'componentName': part['category'],
                          'panelName': 'BUMPER',
                          'qty': part['qty'],
                        },
                      ),
                    ],
                  },
                ],
              },
            ],
          },
        }),
        200,
        headers: {
          Headers.contentTypeHeader: [Headers.jsonContentType],
        },
      );
    }
    final data = options.path.endsWith('/vendors')
        ? []
        : {
            'cars': empty
                ? []
                : [
                    {'id': 'UNIT-FIXTURE', 'unit_name': 'Unit fixture'},
                  ],
            'divisions': [
              {'id': 12, 'name': 'Interior'},
            ],
            'panels': [],
            'users': [],
            'jobTypes': [],
          };
    return ResponseBody.fromString(
      jsonEncode({'success': authenticated, 'data': data}),
      authenticated ? 200 : 401,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  tearDown(sl.reset);
  testWidgets(
    'new PR child uses the existing master form and persisted identity',
    (tester) async {
      final session = SessionManager(storage: _Storage());
      await session.login(
        token: 'session:EMP-FIXTURE',
        refreshToken: 'refresh',
        userId: 'EMP-FIXTURE',
        employeeId: 'EMP-FIXTURE',
        fullName: 'Tester',
        role: 'kd',
        divisionName: 'BODY',
        jabatan: 'KD',
        divisionId: 12,
        mobileEnabled: true,
        permissions: ['PR_CREATE', 'unit_panel.manage'],
      );
      final adapter = _FormAdapter();
      final api = ApiClient(
        sessionManager: session,
        dio: Dio()..httpClientAdapter = adapter,
      );
      sl.registerSingleton<SessionManager>(session);
      sl.registerSingleton<ApiClient>(api);
      sl.registerSingleton<CountdownRepository>(
        CountdownRepositoryImpl(
          dataSource: RemoteCountdownDataSource(
            apiClient: api,
            sessionManager: session,
          ),
        ),
      );
      MasterPanelTrackingPart? selected;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () async => selected = await PrMasterPartPicker.show(
                  context,
                  'UNIT-FIXTURE',
                ),
                child: const Text('Pilih'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Pilih'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Buat panel/part baru'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('master-panel-parent')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('BODY / BUMPER / Bracket fixture').last);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('master-panel-name')),
        'Baut bracket',
      );
      await tester.tap(find.text('Simpan'));
      await tester.pumpAndSettle();
      expect(adapter.createdParts.single['parentId'], 44);
      expect(adapter.createdParts.single['category'], 'BODY');
      expect(selected?.masterPanelId, 55);
      expect(selected?.namePart, 'Baut bracket');
      expect(
        adapter.requests.where(
          (request) => request.method == 'POST' && request.path.endsWith('/pr'),
        ),
        isEmpty,
      );
      expect(tester.takeException(), isNull);
    },
  );
  for (final vendor in [false, true]) {
    for (final failed in [false, true]) {
      testWidgets(
        '${vendor ? 'WOV' : 'PR'} distinguishes ${failed ? 'failed' : 'empty'} unit references from loading',
        (tester) async {
          final session = SessionManager(storage: _Storage());
          await session.login(
            token: 'session:EMP-FIXTURE',
            refreshToken: 'refresh-fixture',
            userId: 'EMP-FIXTURE',
            employeeId: 'EMP-FIXTURE',
            fullName: 'Pekerja fixture',
            role: 'mis',
            divisionName: 'Interior',
            jabatan: 'MIS',
            divisionId: 12,
            permissions: ['PR_VIEW', 'VENDOR_VIEW'],
          );
          final adapter = _FormAdapter(empty: !failed, fail: failed);
          final api = ApiClient(
            sessionManager: session,
            dio: Dio()..httpClientAdapter = adapter,
          );
          sl.registerSingleton<SessionManager>(session);
          sl.registerSingleton<ApiClient>(api);
          await tester.pumpWidget(
            MaterialApp(
              home: vendor ? const WovFormPage() : const PrFormPage(),
            ),
          );
          await tester.pumpAndSettle();
          if (failed) {
            for (var attempt = 0; attempt < 3; attempt++) {
              await tester.pump(const Duration(seconds: 2));
              await tester.pumpAndSettle();
            }
          }
          expect(session.isLoggedIn, isTrue);
          expect(find.text('Memuat unit...'), findsNothing);
          if (failed) {
            expect(find.text('Coba lagi'), findsOneWidget);
            adapter.fail = false;
            await tester.tap(find.text('Coba lagi'));
            await tester.pumpAndSettle();
            expect(find.text('Pilih Unit Kendaraan'), findsOneWidget);
          } else {
            expect(
              find.text('Tidak ada unit yang dapat dipilih'),
              findsOneWidget,
            );
          }
          expect(tester.takeException(), isNull);
        },
      );
    }
    testWidgets(
      '${vendor ? 'WOV' : 'PR'} form opens with bearer-only dropdowns without logout',
      (tester) async {
        final session = SessionManager(storage: _Storage());
        await session.login(
          token: 'session:EMP-FIXTURE',
          refreshToken: 'refresh-fixture',
          userId: 'EMP-FIXTURE',
          employeeId: 'EMP-FIXTURE',
          fullName: 'Pekerja fixture',
          role: 'mis',
          divisionName: 'Interior',
          jabatan: 'MIS',
          divisionId: 12,
          permissions: [
            'PR_VIEW',
            'PR_CREATE',
            'VENDOR_VIEW',
            'VENDOR_CREATE',
            'TASK_VIEW',
          ],
        );
        final adapter = _FormAdapter();
        final api = ApiClient(
          sessionManager: session,
          dio: Dio()..httpClientAdapter = adapter,
        );
        sl.registerSingleton<SessionManager>(session);
        sl.registerSingleton<ApiClient>(api);
        sl.registerSingleton<CountdownRepository>(
          CountdownRepositoryImpl(
            dataSource: RemoteCountdownDataSource(
              apiClient: api,
              sessionManager: session,
            ),
          ),
        );
        await tester.pumpWidget(
          MaterialApp(home: vendor ? const WovFormPage() : const PrFormPage()),
        );
        await tester.pumpAndSettle();
        expect(session.isLoggedIn, isTrue);
        expect(session.token, 'session:EMP-FIXTURE');
        final request = adapter.requests.singleWhere(
          (request) => request.path.endsWith('/job-plans/dropdowns'),
        );
        expect(request.headers['Authorization'], 'Bearer session:EMP-FIXTURE');
        expect(request.queryParameters.containsKey('userId'), isFalse);
        if (!vendor) {
          expect(find.text('Lokal'), findsNothing);
          expect(find.text('Import (LN)'), findsNothing);
          sl.registerSingleton<UploadService>(UploadService(apiClient: api));
          await tester.tap(find.byType(DropdownButton<String>).first);
          await tester.pumpAndSettle();
          await tester.tap(find.text('Unit fixture').last);
          await tester.pumpAndSettle();
          await Scrollable.ensureVisible(
            tester.element(find.text('Pilih sparepart dari master data')),
            alignment: .25,
          );
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const ValueKey('pr-master-name-0')));
          await tester.pumpAndSettle();
          await tester.enterText(
            find.byKey(const Key('pr-master-search')),
            'Bracket',
          );
          await tester.pumpAndSettle();
          await tester.tap(find.text('Bracket fixture'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Ajukan PR'));
          await tester.pumpAndSettle();
          final create = adapter.requests.singleWhere(
            (r) => r.method == 'POST',
          );
          final items = (create.data as Map)['items'] as List;
          expect(items.single['itemName'], 'Bracket fixture');
          expect((create.data as Map)['masterPanelId'], 44);
          expect((items.single as Map).containsKey('originType'), isFalse);
        }
        expect(tester.takeException(), isNull);
      },
    );
    testWidgets(
      '${vendor ? 'WOV' : 'PR'} keeps session after load, wait, scroll and refresh',
      (tester) async {
        final session = SessionManager(storage: _Storage());
        await session.login(
          token: 'session:EMP-FIXTURE',
          refreshToken: 'refresh-fixture',
          userId: 'EMP-FIXTURE',
          employeeId: 'EMP-FIXTURE',
          fullName: 'Pekerja fixture',
          role: 'mis',
          divisionName: 'Interior',
          jabatan: 'MIS',
          divisionId: 12,
          permissions: ['PR_VIEW', 'VENDOR_VIEW'],
        );
        final adapter = _Adapter();
        final api = ApiClient(
          sessionManager: session,
          dio: Dio()..httpClientAdapter = adapter,
        );
        sl.registerSingleton<SessionManager>(session);
        sl.registerSingleton<ApiClient>(api);
        await tester.pumpWidget(
          MaterialApp(home: vendor ? const WovPage() : const PrPage()),
        );
        await tester.pumpAndSettle();
        expect(find.byType(ListView), findsOneWidget);
        await tester.pump(const Duration(seconds: 30));
        await tester.drag(find.byType(ListView), const Offset(0, -900));
        await tester.pumpAndSettle();
        expect(
          tester
              .state<ScrollableState>(find.byType(Scrollable).last)
              .position
              .pixels,
          greaterThan(0),
        );
        await tester.tap(find.byIcon(Icons.refresh_rounded));
        await tester.pumpAndSettle();
        expect(session.isLoggedIn, isTrue);
        expect(session.token, 'session:EMP-FIXTURE');
        expect(adapter.requests.length, 2);
        for (final request in adapter.requests) {
          expect(
            request.headers['Authorization'],
            'Bearer session:EMP-FIXTURE',
          );
          expect(request.queryParameters['userId'], 'EMP-FIXTURE');
        }
        expect(tester.takeException(), isNull);
      },
    );
  }
}
