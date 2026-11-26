/*
Tujuan: Memastikan rekomendasi instruksi tidak mengubah input tanpa pilihan pengguna.
Caller: Flutter test runner.
Dependensi: JobPlanInstructionHistory, fake ApiClient dan SessionManager.
Main Functions: main.
Side Effects: Tidak ada HTTP nyata.
*/
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:dio/dio.dart';
import 'package:sm_system/core/di/injection.dart';
import 'package:sm_system/core/network/api_client.dart';
import 'package:sm_system/core/session/session_manager.dart';
import 'package:sm_system/features/job_plan/presentation/widgets/job_plan_instruction_history.dart';

class _Session extends SessionManager {
  @override
  String? get employeeId => 'EMP-1';
}

class _Client implements ApiClient {
  final pending = <String, Completer<ApiResponse<dynamic>>>{};
  final requests = <Map<String, dynamic>>[];
  @override
  Future<ApiResponse<dynamic>> get(
    String path, {
    Map<String, dynamic>? queryParameters,
    Options? options,
    CancelToken? cancelToken,
  }) {
    requests.add({'path': path, ...?queryParameters});
    return pending
        .putIfAbsent(
          queryParameters!['coreId'] as String,
          Completer<ApiResponse<dynamic>>.new,
        )
        .future;
  }

  void complete(String core, String text) => pending[core]!.complete(
    ApiResponse(
      success: true,
      message: '',
      data: {
        'items': [
          {'instruction': text, 'taskDate': '2026-11-25', 'planId': 'OLD'},
        ],
      },
    ),
  );
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late _Client client;
  late TextEditingController controller;
  setUp(() async {
    await sl.reset();
    client = _Client();
    controller = TextEditingController(text: 'Instruksi baru');
    sl.registerSingleton<ApiClient>(client);
    sl.registerSingleton<SessionManager>(_Session());
  });
  tearDown(() async {
    controller.dispose();
    await sl.reset();
  });
  Future<void> show(WidgetTester tester, List<String> cores) =>
      tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: JobPlanInstructionHistory(
              coreIds: cores,
              controller: controller,
            ),
          ),
        ),
      );
  testWidgets('loads exact core and applies only when explicitly tapped', (
    tester,
  ) async {
    await show(tester, ['CORE-A']);
    client.complete('CORE-A', 'Periksa dudukan');
    await tester.pumpAndSettle();
    expect(client.requests.single['path'], endsWith('/v2/instruction-history'));
    expect(client.requests.single['coreId'], 'CORE-A');
    expect(client.requests.single['userId'], 'EMP-1');
    expect(controller.text, 'Instruksi baru');
    await tester.tap(find.text('Instruksi sebelumnya'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Periksa dudukan'));
    expect(controller.text, 'Periksa dudukan');
  });
  testWidgets(
    'changing job ignores a late old response and retains typed input',
    (tester) async {
      await show(tester, ['CORE-A']);
      await show(tester, ['CORE-B']);
      client.complete('CORE-B', 'Instruksi B');
      await tester.pumpAndSettle();
      controller.text = 'Sedang diketik';
      client.complete('CORE-A', 'Instruksi A');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Instruksi sebelumnya'));
      await tester.pumpAndSettle();
      expect(find.text('Instruksi B'), findsOneWidget);
      expect(find.text('Instruksi A'), findsNothing);
      expect(controller.text, 'Sedang diketik');
    },
  );
  testWidgets('history failure does not discard the current instruction', (
    tester,
  ) async {
    await show(tester, ['CORE-A']);
    client.pending['CORE-A']!.completeError(Exception('offline'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Coba lagi'), findsOneWidget);
    expect(controller.text, 'Instruksi baru');
    expect(tester.takeException(), isNull);
  });
  testWidgets(
    'malformed history offers retry while empty history stays optional',
    (tester) async {
      await show(tester, ['CORE-A']);
      client.pending['CORE-A']!.complete(
        ApiResponse(success: true, message: '', data: {'items': 'invalid'}),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('Coba lagi'), findsOneWidget);
      expect(controller.text, 'Instruksi baru');
      client.pending.remove('CORE-A');
      await tester.tap(find.textContaining('Coba lagi'));
      client.pending['CORE-A']!.complete(
        ApiResponse(success: true, message: '', data: {'items': []}),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('Coba lagi'), findsNothing);
      expect(find.text('Instruksi sebelumnya'), findsNothing);
      expect(controller.text, 'Instruksi baru');
    },
  );
}
