import 'eq_band.dart';
import 'eq_filter.dart';

/// A named EQ setting: the 10 bands (frequency, gain, Q, shape) plus the
/// bass / treble shelves.
class Preset {
  Preset({
    required this.name,
    required this.bands,
    this.bass = 0,
    this.treble = 0,
    this.isBuiltIn = false,
  });

  /// A built-in preset described as the curve's level at the 10 default
  /// band frequencies (31 Hz → 16 kHz), as in SK EQ before 1.10.
  factory Preset.graphic(String name, List<double> curve) => Preset(
        name: name,
        bands: defaultBands(fitBandGains(curve)),
        isBuiltIn: true,
      );

  /// Name shown when the bands were edited by hand.
  static const String customName = 'Custom';

  final String name;
  final List<EqBand> bands;
  final double bass;
  final double treble;
  final bool isBuiltIn;

  List<double> get gains => [for (final b in bands) b.gain];

  /// Parses a user preset. Presets saved before 1.10 only have 10 slider
  /// values ("gains"); they are converted so they sound the same.
  factory Preset.fromJson(Map<String, dynamic> json) {
    double db(Object? v) =>
        v is num ? v.toDouble().clamp(kMinGain, kMaxGain) : 0.0;
    return Preset(
      name: json['name'] as String,
      bands: readBands(json['bands'], json['gains']),
      bass: db(json['bass']),
      treble: db(json['treble']),
    );
  }

  Map<String, dynamic> toJson() => {
        'name': name,
        'bands': [for (final b in bands) b.toJson()],
        // Read by SK EQ before 1.10.
        'gains': gains,
        'bass': bass,
        'treble': treble,
      };

  /// True if the given values equal this preset (within rounding).
  bool matches(List<EqBand> otherBands, double otherBass, double otherTreble) {
    bool same(double a, double b) => (a - b).abs() < 0.05;
    if (!same(bass, otherBass) || !same(treble, otherTreble)) return false;
    for (var i = 0; i < kBandCount; i++) {
      if (!bands[i].sameAs(otherBands[i])) return false;
    }
    return true;
  }

  /// True for names users may not take (built-ins and "Custom").
  static bool isReservedName(String name) {
    final n = name.trim().toLowerCase();
    return n == customName.toLowerCase() ||
        kBuiltInPresets.any((p) => p.name.toLowerCase() == n);
  }
}

/// Reads exactly 10 bands: from the 1.10+ [bands] list when present,
/// otherwise from the older 10 slider values in [legacyGains] (converted
/// with [fitBandGains]); missing values fall back to defaults.
List<EqBand> readBands(Object? bands, Object? legacyGains) {
  if (bands is List) {
    return [
      for (var i = 0; i < kBandCount; i++)
        EqBand.fromJson(i < bands.length ? bands[i] : null, i),
    ];
  }
  final raw = legacyGains is List ? legacyGains : const [];
  final curve = List<double>.generate(
    kBandCount,
    (i) => i < raw.length && raw[i] is num
        ? (raw[i] as num).toDouble().clamp(kMinGain, kMaxGain)
        : 0.0,
  );
  return defaultBands(
      curve.every((g) => g.abs() < 0.05) ? curve : fitBandGains(curve));
}

/// Factory presets, as the curve's level at 31 Hz → 16 kHz.
final List<Preset> kBuiltInPresets = [
  Preset.graphic('Flat', [0, 0, 0, 0, 0, 0, 0, 0, 0, 0]),
  Preset.graphic('Bass Boost', [7, 6, 5, 3, 1, 0, 0, 0, 0, 0]),
  Preset.graphic('Treble Boost', [0, 0, 0, 0, 0, 1, 3, 5, 6, 7]),
  Preset.graphic('Vocal', [-3, -2, -1, 1, 3, 4, 4, 3, 1, 0]),
  Preset.graphic('Rock', [5, 4, 3, 1, -1, -1, 1, 3, 4, 5]),
  Preset.graphic('Pop', [-1, 0, 2, 4, 5, 4, 2, 0, -1, -1]),
  Preset.graphic('Jazz', [3, 2, 1, 2, -1, -1, 0, 1, 2, 3]),
  Preset.graphic('Classical', [3, 2, 1, 0, 0, 0, -1, -1, 1, 2]),
  Preset.graphic('Electronic', [6, 5, 1, 0, -2, 2, 1, 2, 5, 6]),
];
