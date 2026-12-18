import 'dart:math' as math;

const int kBandCount = 10;
const double kMinGain = -12;
const double kMaxGain = 12;

/// Frequency range a band can be moved in.
const double kMinFrequency = 20;
const double kMaxFrequency = 20000;

/// Q range. The default (≈1.41) is one octave wide, like a graphic EQ.
const double kMinQ = 0.3;
const double kMaxQ = 12;
const double kDefaultQ = 1.41;

/// Exact octave base used for math (the "31 Hz" label is rounded 31.25 Hz).
const double _kBaseBandFrequency = 31.25;

/// Left edge of the shared log-frequency axis used by both the visualizer and
/// the slider row. Because the default bands are exactly one octave apart,
/// starting half an octave below the first band puts every default band in
/// the centre of one of [kAxisOctaves] equal-width columns — so the sliders
/// line up under the spectrum. The axis runs ≈ 22 Hz – 22.6 kHz.
const double kAxisMinFrequency = _kBaseBandFrequency / math.sqrt2;
const int kAxisOctaves = kBandCount;

/// Default center frequency of band [i] (exact octaves: 31.25, 62.5 … Hz).
double defaultBandFrequency(int i) => _kBaseBandFrequency * (1 << i);

/// The filter shape of a band.
enum BandType {
  peaking('peaking', 'Bell'),
  lowShelf('lowshelf', 'Low shelf'),
  highShelf('highshelf', 'High shelf');

  const BandType(this.id, this.label);

  /// Stored in settings and presets.
  final String id;

  /// Shown in menus.
  final String label;

  static BandType fromId(Object? id) =>
      values.firstWhere((t) => t.id == id, orElse: () => BandType.peaking);
}

/// One parametric EQ band: a filter at [frequency] with [gain] and width [q].
/// For shelves, [frequency] is the midpoint of the slope (half the gain).
class EqBand {
  const EqBand({
    required this.frequency,
    required this.gain,
    this.q = kDefaultQ,
    this.type = BandType.peaking,
    this.enabled = true,
  });

  /// Band [i] at its default frequency, width and shape.
  factory EqBand.initial(int i, [double gain = 0]) =>
      EqBand(frequency: defaultBandFrequency(i), gain: gain);

  final double frequency;
  final double gain;
  final double q;
  final BandType type;
  final bool enabled;

  /// Compact label such as "63" or "4k".
  String get label => formatFrequency(frequency);

  /// Whether this band changes the sound at all.
  bool get isActive => enabled && gain.abs() >= 0.05;

  EqBand copyWith({
    double? frequency,
    double? gain,
    double? q,
    BandType? type,
    bool? enabled,
  }) =>
      EqBand(
        frequency: frequency ?? this.frequency,
        gain: gain ?? this.gain,
        q: q ?? this.q,
        type: type ?? this.type,
        enabled: enabled ?? this.enabled,
      );

  /// Within rounding of [other] (0.05 dB, 0.5 %, 0.01 Q).
  bool sameAs(EqBand other) =>
      (gain - other.gain).abs() < 0.05 &&
      (frequency / other.frequency - 1).abs() < 0.005 &&
      (q - other.q).abs() < 0.01 &&
      type == other.type &&
      enabled == other.enabled;

  @override
  bool operator ==(Object other) =>
      other is EqBand &&
      other.frequency == frequency &&
      other.gain == gain &&
      other.q == q &&
      other.type == type &&
      other.enabled == enabled;

  @override
  int get hashCode => Object.hash(frequency, gain, q, type, enabled);

  Map<String, dynamic> toJson() => {
        'f': frequency,
        'g': gain,
        'q': q,
        't': type.id,
        if (!enabled) 'on': false,
      };

  /// Parses [toJson] output, falling back to band [index]'s defaults for
  /// anything missing or invalid.
  static EqBand fromJson(Object? raw, int index) {
    final json = raw is Map ? raw : const {};
    double read(Object? v, double fallback, double lo, double hi) =>
        v is num && v.isFinite ? v.toDouble().clamp(lo, hi) : fallback;
    return EqBand(
      frequency: read(
          json['f'], defaultBandFrequency(index), kMinFrequency, kMaxFrequency),
      gain: read(json['g'], 0, kMinGain, kMaxGain),
      q: read(json['q'], kDefaultQ, kMinQ, kMaxQ),
      type: BandType.fromId(json['t']),
      enabled: json['on'] as bool? ?? true,
    );
  }
}

/// The 10 bands at their defaults, with optional gains.
List<EqBand> defaultBands([List<double>? gains]) => [
      for (var i = 0; i < kBandCount; i++)
        EqBand.initial(i, gains == null ? 0 : gains[i]),
    ];

/// 63 -> "63", 1000 -> "1k", 1250 -> "1.3k", 16000 -> "16k".
String formatFrequency(double hz) {
  if (hz >= 1000) {
    final k = hz / 1000;
    final r = (k * 10).roundToDouble() / 10;
    return r == r.roundToDouble()
        ? '${r.toInt()}k'
        : '${r.toStringAsFixed(1)}k';
  }
  return hz.round().toString();
}

/// Tooltip form: "63 Hz", "1.25 kHz", "16.0 kHz".
String formatFrequencyLong(double hz) {
  if (hz >= 10000) return '${(hz / 1000).toStringAsFixed(1)} kHz';
  if (hz >= 1000) return '${(hz / 1000).toStringAsFixed(2)} kHz';
  if (hz >= 100) return '${hz.round()} Hz';
  return '${hz.toStringAsFixed(1)} Hz';
}

/// 3 -> "+3.0", -1.5 -> "-1.5", 0 -> "0.0".
String formatGain(double db) {
  if (db.abs() < 0.05) return '0.0';
  final s = db.toStringAsFixed(1);
  return db > 0 ? '+$s' : s;
}

/// 1.414 -> "1.41", 10 -> "10.0".
String formatQ(double q) =>
    q >= 10 ? q.toStringAsFixed(1) : q.toStringAsFixed(2);

/// Maps a frequency to 0..1 on the shared log axis.
double frequencyToAxis(double hz) =>
    (math.log(hz / kAxisMinFrequency) / math.ln2) / kAxisOctaves;

/// Inverse of [frequencyToAxis].
double axisToFrequency(double t) =>
    kAxisMinFrequency * math.pow(2, t * kAxisOctaves).toDouble();

/// Bandwidth in octaves of a bell filter with [q] (RBJ definition).
double qToOctaves(double q) {
  final x = 1 / (2 * q);
  return 2 * math.log(x + math.sqrt(x * x + 1)) / math.ln2;
}

/// Inverse of [qToOctaves].
double octavesToQ(double octaves) {
  final p = math.pow(2, octaves).toDouble();
  return math.sqrt(p) / (p - 1);
}
