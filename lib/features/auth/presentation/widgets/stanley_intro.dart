/*
Tujuan: Menampilkan opening logo asli Stanley Marthin selama startup.
Caller: SplashPage.
Dependensi: Canvas Flutter, geometri dan font dari intro pengguna.
Main Functions: StanleyIntro.
Side Effects: Membaca aset lokal dan menjalankan ticker; tanpa jaringan.
*/
import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

const introBackground = Color(0xff0b0b0d);
const _orange = Color(0xfffaa95d);
const _ending = 6.5 / 9;

final _artwork = _loadArtwork();

Future<List<Path>> _loadArtwork() async {
  final source =
      jsonDecode(
            await rootBundle.loadString(
              'assets/images/stanley_intro_geometry.json',
            ),
          )
          as List;
  return source
      .map((raw) {
        final path = Path();
        for (final command in raw as List) {
          final values = (command as List).cast<num>();
          switch (values.first.toInt()) {
            case 0:
              path.moveTo(values[1].toDouble(), values[2].toDouble());
            case 1:
              path.lineTo(values[1].toDouble(), values[2].toDouble());
            case 2:
              path.cubicTo(
                values[1].toDouble(),
                values[2].toDouble(),
                values[3].toDouble(),
                values[4].toDouble(),
                values[5].toDouble(),
                values[6].toDouble(),
              );
            case 3:
              path.close();
            default:
              throw const FormatException('Unknown intro path command');
          }
        }
        return path;
      })
      .toList(growable: false);
}

class StanleyIntro extends StatefulWidget {
  const StanleyIntro({
    super.key,
    this.finishing = false,
    this.paused = false,
    this.onFinished,
  });

  final bool finishing;
  final bool paused;
  final VoidCallback? onFinished;

  @override
  State<StanleyIntro> createState() => _StanleyIntroState();
}

class _StanleyIntroState extends State<StanleyIntro>
    with SingleTickerProviderStateMixin {
  late final AnimationController _clock = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 6),
    value: .015,
  );
  bool _finishing = false;
  bool _notified = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(StanleyIntro oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.finishing != widget.finishing ||
        oldWidget.paused != widget.paused) {
      _sync();
    }
  }

  void _sync() {
    final reduced = MediaQuery.disableAnimationsOf(context);
    if (widget.paused || reduced) {
      _clock.stop();
      _clock.value = _ending;
      if (widget.finishing && !widget.paused) {
        WidgetsBinding.instance.addPostFrameCallback((_) => _notifyFinished());
      }
    } else if (widget.finishing) {
      if (_finishing || _notified) return;
      _finishing = true;
      _finish();
    } else {
      _finishing = _notified = false;
      if (!_clock.isAnimating && _clock.value < _ending) {
        _clock.animateTo(_ending, curve: Curves.linear);
      }
    }
  }

  Future<void> _finish() async {
    try {
      await _clock.animateTo(_ending, curve: Curves.linear).orCancel;
      await _clock
          .animateTo(
            1,
            duration: const Duration(milliseconds: 900),
            curve: Curves.linear,
          )
          .orCancel;
      _notifyFinished();
    } on TickerCanceled {
      _finishing = false;
    }
  }

  void _notifyFinished() {
    if (!mounted || !widget.finishing || widget.paused || _notified) return;
    _notified = true;
    widget.onFinished?.call();
  }

  @override
  void dispose() {
    _clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Semantics(
    label: 'Stanley Marthin, Restoration Classic Garage',
    image: true,
    child: ExcludeSemantics(
      child: RepaintBoundary(
        child: FutureBuilder<List<Path>>(
          future: _artwork,
          builder: (context, snapshot) {
            if (snapshot.hasError) {
              return const Center(
                child: Text(
                  'STANLEY MARTHIN',
                  style: TextStyle(color: Colors.white, fontSize: 22),
                ),
              );
            }
            return CustomPaint(
              painter: _IntroPainter(
                _clock,
                snapshot.data,
                MediaQuery.textScalerOf(context).scale(12),
              ),
              child: const SizedBox.expand(),
            );
          },
        ),
      ),
    ),
  );
}

class _IntroPainter extends CustomPainter {
  _IntroPainter(this.clock, this.paths, this.tagTextSize)
    : super(repaint: clock);

  final Animation<double> clock;
  final List<Path>? paths;
  final double tagTextSize;
  static const _tagline = 'RESTORATION CLASSIC GARAGE';
  double? _cachedFontSize;
  List<TextPainter> _characters = [];
  TextPainter? _wrappedTagline;

  double clamp(double value) => value.clamp(0, 1);
  double cubic(double value) => 1 - math.pow(1 - value, 3).toDouble();
  double quart(double value) => 1 - math.pow(1 - value, 4).toDouble();
  double mix(double a, double b, double value) => a + (b - a) * value;
  double smooth(double value) => value < .5
      ? 4 * value * value * value
      : 1 - math.pow(-2 * value + 2, 3) / 2;
  double random(int i) {
    final n = math.sin(i * 127.1 + 311.7) * 43758.5453;
    return n - n.floor();
  }

  void _drawPath(
    Canvas canvas,
    Path path,
    Offset center,
    double sx,
    double sy,
    Offset origin,
    Color color, {
    double angle = 0,
  }) {
    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.rotate(angle);
    canvas.scale(sx, sy);
    canvas.translate(-origin.dx, -origin.dy);
    canvas.drawPath(path, Paint()..color = color);
    canvas.restore();
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    canvas.drawRect(
      Offset.zero & size,
      Paint()
        ..shader = ui.Gradient.radial(
          size.center(Offset.zero),
          size.longestSide * .7,
          const [Color(0xff18181b), Color(0xff0f0f11), Color(0xff09090a)],
          const [0, .6, 1],
        ),
    );
    final artwork = paths;
    if (artwork == null) return;
    final scale = math.min(size.width / 1440, size.height / 900);
    canvas.save();
    canvas.translate(size.width / 2, size.height / 2);
    canvas.scale(scale);
    canvas.translate(-960, -540);
    final time = clock.value * 9;
    final alpha = 1 - clamp((time - 8.2) / .7);
    final gray = artwork[0], orange = artwork[1];
    final gb = gray.getBounds(), ob = orange.getBounds();
    final iconBounds = gb.expandToInclude(ob);
    final iconK = 560 / math.max(iconBounds.width, iconBounds.height);
    const wordScale = 1240 / 654;
    const ox = 340.0;
    const wordHeight = 30 * wordScale;
    const oy = (1080 - (wordHeight + 46 + 4 + 46 + 22)) / 2 - 8;
    const lineY = oy + wordHeight + 48;
    const tagBase = oy + wordHeight + 46 + 4 + 46 + 22;
    final glow = cubic(clamp(time)) * (1 - smooth(clamp((time - 2) / 1.6)));
    if (glow > .001) {
      canvas.drawCircle(
        const Offset(960, 540),
        520,
        Paint()
          ..shader = ui.Gradient.radial(const Offset(960, 540), 520, [
            _orange.withValues(alpha: .14 * glow * alpha),
            _orange.withValues(alpha: 0),
          ]),
      );
    }
    final ge = cubic(clamp(time / .9));
    final oe = cubic(clamp((time - .25) / .9));
    final breath =
        1 + .008 * math.sin(time * 2.2) * (1 - clamp((time - 1.8) / .4));
    final scIcon = iconK * mix(.9, 1, ge) * breath;
    final pg = clamp((time - 2) / .9);
    final gAlpha = ge * (1 - pg * pg * pg);
    if (gAlpha > .002) {
      final gs = scIcon * (1 - .8 * pg * pg * pg);
      _drawPath(
        canvas,
        gray,
        const Offset(960, 540),
        gs,
        gs,
        iconBounds.center,
        const Color(0xff919095).withValues(alpha: gAlpha * alpha),
        angle: pg * .5,
      );
    }
    if (oe > .002) {
      final po = smooth(clamp((time - 2) / 1.2));
      final p0 =
          const Offset(960, 540) +
          (ob.center - iconBounds.center) * scIcon +
          Offset((1 - oe) * 70, 0);
      _drawPath(
        canvas,
        orange,
        Offset(mix(p0.dx, 960, po), mix(p0.dy, lineY, po)),
        mix(scIcon, 1240 / ob.width, po),
        mix(scIcon, 4 / ob.height, po),
        ob.center,
        _orange.withValues(alpha: oe * alpha),
      );
    }
    if (time > 2.15) {
      canvas.saveLayer(
        const Rect.fromLTWH(0, 0, 1920, 1080),
        Paint()..color = Colors.white.withValues(alpha: alpha),
      );
      for (var i = 0; i < 14; i++) {
        final p = clamp((time - (2.15 + i * .055)) / 1);
        if (p <= 0) continue;
        final path = artwork[i + 2], bounds = path.getBounds();
        final e = quart(p),
            a = random(i) * math.pi * 2,
            radius = 30 + random(i + 9) * 90;
        final center = Offset(
          mix(960 + math.cos(a) * radius, ox + bounds.center.dx * wordScale, e),
          mix(540 + math.sin(a) * radius, oy + bounds.center.dy * wordScale, e),
        );
        final letterScale = wordScale * mix(.1, 1, e);
        _drawPath(
          canvas,
          path,
          center,
          letterScale,
          letterScale,
          bounds.center,
          Color.lerp(
            _orange,
            Colors.white,
            cubic(clamp(p * 1.3)),
          )!.withValues(alpha: clamp(p * 5)),
          angle: (random(i + 3) - .5) * 1.6 * (1 - e),
        );
      }
      if (time > 5.2 && time < 6.5) {
        final gx = mix(ox - 260, ox + 1240 + 260, smooth((time - 5.2) / 1.3));
        canvas.drawRect(
          const Rect.fromLTWH(0, 0, 1920, 1080),
          Paint()
            ..blendMode = BlendMode.srcATop
            ..shader = ui.Gradient.linear(
              Offset(gx - 150, oy - 60),
              Offset(gx + 150, oy + wordHeight + 60),
              [
                _orange.withValues(alpha: 0),
                _orange.withValues(alpha: .95),
                _orange.withValues(alpha: 0),
              ],
              const [0, .5, 1],
            ),
        );
      }
      canvas.restore();
    }
    if (time > 3.75) {
      _drawTagline(
        canvas,
        time,
        alpha,
        math.max(30, tagTextSize / scale),
        ox,
        tagBase,
      );
    }
    canvas.restore();
  }

  void _drawTagline(
    Canvas canvas,
    double time,
    double alpha,
    double fontSize,
    double ox,
    double base,
  ) {
    if (_cachedFontSize != fontSize) {
      for (final painter in _characters) {
        painter.dispose();
      }
      _wrappedTagline?.dispose();
      _cachedFontSize = fontSize;
      final style = TextStyle(
        fontFamily: 'StanleyCinzel',
        fontSize: fontSize,
        fontWeight: FontWeight.w600,
        color: const Color(0xffb4b3b8),
      );
      _characters = _tagline
          .split('')
          .map(
            (c) => TextPainter(
              text: TextSpan(text: c, style: style),
              textDirection: TextDirection.ltr,
            )..layout(),
          )
          .toList();
      _wrappedTagline = TextPainter(
        text: TextSpan(text: _tagline, style: style),
        textDirection: TextDirection.ltr,
        textAlign: TextAlign.center,
      )..layout(maxWidth: 1240);
    }
    final width = _characters.fold(0.0, (sum, painter) => sum + painter.width);
    if (width > 1240) {
      canvas.saveLayer(
        Rect.fromLTWH(
          ox,
          base - fontSize,
          1240,
          _wrappedTagline!.height + fontSize,
        ),
        Paint()
          ..color = Colors.white.withValues(
            alpha: cubic(clamp((time - 3.75) / .7)) * alpha,
          ),
      );
      _wrappedTagline!.paint(canvas, Offset(ox, base - fontSize));
      canvas.restore();
      return;
    }
    final spacing = (1240 - width) / (_characters.length - 1);
    var x = ox;
    for (var i = 0; i < _characters.length; i++) {
      final painter = _characters[i];
      final progress = cubic(clamp((time - (3.75 + i * .045)) / .7));
      if (progress > 0 && _tagline[i] != ' ') {
        canvas.saveLayer(
          Rect.fromLTWH(
            x - 8,
            base - fontSize * 2,
            painter.width + 16,
            fontSize * 4,
          ),
          Paint()..color = Colors.white.withValues(alpha: progress * alpha),
        );
        painter.paint(
          canvas,
          Offset(
            x,
            base -
                painter.computeDistanceToActualBaseline(
                  TextBaseline.alphabetic,
                ) +
                (1 - progress) * 16,
          ),
        );
        canvas.restore();
      }
      x += painter.width + spacing;
    }
  }

  @override
  bool shouldRepaint(covariant _IntroPainter oldDelegate) =>
      oldDelegate.clock != clock ||
      oldDelegate.paths != paths ||
      oldDelegate.tagTextSize != tagTextSize;
}
