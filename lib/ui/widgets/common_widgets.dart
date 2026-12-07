// ui/widgets/common_widgets.dart
// Reusable, theme-driven building blocks shared across screens:
// section headers, artwork cards, track rows, and empty states.
// All styling pulls from AppColors / AppText / AppRadius — no magic values.

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../app_theme.dart';
import '../theme/motion.dart';
import '../ui_helpers.dart';

/// Section heading (20/28 semibold) with an optional one-line subtitle and a
/// trailing action ("See all" text or a custom widget).
class SectionHeader extends StatelessWidget {
  final String title;
  final String? subtitle;
  final String? actionLabel;
  final VoidCallback? onAction;

  /// Optional trailing widget (e.g. a [GlassPillButton]). Takes precedence
  /// over [actionLabel] when provided.
  final Widget? action;

  const SectionHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.actionLabel,
    this.onAction,
    this.action,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(AppSpacing.screenMargin, 0,
          AppSpacing.screenMargin, AppSpacing.gutter),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: AppText.section()),
                if (subtitle != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(subtitle!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppText.subtitle()),
                  ),
              ],
            ),
          ),
          if (action != null)
            action!
          else if (actionLabel != null)
            GestureDetector(
              onTap: () {
                AppHaptics.selection();
                onAction?.call();
              },
              child: Text(actionLabel!,
                  style: AppText.subtitle(color: AppColors.textSecondary)),
            ),
        ],
      ),
    );
  }
}

/// Small, lightweight pill action — translucent glass fill + hairline border,
/// an optional leading icon, and a press-scale. Clearly reads as tappable
/// (unlike plain text) while staying visually quiet. ~34dp tall.
class GlassPillButton extends StatelessWidget {
  final IconData? icon;
  final String label;
  final VoidCallback onTap;

  const GlassPillButton({
    super.key,
    required this.label,
    required this.onTap,
    this.icon,
  });

  @override
  Widget build(BuildContext context) {
    return Pressable(
      onTap: onTap,
      pressedScale: 0.95,
      child: Container(
        height: 34,
        padding: const EdgeInsets.symmetric(horizontal: 13),
        decoration: BoxDecoration(
          color: AppColors.glassFill,
          borderRadius: BorderRadius.circular(AppRadius.pill),
          border: Border.all(color: AppColors.glassBorder, width: 1),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(icon, size: 16, color: AppColors.textPrimary),
              const SizedBox(width: 5),
            ],
            Text(label,
                style: AppText.button(color: AppColors.textPrimary)
                    .copyWith(letterSpacing: 0)),
          ],
        ),
      ),
    );
  }
}

/// Rounded artwork on a #15151B well (so it never disappears into the
/// obsidian canvas). Falls back to a music-note placeholder.
class ArtImage extends StatelessWidget {
  final String url;
  final double size;
  final double radius;
  final BoxFit fit;

  const ArtImage({
    super.key,
    required this.url,
    this.size = 56,
    this.radius = AppRadius.thumb,
    this.fit = BoxFit.cover,
  });

  @override
  Widget build(BuildContext context) {
    final br = BorderRadius.circular(radius);
    // `size: double.infinity` means "fill the available width as a square"
    // (used inside grids, e.g. the Library playlists grid). A fixed height of
    // infinity would be an unbounded-constraint error inside a Column, so in
    // that case we size with AspectRatio(1) and a fixed fallback icon size.
    final bool fill = !size.isFinite;
    final double iconSize = fill ? 44 : size * 0.38;

    // Decode the artwork at (roughly) the resolution it's actually drawn at,
    // not the source resolution. ThumbUtil already picks the right URL tier;
    // this caps the *decoded bitmap* too, cutting decode time + image-cache
    // memory (the Library grid's measured scroll jank). For grid tiles
    // (size == infinity) we derive the on-screen width from a 2-column layout.
    final double dpr = MediaQuery.devicePixelRatioOf(context);
    final double logicalW =
        fill ? (MediaQuery.sizeOf(context).width - 56) / 2 : size;
    final int cacheW = (logicalW * dpr).round().clamp(1, 4096);

    final container = Container(
      width: fill ? double.infinity : size,
      height: fill ? double.infinity : size,
      decoration: BoxDecoration(
        borderRadius: br,
        color: AppColors.card,
      ),
      clipBehavior: Clip.antiAlias,
      child: url.isEmpty
          ? Center(
              child: Icon(Icons.music_note_rounded,
                  color: AppColors.textTertiary, size: iconSize))
          : CachedNetworkImage(
              imageUrl: url,
              fit: fit,
              memCacheWidth: cacheW,
              memCacheHeight: cacheW,
              placeholder: (_, __) => Container(color: AppColors.card),
              errorWidget: (_, __, ___) => Center(
                child: Icon(Icons.music_note_rounded,
                    color: AppColors.textTertiary, size: iconSize),
              ),
            ),
    );

    return fill ? AspectRatio(aspectRatio: 1, child: container) : container;
  }
}

/// Square card with title + subtitle below — used in horizontal carousels.
class ArtCard extends StatelessWidget {
  final String imageUrl;
  final String title;
  final String? subtitle;
  final double size;
  final String? overline; // e.g. "PLAYLIST"
  final VoidCallback onTap;

  /// Optional long-press action — used for quick actions (e.g. play / shuffle
  /// a mix without opening it).
  final VoidCallback? onLongPress;

  const ArtCard({
    super.key,
    required this.imageUrl,
    required this.title,
    required this.onTap,
    this.subtitle,
    this.overline,
    this.size = 150,
    this.onLongPress,
  });

  @override
  Widget build(BuildContext context) {
    return Pressable(
      onTap: onTap,
      onLongPress: onLongPress,
      child: SizedBox(
        width: size,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Stack(
              children: [
                ArtImage(url: imageUrl, size: size, radius: AppRadius.card),
                if (overline != null) ...[
                  // A soft top scrim so the white eyebrow reads on any art.
                  Positioned(
                    left: 0,
                    right: 0,
                    top: 0,
                    height: 56,
                    child: IgnorePointer(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          borderRadius: const BorderRadius.vertical(
                              top: Radius.circular(AppRadius.card)),
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [
                              Colors.black.withOpacity(0.45),
                              Colors.transparent,
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  Positioned(
                    left: 14,
                    top: 12,
                    child: Text(overline!,
                        style: AppText.label(color: AppColors.textPrimary)),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 10),
            Text(prettyTitle(title),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppText.trackTitle(size: 15)),
            if (subtitle != null)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(prettyTitle(subtitle!),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppText.subtitle(size: 13)),
              ),
          ],
        ),
      ),
    );
  }
}

/// Standard track row used in lists, queue, search results.
class TrackTile extends StatelessWidget {
  final String imageUrl;
  final String title;
  final String subtitle;
  final String? trailingText;
  final Widget? trailing;
  final bool active;
  final VoidCallback onTap;

  /// Optional long-press handler — used to open the track-actions sheet
  /// (Play next / Add to queue / Add to playlist).
  final VoidCallback? onLongPress;

  const TrackTile({
    super.key,
    required this.imageUrl,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.trailingText,
    this.trailing,
    this.active = false,
    this.onLongPress,
  });

  @override
  Widget build(BuildContext context) {
    // Pressable (subtle scale) instead of an InkWell ripple, so list rows
    // share the same tap language as cards and buttons (no Android ripple).
    return Pressable(
      onTap: onTap,
      onLongPress: onLongPress,
      pressedScale: 0.98,
      child: Padding(
        // A touch more vertical air (8→10) for Apple-Music breathing room
        // without inflating the row; keeps density, improves scanability.
        padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.screenMargin, vertical: 8),
        child: Row(
          children: [
            ArtImage(url: imageUrl, size: 56),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(prettyTitle(title),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      // Medium weight (not bold) — lighter, more elegant rows.
                      style: AppText.trackTitle(
                          color: active
                              ? AppColors.white
                              : AppColors.textPrimary)),
                  const SizedBox(height: 2),
                  Text(prettyTitle(subtitle),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppText.subtitle()),
                ],
              ),
            ),
            if (trailing != null) trailing!,
            if (trailing == null && trailingText != null)
              Padding(
                padding: const EdgeInsets.only(left: 12),
                child: Text(trailingText!,
                    style: AppText.subtitle(color: AppColors.textTertiary)
                        .copyWith(fontFeatures: const [
                      FontFeature.tabularFigures()
                    ])),
              ),
          ],
        ),
      ),
    );
  }
}

/// Centered, elegant empty state for screens with no content yet.
class EmptyState extends StatelessWidget {
  final IconData icon;
  final String title;
  final String message;
  final Widget? action;

  const EmptyState({
    super.key,
    required this.icon,
    required this.title,
    required this.message,
    this.action,
  });

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.stackLg),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 64,
              height: 64,
              decoration: BoxDecoration(
                color: AppColors.card,
                borderRadius: BorderRadius.circular(AppRadius.card),
              ),
              child: Icon(icon, size: 30, color: AppColors.textSecondary),
            ),
            const SizedBox(height: AppSpacing.gutter + 4),
            Text(title,
                textAlign: TextAlign.center, style: AppText.heading(size: 20)),
            const SizedBox(height: AppSpacing.stackSm),
            Text(message,
                textAlign: TextAlign.center, style: AppText.subtitle(size: 14)),
            if (action != null) ...[
              const SizedBox(height: AppSpacing.stackMd),
              action!,
            ],
          ],
        ),
      ),
    );
  }
}

/// `flexibleSpace` for album/playlist detail pages: a centred cover block that
/// parallaxes up and fades out as the bar collapses, then the page title fades
/// into the toolbar. A plain [FlexibleSpaceBar] only starts fading in the last
/// toolbar-height of the collapse, so the cover was hard-cropped flat against
/// the toolbar edge for most of the scroll.
class DetailHeaderSpace extends StatelessWidget {
  /// Laid out at the bar's full expanded height (top padding included).
  final Widget background;
  final String title;

  /// Width the toolbar's action buttons occupy, so the title stops short.
  final double actionsWidth;

  const DetailHeaderSpace({
    super.key,
    required this.background,
    required this.title,
    this.actionsWidth = 0,
  });

  @override
  Widget build(BuildContext context) {
    final s =
        context.dependOnInheritedWidgetOfExactType<FlexibleSpaceBarSettings>();
    if (s == null) return background;
    final range = s.maxExtent - s.minExtent;
    // 1 = fully expanded, 0 = collapsed to the toolbar.
    final t = range <= 0
        ? 0.0
        : ((s.currentExtent - s.minExtent) / range).clamp(0.0, 1.0);
    final top = MediaQuery.paddingOf(context).top;

    return ClipRect(
      child: Stack(
        children: [
          Positioned(
            top: -(s.maxExtent - s.currentExtent) * 0.5,
            left: 0,
            right: 0,
            height: s.maxExtent,
            child: Opacity(
              opacity:
                  const Interval(0.4, 1.0, curve: Curves.easeIn).transform(t),
              child: background,
            ),
          ),
          // Softens the edge where the shrinking bar clips the cover.
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            height: 48,
            child: IgnorePointer(
              child: Opacity(
                opacity: 1 - t,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        AppColors.canvas.withValues(alpha: 0),
                        AppColors.canvas,
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
          Positioned(
            top: top,
            left: kAppBarLeadingWidth + 8,
            right: actionsWidth + AppSpacing.screenMargin,
            height: kToolbarHeight,
            child: Opacity(
              opacity: ((0.2 - t) / 0.2).clamp(0.0, 1.0),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(title,
                    style: AppText.navTitle(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
