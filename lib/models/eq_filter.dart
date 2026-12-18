import 'dart:math' as math;

import 'eq_band.dart';

/// Sample rate the app *draws* the response at. Real sound uses the device
/// rate (macOS) or Equalizer APO's; at 44.1–96 kHz the curves differ only in
/// the top half-octave.
const double kDisplaySampleRate = 48000;

/// The Bass / Treble quick controls are gentle shelves layered on top of the
/// bands. Their midpoints and slopes match the old SK EQ weighting (full
/// effect below ~100 Hz / above ~10 kHz, half at ~300 Hz / ~3.3 kHz).
EqBand bassShelf(double db) =>
    EqBand(frequency: 300, gain: db, q: 0.5, type: BandType.lowShelf);
EqBand trebleShelf(double db) =>
    EqBand(frequency: 3300, gain: db, q: 0.5, type: BandType.highShelf);

/// Every filter that shapes the sound: the enabled bands plus the shelves.
List<EqBand> activeFilters(List<EqBand> bands, double bass, double treble) => [
      for (final b in bands)
        if (b.isActive) b,
      if (bass.abs() >= 0.05) bassShelf(bass),
      if (treble.abs() >= 0.05) trebleShelf(treble),
    ];

/// Normalized biquad `[b0, b1, b2, a1, a2]` (a0 = 1) for [band] at sample
/// rate [fs], from the RBJ Audio EQ Cookbook — the same formulas Equalizer
/// APO uses, so what SK EQ draws is what it plays.
List<double> biquadFor(EqBand band, double fs) {
  // Keep the center safely below Nyquist (e.g. 20 kHz at 32 kHz).
  final f0 = math.min(band.frequency, fs * 0.45);
  final a = math.pow(10, band.gain / 40).toDouble();
  final w0 = 2 * math.pi * f0 / fs;
  final cosW = math.cos(w0);
  final alpha = math.sin(w0) / (2 * band.q);
  double b0, b1, b2, a0, a1, a2;
  switch (band.type) {
    case BandType.peaking:
      b0 = 1 + alpha * a;
      b1 = -2 * cosW;
      b2 = 1 - alpha * a;
      a0 = 1 + alpha / a;
      a1 = -2 * cosW;
      a2 = 1 - alpha / a;
    case BandType.lowShelf:
      final s = 2 * math.sqrt(a) * alpha;
      b0 = a * ((a + 1) - (a - 1) * cosW + s);
      b1 = 2 * a * ((a - 1) - (a + 1) * cosW);
      b2 = a * ((a + 1) - (a - 1) * cosW - s);
      a0 = (a + 1) + (a - 1) * cosW + s;
      a1 = -2 * ((a - 1) + (a + 1) * cosW);
      a2 = (a + 1) + (a - 1) * cosW - s;
    case BandType.highShelf:
      final s = 2 * math.sqrt(a) * alpha;
      b0 = a * ((a + 1) + (a - 1) * cosW + s);
      b1 = -2 * a * ((a - 1) + (a + 1) * cosW);
      b2 = a * ((a + 1) + (a - 1) * cosW - s);
      a0 = (a + 1) - (a - 1) * cosW + s;
      a1 = 2 * ((a - 1) - (a + 1) * cosW);
      a2 = (a + 1) - (a - 1) * cosW - s;
  }
  return [b0 / a0, b1 / a0, b2 / a0, a1 / a0, a2 / a0];
}

/// Evaluates filter responses at a fixed set of frequencies quickly: the
/// trigonometry per frequency is computed once.
class ResponseSampler {
  ResponseSampler(this.frequencies, {this.sampleRate = kDisplaySampleRate}) {
    for (final f in frequencies) {
      final w = 2 * math.pi * f / sampleRate;
      _trig.add((math.cos(w), math.sin(w), math.cos(2 * w), math.sin(2 * w)));
    }
  }

  /// [count] points evenly spaced on the shared log axis (0..1 inclusive).
  factory ResponseSampler.onAxis(int count) => ResponseSampler(
      [for (var k = 0; k < count; k++) axisToFrequency(k / (count - 1))]);

  final List<double> frequencies;
  final double sampleRate;
  final List<(double, double, double, double)> _trig = [];

  int get length => frequencies.length;

  /// Response (dB) of the chain of [filters] at every frequency, written into
  /// [out] (allocated when null).
  List<double> chainDb(List<EqBand> filters, [List<double>? out]) {
    final result = out ?? List<double>.filled(length, 0);
    final coefs = [for (final f in filters) biquadFor(f, sampleRate)];
    for (var r = 0; r < length; r++) {
      result[r] = coefs.isEmpty ? 0 : _db(coefs, r);
    }
    return result;
  }

  /// Response (dB) of a single [filter] at every frequency.
  List<double> bandDb(EqBand filter, [List<double>? out]) =>
      chainDb([filter], out);

  double _db(List<List<double>> coefs, int r) {
    final (c1, s1, c2, s2) = _trig[r];
    var power = 1.0;
    for (final c in coefs) {
      final nr = c[0] + c[1] * c1 + c[2] * c2, ni = c[1] * s1 + c[2] * s2;
      final dr = 1 + c[3] * c1 + c[4] * c2, di = c[3] * s1 + c[4] * s2;
      power *= (nr * nr + ni * ni) / (dr * dr + di * di);
    }
    return 10 * math.log(power) / math.ln10;
  }
}

/// |H(e^jω)| in dB of one normalized biquad at [hz].
double biquadDb(List<double> c, double hz, double fs) {
  final w = 2 * math.pi * hz / fs;
  final c1 = math.cos(w), s1 = math.sin(w);
  final c2 = math.cos(2 * w), s2 = math.sin(2 * w);
  final nr = c[0] + c[1] * c1 + c[2] * c2, ni = c[1] * s1 + c[2] * s2;
  final dr = 1 + c[3] * c1 + c[4] * c2, di = c[3] * s1 + c[4] * s2;
  return 10 * math.log((nr * nr + ni * ni) / (dr * dr + di * di)) / math.ln10;
}

/// Response (dB) of [filters] at one frequency.
double responseDb(List<EqBand> filters, double hz,
    {double fs = kDisplaySampleRate}) {
  var sum = 0.0;
  for (final f in filters) {
    sum += biquadDb(biquadFor(f, fs), hz, fs);
  }
  return sum;
}

/// 1/12 octave from 20 Hz to 20 kHz: where headroom is measured.
final List<double> _headroomGrid = [
  for (var i = 0; i <= 120; i++) 20 * math.pow(1000, i / 120).toDouble()
];

/// The largest boost (dB, ≥ 0) of [filters] between 20 Hz and 20 kHz. The
/// overall level is lowered by this much so a boost can't clip.
double maxBoostDb(List<EqBand> filters, {double fs = kDisplaySampleRate}) {
  if (filters.isEmpty) return 0;
  final db = ResponseSampler(_headroomGrid, sampleRate: fs).chainDb(filters);
  return db.fold<double>(0, math.max);
}

/// Band gains (default frequencies and Q) whose combined response passes
/// through [targets] at the 10 default band frequencies.
///
/// SK EQ before 1.10 drew a smooth line *through* the 10 slider values. Real
/// bell filters overlap, so the same values as filter gains would sound
/// stronger (all +6 dB gives ≈ +9 dB). Old settings and the built-in presets
/// are converted with this so they keep sounding the same.
List<double> fitBandGains(List<double> targets) {
  final centers = [
    for (var i = 0; i < kBandCount; i++) defaultBandFrequency(i)
  ];
  final sampler = ResponseSampler(centers);
  final gains = [...targets];
  for (var pass = 0; pass < 40; pass++) {
    final db = sampler.chainDb(defaultBands(gains));
    var worst = 0.0;
    for (var i = 0; i < kBandCount; i++) {
      final error = targets[i] - db[i];
      worst = math.max(worst, error.abs());
      gains[i] = (gains[i] + error).clamp(kMinGain, kMaxGain);
    }
    if (worst < 0.005) break;
  }
  return [for (final g in gains) (g * 10).roundToDouble() / 10];
}

/// Biquad coefficients ready for the macOS audio engine: one section is
/// `b0, b1, b2, a1, a2` (normalized so a0 = 1), applied in series, followed
/// by [preampDb] of overall gain.
class FilterChain {
  const FilterChain({required this.coefficients, required this.preampDb});

  /// Bypass: no filters, unity gain.
  static const FilterChain flat = FilterChain(coefficients: [], preampDb: 0);

  /// The bands and shelves as biquads at the device rate [fs]. [processing]
  /// false (EQ off / A/B "B") gives [flat].
  ///
  /// Always 12 sections in the same order (10 bands, bass, treble), with
  /// pass-through sections for unused ones: the engine keeps each section's
  /// state across updates only while the count stays the same, so a band
  /// switching on or off mid-song doesn't click.
  factory FilterChain.design(
    List<EqBand> bands, {
    required double bass,
    required double treble,
    required double fs,
    bool processing = true,
  }) {
    final filters = activeFilters(bands, bass, treble);
    if (!processing || filters.isEmpty) return flat;
    const passThrough = [1.0, 0.0, 0.0, 0.0, 0.0];
    return FilterChain(
      coefficients: [
        for (final b in [...bands, bassShelf(bass), trebleShelf(treble)])
          ...(b.isActive ? biquadFor(b, fs) : passThrough),
      ],
      preampDb: -maxBoostDb(filters, fs: fs),
    );
  }

  /// 5 values per section.
  final List<double> coefficients;
  final double preampDb;

  int get sectionCount => coefficients.length ~/ 5;

  /// Response (dB) of the whole chain at [hz], without the preamp.
  double responseDbAt(double hz, double fs) {
    var sum = 0.0;
    for (var i = 0; i < sectionCount; i++) {
      sum += biquadDb(coefficients.sublist(i * 5, i * 5 + 5), hz, fs);
    }
    return sum;
  }
}
