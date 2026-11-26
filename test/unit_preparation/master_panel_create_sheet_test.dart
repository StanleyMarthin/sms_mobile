/*
Tujuan: Menjaga input Master Panel root dan child dari layar Pendataan.
Caller: Flutter test runner.
Dependensi: MasterPanelCreateSheet dan entity tracking.
Main Functions: main.
Side Effects: Tidak ada HTTP atau penyimpanan nyata.
*/
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sm_system/core/constants/app_colors.dart';
import 'package:sm_system/features/countdown/domain/entities/countdown_entities.dart';
import 'package:sm_system/features/unit_preparation/presentation/widgets/master_panel_create_sheet.dart';

MasterPanelTrackingPart parent() => MasterPanelTrackingPart(
  masterPanelId: 44,
  componentName: 'BODY',
  panelName: 'BUMPER',
  namePart: 'Bracket',
  aliasName: null,
  partNumber: null,
  qty: 1,
  initialCondition: 'BEKAS',
  currentStatus: 'WAITING',
  trackingStatus: 'PENDING',
  photoCount: 0,
  activitySummary: MasterPanelTrackingActivitySummary(
    countdownCount: 0,
    activeCountdownCount: 0,
    jobPlanCount: 0,
    prCount: 0,
    woCount: 0,
    wovCount: 0,
  ),
);

void main() {
  testWidgets('pending save keeps its sheet open until the result is known', (
    tester,
  ) async {
    final saved = Completer<void>();
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => showModalBottomSheet<bool>(
                context: context,
                isScrollControlled: true,
                isDismissible: false,
                enableDrag: false,
                builder: (_) => MasterPanelCreateSheet(
                  records: [parent()],
                  initialParentId: 44,
                  onSave: (_) => saved.future,
                ),
              ),
              child: const Text('Tambah'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Tambah'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('master-panel-name')),
      'Baut baru',
    );
    await tester.tap(find.text('Simpan'));
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(MasterPanelCreateSheet), findsOneWidget);
    expect(find.text('Menyimpan...'), findsOneWidget);
    saved.complete();
    await tester.pumpAndSettle();
    expect(find.byType(MasterPanelCreateSheet), findsNothing);
  });

  testWidgets(
    'selects an existing part as parent and saves a root separately',
    (tester) async {
      Map<String, dynamic>? payload;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MasterPanelCreateSheet(
              records: [parent()],
              onSave: (value) async {
                payload = value;
              },
            ),
          ),
        ),
      );
      await tester.tap(find.byKey(const Key('master-panel-parent')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('BODY / BUMPER / Bracket').last);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('master-panel-name')),
        'Baut',
      );
      await tester.tap(find.text('Simpan'));
      await tester.pumpAndSettle();
      expect(payload?['parentId'], 44);
      expect(payload?['name'], 'Baut');

      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MasterPanelCreateSheet(
              records: [],
              onSave: (value) async {
                payload = value;
              },
            ),
          ),
        ),
      );
      await tester.enterText(
        find.byKey(const Key('master-panel-name')),
        'BUMPER',
      );
      await tester.tap(find.text('Simpan'));
      await tester.pumpAndSettle();
      expect(find.text('Isi bagian panel.'), findsOneWidget);
      await tester.enterText(
        find.byKey(const Key('master-panel-category')),
        'BODY',
      );
      await tester.tap(find.text('Simpan'));
      await tester.pumpAndSettle();
      expect(payload?['parentId'], isNull);
      expect(payload?['category'], 'BODY');
      expect(payload?['name'], 'BUMPER');
    },
  );

  for (final light in [false, true]) {
    testWidgets(
      'child form fits 320px with 200% text and keyboard, light=$light',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(320, 900);
        tester.view.viewInsets = const FakeViewPadding(bottom: 250);
        AppColors.isLight = light;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
          tester.view.resetViewInsets();
          AppColors.isLight = false;
        });
        var calls = 0;
        await tester.pumpWidget(
          MaterialApp(
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: const TextScaler.linear(2)),
              child: child!,
            ),
            home: Scaffold(
              body: MasterPanelCreateSheet(
                records: [parent()],
                initialParentId: 44,
                onSave: (_) async {
                  calls++;
                },
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.byKey(const Key('master-panel-name')));
        await tester.enterText(
          find.byKey(const Key('master-panel-name')),
          'Baut baru',
        );
        await tester.tap(find.text('Simpan'));
        await tester.pumpAndSettle();
        expect(calls, 1);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('child uses stored parent ID and inherits its section', (
    tester,
  ) async {
    Map<String, dynamic>? payload;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MasterPanelCreateSheet(
            records: [parent()],
            initialParentId: 44,
            onSave: (value) async => payload = value,
          ),
        ),
      ),
    );
    await tester.enterText(
      find.byKey(const Key('master-panel-name')),
      'Baut bracket',
    );
    await tester.tap(find.text('Simpan'));
    await tester.pumpAndSettle();
    expect(payload?['parentId'], 44);
    expect(payload?['category'], 'BODY');
    expect(payload?['name'], 'Baut bracket');
    expect(payload?['qty'], 1);
    expect(payload?['partNumber'], isNull);
  });

  testWidgets(
    'blank names cannot create records and failed saves keep inputs',
    (tester) async {
      var calls = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MasterPanelCreateSheet(
              records: [parent()],
              initialParentId: 44,
              onSave: (value) async {
                calls++;
                throw Exception('Server belum tersedia');
              },
            ),
          ),
        ),
      );
      await tester.tap(find.text('Simpan'));
      await tester.pumpAndSettle();
      expect(calls, 0);
      await tester.enterText(
        find.byKey(const Key('master-panel-name')),
        'Baut baru',
      );
      await tester.tap(find.text('Simpan'));
      await tester.pumpAndSettle();
      expect(calls, 1);
      expect(find.text('Baut baru'), findsOneWidget);
      expect(
        find.text('Master Panel belum tersimpan. Coba lagi.'),
        findsOneWidget,
      );
    },
  );
}
