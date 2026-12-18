// Unit tests for the EQ state logic. Kept free of window_manager, the tray
// and the volume plugin so they run headless with `flutter test`.

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pure_eq/models/eq_band.dart';
import 'package:pure_eq/models/eq_filter.dart';
import 'package:pure_eq/models/preset.dart';
import 'package:pure_eq/providers/eq_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late ProviderContainer container;
  EqNotifier notifier() => container.read(eqProvider.notifier);
  EqState state() => container.read(eqProvider);

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    container = ProviderContainer(
      overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
    );
  });

  tearDown(() => container.dispose());

  test('starts flat, enabled and clean', () {
    expect(state().enabled, isTrue);
    expect(state().presetName, 'Flat');
    expect(state().gains, everyElement(0.0));
    expect(state().isDirty, isFalse);
  });

  test('selecting a preset loads its gains and is not dirty', () {
    notifier().selectPreset('Bass Boost');
    final bassBoost = kBuiltInPresets.firstWhere((p) => p.name == 'Bass Boost');
    expect(state().presetName, 'Bass Boost');
    expect(state().gains, bassBoost.gains);
    expect(state().isDirty, isFalse);
  });

  test('editing a band switches to Custom, marks dirty, and is remembered', () {
    notifier().setBandGain(3, 4.5);
    expect(state().presetName, Preset.customName);
    expect(state().isDirty, isTrue);
    notifier().selectPreset('Flat');
    notifier().selectPreset(Preset.customName);
    expect(state().gains[3], 4.5);
  });

  test('changing bass on a preset marks it dirty; reset cleans it', () {
    notifier().selectPreset('Rock');
    notifier().setBass(3);
    expect(state().presetName, 'Rock');
    expect(state().isDirty, isTrue);
    notifier().reset();
    expect(state().isDirty, isFalse);
  });

  test('gains are clamped to ±12 dB', () {
    notifier().setBandGain(0, 40);
    expect(state().gains[0], kMaxGain);
  });

  test('bass shelf affects low frequencies only', () {
    notifier().setBass(6);
    final filters = state().filters;
    expect(responseDb(filters, 30), closeTo(6, 0.3));
    expect(responseDb(filters, 16000).abs(), lessThan(0.1));
  });

  test('curve editing sets frequency, Q and shape (clamped, rounded)', () {
    notifier().updateBand(4, frequency: 1234.567, gain: 3.04, q: 2.345);
    var b = state().bands[4];
    expect(b.frequency, 1230);
    expect(b.gain, 3.0);
    expect(b.q, 2.35);
    expect(state().presetName, Preset.customName);

    notifier().updateBand(4, frequency: 5, q: 100, type: BandType.highShelf);
    b = state().bands[4];
    expect(b.frequency, kMinFrequency);
    expect(b.q, kMaxQ);
    expect(b.type, BandType.highShelf);

    notifier().resetBand(4);
    expect(state().bands[4], EqBand.initial(4));
  });

  test('a band that is off does not change the sound', () {
    notifier().setBandGain(5, 6);
    expect(state().filters, hasLength(1));
    notifier().updateBand(5, enabled: false);
    expect(state().filters, isEmpty);
    expect(state().bands[5].gain, 6);
  });

  test('A/B compare bypasses instantly and only while EQ is on', () {
    notifier().toggleCompare();
    expect(state().compareBypass, isTrue);
    expect(state().isProcessing, isFalse);
    notifier().toggleCompare();
    expect(state().isProcessing, isTrue);

    notifier().setEnabled(false);
    notifier().toggleCompare();
    expect(state().compareBypass, isFalse);
  });

  test('save stores bass/treble; delete falls back to Custom', () async {
    notifier().setBandGain(5, 3);
    notifier().setTreble(2);
    await notifier().savePreset('Mine');
    expect(state().presetName, 'Mine');
    expect(state().isDirty, isFalse);
    expect(state().findPreset('Mine')!.treble, 2);

    await notifier().deletePreset('Mine');
    expect(state().userPresets, isEmpty);
    expect(state().presetName, Preset.customName);
  });

  test('reserved names cannot be saved', () async {
    await notifier().savePreset('rock');
    expect(state().userPresets, isEmpty);
  });

  test('settings and presets from before 1.10 keep sounding the same',
      () async {
    final curve = <double>[7, 6, 5, 3, 1, 0, 0, 0, 0, 0];
    SharedPreferences.setMockInitialValues({
      'pureeq.settings.v1':
          '{"enabled":true,"gains":${curve.toString()},"bass":0,"treble":0,'
              '"preset":"Custom","customGains":${curve.toString()}}',
    });
    final prefs = await SharedPreferences.getInstance();
    final c = ProviderContainer(
        overrides: [sharedPreferencesProvider.overrideWithValue(prefs)]);
    addTearDown(c.dispose);
    final s = c.read(eqProvider);
    for (var i = 0; i < kBandCount; i++) {
      expect(responseDb(s.filters, defaultBandFrequency(i)),
          closeTo(curve[i], 0.15));
    }
    // The built-in preset with the same curve is recognised.
    expect(kBuiltInPresets[1].matches(s.bands, 0, 0), isTrue);
  });

  test('settings round-trip with frequency, Q, shape and on/off', () async {
    notifier()
        .updateBand(2, frequency: 180, gain: -4, q: 3, type: BandType.lowShelf);
    notifier().updateBand(7, enabled: false);
    final json = state().toSettingsJson();
    expect(readBands(json['bands'], json['gains']), state().bands);
  });
}
