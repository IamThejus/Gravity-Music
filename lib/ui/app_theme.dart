// ui/app_theme.dart
// Central design tokens — import this everywhere for consistency.
//
// Values follow the v2 design kit (references/gravity_music_v2/DESIGN.md and
// the per-screen code.html files — the HTML is the source of truth where the
// two disagree): an airy obsidian OLED base, ONE soft coral accent, and
// suspended glass chrome. The per-track artwork colour
// (DynamicColorController) is for background glows only; controls, progress
// and the active nav item stay coral so the accent means the same thing on
// every screen.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';

class AppColors {
  // Legacy names kept so existing call sites keep compiling; they now resolve
  // to the v2 palette.
  static const bg         = canvas; // never pure #000 (v2: obsidian)
  static const surface    = card;
  static const elevated   = surfaceSelected;
  static const border     = Color(0x0FFFFFFF);
  static const borderSoft = Color(0x0AFFFFFF);
  static const white      = Colors.white;
  static const textPrimary   = Color(0xFFF5F5F7);
  static const textSecondary = Color(0xFF9A9AA5);
  static const textMuted     = iconInactive;

  /// The single accent — soft coral. Main play button, progress bars, the
  /// active nav dot, toggles that are on, the now-playing equaliser.
  static const accent     = Color(0xFFFF6B5E);
  static const accentDim  = Color(0x33FF6B5E);
  /// Text/icons drawn ON the accent (dark, not white — v2 `on-primary`).
  static const onAccent   = Color(0xFF0B0B0F);
  /// Downloaded / offline states only.
  static const mint       = Color(0xFF5BE3B0);
  static const mintDim    = Color(0xFF003827);
  /// Service problems on the Home message card only.
  static const warning    = Color(0xFFF59E0B);
  static const warningDim = Color(0xFF3A280A);
  /// Solid coral-tinted well behind a coral icon.
  static const accentChip = Color(0xFF3A1816);

  /// Obsidian canvas — the Z0 base layer.
  static const canvas       = Color(0xFF0B0B0F);
  /// Raised surface: cards, rows, sheets.
  static const card         = Color(0xFF15151B);
  /// Selected / pressed surface, icon-button wells, secondary buttons.
  static const surfaceSelected = Color(0xFF1E1E26);
  /// Toggle track when off.
  static const toggleOff    = Color(0xFF2A2A33);
  /// Floating glass: #15151B at 70% (blurred) and its pressed state.
  static const glassFill       = Color(0xB315151B);
  static const glassFillActive = Color(0xD91E1E26);
  /// 6% white hairline on glass edges.
  static const glassBorder  = Color(0x0FFFFFFF);
  /// Secondary / tertiary text.
  static const textSecondaryHi = textSecondary;
  static const textTertiary    = Color(0xFF82828D);
  /// Inactive icons (nav, small tertiary controls).
  static const iconInactive    = Color(0xFF5C5C66);
}

/// Suspended-containment spacing scale (8pt grid, 20px page margin).
class AppSpacing {
  static const double screenMargin = 20; // mandatory floating safe-area margin
  static const double gutter       = 16;
  static const double rowGap       = 12;
  static const double stackSm      = 8;
  static const double stackMd      = 24;
  static const double section      = 32;
  static const double stackLg      = 40;
  /// Height reserved at the bottom of scroll views for the floating
  /// mini-player + nav dock, so content never hides behind them.
  static const double bottomDock   = 172;
}

/// Rounded shape scale. Sharp corners are avoided.
class AppRadius {
  static const double sm    = 8;
  static const double md    = 12;
  static const double thumb = 14; // list thumbnails, compact tiles
  static const double lg    = 16;
  static const double card  = 20; // standard cards, genre tiles
  static const double xl    = 24; // hero cards, Now Playing artwork
  static const double sheet = 28; // modal sheet top corners
  static const double pill  = 999;
}

/// Typography scale (Inter). Weights step down as text gets more incidental:
///   heading  w700  — screen titles (32) and section titles
///   navTitle w600  — collapsed app-bar title
///   title    w600  — card / sheet / playlist names
///   trackTitle w500 — song titles in lists (16)
///   subtitle w400  — artist / secondary (14)
///   button   w600  — actions
///   navLabel w600  — bottom-nav labels (desktop sidebar)
///   label    w600  — small-caps eyebrows, 1.5px tracking (e.g. "NEXT UP")
class AppText {
  // Small-caps eyebrow (e.g. "MADE FOR YOU", "NEXT UP")
  static TextStyle label({Color color = AppColors.textTertiary}) =>
      GoogleFonts.inter(
        fontSize: 12,
        fontWeight: FontWeight.w600,
        color: color,
        letterSpacing: 1.5,
      );

  /// Section title — 20/28 semibold (e.g. "Jump back in").
  static TextStyle section({double size = 20}) => GoogleFonts.inter(
        fontSize: size,
        fontWeight: FontWeight.w600,
        color: AppColors.textPrimary,
        letterSpacing: -0.1,
        height: 1.4,
      );

  // Screen + section headings
  static TextStyle heading({double size = 26}) =>
      GoogleFonts.inter(
        fontSize: size,
        fontWeight: FontWeight.w700,
        color: AppColors.textPrimary,
        letterSpacing: -0.4,
      );

  // Collapsed navigation / app-bar title
  static TextStyle navTitle({Color color = AppColors.textPrimary}) =>
      GoogleFonts.inter(
        fontSize: 16,
        fontWeight: FontWeight.w600,
        color: color,
        letterSpacing: -0.3,
      );

  // Card / sheet / playlist titles — semibold
  static TextStyle title({double size = 15, Color color = AppColors.textPrimary}) =>
      GoogleFonts.inter(
        fontSize: size,
        fontWeight: FontWeight.w600,
        color: color,
        letterSpacing: -0.1,
      );

  // Track names in lists — lighter than card titles for elegant, scannable rows
  static TextStyle trackTitle(
          {double size = 16, Color color = AppColors.textPrimary}) =>
      GoogleFonts.inter(
        fontSize: size,
        fontWeight: FontWeight.w500,
        color: color,
        letterSpacing: 0,
      );

  // Secondary subtitle / artist — regular weight, lower emphasis
  static TextStyle subtitle({double size = 14, Color color = AppColors.textSecondary}) =>
      GoogleFonts.inter(
        fontSize: size,
        fontWeight: FontWeight.w400,
        color: color,
      );

  // Caption / metadata
  static TextStyle caption({Color color = AppColors.textTertiary}) =>
      GoogleFonts.inter(
        fontSize: 12,
        fontWeight: FontWeight.w400,
        color: color,
      );

  // Bottom-navigation labels
  static TextStyle navLabel({Color color = AppColors.textPrimary}) =>
      GoogleFonts.inter(
        fontSize: 10.5,
        fontWeight: FontWeight.w600,
        color: color,
        letterSpacing: 0.1,
      );

  // Button text
  static TextStyle button({Color color = AppColors.textPrimary}) =>
      GoogleFonts.inter(
        fontSize: 13,
        fontWeight: FontWeight.w600,
        color: color,
        letterSpacing: 0.2,
      );
}

class AppHaptics {
  static void light()    => HapticFeedback.lightImpact();
  static void medium()   => HapticFeedback.mediumImpact();
  static void selection()=> HapticFeedback.selectionClick();
}

// ── Reusable widgets ──────────────────────────────────────────────────────────

/// Standard thumbnail placeholder
class ThumbPlaceholder extends StatelessWidget {
  final double size;
  final double radius;
  final IconData icon;
  const ThumbPlaceholder({
    super.key,
    this.size = 48,
    this.radius = 8,
    this.icon = Icons.music_note_rounded,
  });

  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: AppColors.elevated,
          borderRadius: BorderRadius.circular(radius),
        ),
        child: Icon(icon, size: size * 0.38, color: AppColors.textMuted),
      );
}

/// Pill-shaped sheet drag handle
class SheetHandle extends StatelessWidget {
  const SheetHandle({super.key});

  @override
  Widget build(BuildContext context) => Center(
        child: Container(
          width: 36,
          height: 4,
          decoration: BoxDecoration(
            color: AppColors.textMuted.withOpacity(0.5),
            borderRadius: BorderRadius.circular(2),
          ),
        ),
      );
}

/// Primary action: a coral pill with dark text.
class PrimaryButton extends StatelessWidget {
  final String label;
  final IconData? icon;
  final VoidCallback onTap;
  const PrimaryButton({
    super.key,
    required this.label,
    required this.onTap,
    this.icon,
  });

  @override
  Widget build(BuildContext context) => GestureDetector(
        onTap: () {
          AppHaptics.light();
          onTap();
        },
        child: Container(
          height: 52,
          decoration: BoxDecoration(
            color: AppColors.accent,
            borderRadius: BorderRadius.circular(AppRadius.pill),
          ),
          child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            if (icon != null) ...[
              Icon(icon, color: AppColors.onAccent, size: 20),
              const SizedBox(width: 8),
            ],
            Text(label,
                style: AppText.button(color: AppColors.onAccent)
                    .copyWith(fontSize: 16)),
          ]),
        ),
      );
}

/// Secondary action: a #1E1E26 pill with WHITE text — it must never read as
/// disabled. [outlined] keeps the old transparent variant for call sites
/// that sit on a busy background.
class SecondaryButton extends StatelessWidget {
  final String label;
  final IconData? icon;
  final VoidCallback onTap;
  final bool outlined;
  const SecondaryButton({
    super.key,
    required this.label,
    required this.onTap,
    this.icon,
    this.outlined = false,
  });

  @override
  Widget build(BuildContext context) => GestureDetector(
        onTap: () {
          AppHaptics.light();
          onTap();
        },
        child: Container(
          height: 52,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          decoration: BoxDecoration(
            color: outlined ? Colors.transparent : AppColors.surfaceSelected,
            borderRadius: BorderRadius.circular(AppRadius.pill),
            border: outlined ? Border.all(color: AppColors.glassBorder) : null,
          ),
          child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            if (icon != null) ...[
              Icon(icon, color: AppColors.textPrimary, size: 20),
              const SizedBox(width: 8),
            ],
            Flexible(
              child: Text(label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppText.button().copyWith(fontSize: 16)),
            ),
          ]),
        ),
      );
}

/// Back button — identical on every screen: a 44px round glass button with a
/// left arrow.
class AppBackButton extends StatelessWidget {
  final VoidCallback? onTap;
  const AppBackButton({super.key, this.onTap});

  @override
  Widget build(BuildContext context) => RoundIconButton(
        icon: Icons.arrow_back_rounded,
        onTap: onTap ?? () => Navigator.of(context).maybePop(),
      );
}

/// Width an app bar's leading slot needs to hold [AppBarBackButton] on the
/// page margin (the default 56px slot would push the 44px button to the edge).
const double kAppBarLeadingWidth = AppSpacing.screenMargin + 44 + 8;

/// [AppBackButton] for an AppBar / SliverAppBar `leading:` slot, sitting on
/// the 20px page margin. Pair it with `leadingWidth: kAppBarLeadingWidth`.
class AppBarBackButton extends StatelessWidget {
  const AppBarBackButton({super.key});

  @override
  Widget build(BuildContext context) => const Padding(
        padding: EdgeInsets.only(left: AppSpacing.screenMargin),
        child: Align(alignment: Alignment.centerLeft, child: AppBackButton()),
      );
}

/// A 44px round icon button: #15151B-at-70% well, 6% hairline, press scale.
/// The building block for back / more / close / settings buttons. (Kept here
/// rather than in theme/glass.dart so app_theme.dart stays dependency-free.)
class RoundIconButton extends StatefulWidget {
  final IconData icon;
  final VoidCallback onTap;
  final double size;
  final double iconSize;
  final Color iconColor;
  const RoundIconButton({
    super.key,
    required this.icon,
    required this.onTap,
    this.size = 44,
    this.iconSize = 22,
    this.iconColor = AppColors.textPrimary,
  });

  @override
  State<RoundIconButton> createState() => _RoundIconButtonState();
}

class _RoundIconButtonState extends State<RoundIconButton> {
  bool _down = false;

  @override
  Widget build(BuildContext context) => GestureDetector(
        onTapDown: (_) => setState(() => _down = true),
        onTapCancel: () => setState(() => _down = false),
        onTapUp: (_) => setState(() => _down = false),
        onTap: () {
          AppHaptics.light();
          widget.onTap();
        },
        child: AnimatedScale(
          scale: _down ? 0.92 : 1.0,
          duration: const Duration(milliseconds: 120),
          curve: Curves.easeOut,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            width: widget.size,
            height: widget.size,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: _down ? AppColors.glassFillActive : AppColors.glassFill,
              shape: BoxShape.circle,
              border: Border.all(color: AppColors.glassBorder),
            ),
            child:
                Icon(widget.icon, size: widget.iconSize, color: widget.iconColor),
          ),
        ),
      );
}

/// The v2 toggle: 52×32 track, 26px knob that is ALWAYS white. Coral track
/// when on, #2A2A33 when off — so "on" is the one that reads as lit.
class AppToggle extends StatelessWidget {
  final bool value;
  final ValueChanged<bool>? onChanged;
  const AppToggle({super.key, required this.value, this.onChanged});

  @override
  Widget build(BuildContext context) {
    final enabled = onChanged != null;
    return Semantics(
      toggled: value,
      enabled: enabled,
      child: GestureDetector(
        onTap: enabled
            ? () {
                AppHaptics.selection();
                onChanged!(!value);
              }
            : null,
        child: Opacity(
          opacity: enabled ? 1 : 0.45,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            curve: Curves.easeOut,
            width: 52,
            height: 32,
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(
              color: value ? AppColors.accent : AppColors.toggleOff,
              borderRadius: BorderRadius.circular(AppRadius.pill),
            ),
            child: AnimatedAlign(
              duration: const Duration(milliseconds: 160),
              curve: Curves.easeOut,
              alignment: value ? Alignment.centerRight : Alignment.centerLeft,
              child: Container(
                width: 26,
                height: 26,
                decoration: const BoxDecoration(
                  color: AppColors.textPrimary,
                  shape: BoxShape.circle,
                  boxShadow: [
                    BoxShadow(
                        color: Color(0x40000000),
                        blurRadius: 4,
                        offset: Offset(0, 1)),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A soft fade from transparent to obsidian, laid behind floating chrome
/// (mini player + nav) so content scrolling under it doesn't show through
/// the gaps between and below the floating pieces.
class BottomChromeFade extends StatelessWidget {
  final double height;
  const BottomChromeFade({super.key, this.height = 200});

  @override
  Widget build(BuildContext context) => IgnorePointer(
        child: Container(
          height: height,
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(0x000B0B0F), Color(0xE60B0B0F), AppColors.canvas],
              stops: [0, 0.55, 1],
            ),
          ),
        ),
      );
}
