import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/eq_band.dart';
import '../models/eq_filter.dart';
import '../models/preset.dart';
import '../services/preset_service.dart';

/// Overridden in main() with the already-loaded instance.
final sharedPreferencesProvider = Provider<SharedPreferences>(
  (ref) =>
      throw UnimplementedError('Override sharedPreferencesProvider in main()'),
);

final presetServiceProvider = Provider<PresetService>(
  (ref) => PresetService(ref.watch(sharedPreferencesProvider)),
);

/// The single source of truth for everything EQ-related.
final eqProvider = NotifierProvider<EqNotifier, EqState>(EqNotifier.new);

/// Immutable EQ state.
@immutable
class EqState {
  const EqState({
    required this.enabled,
    required this.bands,
    required this.bass,
    required this.treble,
    required this.presetName,
    required this.customBands,
    required this.userPresets,
    this.compareBypass = false,
  });

  factory EqState.initial() => EqState(
        enabled: true,
        bands: defaultBands(),
        bass: 0,
        treble: 0,
        presetName: kBuiltInPresets.first.name,
        customBands: defaultBands(),
        userPresets: const [],
      );

  /// Master EQ on/off switch (persisted).
  final bool enabled;

  /// The 10 parametric bands.
  final List<EqBand> bands;

  /// Quick-control shelves in dB.
  final double bass;
  final double treble;

  /// Currently selected preset (or [Preset.customName]).
  final String presetName;

  /// Last hand-edited bands, restored when "Custom" is picked again.
  final List<EqBand> customBands;

  final List<Preset> userPresets;

  /// A/B compare: true while listening to "B" (the unprocessed signal).
  /// Temporary — never persisted, and separate from [enabled].
  final bool compareBypass;

  /// Whether the EQ is actually shaping the sound right now.
  bool get isProcessing => enabled && !compareBypass;

  /// Band gains in dB (the sliders).
  List<double> get gains => [for (final b in bands) b.gain];

  /// Every filter that shapes the sound: active bands plus the shelves.
  List<EqBand> get filters => activeFilters(bands, bass, treble);

  List<Preset> get allPresets => [...kBuiltInPresets, ...userPresets];

  Preset? findPreset(String name) {
    for (final p in allPresets) {
      if (p.name == name) return p;
    }
    return null;
  }

  /// No band or shelf changes the sound.
  bool get isFlat => filters.isEmpty;

  /// True when the current settings differ from the selected preset, i.e.
  /// there is something worth saving. Drives the Save Preset highlight.
  bool get isDirty {
    if (presetName == Preset.customName) return !isFlat;
    final preset = findPreset(presetName);
    return preset == null || !preset.matches(bands, bass, treble);
  }

  EqState copyWith({
    bool? enabled,
    List<EqBand>? bands,
    double? bass,
    double? treble,
    String? presetName,
    List<EqBand>? customBands,
    List<Preset>? userPresets,
    bool? compareBypass,
  }) {
    return EqState(
      enabled: enabled ?? this.enabled,
      bands: bands ?? this.bands,
      bass: bass ?? this.bass,
      treble: treble ?? this.treble,
      presetName: presetName ?? this.presetName,
      customBands: customBands ?? this.customBands,
      userPresets: userPresets ?? this.userPresets,
      compareBypass: compareBypass ?? this.compareBypass,
    );
  }

  Map<String, dynamic> toSettingsJson() => {
        'enabled': enabled,
        'bands': [for (final b in bands) b.toJson()],
        'bass': bass,
        'treble': treble,
        'preset': presetName,
        'customBands': [for (final b in customBands) b.toJson()],
        // Read by SK EQ before 1.10 (in case of a downgrade).
        'gains': gains,
      };
}

class EqNotifier extends Notifier<EqState> {
  Timer? _persistTimer;

  PresetService get _service => ref.read(presetServiceProvider);

  @override
  EqState build() {
    ref.onDispose(() => _persistTimer?.cancel());
    return _restore();
  }

  // ---------------------------------------------------------------------------
  // On / off and A/B compare
  // ---------------------------------------------------------------------------

  /// Turning the EQ off also leaves A/B mode, which only makes sense while on.
  void setEnabled(bool enabled) =>
      _commit(state.copyWith(enabled: enabled, compareBypass: false));

  void toggleEnabled() => setEnabled(!state.enabled);

  /// Switches instantly between A (EQ) and B (bypass). No-op while EQ is off.
  void toggleCompare() {
    if (!state.enabled) return;
    state =
        state.copyWith(compareBypass: !state.compareBypass); // not persisted
  }

  // ---------------------------------------------------------------------------
  // Editing
  // ---------------------------------------------------------------------------

  /// Sets one band's gain (slider, double-click). Switches to "Custom".
  void setBandGain(int index, double gain) => updateBand(index, gain: gain);

  /// Changes any of a band's settings (curve editing). Values are clamped
  /// and rounded; the preset switches to "Custom".
  void updateBand(
    int index, {
    double? frequency,
    double? gain,
    double? q,
    BandType? type,
    bool? enabled,
  }) {
    final old = state.bands[index];
    final band = old.copyWith(
      frequency: frequency == null
          ? null
          : roundFrequency(frequency.clamp(kMinFrequency, kMaxFrequency)),
      gain: gain == null ? null : _round(gain.clamp(kMinGain, kMaxGain)),
      q: q == null ? null : _roundQ(q.clamp(kMinQ, kMaxQ)),
      type: type,
      enabled: enabled,
    );
    if (band.frequency == old.frequency &&
        band.gain == old.gain &&
        band.q == old.q &&
        band.type == old.type &&
        band.enabled == old.enabled) {
      return;
    }
    _setBands([...state.bands]..[index] = band);
  }

  /// Band [index] back to its default frequency, width, shape and 0 dB.
  void resetBand(int index) =>
      _setBands([...state.bands]..[index] = EqBand.initial(index));

  void _setBands(List<EqBand> bands) => _commit(state.copyWith(
        bands: bands,
        customBands: bands,
        presetName: Preset.customName,
      ));

  void setBass(double db) =>
      _commit(state.copyWith(bass: _round(db.clamp(kMinGain, kMaxGain))));

  void setTreble(double db) =>
      _commit(state.copyWith(treble: _round(db.clamp(kMinGain, kMaxGain))));

  // ---------------------------------------------------------------------------
  // Presets
  // ---------------------------------------------------------------------------

  /// Loads a built-in, user or "Custom" preset. The UI animates to the new
  /// values on its own (band sliders and the EQ curve ease toward them).
  void selectPreset(String name) {
    if (name == Preset.customName) {
      _commit(state.copyWith(presetName: name, bands: [...state.customBands]));
      return;
    }
    final preset = state.findPreset(name);
    if (preset == null) return;
    _commit(state.copyWith(
      presetName: preset.name,
      bands: [...preset.bands],
      bass: preset.bass,
      treble: preset.treble,
    ));
  }

  /// Saves the current settings as a user preset (overwriting same name).
  Future<void> savePreset(String name) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty || Preset.isReservedName(trimmed)) return;

    final preset = Preset(
      name: trimmed,
      bands: [...state.bands],
      bass: state.bass,
      treble: state.treble,
    );
    final presets = [
      for (final p in state.userPresets)
        if (p.name != trimmed) p,
      preset,
    ];
    _commit(state.copyWith(userPresets: presets, presetName: trimmed));
    await _service.saveUserPresets(presets);
  }

  Future<void> deletePreset(String name) async {
    final presets = [
      for (final p in state.userPresets)
        if (p.name != name) p,
    ];
    final wasActive = state.presetName == name;
    _commit(state.copyWith(
      userPresets: presets,
      presetName: wasActive ? Preset.customName : null,
      customBands: wasActive ? [...state.bands] : null,
    ));
    await _service.saveUserPresets(presets);
  }

  /// Back to a flat response. The on/off switch is left untouched.
  void reset() {
    _commit(state.copyWith(
      bands: defaultBands(),
      bass: 0,
      treble: 0,
      presetName: kBuiltInPresets.first.name,
      compareBypass: false,
    ));
  }

  // ---------------------------------------------------------------------------
  // Internals
  // ---------------------------------------------------------------------------

  /// Writes any not-yet-saved change right away (used when quitting).
  Future<void> flush() async {
    if (_persistTimer?.isActive ?? false) {
      _persistTimer!.cancel();
      await _service.saveSettings(state.toSettingsJson());
    }
  }

  /// Sets state and persists it shortly after the user stops interacting.
  void _commit(EqState next) {
    state = next;
    _persistTimer?.cancel();
    _persistTimer = Timer(const Duration(milliseconds: 400), () {
      _service.saveSettings(state.toSettingsJson());
    });
  }

  EqState _restore() {
    final initial = EqState.initial();
    final userPresets = _service.loadUserPresets();
    final json = _service.loadSettings();
    if (json == null) return initial.copyWith(userPresets: userPresets);

    double readDb(Object? raw) =>
        raw is num ? raw.toDouble().clamp(kMinGain, kMaxGain) : 0.0;

    var presetName = json['preset'] as String? ?? initial.presetName;
    final known = presetName == Preset.customName ||
        kBuiltInPresets.any((p) => p.name == presetName) ||
        userPresets.any((p) => p.name == presetName);
    if (!known) presetName = Preset.customName;

    // Settings from before 1.10 have only "gains" (slider values); they are
    // converted to bands that sound the same (see fitBandGains).
    return EqState(
      enabled: json['enabled'] as bool? ?? true,
      bands: readBands(json['bands'], json['gains']),
      bass: readDb(json['bass']),
      treble: readDb(json['treble']),
      presetName: presetName,
      customBands: readBands(json['customBands'], json['customGains']),
      userPresets: userPresets,
    );
  }

  /// Rounds to 0.1 dB so values stay tidy in the UI and in storage.
  static double _round(double v) => (v * 10).roundToDouble() / 10;

  static double _roundQ(double q) => (q * 100).roundToDouble() / 100;
}

/// About 3 significant digits (63.4 Hz, 250 Hz, 1.25 kHz) — finer than
/// anyone hears, and tidy in storage and labels.
double roundFrequency(double hz) {
  final step = hz >= 1000 ? 10.0 : (hz >= 100 ? 1.0 : 0.1);
  return ((hz / step).roundToDouble() * step)
      .clamp(kMinFrequency, kMaxFrequency);
}
