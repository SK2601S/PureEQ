import 'package:flutter/services.dart';

import '../models/eq_band.dart';
import '../models/eq_filter.dart';

/// Talks to SK EQ's Android equalizer (android/app/src/main/kotlin/…:
/// EqEngine, EqService): a DynamicsProcessing effect on the phone's output
/// mix, so every app's sound goes through it.
///
/// The effect has fixed bands, so the curve is sent as its level at 31
/// third-octave frequencies, plus a negative preamp equal to the largest
/// boost so it can't clip.
class AndroidAudioService {
  static const MethodChannel _channel = MethodChannel('skeq/android');

  /// ISO third-octave centres, 20 Hz – 20 kHz.
  static const List<double> frequencies = [
    20, 25, 31.5, 40, 50, 63, 80, 100, 125, 160, 200, 250, 315, 400, 500,
    630, 800, 1000, 1250, 1600, 2000, 2500, 3150, 4000, 5000, 6300, 8000,
    10000, 12500, 16000, 20000, //
  ];

  static final ResponseSampler _sampler = ResponseSampler(frequencies);

  /// Called when the native side changes state on its own (e.g. "Turn off"
  /// in the notification).
  set onState(void Function(Map<String, Object?> state)? callback) {
    _channel.setMethodCallHandler(callback == null
        ? null
        : (call) async {
            if (call.method == 'onState') callback(_map(call.arguments));
          });
  }

  /// Starts the equalizer (and its notification). Returns the new state:
  /// `{status: live | off | unsupported | error, error, device}`.
  Future<Map<String, Object?>> start() async =>
      _map(await _channel.invokeMethod<Object?>('start'));

  Future<Map<String, Object?>> stop() async =>
      _map(await _channel.invokeMethod<Object?>('stop'));

  /// Sends the response of [filters] (empty = flat).
  Future<void> setFilters(List<EqBand> filters) {
    final gains = _sampler.chainDb(filters);
    return _channel.invokeMethod<void>('setCurve', {
      'frequencies': frequencies,
      'gains': gains,
      'preampDb': -maxBoostDb(filters),
    });
  }

  static Map<String, Object?> _map(Object? value) =>
      value is Map ? value.cast<String, Object?>() : const {};
}
