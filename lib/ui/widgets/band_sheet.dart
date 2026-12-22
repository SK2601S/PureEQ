import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/eq_band.dart';
import '../../providers/eq_provider.dart';
import '../../theme/app_theme.dart';
import 'bass_treble_controls.dart' show BipolarSlider;

/// Opens the detail sheet for band [index] (long-press on a fader or on a
/// curve point). Everything in it edits the band live, so the curve and the
/// sound follow while the sheet is open.
Future<void> showBandSheet(BuildContext context, int index) {
  HapticFeedback.mediumImpact();
  return showModalBottomSheet<void>(
    context: context,
    useSafeArea: true,
    isScrollControlled: true,
    backgroundColor: AppColors.surface,
    barrierColor: Colors.black.withValues(alpha: 0.45),
    // The default sheet animation only moves the sheet (a transform), which
    // stays smooth even while the spectrum keeps drawing behind it.
    sheetAnimationStyle: const AnimationStyle(
      duration: Duration(milliseconds: 280),
      reverseDuration: Duration(milliseconds: 200),
    ),
    shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
    builder: (_) => BandSheet(index: index),
  );
}

class BandSheet extends ConsumerWidget {
  const BandSheet({super.key, required this.index});

  final int index;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final band = ref.watch(eqProvider.select((s) => s.bands[index]));
    final eqOn = ref.watch(eqProvider.select((s) => s.enabled));
    final n = ref.read(eqProvider.notifier);
    final live = eqOn && band.enabled;
    final gainColor = AppColors.forGain(band.gain, enabled: live);

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 10, 20, 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: Container(
              width: 38,
              height: 4,
              decoration: BoxDecoration(
                color: AppColors.textMuted.withValues(alpha: 0.5),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          const SizedBox(height: 14),

          // --- Header: band, frequency, on/off ---------------------------
          Row(
            children: [
              Container(
                width: 40,
                height: 40,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: AppColors.accent.withValues(alpha: 0.14),
                  border: Border.all(
                      color: AppColors.accent.withValues(alpha: 0.5)),
                ),
                child: Text('${index + 1}',
                    style: TextStyle(
                        color: AppColors.accent,
                        fontWeight: FontWeight.w700,
                        fontSize: 15)),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(formatFrequencyLong(band.frequency),
                        style: TextStyle(
                            color: AppColors.textPrimary,
                            fontSize: 20,
                            fontWeight: FontWeight.w700)),
                    Text('Band ${index + 1} · ${band.type.label}',
                        style: TextStyle(
                            color: AppColors.textMuted, fontSize: 12)),
                  ],
                ),
              ),
              Switch(
                value: band.enabled,
                onChanged: (v) => n.updateBand(index, enabled: v),
              ),
            ],
          ),
          const SizedBox(height: 18),

          // --- Gain -------------------------------------------------------
          _Row(
            title: 'Gain',
            value: '${formatGain(band.gain)} dB',
            valueColor: gainColor,
            onMinus: () => n.setBandGain(index, band.gain - 0.5),
            onPlus: () => n.setBandGain(index, band.gain + 0.5),
            slider: BipolarSlider(
              value: band.gain,
              enabled: live,
              onChanged: (v) => n.setBandGain(index, v),
            ),
          ),

          // --- Frequency (log scale, 1/6-octave steps) --------------------
          _Row(
            title: 'Frequency',
            value: formatFrequencyLong(band.frequency),
            onMinus: () =>
                n.updateBand(index, frequency: band.frequency / _sixth),
            onPlus: () =>
                n.updateBand(index, frequency: band.frequency * _sixth),
            slider: _LogSlider(
              value: band.frequency,
              min: kMinFrequency,
              max: kMaxFrequency,
              enabled: live,
              onChanged: (f) => n.updateBand(index, frequency: f),
            ),
          ),

          // --- Q / bandwidth ----------------------------------------------
          _Row(
            title: band.type == BandType.peaking ? 'Width (Q)' : 'Slope (Q)',
            value: band.type == BandType.peaking
                ? 'Q ${formatQ(band.q)} · '
                    '${qToOctaves(band.q).toStringAsFixed(1)} oct'
                : 'Q ${formatQ(band.q)}',
            onMinus: () => n.updateBand(index, q: band.q / 1.1),
            onPlus: () => n.updateBand(index, q: band.q * 1.1),
            slider: _LogSlider(
              value: band.q,
              min: kMinQ,
              max: kMaxQ,
              enabled: live,
              onChanged: (q) => n.updateBand(index, q: q),
            ),
          ),
          const SizedBox(height: 4),

          // --- Filter type --------------------------------------------------
          Text('Shape',
              style: TextStyle(
                  color: AppColors.textSecondary,
                  fontSize: 13,
                  fontWeight: FontWeight.w600)),
          const SizedBox(height: 8),
          Row(
            children: [
              for (final t in BandType.values) ...[
                if (t != BandType.values.first) const SizedBox(width: 8),
                Expanded(
                  child: _TypeChip(
                    type: t,
                    selected: band.type == t,
                    onTap: () {
                      HapticFeedback.selectionClick();
                      n.updateBand(index, type: t);
                    },
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 18),

          Row(
            children: [
              TextButton.icon(
                onPressed: () {
                  HapticFeedback.lightImpact();
                  n.resetBand(index);
                },
                icon: const Icon(Icons.restart_alt_rounded, size: 18),
                label: const Text('Reset band'),
                style: TextButton.styleFrom(
                    foregroundColor: AppColors.textSecondary),
              ),
              const Spacer(),
              FilledButton(
                onPressed: () => Navigator.of(context).pop(),
                style: FilledButton.styleFrom(
                  backgroundColor: AppColors.accent,
                  foregroundColor: AppColors.onAccent,
                  minimumSize: const Size(96, 44),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14)),
                ),
                child: const Text('Done',
                    style: TextStyle(fontWeight: FontWeight.w600)),
              ),
            ],
          ),
        ],
      ),
    );
  }

  static final double _sixth = math.pow(2, 1 / 6).toDouble();
}

/// Title + value line, then a slider between "−" and "+" step buttons.
class _Row extends StatelessWidget {
  const _Row({
    required this.title,
    required this.value,
    required this.slider,
    required this.onMinus,
    required this.onPlus,
    this.valueColor,
  });

  final String title;
  final String value;
  final Color? valueColor;
  final Widget slider;
  final VoidCallback onMinus;
  final VoidCallback onPlus;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Text(title,
                  style: TextStyle(
                      color: AppColors.textSecondary,
                      fontSize: 13,
                      fontWeight: FontWeight.w600)),
              const Spacer(),
              Text(value,
                  style: TextStyle(
                    color: valueColor ?? AppColors.textPrimary,
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  )),
            ],
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              _StepButton(icon: Icons.remove_rounded, onStep: onMinus),
              const SizedBox(width: 6),
              Expanded(child: SizedBox(height: 44, child: slider)),
              const SizedBox(width: 6),
              _StepButton(icon: Icons.add_rounded, onStep: onPlus),
            ],
          ),
        ],
      ),
    );
  }
}

/// 44 px round step button. Holding it repeats, speeding up after a moment.
class _StepButton extends StatefulWidget {
  const _StepButton({required this.icon, required this.onStep});

  final IconData icon;
  final VoidCallback onStep;

  @override
  State<_StepButton> createState() => _StepButtonState();
}

class _StepButtonState extends State<_StepButton> {
  Timer? _timer;
  bool _down = false;

  void _start() {
    _step();
    var n = 0;
    _timer = Timer(const Duration(milliseconds: 380), () {
      _timer = Timer.periodic(const Duration(milliseconds: 70), (_) {
        // Every 2nd tick at first, then every tick.
        if (++n > 8 || n.isEven) _step();
      });
    });
    setState(() => _down = true);
  }

  void _step() {
    HapticFeedback.selectionClick();
    widget.onStep();
  }

  void _stop() {
    _timer?.cancel();
    _timer = null;
    if (_down) setState(() => _down = false);
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      onPointerDown: (_) => _start(),
      onPointerUp: (_) => _stop(),
      onPointerCancel: (_) => _stop(),
      child: AnimatedScale(
        scale: _down ? 0.9 : 1,
        duration: const Duration(milliseconds: 110),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 110),
          width: 44,
          height: 44,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: _down
                ? AppColors.accent.withValues(alpha: 0.22)
                : AppColors.surfaceHigh,
            border: Border.all(
                color: _down
                    ? AppColors.accent.withValues(alpha: 0.6)
                    : AppColors.border),
          ),
          child: Icon(widget.icon,
              size: 20,
              color: _down ? AppColors.accent : AppColors.textSecondary),
        ),
      ),
    );
  }
}

/// Material slider on a logarithmic scale (frequency, Q).
class _LogSlider extends StatelessWidget {
  const _LogSlider({
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
    this.enabled = true,
  });

  final double value;
  final double min;
  final double max;
  final bool enabled;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    final span = math.log(max / min);
    final t = (math.log(value.clamp(min, max) / min) / span).clamp(0.0, 1.0);
    final color = enabled ? AppColors.accent : AppColors.textMuted;
    return SliderTheme(
      data: SliderTheme.of(context).copyWith(
        trackHeight: 4,
        activeTrackColor: color,
        inactiveTrackColor: AppColors.track,
        thumbColor: Colors.white,
        overlayColor: AppColors.accent.withValues(alpha: 0.16),
        thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 9),
        overlayShape: const RoundSliderOverlayShape(overlayRadius: 22),
        trackShape: const RoundedRectSliderTrackShape(),
      ),
      child: Slider(
        value: t,
        onChanged: (t) => onChanged(min * math.exp(t * span)),
      ),
    );
  }
}

class _TypeChip extends StatelessWidget {
  const _TypeChip({
    required this.type,
    required this.selected,
    required this.onTap,
  });

  final BandType type;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final icon = switch (type) {
      BandType.peaking => Icons.change_history_rounded,
      BandType.lowShelf => Icons.south_west_rounded,
      BandType.highShelf => Icons.north_east_rounded,
    };
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        height: 48,
        decoration: BoxDecoration(
          color: selected
              ? AppColors.accent.withValues(alpha: 0.18)
              : AppColors.surfaceHigh,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: selected
                ? AppColors.accent.withValues(alpha: 0.7)
                : AppColors.border,
          ),
          boxShadow: selected
              ? [
                  BoxShadow(
                      color: AppColors.accent.withValues(alpha: 0.25),
                      blurRadius: 12)
                ]
              : null,
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon,
                size: 16,
                color: selected ? AppColors.accent : AppColors.textMuted),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                type.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color:
                      selected ? AppColors.textPrimary : AppColors.textSecondary,
                  fontSize: 13,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
