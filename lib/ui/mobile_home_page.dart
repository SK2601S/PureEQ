import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/eq_provider.dart';
import '../providers/sound_provider.dart';
import '../providers/update_provider.dart';
import '../theme/app_theme.dart';
import 'widgets/app_logo.dart';
import 'widgets/app_menu.dart';
import 'widgets/bass_treble_controls.dart';
import 'widgets/bottom_controls.dart';
import 'widgets/eq_panel.dart';
import 'widgets/palette_fade.dart';
import 'widgets/preset_selector.dart';
import 'widgets/settings_dialog.dart';
import 'widgets/sound_status.dart';
import 'widgets/top_bar.dart';
import 'widgets/update_banner.dart';

/// SK EQ on a phone (portrait): the same panels as the desktop window,
/// stacked. Nothing scrolls, so dragging a point on the curve never fights
/// with scrolling; the spectrum + sliders panel takes the free height.
class MobileHomePage extends ConsumerStatefulWidget {
  const MobileHomePage({super.key});

  @override
  ConsumerState<MobileHomePage> createState() => _MobileHomePageState();
}

class _MobileHomePageState extends ConsumerState<MobileHomePage> {
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    // Quiet update check shortly after start and every few hours.
    ref.read(updateProvider.notifier).startAutomaticChecks();
    // Android may end the app any time once it's in the background: save
    // pending changes when it leaves the screen.
    _lifecycle = AppLifecycleListener(
      onHide: () => ref.read(eqProvider.notifier).flush(),
    );
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Start the sound engine right away (as the desktop status chip does).
    ref.watch(soundProvider.select((s) => s.status));
    final showUpdateBanner =
        ref.watch(updateProvider.select((s) => s.bannerVisible));
    // Rebuild on theme / accent changes (see HomePage).
    Theme.of(context);
    final dark = Theme.of(context).brightness == Brightness.dark;

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: (dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark)
          .copyWith(
        statusBarColor: Colors.transparent,
        systemNavigationBarColor: AppColors.background,
      ),
      child: Scaffold(
        backgroundColor: AppColors.background,
        body: SafeArea(
          child: PaletteFade(
            child: Column(
              children: [
                // --- Title row. ---
                SizedBox(
                  height: 52,
                  child: Row(
                    children: [
                      const SizedBox(width: 16),
                      const AppLogo(size: 26),
                      const SizedBox(width: 10),
                      const Text(
                        'SK EQ',
                        style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.2),
                      ),
                      const Spacer(),
                      const SoundStatusChip(),
                      IconButton(
                        tooltip: 'Settings',
                        onPressed: () => showSettingsDialog(context),
                        icon: Icon(Icons.settings_rounded,
                            size: 22, color: AppColors.textSecondary),
                      ),
                      const AppMenuButton(),
                      const SizedBox(width: 4),
                    ],
                  ),
                ),
                AnimatedSize(
                  duration: const Duration(milliseconds: 300),
                  curve: Curves.easeOutCubic,
                  alignment: Alignment.topCenter,
                  child: showUpdateBanner
                      ? const UpdateBanner()
                      : const SizedBox(width: double.infinity),
                ),

                // --- EQ switch + preset. ---
                const Padding(
                  padding: EdgeInsets.fromLTRB(12, 4, 12, 10),
                  child: Row(
                    children: [
                      EqToggle(),
                      SizedBox(width: 10),
                      Expanded(child: PresetSelector()),
                    ],
                  ),
                ),

                // --- Spectrum, curve and band sliders. ---
                const Expanded(
                  child: Padding(
                    padding: EdgeInsets.symmetric(horizontal: 8),
                    child: EqPanel(),
                  ),
                ),
                const SizedBox(height: 10),
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 8),
                  child: BassTrebleControls(),
                ),

                // --- Compare, reset, save. ---
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                  child: Row(
                    children: [
                      const AbCompareButton(),
                      const Spacer(),
                      IconButton.outlined(
                        tooltip: 'Reset all bands and shelves to 0 dB',
                        onPressed: ref.read(eqProvider.notifier).reset,
                        icon: const Icon(Icons.restart_alt_rounded, size: 20),
                      ),
                      const SizedBox(width: 8),
                      const SavePresetButton(compact: true),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
