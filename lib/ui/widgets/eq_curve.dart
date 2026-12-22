import 'dart:io' show Platform;
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/eq_band.dart';
import '../../models/eq_filter.dart';
import '../../providers/eq_provider.dart';
import '../../theme/app_theme.dart';
import 'band_sheet.dart';
import 'spectrum_visualizer.dart';

/// Maps frequency and dB to pixels inside the spectrum area: a log
/// frequency axis (see [frequencyToAxis]) and a linear ±12 dB axis. Shared by
/// the curve, the spectrum grid and the dB scale so they always line up.
class CurveGeometry {
  const CurveGeometry(this.size);

  final Size size;

  /// Vertical breathing room so ±12 dB points (and their glow) aren't clipped.
  static const double vPad = 18;

  double get top => vPad;
  double get bottom => size.height - vPad;
  double get midY => (top + bottom) / 2;
  double get dbScale => (bottom - top) / 2 / kMaxGain;

  double yForDb(double db) => midY - db * dbScale;
  double dbForY(double y) => (midY - y) / dbScale;

  double xForFrequency(double hz) => frequencyToAxis(hz) * size.width;
  double frequencyForX(double x) => axisToFrequency(x / size.width);

  /// Default band positions: the centres of 10 equal columns (the bands
  /// start one octave apart), which is also where the sliders are.
  double xForBand(int i) => (i + 0.5) / kBandCount * size.width;

  Offset pointFor(EqBand b) =>
      Offset(xForFrequency(b.frequency), yForDb(b.gain));
}

/// What part of a band the pointer is on.
enum _Part { point, leftEdge, rightEdge }

typedef _Hit = ({int band, _Part part});

/// How a drag changes the band.
enum _DragMode { move, width, edge }

/// Interactive parametric EQ curve drawn over the spectrum.
///
/// * Drag a point: left/right = frequency, up/down = gain.
/// * Alt (⌥ on Mac) + drag up/down, or drag the side handles of the
///   selected bell: width (Q).
/// * Scroll over a point: gain ±0.5 dB (with Alt: width).
/// * Double-click a point: back to 0 dB. Right-click: shape, on/off, reset.
///
/// The curve is the true response of all the filters (bands plus the
/// bass/treble shelves), i.e. what you hear. It eases between presets, but
/// follows the cursor exactly while dragging.
class EqCurveOverlay extends ConsumerStatefulWidget {
  const EqCurveOverlay({super.key, required this.sim});

  /// Provides the animated band values and drives repaints.
  final SpectrumSimulation sim;

  @override
  ConsumerState<EqCurveOverlay> createState() => _EqCurveOverlayState();
}

class _EqCurveOverlayState extends ConsumerState<EqCurveOverlay>
    with SingleTickerProviderStateMixin {
  int? _hover;
  _Part? _hoverPart;
  int? _selected;
  int? _drag;
  _DragMode _mode = _DragMode.move;
  _Part _edge = _Part.leftEdge;

  /// Pointer position (for the tooltip that follows the cursor).
  Offset? _cursor;

  /// Offset from the cursor to the grabbed point, so it doesn't jump.
  Offset _grabOffset = Offset.zero;
  Offset _dragStart = Offset.zero;
  double _startQ = kDefaultQ;

  Offset? _doubleTapAt;
  Size _size = Size.zero;

  /// Hover / drag emphasis per band (0 idle, 1 hover, 2 dragging), eased so
  /// points grow and glow smoothly.
  final List<double> _emphasis = List.filled(kBandCount, 0.0);
  final _EmphasisNotifier _emphasisChanged = _EmphasisNotifier();
  late final Ticker _ticker;
  Duration _lastTick = Duration.zero;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_tick);
  }

  @override
  void dispose() {
    _ticker.dispose();
    _emphasisChanged.dispose();
    super.dispose();
  }

  double _targetEmphasis(int i) => i == _drag
      ? 2
      : i == _hover
          ? 1
          : i == _selected
              ? 0.4
              : 0;

  void _animateEmphasis() {
    if (!_ticker.isActive) {
      _lastTick = Duration.zero;
      _ticker.start();
    }
  }

  void _tick(Duration elapsed) {
    final dt = _lastTick == Duration.zero
        ? 1 / 60
        : (elapsed - _lastTick).inMicroseconds / 1e6;
    _lastTick = elapsed;
    final ease = 1 - math.exp(-dt * 18); // ≈ 150 ms
    var moving = false;
    for (var i = 0; i < kBandCount; i++) {
      final target = _targetEmphasis(i);
      var v = _emphasis[i] + (target - _emphasis[i]) * ease;
      if ((v - target).abs() < 0.01) v = target;
      if (v != target) moving = true;
      _emphasis[i] = v;
    }
    _emphasisChanged.ping();
    if (!moving) _ticker.stop();
  }

  // --- Hit testing -----------------------------------------------------------

  static bool get _altPressed => HardwareKeyboard.instance.isAltPressed;

  /// How close a pointer must be to grab a point / handle: a fingertip
  /// needs more room than a mouse.
  static final bool _touch = Platform.isAndroid || Platform.isIOS;
  static final double _pointReach = _touch ? 26 : 16;
  static final double _handleReach = _touch ? 20 : 10;

  /// Edge handles of a bell: the band's bandwidth on either side of it.
  static (double, double) _edges(EqBand b) {
    final half = qToOctaves(b.q) / 2;
    return (
      b.frequency / math.pow(2, half),
      b.frequency * math.pow(2, half),
    );
  }

  static bool _hasEdges(EqBand b) => b.type == BandType.peaking;

  _Hit? _hitTest(Offset p) {
    if (_size.isEmpty) return null;
    final geo = CurveGeometry(_size);
    final bands = widget.sim.curveBands;

    // The selected bell's side handles come first: they sit away from
    // the point, so they never steal a grab from it.
    final sel = _selected;
    if (sel != null && _hasEdges(bands[sel])) {
      final b = bands[sel];
      final y = geo.yForDb(b.gain);
      final (lo, hi) = _edges(b);
      for (final (f, part) in [(lo, _Part.leftEdge), (hi, _Part.rightEdge)]) {
        final c = Offset(geo.xForFrequency(f), y);
        if ((p - c).distance <= _handleReach) return (band: sel, part: part);
      }
    }

    // Nearest point within reach.
    int? best;
    var bestDist = _pointReach;
    for (var i = 0; i < kBandCount; i++) {
      final d = (p - geo.pointFor(bands[i])).distance;
      // Prefer the selected band when points overlap.
      if (d < bestDist || (d == bestDist && i == _selected)) {
        best = i;
        bestDist = d;
      }
    }
    return best == null ? null : (band: best, part: _Part.point);
  }

  void _setHover(_Hit? hit) {
    if (hit?.band == _hover && hit?.part == _hoverPart) return;
    setState(() {
      _hover = hit?.band;
      _hoverPart = hit?.part;
    });
    _animateEmphasis();
  }

  // --- Dragging --------------------------------------------------------------

  EqNotifier get _eq => ref.read(eqProvider.notifier);

  void _startDrag(Offset p) {
    final hit = _hitTest(p);
    if (hit == null) {
      if (_selected != null) setState(() => _selected = null);
      _animateEmphasis();
      return;
    }
    final band = ref.read(eqProvider).bands[hit.band];
    final geo = CurveGeometry(_size);
    widget.sim.dragging = true;
    setState(() {
      _drag = hit.band;
      _hover = hit.band;
      _selected = hit.band;
      _cursor = p;
      _dragStart = p;
      _startQ = band.q;
      _grabOffset = geo.pointFor(band) - p;
      if (hit.part != _Part.point) {
        _mode = _DragMode.edge;
        _edge = hit.part;
      } else {
        _mode = _altPressed ? _DragMode.width : _DragMode.move;
      }
    });
    _animateEmphasis();
  }

  void _dragTo(Offset p) {
    final i = _drag;
    if (i == null) return;
    setState(() => _cursor = p);
    final geo = CurveGeometry(_size);
    switch (_mode) {
      case _DragMode.move:
        final target = p + _grabOffset;
        _eq.updateBand(
          i,
          frequency: geo
              .frequencyForX(target.dx)
              .clamp(math.max(kMinFrequency, kAxisMinFrequency), kMaxFrequency),
          gain: geo.dbForY(target.dy),
        );
      case _DragMode.width:
        // Up = narrower (higher Q): doubles every 60 px.
        final dy = _dragStart.dy - p.dy;
        _eq.updateBand(i, q: _startQ * math.pow(2, dy / 60));
      case _DragMode.edge:
        final band = ref.read(eqProvider).bands[i];
        final f = geo.frequencyForX(p.dx);
        final ratio =
            _edge == _Part.leftEdge ? band.frequency / f : f / band.frequency;
        // Edge on the wrong side of the point → narrowest.
        final octaves = ratio <= 1 ? 0.05 : 2 * math.log(ratio) / math.ln2;
        _eq.updateBand(i, q: octavesToQ(octaves.clamp(0.05, 6)));
    }
  }

  void _endDrag() {
    widget.sim.dragging = false;
    setState(() => _drag = null);
    _animateEmphasis();
  }

  void _onScroll(PointerSignalEvent event) {
    final i = _hover;
    if (event is! PointerScrollEvent || i == null) return;
    final band = ref.read(eqProvider).bands[i];
    final up = event.scrollDelta.dy < 0;
    if (_altPressed) {
      _eq.updateBand(i, q: band.q * (up ? 1.1 : 1 / 1.1));
    } else {
      _eq.updateBand(i, gain: band.gain + (up ? 0.5 : -0.5));
    }
  }

  // --- Context menu ----------------------------------------------------------

  Future<void> _showMenu(Offset local, Offset global) async {
    final hit = _hitTest(local);
    if (hit == null) return;
    final i = hit.band;
    setState(() => _selected = i);
    _animateEmphasis();
    final band = ref.read(eqProvider).bands[i];
    final style = TextStyle(color: AppColors.textPrimary, fontSize: 13);

    PopupMenuItem<VoidCallback> item(String text, VoidCallback action,
            {bool checked = false, IconData? icon}) =>
        PopupMenuItem(
          value: action,
          height: 34,
          child: Row(children: [
            SizedBox(
              width: 22,
              child: checked
                  ? Icon(Icons.check_rounded, size: 16, color: AppColors.accent)
                  : icon == null
                      ? null
                      : Icon(icon, size: 16, color: AppColors.textSecondary),
            ),
            Text(text, style: style),
          ]),
        );

    final action = await showMenu<VoidCallback>(
      context: context,
      position:
          RelativeRect.fromLTRB(global.dx, global.dy, global.dx, global.dy),
      items: [
        PopupMenuItem(
          enabled: false,
          height: 28,
          child: Text(
            'Band ${i + 1} · ${formatFrequencyLong(band.frequency)}',
            style: TextStyle(color: AppColors.textMuted, fontSize: 11),
          ),
        ),
        for (final t in BandType.values)
          item(t.label, () => _eq.updateBand(i, type: t),
              checked: band.type == t),
        const PopupMenuDivider(height: 8),
        item(band.enabled ? 'Turn band off' : 'Turn band on',
            () => _eq.updateBand(i, enabled: !band.enabled),
            icon: band.enabled
                ? Icons.visibility_off_outlined
                : Icons.visibility_outlined),
        item('Reset band', () => _eq.resetBand(i),
            icon: Icons.restart_alt_rounded),
      ],
    );
    action?.call();
  }

  // ---------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final MouseCursor cursor = switch ((_drag, _hoverPart, _mode)) {
      (null, null, _) => MouseCursor.defer,
      (null, _Part.point, _) => SystemMouseCursors.grab,
      (null, _, _) => SystemMouseCursors.resizeLeftRight,
      (_, _, _DragMode.move) => SystemMouseCursors.grabbing,
      (_, _, _DragMode.width) => SystemMouseCursors.resizeUpDown,
      (_, _, _DragMode.edge) => SystemMouseCursors.resizeLeftRight,
    };

    return LayoutBuilder(
      builder: (context, constraints) {
        _size = constraints.biggest;
        return MouseRegion(
          cursor: cursor,
          onHover: (e) {
            _cursor = e.localPosition;
            _setHover(_hitTest(e.localPosition));
          },
          onExit: (_) {
            if (_drag == null) _setHover(null);
          },
          child: Listener(
            onPointerSignal: _onScroll,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              // Use the pointer-down position so the grab is decided where
              // the user clicked, not after the drag slop.
              dragStartBehavior: DragStartBehavior.down,
              onPanStart: (d) => _startDrag(d.localPosition),
              onPanUpdate: (d) => _dragTo(d.localPosition),
              onPanEnd: (_) {
                if (_drag != null) _endDrag();
              },
              onPanCancel: () {
                if (_drag != null) _endDrag();
              },
              onTapUp: (d) {
                final hit = _hitTest(d.localPosition);
                setState(() => _selected = hit?.band);
                _animateEmphasis();
              },
              onDoubleTapDown: (d) => _doubleTapAt = d.localPosition,
              onDoubleTap: () {
                final at = _doubleTapAt;
                final hit = at == null ? null : _hitTest(at);
                if (hit != null) _eq.setBandGain(hit.band, 0);
              },
              // Touch: long-press a point opens the band details sheet.
              onLongPressStart: (d) {
                final hit = _hitTest(d.localPosition);
                if (hit == null) return;
                if (_drag != null) _endDrag();
                setState(() => _selected = hit.band);
                _animateEmphasis();
                showBandSheet(context, hit.band);
              },
              onSecondaryTapUp: (d) =>
                  _showMenu(d.localPosition, d.globalPosition),
              child: RepaintBoundary(
                child: CustomPaint(
                  size: Size.infinite,
                  painter: _CurvePainter(
                    widget.sim,
                    emphasis: _emphasis,
                    emphasisChanged: _emphasisChanged,
                    hover: _hover,
                    selected: _selected,
                    drag: _drag,
                    dragMode: _mode,
                    cursor: _drag != null ? _cursor : null,
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _EmphasisNotifier extends ChangeNotifier {
  void ping() => notifyListeners();
}

class _CurvePainter extends CustomPainter {
  // Repaints only on frames where the curve moved (see
  // SpectrumSimulation.curveChanged) or a point is animating, not on every
  // spectrum frame.
  _CurvePainter(
    this.sim, {
    required this.emphasis,
    required Listenable emphasisChanged,
    this.hover,
    this.selected,
    this.drag,
    required this.dragMode,
    this.cursor,
  }) : super(repaint: Listenable.merge([sim.curveChanged, emphasisChanged]));

  final SpectrumSimulation sim;
  final List<double> emphasis;
  final int? hover;
  final int? selected;
  final int? drag;
  final _DragMode dragMode;
  final Offset? cursor;

  /// Response samples across the width: plenty for a smooth line, cheap to
  /// compute (≈ 3,000 filter evaluations per frame while dragging).
  static final ResponseSampler _sampler = ResponseSampler.onAxis(241);
  static final List<double> _total = List.filled(241, 0.0);
  static final List<double> _single = List.filled(241, 0.0);

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final geo = CurveGeometry(size);
    final bands = sim.curveBands;

    // Grey when the EQ is off or bypassed (A/B "B").
    final mix = sim.activeMix;
    final accent = Color.lerp(AppColors.textMuted, AppColors.accent, mix)!;

    // --- The selected / active band on its own, as a soft shape. ---
    final focus = drag ?? hover ?? selected;
    if (focus != null && bands[focus].isActive) {
      _sampler.bandDb(bands[focus], _single);
      final own = _smoothPath(geo, size, _single);
      final area = Path.from(own)
        ..lineTo(size.width, geo.midY)
        ..lineTo(0, geo.midY)
        ..close();
      final strength = (emphasis[focus] / 2).clamp(0.2, 1.0);
      canvas
        ..drawPath(
            area, Paint()..color = accent.withValues(alpha: 0.10 * strength))
        ..drawPath(
          own,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1
            ..color = accent.withValues(alpha: 0.45 * strength),
        );
    }

    // --- The total response. ---
    _sampler.chainDb(
        activeFilters(bands, sim.curveBass, sim.curveTreble), _total);
    final curve = _smoothPath(geo, size, _total);

    final area = Path.from(curve)
      ..lineTo(size.width, geo.midY)
      ..lineTo(0, geo.midY)
      ..close();
    canvas
      ..save()
      ..clipRect(Rect.fromLTRB(0, 0, size.width, geo.midY))
      ..drawPath(
        area,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              accent.withValues(alpha: 0.20 * mix),
              accent.withValues(alpha: 0.02),
            ],
          ).createShader(Rect.fromLTRB(0, geo.top, size.width, geo.midY)),
      )
      ..restore()
      ..save()
      ..clipRect(Rect.fromLTRB(0, geo.midY, size.width, size.height))
      ..drawPath(
        area,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              accent.withValues(alpha: 0.02),
              accent.withValues(alpha: 0.14 * mix),
            ],
          ).createShader(Rect.fromLTRB(0, geo.midY, size.width, geo.bottom)),
      )
      ..restore();

    // Soft glow as wide translucent strokes (no blur filter: the scene is
    // recomposited every spectrum frame, so blurs here would cost GPU time
    // even while the curve is still), then the thin line on top.
    // Static and subtle: it never changes while dragging.
    for (final (width, alpha) in [(8.0, 0.05), (4.0, 0.12)]) {
      canvas.drawPath(
        curve,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = width
          ..strokeJoin = StrokeJoin.round
          ..strokeCap = StrokeCap.round
          ..color = accent.withValues(alpha: alpha * mix),
      );
    }
    canvas.drawPath(
      curve,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.8
        ..strokeJoin = StrokeJoin.round
        ..strokeCap = StrokeCap.round
        ..color = accent,
    );

    // --- Width handles of the selected bell. ---
    final sel = selected;
    if (sel != null && bands[sel].type == BandType.peaking) {
      _paintEdges(canvas, geo, bands[sel], accent);
    }

    // --- Control points (the focused one last, so it's on top). ---
    final order = [
      for (var i = 0; i < kBandCount; i++)
        if (i != focus) i,
      if (focus != null) focus,
    ];
    for (final i in order) {
      _paintPoint(
          canvas, geo.pointFor(bands[i]), bands[i], emphasis[i], accent, mix);
    }

    // --- Value bubble: follows the cursor while dragging, sits above the
    // point while hovering. ---
    final active = drag ?? hover;
    if (active != null) {
      _paintBubble(canvas, size, geo, active, bands[active], accent);
    }
  }

  /// A smooth path through the response samples (Catmull-Rom → cubic
  /// Bézier), clamped a little beyond the plot so extreme boosts can't
  /// produce huge coordinates.
  static Path _smoothPath(CurveGeometry geo, Size size, List<double> db) {
    final n = db.length;
    final lo = -size.height, hi = size.height * 2;
    Offset at(int k) => Offset(
          k / (n - 1) * size.width,
          geo.yForDb(db[k.clamp(0, n - 1)]).clamp(lo, hi),
        );
    final path = Path()..moveTo(0, at(0).dy);
    for (var k = 0; k < n - 1; k++) {
      final p0 = at(k - 1), p1 = at(k), p2 = at(k + 1), p3 = at(k + 2);
      final c1 = p1 + (p2 - p0) / 6;
      final c2 = p2 - (p3 - p1) / 6;
      path.cubicTo(c1.dx, c1.dy, c2.dx, c2.dy, p2.dx, p2.dy);
    }
    return path;
  }

  void _paintEdges(Canvas canvas, CurveGeometry geo, EqBand b, Color accent) {
    final y = geo.yForDb(b.gain);
    final (lo, hi) = _EqCurveOverlayState._edges(b);
    final x1 = geo.xForFrequency(lo), x2 = geo.xForFrequency(hi);
    canvas.drawLine(
      Offset(x1, y),
      Offset(x2, y),
      Paint()
        ..strokeWidth = 1
        ..color = accent.withValues(alpha: 0.35),
    );
    for (final x in [x1, x2]) {
      final r = RRect.fromRectAndRadius(
        Rect.fromCenter(center: Offset(x, y), width: 5, height: 14),
        const Radius.circular(2.5),
      );
      canvas
        ..drawRRect(
            r.inflate(3), Paint()..color = accent.withValues(alpha: 0.18))
        ..drawRRect(r, Paint()..color = Colors.white)
        ..drawRRect(
          r,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.2
            ..color = accent,
        );
    }
  }

  /// Point radius at rest; hover scales it 1.12×, dragging 1.15×.
  static const double _pointRadius = 6.5;

  /// The glow layer has one fixed size (sized for the dragged point): only
  /// its opacity animates, never its size or softness.
  static const double _glowRadius = _pointRadius * 1.15 + 13;

  void _paintPoint(
      Canvas canvas, Offset c, EqBand b, double e, Color accent, double mix) {
    // e: 0 idle, 0.4 selected, 1 hover, 2 dragging (eased over ~150 ms).
    final hoverT = e.clamp(0.0, 1.0);
    final dragT = (e - 1).clamp(0.0, 1.0);
    final radius = _pointRadius * (1 + 0.12 * hoverT + 0.03 * dragT);

    if (!b.enabled) {
      // Switched off: a hollow grey ring, never a glow.
      canvas
        ..drawCircle(c, radius, Paint()..color = AppColors.inset)
        ..drawCircle(
          c,
          radius,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.5
            ..color = AppColors.textMuted.withValues(alpha: 0.8),
        );
      return;
    }

    // Glow layer, only for the selected / hovered / dragged point: idle
    // points draw nothing extra. A radial gradient instead of a blur filter
    // (no offscreen pass), faded in and out through the paint's alpha.
    final glow = (0.55 * hoverT + 0.45 * dragT) * mix;
    if (glow > 0.01) {
      canvas.drawCircle(
        c,
        _glowRadius,
        Paint()
          ..color = Color.fromRGBO(0, 0, 0, glow.clamp(0.0, 1.0))
          ..shader = RadialGradient(
            colors: [
              accent.withValues(alpha: 0.55),
              accent.withValues(alpha: 0.18),
              accent.withValues(alpha: 0),
            ],
            stops: const [0.3, 0.6, 1],
          ).createShader(Rect.fromCircle(center: c, radius: _glowRadius)),
      );
    }

    // The handle: pink fill, white ring (fixed width, so nothing shifts).
    canvas
      ..drawCircle(c, radius, Paint()..color = accent)
      ..drawCircle(
        c,
        radius,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.6
          ..color = Colors.white.withValues(alpha: 0.9),
      );
  }

  void _paintBubble(Canvas canvas, Size size, CurveGeometry geo, int index,
      EqBand band, Color accent) {
    final dragging = drag != null;
    final alt = Platform.isMacOS ? '⌥' : 'Alt';
    final detail = dragging
        ? (dragMode == _DragMode.move
            ? '${band.type.label} · Q ${formatQ(band.q)}'
            : 'Q ${formatQ(band.q)} · ${qToOctaves(band.q).toStringAsFixed(2)} oct')
        : _EqCurveOverlayState._touch
            ? 'side handles: width · long-press: details'
            : '$alt-drag: width · right-click: more';

    final tp = TextPainter(
      text: TextSpan(children: [
        TextSpan(
          text: '${formatFrequencyLong(band.frequency)}   ',
          style: TextStyle(color: AppColors.textSecondary, fontSize: 11),
        ),
        TextSpan(
          text: '${formatGain(band.gain)} dB',
          style: TextStyle(
            color: band.enabled ? accent : AppColors.textMuted,
            fontSize: 12,
            fontWeight: FontWeight.w700,
          ),
        ),
        TextSpan(
          text: '\n$detail',
          style:
              TextStyle(color: AppColors.textMuted, fontSize: 10, height: 1.5),
        ),
      ]),
      textDirection: TextDirection.ltr,
    )..layout();

    final w = tp.width + 18;
    final h = tp.height + 10;
    // Dragging: beside the cursor (up-right, flipped near the edges).
    // Hovering: centred above the point, or below it near the top.
    final anchor = dragging && cursor != null ? cursor! : geo.pointFor(band);
    double left, top;
    if (dragging) {
      left = anchor.dx + 16;
      if (left + w > size.width - 4) left = anchor.dx - 16 - w;
      top = anchor.dy - h - 12;
      if (top < 4) top = anchor.dy + 16;
    } else {
      // Away from the band's own shape: above a boost, below a cut.
      left = anchor.dx - w / 2;
      final above = anchor.dy - 18 - h, below = anchor.dy + 18;
      top = band.gain >= 0
          ? (above >= 4 ? above : below)
          : (below + h <= size.height - 4 ? below : above);
    }
    left = left.clamp(4.0, math.max(4.0, size.width - w - 4));
    top = top.clamp(4.0, math.max(4.0, size.height - h - 4));

    final rect = RRect.fromRectAndRadius(
      Rect.fromLTWH(left, top, w, h),
      const Radius.circular(8),
    );
    canvas
      ..drawRRect(rect.shift(const Offset(0, 3)),
          Paint()..color = Colors.black.withValues(alpha: 0.35))
      ..drawRRect(rect, Paint()..color = AppColors.surfaceHigh)
      ..drawRRect(
        rect,
        Paint()
          ..style = PaintingStyle.stroke
          ..color = accent.withValues(alpha: 0.35),
      );
    tp.paint(canvas, Offset(left + 9, top + 5));
  }

  @override
  bool shouldRepaint(_CurvePainter old) =>
      old.sim != sim ||
      old.hover != hover ||
      old.selected != selected ||
      old.drag != drag ||
      old.dragMode != dragMode ||
      old.cursor != cursor;
}
