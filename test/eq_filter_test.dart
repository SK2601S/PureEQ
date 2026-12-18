// Tests for the parametric filter math shared by the curve, Equalizer APO
// (Windows) and the macOS audio engine.

import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:pure_eq/models/eq_band.dart';
import 'package:pure_eq/models/eq_filter.dart';

void main() {
  test('a bell has its full gain at its frequency', () {
    for (final f in [50.0, 1000.0, 12000.0]) {
      final band = EqBand(frequency: f, gain: 6, q: 2);
      expect(responseDb([band], f), closeTo(6, 0.01));
      expect(responseDb([band], f * 8).abs(), lessThan(0.3));
    }
  });

  test('shelves: half the gain at the midpoint, full gain beyond', () {
    const low =
        EqBand(frequency: 200, gain: 8, q: 0.7, type: BandType.lowShelf);
    expect(responseDb([low], 200), closeTo(4, 0.05));
    expect(responseDb([low], 20), closeTo(8, 0.1));
    expect(responseDb([low], 10000).abs(), lessThan(0.05));
    const high =
        EqBand(frequency: 4000, gain: -6, q: 0.7, type: BandType.highShelf);
    expect(responseDb([high], 4000), closeTo(-3, 0.05));
    expect(responseDb([high], 50).abs(), lessThan(0.05));
  });

  test('Q ↔ bandwidth in octaves', () {
    expect(qToOctaves(kDefaultQ), closeTo(1, 0.01));
    for (final q in [0.5, 1.0, 4.0, 10.0]) {
      expect(octavesToQ(qToOctaves(q)), closeTo(q, 1e-9));
    }
  });

  test('converted old curves pass through the old slider values', () {
    final smooth = [
      <double>[7, 6, 5, 3, 1, 0, 0, 0, 0, 0], // Bass Boost
      <double>[-3, -2, -1, 1, 3, 4, 4, 3, 1, 0], // Vocal
      <double>[6, 5, 1, 0, -2, 2, 1, 2, 5, 6], // Electronic
      List<double>.filled(10, 12),
      List<double>.filled(10, -12),
      <double>[12, 12, 8, 3, 0, 0, 0, 0, 0, 0],
    ];
    for (final curve in smooth) {
      final bands = defaultBands(fitBandGains(curve));
      for (var i = 0; i < kBandCount; i++) {
        expect(
            responseDb(bands, defaultBandFrequency(i)), closeTo(curve[i], 0.15),
            reason: '$curve band $i');
      }
    }
  });

  test('jagged old curves keep their shape (band gains stop at ±12 dB)', () {
    final random = math.Random(7);
    final jagged = [
      <double>[12, -12, 12, -12, 12, -12, 12, -12, 12, -12],
      for (var t = 0; t < 10; t++)
        [for (var i = 0; i < 10; i++) random.nextDouble() * 24 - 12],
    ];
    for (final curve in jagged) {
      final bands = defaultBands(fitBandGains(curve));
      for (var i = 0; i < kBandCount; i++) {
        final db = responseDb(bands, defaultBandFrequency(i));
        expect(db, closeTo(curve[i], 5), reason: '$curve band $i');
      }
    }
  });

  group('macOS chain', () {
    const bands = [
      EqBand(frequency: 62.5, gain: 6),
      EqBand(frequency: 1000, gain: 0),
      EqBand(frequency: 5000, gain: -4, q: 5),
    ];

    test('matches the drawn response at the device rate', () {
      for (final fs in [44100.0, 48000.0, 96000.0]) {
        final chain = FilterChain.design(bands, bass: 2, treble: 1, fs: fs);
        final filters = activeFilters(bands, 2, 1);
        for (final f in [30.0, 300.0, 3000.0, 10000.0]) {
          expect(chain.responseDbAt(f, fs),
              closeTo(responseDb(filters, f, fs: fs), 1e-6));
        }
      }
    });

    test('fixed section count, so the engine never resets mid-song', () {
      final a = FilterChain.design(bands, bass: 0, treble: 0, fs: 48000);
      final b = FilterChain.design(bands, bass: 3, treble: -2, fs: 48000);
      expect(a.sectionCount, bands.length + 2);
      expect(b.sectionCount, a.sectionCount);
    });

    test('flat, EQ off and A/B "B" are a plain bypass', () {
      expect(FilterChain.design(defaultBands(), bass: 0, treble: 0, fs: 48000),
          same(FilterChain.flat));
      expect(
          FilterChain.design(bands,
              bass: 0, treble: 0, fs: 48000, processing: false),
          same(FilterChain.flat));
    });

    test('preamp leaves headroom for the largest boost', () {
      final chain = FilterChain.design([const EqBand(frequency: 1000, gain: 9)],
          bass: 0, treble: 0, fs: 48000);
      expect(chain.preampDb, closeTo(-9, 0.05));
      final cut = FilterChain.design([const EqBand(frequency: 1000, gain: -9)],
          bass: 0, treble: 0, fs: 48000);
      expect(cut.preampDb, 0);
    });

    test('every section is stable, even at extreme settings', () {
      final extreme = [
        for (final f in [20.0, 20000.0])
          for (final q in [kMinQ, kMaxQ])
            for (final t in BandType.values)
              EqBand(frequency: f, gain: 12, q: q, type: t),
      ];
      for (final fs in [32000.0, 44100.0, 48000.0]) {
        final c = FilterChain.design(extreme, bass: 12, treble: 12, fs: fs)
            .coefficients;
        for (var i = 0; i < c.length; i += 5) {
          final a1 = c[i + 3], a2 = c[i + 4];
          expect(a2.abs(), lessThan(1));
          expect(a1.abs(), lessThan(1 + a2));
        }
      }
    });
  });
}
