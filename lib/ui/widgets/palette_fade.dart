import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';

/// Rebuilds [child] from scratch when the theme or accent changes (const
/// widgets and cached painters included), fading the new colors in over the
/// old screen. The old screen stays fully opaque underneath, so even a
/// dark ↔ light switch never flashes.
class PaletteFade extends StatelessWidget {
  const PaletteFade({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 380),
      switchInCurve: Curves.easeOutCubic,
      transitionBuilder: (child, animation) => FadeTransition(
        opacity: _OpaqueWhileLeaving(animation),
        child: child,
      ),
      layoutBuilder: (current, previous) => Stack(
        fit: StackFit.expand,
        children: [...previous, if (current != null) current],
      ),
      child: KeyedSubtree(key: ValueKey(AppColors.palette.id), child: child),
    );
  }
}

/// Follows [parent] while it runs forward (the new screen fading in) but
/// stays at 1 while it runs in reverse (the old screen on its way out).
class _OpaqueWhileLeaving extends Animation<double>
    with AnimationWithParentMixin<double> {
  _OpaqueWhileLeaving(this.parent);

  @override
  final Animation<double> parent;

  @override
  double get value =>
      parent.status == AnimationStatus.reverse ? 1 : parent.value;
}
