// ui/shell/floating_nav_bar.dart
//
// The floating glass tab bar (v2 design, references/gravity_music_v2): a 64px
// glass pill inset 12px from the screen edges, four line icons, NO text
// labels. The active tab is a white icon with a small coral dot underneath;
// inactive icons are #5C5C66. The dot glides between slots (AnimatedAlign +
// spring) rather than four dots fading independently.

import 'package:flutter/material.dart';

import '../app_theme.dart';
import '../theme/glass.dart';
import '../theme/motion.dart';

class NavDestination {
  final IconData icon;
  final String label;
  const NavDestination(this.icon, this.label);
}

const List<NavDestination> kNavDestinations = [
  NavDestination(Icons.home_outlined, 'Home'),
  NavDestination(Icons.search_rounded, 'Search'),
  NavDestination(Icons.library_music_outlined, 'Library'),
  NavDestination(Icons.queue_music_rounded, 'Queue'),
];

/// Side and bottom inset shared by the floating nav and mini player.
const double kDockInset = 12;

class FloatingNavBar extends StatelessWidget {
  final int currentIndex;
  final ValueChanged<int> onTap;

  const FloatingNavBar({
    super.key,
    required this.currentIndex,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final n = kNavDestinations.length;
    // Alignment.x for the gliding dot: maps slot index → [-1, 1].
    final dotAlign = n == 1 ? 0.0 : (2 * currentIndex / (n - 1)) - 1.0;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: kDockInset),
      child: GlassContainer(
        radius: AppRadius.pill,
        blur: 30,
        shadow: kGlassShadow,
        child: SizedBox(
          height: 64,
          child: LayoutBuilder(
            builder: (context, c) {
              final slotWidth = c.maxWidth / n;
              return Stack(
                children: [
                  // ── The single gliding coral dot ─────────────────────────
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 10,
                    child: AnimatedAlign(
                      duration: AppMotion.standard,
                      curve: AppMotion.spring,
                      alignment: Alignment(dotAlign, 0),
                      child: SizedBox(
                        width: slotWidth,
                        child: Center(
                          child: Container(
                            width: 5,
                            height: 5,
                            decoration: const BoxDecoration(
                              color: AppColors.accent,
                              shape: BoxShape.circle,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  Row(
                    children: List.generate(n, (i) {
                      final selected = i == currentIndex;
                      return Expanded(
                        child: Semantics(
                          button: true,
                          selected: selected,
                          label: kNavDestinations[i].label,
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: () {
                              AppHaptics.selection();
                              onTap(i);
                            },
                            child: Center(
                              child: AnimatedScale(
                                scale: selected ? 1.08 : 1.0,
                                duration: AppMotion.standard,
                                curve: AppMotion.spring,
                                child: Icon(
                                  kNavDestinations[i].icon,
                                  size: 26,
                                  color: selected
                                      ? AppColors.textPrimary
                                      : AppColors.iconInactive,
                                ),
                              ),
                            ),
                          ),
                        ),
                      );
                    }),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}
