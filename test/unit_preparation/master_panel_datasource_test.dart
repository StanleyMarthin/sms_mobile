/*
Tujuan: Menjaga identitas unit, induk, dan aktor pada penyimpanan Master Panel mobile.
Caller: Flutter test runner.
Dependensi: RemoteUnitPreparationDatasource, fake ApiClient dan SessionManager.
Main Functions: main.
Side Effects: Tidak ada HTTP atau storage nyata.
*/
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sm_system/core/network/api_client.dart';
import 'package:sm_system/core/session/session_manager.dart';
import 'package:sm_system/features/unit_preparation/data/datasources/remote_unit_preparation_datasource.dart';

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
  String? path;
  dynamic payload;
  @override
  Future<ApiResponse<dynamic>> post(
    String path, {
    dynamic data,
    Options? options,
    CancelToken? cancelToken,
  }) async {
    this.path = path;
    payload = data;
    return ApiResponse(success: true, message: '', data: {'id': 100});
  }

  @override
  Future<ApiResponse<dynamic>> put(
    String path, {
    dynamic data,
    Options? options,
    CancelToken? cancelToken,
  }) async {
    this.path = path;
    payload = data;
    return ApiResponse(
      success: true,
      message: '',
      data: {
        'workspace': {'id': 3, 'panelName': 'Bumper', 'items': []},
      },
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  test(
    'catalog batch sends restoration and relation flags in one request',
    () async {
      final session = SessionManager(storage: _Storage());
      final client = _Client();
      final source = RemoteUnitPreparationDatasource(
        apiClient: client,
        sessionManager: session,
      );
      final rows = [
        {'itemName': 'Bumper', 'isPanel': true, 'isRestoration': false},
        {'itemName': 'Bracket', 'isPanel': false, 'isRestoration': true},
      ];
      final result = await source.savePanelItemsBatch(
        unitId: 'UNIT-1',
        panelId: 3,
        items: rows,
      );
      expect(client.path, endsWith('/units/UNIT-1/catalog/3/items'));
      expect(client.payload['items'], rows);
      expect(client.payload['deletedItemIds'], isEmpty);
      expect(result.id, 3);
    },
  );

  test(
    'creates in the selected unit using the current session and canonical parent',
    () async {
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
        permissions: ['unit_panel.manage'],
      );
      final client = _Client();
      final source = RemoteUnitPreparationDatasource(
        apiClient: client,
        sessionManager: session,
      );
      final result = await source.createMasterPanel('UNIT-1', {
        'userId': 'OTHER',
        'parentId': 44,
        'name': 'Baut',
        'qty': 1,
      });
      expect(client.path, endsWith('/units/UNIT-1/master-panels'));
      expect(client.payload['userId'], 'KD-1');
      expect(client.payload['parentId'], 44);
      expect(client.payload['name'], 'Baut');
      expect(result['id'], 100);
    },
  );
}
