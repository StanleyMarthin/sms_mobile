/*
Tujuan: Memastikan daftar unit Countdown mengikuti scope hasil backend tanpa filter role lokal.
Caller: Flutter test runner.
Dependensi: CountdownRepositoryImpl dan CountdownDataSource fake.
Main Functions: main.
Side Effects: Tidak ada jaringan atau penyimpanan nyata.
*/
import 'package:flutter_test/flutter_test.dart';
import 'package:sm_system/features/countdown/data/datasources/countdown_datasource.dart';
import 'package:sm_system/features/countdown/data/repositories/countdown_repository_impl.dart';

class _Source implements CountdownDataSource {
  List<Map<String, dynamic>> rows = [];
  Object? error;
  @override
  Future<List<Map<String, dynamic>>> getUnits() async {
    if (error != null) throw error!;
    return rows;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Map<String, dynamic> _unit(String id, String division) => {
  'carId': id,
  'unitName': 'Unit $id',
  'owner': 'Owner $id',
  'progress': 20,
  'status': 'PROSES',
  'division': division,
  'deliveryDate': '2026-11-20',
};

void main() {
  test(
    'server-authorized units remain identical across role labels and divisions',
    () async {
      final source = _Source()
        ..rows = [_unit('A', 'Interior'), _unit('B', 'Body')];
      final repository = CountdownRepositoryImpl(dataSource: source);
      for (final role in ['KD', 'MIS', 'QA', 'FIELD', 'renamed', null]) {
        for (final division in ['Interior', 'Management', 'Unknown', null]) {
          final units = await repository.getUnits(
            role: role,
            division: division,
          );
          expect(units.map((unit) => unit.carId), ['A', 'B']);
          expect(units.first.unitName, 'Unit A');
          expect(units.first.owner, 'Owner A');
          expect(units.first.progress, 20);
          expect(units.first.status, 'PROSES');
          expect(units.first.deliveryDate, '2026-11-20');
        }
      }
    },
  );

  test(
    'empty server scope never invents a unit for management roles',
    () async {
      final repository = CountdownRepositoryImpl(dataSource: _Source());
      for (final role in ['MIS', 'GLOBAL', 'KD', null]) {
        expect(
          await repository.getUnits(role: role, division: 'Management'),
          isEmpty,
        );
      }
    },
  );

  test('server rejection propagates without a local scope fallback', () async {
    final source = _Source()..error = StateError('Access denied');
    final repository = CountdownRepositoryImpl(dataSource: source);
    expect(
      repository.getUnits(role: 'MIS', division: 'Management'),
      throwsStateError,
    );
  });
}
