import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../models/eq_band.dart';
import '../../theme/app_theme.dart';

/// Shared vertical layout of a band slider, so [BandScale] can line its
/// labels up with the slider tracks.
class BandSliderLayout {
  BandSliderLayout._();

  static const double headerHeight = 22;
  static const double footerHeight = 34;
  static const double thumbHalfHeight = 8;

  /// Y of [db] inside a track area of [height].
  static double yFor(double db, double height) {
    const top = thumbHalfHeight;
    final bottom = height - thumbHalfHeight;
    return top + (kMaxGain - db) / (kMaxGain - kMinGain) * (bottom - top);
  }
}

/// Vertical, bipolar (-12 … +12 dB) slider for one EQ band.
///
/// * Drag up/down to set the gain in 0.5 dB steps. With a mouse the thumb
///   jumps to the pointer; with a finger the drag is relative, so grabbing
///   never makes the value jump and the finger does not hide the target.
/// * The whole column (label, track and value) is the touch target: bands
///   sit edge to edge, so there are no dead gaps between them even when a
///   phone only has ~30 px per band.
/// * While touched or dragged it widens 1.14x (transform only), its glow
///   fades in (opacity only, fixed size) and a large dB bubble follows the
///   thumb above the finger.
/// * Mouse wheel nudges by ±0.5 dB; double-click / double-tap resets to
///   0 dB; long-press calls [onLongPress] (band details sheet).
/// * When [value] changes from outside (preset load, curve drag elsewhere,
///   reset) the thumb glides to the new position instead of jumping.
class BandSlider extends StatefulWidget {
  const BandSlider({
    super.key,
    required this.label,
    required this.value,
    required this.onChanged,
    this.enabled = true,
    this.dimmed = false,
    this.onActiveChanged,
    this.onLongPress,
  });

  final String label;
  final double value;
  final ValueChanged<double> onChanged;

  /// Visual only: the slider stays editable while the EQ is off.
  final bool enabled;

  /// Another band is being dragged: fade this one back a little.
  final bool dimmed;

  /// True while a finger / button is down on this band.
  final ValueChanged<bool>? onActiveChanged;
  final VoidCallback? onLongPress;

  @override
  State<BandSlider> createState() => _BandSliderState();
}

class _BandSliderState extends State<BandSlider>
    with SingleTickerProviderStateMixin {
  bool _dragging = false;
  bool _pressed = false; // pointer down (before the drag slop is passed)
  bool _hovering = false;

  // Relative (touch) drag: where it started.
  bool _relative = false;
  double _startValue = 0;
  double _startDy = 0;

  /// 0 = rest, ~0.35 = mouse hover, 1 = touched / dragging. Drives scale,
  /// glow and bubble so they all ease together (150 ms).
  late final AnimationController _emphasis = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 150),
  )..addStatusListener((s) {
      if (s == AnimationStatus.dismissed && _bubble.isShowing) _bubble.hide();
    });

  final OverlayPortalController _bubble = OverlayPortalController();
  final LayerLink _thumbLink = LayerLink();

  bool get _engaged => _dragging || _pressed;

  void _updateEmphasis() {
    final target = _engaged ? 1.0 : (_hovering ? 0.35 : 0.0);
    if (_engaged && !_bubble.isShowing) _bubble.show();
    _emphasis.animateTo(target, curve: Curves.easeOut);
  }

  void _setPressed(bool v) {
    if (_pressed == v) return;
    final was = _engaged;
    setState(() => _pressed = v);
    if (was != _engaged) widget.onActiveChanged?.call(_engaged);
    _updateEmphasis();
  }

  void _setDragging(bool v) {
    if (_dragging == v) return;
    final was = _engaged;
    setState(() => _dragging = v);
    if (was != _engaged) widget.onActiveChanged?.call(_engaged);
    _updateEmphasis();
  }

  double _snap(double v) => (v * 2).roundToDouble() / 2; // 0.5 dB steps

  double _trackHeight(double total) => (total -
          BandSliderLayout.headerHeight -
          BandSliderLayout.footerHeight -
          BandSliderLayout.thumbHalfHeight * 2)
      .clamp(1.0, double.infinity);

  double _valueFromDy(double dy, double total) {
    final y = dy -
        BandSliderLayout.headerHeight -
        BandSliderLayout.thumbHalfHeight;
    final t = (y / _trackHeight(total)).clamp(0.0, 1.0);
    return _snap(kMaxGain - t * (kMaxGain - kMinGain));
  }

  void _set(double v) {
    final clamped = v.clamp(kMinGain, kMaxGain);
    if (clamped == widget.value) return;
    // Haptics: a tick per whole dB, a firmer one on 0 dB.
    final before = widget.value;
    if (clamped == 0 && before != 0) {
      HapticFeedback.lightImpact();
    } else if (clamped.floor() != before.floor()) {
      HapticFeedback.selectionClick();
    }
    widget.onChanged(clamped);
  }

  void _startDrag(DragStartDetails d, double total) {
    _relative = d.kind == PointerDeviceKind.touch ||
        d.kind == PointerDeviceKind.stylus;
    _startValue = widget.value;
    _startDy = d.localPosition.dy;
    _setDragging(true);
    if (!_relative) _set(_valueFromDy(d.localPosition.dy, total));
  }

  void _updateDrag(DragUpdateDetails d, double total) {
    if (_relative) {
      final perDb = _trackHeight(total) / (kMaxGain - kMinGain);
      _set(_snap(_startValue - (d.localPosition.dy - _startDy) / perDb));
    } else {
      _set(_valueFromDy(d.localPosition.dy, total));
    }
  }

  void _endDrag() => _setDragging(false);

  @override
  void dispose() {
    _emphasis.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Phones: ~30 px per band, so no units and slightly smaller text.
    final compact = MediaQuery.sizeOf(context).width < 640;

    return AnimatedOpacity(
      opacity: widget.dimmed ? 0.45 : 1,
      duration: const Duration(milliseconds: 160),
      child: MouseRegion(
        cursor: SystemMouseCursors.resizeUpDown,
        onEnter: (_) {
          _hovering = true;
          _updateEmphasis();
        },
        onExit: (_) {
          _hovering = false;
          _updateEmphasis();
        },
        child: LayoutBuilder(
          builder: (context, c) => Listener(
            onPointerDown: (_) => _setPressed(true),
            onPointerUp: (_) => _setPressed(false),
            onPointerCancel: (_) => _setPressed(false),
            onPointerSignal: (event) {
              if (event is PointerScrollEvent) {
                _set(widget.value + (event.scrollDelta.dy > 0 ? -0.5 : 0.5));
              }
            },
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onVerticalDragStart: (d) => _startDrag(d, c.maxHeight),
              onVerticalDragUpdate: (d) => _updateDrag(d, c.maxHeight),
              onVerticalDragEnd: (_) => _endDrag(),
              onVerticalDragCancel: _endDrag,
              onDoubleTap: () {
                if (widget.value != 0) HapticFeedback.lightImpact();
                _set(0);
              },
              onLongPress: widget.onLongPress == null
                  ? null
                  : () {
                      _setPressed(false);
                      widget.onLongPress!();
                    },
              // No animation while dragging (the thumb must track the finger).
              child: TweenAnimationBuilder<double>(
                tween: Tween(end: widget.value),
                duration: _dragging
                    ? Duration.zero
                    : const Duration(milliseconds: 420),
                curve: Curves.easeOutCubic,
                builder: (context, v, _) =>
                    _buildColumn(context, v, compact, c.maxHeight),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildColumn(
      BuildContext context, double v, bool compact, double total) {
    final color = AppColors.forGain(v, enabled: widget.enabled);
    final active = _hovering || _engaged;
    final trackH = total -
        BandSliderLayout.headerHeight -
        BandSliderLayout.footerHeight;
    final thumbY = BandSliderLayout.yFor(v, trackH);

    return Column(
      children: [
        SizedBox(
          height: BandSliderLayout.headerHeight,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text.rich(
              TextSpan(children: [
                TextSpan(
                  text: widget.label,
                  style: TextStyle(
                    color:
                        active ? AppColors.textPrimary : AppColors.textSecondary,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (!compact)
                  TextSpan(
                    text: ' Hz',
                    style: TextStyle(color: AppColors.textMuted, fontSize: 10),
                  ),
              ]),
            ),
          ),
        ),
        Expanded(
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              Positioned.fill(
                child: AnimatedBuilder(
                  animation: _emphasis,
                  builder: (context, _) {
                    final e = _emphasis.value;
                    // Widen only: scaling height would move the thumb away
                    // from the finger near the ends of the track.
                    return Transform(
                      alignment: Alignment.center,
                      transform:
                          Matrix4.diagonal3Values(1 + 0.14 * e, 1, 1),
                      child: CustomPaint(
                        painter: _BandSliderPainter(
                          value: v,
                          enabled: widget.enabled,
                          emphasis: e,
                        ),
                      ),
                    );
                  },
                ),
              ),
              // Anchor for the dB bubble, moving with the thumb.
              Positioned(
                left: 0,
                right: 0,
                top: thumbY - BandSliderLayout.thumbHalfHeight,
                height: BandSliderLayout.thumbHalfHeight * 2,
                child: CompositedTransformTarget(
                  link: _thumbLink,
                  child: OverlayPortal(
                    controller: _bubble,
                    overlayChildBuilder: (_) => _bubbleOverlay(),
                    child: const SizedBox.expand(),
                  ),
                ),
              ),
            ],
          ),
        ),
        SizedBox(
          height: BandSliderLayout.footerHeight,
          child: Center(
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              padding:
                  EdgeInsets.symmetric(horizontal: compact ? 2 : 6, vertical: 3),
              decoration: BoxDecoration(
                color: active ? color.withValues(alpha: 0.12) : Colors.transparent,
                borderRadius: BorderRadius.circular(6),
              ),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  compact ? formatGain(v) : '${formatGain(v)} dB',
                  maxLines: 1,
                  style: TextStyle(
                    color: color,
                    fontSize: compact ? 10 : 11,
                    fontWeight: FontWeight.w600,
                    fontFeatures: [const FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  /// Big "+3.5 dB" label above the thumb. Drawn in the overlay so it can be
  /// wider than the band and is never covered by the neighbouring bands or
  /// by the finger.
  Widget _bubbleOverlay() {
    return Align(
      alignment: Alignment.topLeft,
      child: CompositedTransformFollower(
        link: _thumbLink,
        showWhenUnlinked: false,
        targetAnchor: Alignment.topCenter,
        followerAnchor: Alignment.bottomCenter,
        offset: const Offset(0, -14),
        child: IgnorePointer(
          child: FadeTransition(
            opacity: _emphasis,
            child: ScaleTransition(
              scale: Tween(begin: 0.85, end: 1.0).animate(_emphasis),
              alignment: Alignment.bottomCenter,
              child: TweenAnimationBuilder<double>(
                tween: Tween(end: widget.value),
                duration: _dragging
                    ? Duration.zero
                    : const Duration(milliseconds: 420),
                builder: (context, v, _) {
                  final color = AppColors.forGain(v, enabled: widget.enabled);
                  return Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    decoration: BoxDecoration(
                      color: AppColors.surfaceHigh,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: color.withValues(alpha: 0.6)),
                      boxShadow: [
                        BoxShadow(
                          color: color.withValues(alpha: 0.35),
                          blurRadius: 16,
                        ),
                        const BoxShadow(
                          color: Color(0x66000000),
                          blurRadius: 10,
                          offset: Offset(0, 4),
                        ),
                      ],
                    ),
                    child: Text(
                      '${formatGain(v)} dB',
                      style: TextStyle(
                        color: color,
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                        decoration: TextDecoration.none,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _BandSliderPainter extends CustomPainter {
  _BandSliderPainter({
    required this.value,
    required this.enabled,
    required this.emphasis,
  });

  static const double _trackWidth = 6;

  final double value;
  final bool enabled;
  /// 0 = rest … 1 = touched / dragging.
  final double emphasis;

  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width / 2;
    const half = BandSliderLayout.thumbHalfHeight;
    double yFor(double db) => BandSliderLayout.yFor(db, size.height);

    final color = AppColors.forGain(value, enabled: enabled);

    // Tick marks at ±12, ±6 and 0 dB.
    final tick = Paint()..strokeWidth = 1;
    for (final db in [12.0, 6.0, 0.0, -6.0, -12.0]) {
      final y = yFor(db).roundToDouble() + 0.5;
      final isZero = db == 0;
      tick.color = AppColors.overlay.withValues(alpha: isZero ? 0.22 : 0.09);
      final len = isZero ? 7.0 : 4.0;
      canvas.drawLine(Offset(cx - 9 - len, y), Offset(cx - 9, y), tick);
      canvas.drawLine(Offset(cx + 9, y), Offset(cx + 9 + len, y), tick);
    }

    // Track.
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTRB(cx - _trackWidth / 2, half, cx + _trackWidth / 2,
            size.height - half),
        const Radius.circular(_trackWidth / 2),
      ),
      Paint()..color = AppColors.track,
    );

    // Fill from 0 dB to the value, with a glow in the gain color.
    final y0 = yFor(0);
    final yv = yFor(value);
    if ((yv - y0).abs() > 0.5) {
      final fill = RRect.fromRectAndRadius(
        Rect.fromLTRB(
          cx - _trackWidth / 2,
          yv < y0 ? yv : y0,
          cx + _trackWidth / 2,
          yv < y0 ? y0 : yv,
        ),
        const Radius.circular(_trackWidth / 2),
      );
      if (enabled) {
        // Blur-free glow: translucent, slightly wider copies. Their size is
        // fixed; only the opacity follows the emphasis.
        final a = 0.6 + 0.4 * emphasis;
        if (emphasis > 0.01) {
          canvas.drawRRect(fill.inflate(7),
              Paint()..color = color.withValues(alpha: 0.08 * emphasis));
        }
        canvas
          ..drawRRect(fill.inflate(4),
              Paint()..color = color.withValues(alpha: 0.10 * a))
          ..drawRRect(fill.inflate(2),
              Paint()..color = color.withValues(alpha: 0.22 * a));
      }
      canvas.drawRRect(fill, Paint()..color = color);
    }

    // Thumb: a light pill with a colored centre line.
    final thumbW = (size.width * 0.6).clamp(22.0, 34.0);
    final thumb = RRect.fromRectAndRadius(
      Rect.fromCenter(center: Offset(cx, yv), width: thumbW, height: half * 2),
      const Radius.circular(half),
    );
    if (enabled) {
      final glow = value.abs() < 0.05 ? AppColors.accent : color;
      final a = 0.5 + 0.5 * emphasis;
      if (emphasis > 0.01) {
        canvas.drawRRect(thumb.inflate(9),
            Paint()..color = glow.withValues(alpha: 0.10 * emphasis));
      }
      canvas
        ..drawRRect(
            thumb.inflate(5), Paint()..color = glow.withValues(alpha: 0.08 * a))
        ..drawRRect(thumb.inflate(2.5),
            Paint()..color = glow.withValues(alpha: 0.2 * a));
    }
    canvas.drawRRect(
      thumb,
      Paint()
        ..color = enabled ? const Color(0xFFEFFBFF) : const Color(0xFF8A8A90),
    );
    if (!AppColors.isDark) {
      // Light theme: outline so the white knob stands out on white cards.
      canvas.drawRRect(
        thumb,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2
          ..color = AppColors.textMuted,
      );
    }
    canvas.drawLine(
      Offset(cx - thumbW / 2 + 7, yv),
      Offset(cx + thumbW / 2 - 7, yv),
      Paint()
        ..color = enabled
            ? (value < -0.05 ? AppColors.negative : AppColors.accentDeep)
            : AppColors.textMuted
        ..strokeWidth = 2
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(_BandSliderPainter old) =>
      old.value != value ||
      old.enabled != enabled ||
      old.emphasis != emphasis;
}

/// dB labels (+12 … -12) aligned with the band slider tracks. Sits in the
/// left gutter under the spectrum's dB scale.
class BandScale extends StatelessWidget {
  const BandScale({super.key});

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        const SizedBox(height: BandSliderLayout.headerHeight),
        Expanded(
          child: CustomPaint(
            size: Size.infinite,
            painter: DbScalePainter(
                (db, size) => BandSliderLayout.yFor(db, size.height)),
          ),
        ),
        const SizedBox(height: BandSliderLayout.footerHeight),
      ],
    );
  }
}

/// Right-aligned "+12 / +6 / 0 / -6 / -12" labels at positions given by [yFor].
/// Also used for the spectrum's dB scale.
class DbScalePainter extends CustomPainter {
  DbScalePainter(this.yFor);

  final double Function(double db, Size size) yFor;

  static const List<double> marks = [12, 6, 0, -6, -12];

  @override
  void paint(Canvas canvas, Size size) {
    for (final db in marks) {
      final tp = TextPainter(
        text: TextSpan(
          text: db == 0 ? '0' : (db > 0 ? '+${db.toInt()}' : '${db.toInt()}'),
          style: TextStyle(
            color: db == 0 ? AppColors.textSecondary : AppColors.textMuted,
            fontSize: 10,
            fontWeight: db == 0 ? FontWeight.w600 : FontWeight.w400,
            fontFeatures: [const FontFeature.tabularFigures()],
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      final y = yFor(db, size);
      tp.paint(canvas, Offset(size.width - tp.width - 6, y - tp.height / 2));
    }
  }

  @override
  bool shouldRepaint(DbScalePainter old) => false;
}
