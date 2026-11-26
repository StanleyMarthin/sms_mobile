/*
Tujuan: Regresi form item katalog yang mudah diisi dan aman pada layar kecil.
Caller: flutter test.
Dependensi: CatalogBatchItemsSheet, tema aplikasi, helper payload.
Main Functions: main(), interaksi tambah/hapus/validasi/simpan dan keyboard.
Side Effects: Tidak ada HTTP atau perubahan data produksi.
*/

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sm_system/core/constants/app_colors.dart';
import 'package:sm_system/core/theme/app_theme.dart';
import 'package:sm_system/features/unit_preparation/domain/entities/unit_preparation_models.dart';
import 'package:sm_system/features/unit_preparation/presentation/utils/unit_preparation_catalog_helper.dart';
import 'package:sm_system/features/unit_preparation/presentation/widgets/catalog_batch_items_sheet.dart';

const panelName = 'BAUT COVER TIMING CHAIN BAGIAN DEPAN ENGINE';

Future<void> openSheet(
  WidgetTester tester, {
  bool light = false,
  Size size = const Size(375, 812),
  double textScale = 1,
  ValueChanged<List<CatalogBatchItemRow>?>? onResult,
  Future<void> Function(List<CatalogBatchItemRow>)? onSave,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  AppColors.isLight = light;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
    AppColors.isLight = false;
  });
  await tester.pumpWidget(
    MaterialApp(
      theme: buildAppTheme(),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              final result =
                  await showModalBottomSheet<List<CatalogBatchItemRow>>(
                    context: context,
                    isScrollControlled: true,
                    builder: (_) => CatalogBatchItemsSheet(
                      panelName: panelName,
                      onSave: onSave ?? (_) async {},
                    ),
                  );
              onResult?.call(result);
            },
            child: const Text('Buka form'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Buka form'));
  await tester.pumpAndSettle();
}

Finder field(String label) => find.ancestor(
  of: find.byWidgetPredicate(
    (widget) => widget is TextField && widget.decoration?.labelText == label,
  ),
  matching: find.byType(TextFormField),
);

Future<void> reveal(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.dragUntilVisible(
    finder,
    find.byType(SingleChildScrollView).first,
    const Offset(0, -100),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('panel itself can enter restoration with only its name', (
    tester,
  ) async {
    List<CatalogBatchItemRow>? saved;
    await openSheet(tester, onSave: (rows) async => saved = rows);
    await tester.tap(find.text('Panel ini'));
    await reveal(tester, find.text('Perlu restorasi'));
    await tester.tap(find.text('Perlu restorasi'));
    await tester.tap(find.text('Simpan item'));
    await tester.pumpAndSettle();
    final payload = UnitPreparationCatalogHelper.batchItemPayloads(
      saved!,
    ).single;
    expect(payload['itemName'], panelName);
    expect(payload['isPanel'], isTrue);
    expect(payload['isRestoration'], isTrue);
    expect(find.byType(CatalogBatchItemsSheet), findsNothing);
  });

  testWidgets('ordinary item keeps its child relation without restoration', (
    tester,
  ) async {
    List<CatalogBatchItemRow>? saved;
    await openSheet(tester, onSave: (rows) async => saved = rows);
    await tester.enterText(field('Nama item'), 'Bracket');
    await tester.tap(find.text('Simpan item'));
    await tester.pumpAndSettle();
    final payload = UnitPreparationCatalogHelper.batchItemPayloads(
      saved!,
    ).single;
    expect(payload['isPanel'], isFalse);
    expect(payload['isRestoration'], isFalse);
  });

  testWidgets('failed save retains input and pending save cannot be repeated', (
    tester,
  ) async {
    var calls = 0;
    final pending = Completer<void>();
    await openSheet(
      tester,
      onSave: (_) {
        calls++;
        return calls == 1 ? pending.future : Future.value();
      },
    );
    await tester.enterText(field('Nama item'), 'Bracket');
    await tester.tap(find.text('Simpan item'));
    await tester.pump();
    expect(calls, 1);
    expect(find.byType(CatalogBatchItemsSheet), findsOneWidget);
    expect(
      tester
          .widget<OutlinedButton>(find.widgetWithText(OutlinedButton, 'Batal'))
          .onPressed,
      isNull,
    );
    pending.completeError(Exception('Koneksi gagal'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextFormField>(field('Nama item')).controller!.text,
      'Bracket',
    );
    expect(find.textContaining('Gagal menyimpan item'), findsOneWidget);
    expect(find.byType(CatalogBatchItemsSheet), findsOneWidget);
    await tester.tap(find.text('Simpan item'));
    await tester.pumpAndSettle();
    expect(calls, 2);
    expect(find.byType(CatalogBatchItemsSheet), findsNothing);
  });

  testWidgets('one batch has a single panel item and keeps child names', (
    tester,
  ) async {
    List<CatalogBatchItemRow>? saved;
    await openSheet(tester, onSave: (rows) async => saved = rows);
    await tester.enterText(field('Nama item'), 'Nama sebelumnya');
    await reveal(tester, find.text('Panel ini'));
    await tester.tap(find.text('Panel ini'));
    await tester.pumpAndSettle();
    await reveal(tester, find.text('Panel ini'));
    await tester.tap(find.text('Panel ini'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextFormField>(field('Nama item')).controller!.text,
      'Nama sebelumnya',
    );
    await tester.tap(find.text('Panel ini'));
    await reveal(tester, find.text('Tambah item lagi'));
    await tester.tap(find.text('Tambah item lagi'));
    await tester.pumpAndSettle();
    final choices = tester
        .widgetList<CheckboxListTile>(
          find.widgetWithText(CheckboxListTile, 'Panel ini'),
        )
        .toList();
    expect(choices[0].value, isTrue);
    expect(choices[1].onChanged, isNull);
    await reveal(tester, field('Nama item').last);
    await tester.enterText(field('Nama item').last, 'Bracket');
    await tester.tap(find.text('Simpan item'));
    await tester.pumpAndSettle();
    expect(saved!.map((row) => row.isPanel), [true, false]);
    expect(saved!.map((row) => row.itemName), [panelName, 'Bracket']);
  });

  testWidgets('starts with one named item and optional details collapsed', (
    tester,
  ) async {
    await openSheet(tester);
    expect(find.text('Tambah item'), findsOneWidget);
    expect(find.text(panelName), findsOneWidget);
    final title = tester.widget<Text>(find.text(panelName));
    expect(title.maxLines, isNull);
    expect(title.overflow, isNot(TextOverflow.ellipsis));
    expect(find.text('Item 1'), findsOneWidget);
    expect(find.text('Item 2'), findsNothing);
    expect(field('Nama item'), findsOneWidget);
    expect(field('Jumlah (opsional)'), findsNothing);
    expect(field('Posisi (opsional)'), findsNothing);
    expect(field('Kode item'), findsNothing);
    expect(field('Nomor part'), findsNothing);
    expect(find.text('Save Batch'), findsNothing);
  });

  testWidgets('only the item name is needed to save', (tester) async {
    List<CatalogBatchItemRow>? result;
    await openSheet(tester, onResult: (rows) => result = rows);
    await tester.enterText(field('Nama item'), 'Baut penutup');
    await tester.tap(find.text('Simpan item'));
    await tester.pumpAndSettle();
    expect(result, hasLength(1));
    final payload = UnitPreparationCatalogHelper.batchItemPayloads(
      result!,
    ).single;
    expect(payload['itemName'], 'Baut penutup');
    for (final key in ['qtyNormal', 'position', 'code', 'partNumber']) {
      expect(payload[key], isNull, reason: '$key stays optional');
    }
  });

  testWidgets('keeps invalid or missing input in the form', (tester) async {
    List<CatalogBatchItemRow>? result;
    await openSheet(tester, onResult: (rows) => result = rows);
    await tester.tap(find.text('Simpan item'));
    await tester.pumpAndSettle();
    expect(find.text('Isi nama item.'), findsOneWidget);
    expect(result, isNull);
    await tester.enterText(field('Nama item'), 'Baut penutup');
    await tester.tap(find.text('Detail tambahan (opsional)'));
    await tester.pumpAndSettle();
    for (final invalid in ['0', '-1', 'abc', 'NaN', 'Infinity']) {
      await reveal(tester, field('Jumlah (opsional)'));
      await tester.enterText(field('Jumlah (opsional)'), invalid);
      await tester.tap(find.text('Simpan item'));
      await tester.pumpAndSettle();
      expect(find.text('Isi jumlah lebih dari 0.'), findsOneWidget);
      expect(find.byType(CatalogBatchItemsSheet), findsOneWidget);
    }
  });

  testWidgets(
    'saves name, decimal quantity and optional identifiers unchanged',
    (tester) async {
      List<CatalogBatchItemRow>? result;
      await openSheet(tester, onResult: (rows) => result = rows);
      await tester.enterText(field('Nama item'), '  Baut penutup timing  ');
      await reveal(tester, find.text('Detail tambahan (opsional)'));
      await tester.tap(find.text('Detail tambahan (opsional)'));
      await tester.pumpAndSettle();
      await reveal(tester, field('Jumlah (opsional)'));
      await tester.enterText(field('Jumlah (opsional)'), '2,5');
      await reveal(tester, field('Posisi (opsional)'));
      await tester.enterText(field('Posisi (opsional)'), '  Kanan atas  ');
      await reveal(tester, field('Kode item'));
      await tester.enterText(field('Kode item'), 'B-01');
      await reveal(tester, field('Nomor part'));
      await tester.enterText(field('Nomor part'), 'A 123 456');
      await tester.tap(find.text('Simpan item'));
      await tester.pumpAndSettle();
      expect(result, hasLength(1));
      final payload = UnitPreparationCatalogHelper.batchItemPayloads(result!);
      expect(payload.single, containsPair('itemName', 'Baut penutup timing'));
      expect(payload.single, containsPair('qtyNormal', 2.5));
      expect(payload.single, containsPair('position', 'Kanan atas'));
      expect(payload.single, containsPair('code', 'B-01'));
      expect(payload.single, containsPair('partNumber', 'A 123 456'));
    },
  );

  testWidgets('can remove an added item without mixing remaining inputs', (
    tester,
  ) async {
    List<CatalogBatchItemRow>? result;
    await openSheet(tester, onResult: (rows) => result = rows);
    await tester.enterText(field('Nama item'), 'Item pertama');
    await reveal(tester, find.text('Tambah item lagi'));
    await tester.tap(find.text('Tambah item lagi'));
    await tester.pumpAndSettle();
    await reveal(tester, field('Nama item').last);
    await tester.enterText(field('Nama item').last, 'Item kedua');
    await reveal(tester, find.byTooltip('Hapus item 1'));
    await tester.tap(find.byTooltip('Hapus item 1'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextFormField>(field('Nama item')).controller?.text,
      'Item kedua',
    );
    await tester.tap(find.text('Simpan item'));
    await tester.pumpAndSettle();
    expect(result, hasLength(1));
    expect(result!.single.itemName, 'Item kedua');
  });

  testWidgets('invalid optional quantity cannot be hidden and saved', (
    tester,
  ) async {
    await openSheet(tester);
    await tester.enterText(field('Nama item'), 'Baut penutup');
    await tester.tap(find.text('Detail tambahan (opsional)'));
    await tester.pumpAndSettle();
    await reveal(tester, field('Jumlah (opsional)'));
    await tester.enterText(field('Jumlah (opsional)'), '-1');
    await reveal(tester, find.text('Detail tambahan (opsional)'));
    await tester.tap(find.text('Detail tambahan (opsional)'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Simpan item'));
    await tester.pumpAndSettle();
    expect(find.byType(CatalogBatchItemsSheet), findsOneWidget);
    expect(find.text('Isi jumlah lebih dari 0.'), findsOneWidget);
    expect(find.text('Isi jumlah lebih dari 0.').hitTestable(), findsOneWidget);
  });

  testWidgets('cancel returns no items', (tester) async {
    var completed = false;
    List<CatalogBatchItemRow>? result;
    await openSheet(
      tester,
      onResult: (rows) {
        completed = true;
        result = rows;
      },
    );
    await tester.tap(find.text('Batal'));
    await tester.pumpAndSettle();
    expect(completed, isTrue);
    expect(result, isNull);
  });

  for (final light in [false, true]) {
    testWidgets(
      '320px, 200% text and keyboard fit in ${light ? 'light' : 'dark'} theme',
      (tester) async {
        await openSheet(
          tester,
          light: light,
          size: const Size(320, 740),
          textScale: 2,
        );
        expect(tester.takeException(), isNull);
        tester.view.viewInsets = const FakeViewPadding(bottom: 280);
        await tester.pumpAndSettle();
        await reveal(tester, field('Nama item'));
        await tester.enterText(field('Nama item'), 'Baut');
        await reveal(tester, find.text('Detail tambahan (opsional)'));
        await tester.tap(find.text('Detail tambahan (opsional)'));
        await tester.pumpAndSettle();
        await reveal(tester, field('Jumlah (opsional)'));
        await tester.tap(field('Jumlah (opsional)'));
        await tester.pumpAndSettle();
        final fieldRect = tester.getRect(field('Jumlah (opsional)'));
        expect(fieldRect.bottom, lessThanOrEqualTo(460));
        final saveRect = tester.getRect(
          find.widgetWithText(FilledButton, 'Simpan item'),
        );
        expect(saveRect.bottom, lessThanOrEqualTo(460));
        expect(saveRect.height, greaterThanOrEqualTo(44));
        expect(tester.takeException(), isNull);
        tester.view.resetViewInsets();
      },
    );
  }
}
