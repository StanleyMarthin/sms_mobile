/*
Tujuan: Memeriksa opening yang terbaca, ending halus, pengurangan gerak dan ukuran layar.
Caller: Flutter test runner.
Dependensi: StanleyIntro dan aset asli intro pengguna.
Main Functions: main().
Side Effects: Membaca aset lokal melalui test bundle; tanpa HTTP.
*/
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sm_system/features/auth/presentation/widgets/stanley_intro.dart';

Widget host(
  Widget child, {
  bool reduced = false,
  Size size = const Size(390, 844),
}) => MaterialApp(
  home: MediaQuery(
    data: MediaQueryData(size: size, disableAnimations: reduced),
    child: Scaffold(body: child),
  ),
);

void main() {
  testWidgets(
    'fast startup preserves the opening instead of compressing it into a flash',
    (tester) async {
      var ended = 0;
      await tester.pumpWidget(
        host(StanleyIntro(finishing: false, onFinished: () => ended++)),
      );
      await tester.pump(const Duration(milliseconds: 500));
      expect(ended, 0);
      await tester.pumpWidget(
        host(StanleyIntro(finishing: true, onFinished: () => ended++)),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 450));
      await tester.pump();
      expect(ended, 0);
      await tester.pump(const Duration(seconds: 4));
      await tester.pump(const Duration(milliseconds: 1000));
      await tester.pump();
      expect(ended, 1);
      await tester.pump(const Duration(seconds: 10));
      expect(ended, 1);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'slow startup holds the ending and closes without replaying the opening',
    (tester) async {
      var ended = 0;
      await tester.pumpWidget(host(StanleyIntro(onFinished: () => ended++)));
      await tester.pump(const Duration(seconds: 12));
      expect(ended, 0);
      await tester.pumpWidget(
        host(StanleyIntro(finishing: true, onFinished: () => ended++)),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 1000));
      await tester.pump();
      expect(ended, 1);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'reduced motion shows the static ending and finishes without animation delay',
    (tester) async {
      var ended = false;
      await tester.pumpWidget(
        host(
          StanleyIntro(finishing: true, onFinished: () => ended = true),
          reduced: true,
        ),
      );
      await tester.pump();
      expect(ended, isTrue);
      expect(
        find.bySemanticsLabel('Stanley Marthin, Restoration Classic Garage'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'waiting and paused error artwork stay visible beyond one cycle',
    (tester) async {
      await tester.pumpWidget(host(const StanleyIntro()));
      await tester.pump(const Duration(seconds: 12));
      await tester.pumpWidget(host(const StanleyIntro(paused: true)));
      await tester.pump();
      expect(find.byType(CustomPaint), findsWidgets);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 10));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'artwork renders at narrow portrait and landscape sizes in both themes',
    (tester) async {
      for (final size in [const Size(320, 568), const Size(844, 390)]) {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        for (final brightness in Brightness.values) {
          await tester.pumpWidget(
            MaterialApp(
              theme: ThemeData(brightness: brightness),
              home: const Scaffold(body: StanleyIntro(paused: true)),
            ),
          );
          await tester.pump();
          expect(tester.takeException(), isNull);
        }
      }
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
    },
  );
}
