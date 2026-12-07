// ui/settings/audio_settings_screen.dart
// The app's first settings surface. Hosts the loudness-normalization toggle
// (which had no UI at all before this screen existed), the buffer size,
// mono audio, and the equalizer. Each tile asks AudioEffects whether its effect is available on
// this platform rather than assuming — support genuinely differs, and a dead
// control is worse than an absent one.

import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:hive/hive.dart';

import '../../controllers/audio_effects_controller.dart';
import '../../controllers/player_controller.dart';
import '../../services/audio_effects.dart';
import '../../services/equalizer.dart';
import '../../services/playback_engine.dart' show BufferSize;
import '../../services/system_settings.dart';
import '../app_theme.dart';

class AudioSettingsScreen extends StatelessWidget {
  const AudioSettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.canvas,
      body: SafeArea(
        bottom: false,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(
              AppSpacing.screenMargin, 8, AppSpacing.screenMargin, 48),
          children: [
            Row(
              children: [
                const AppBackButton(),
                const SizedBox(width: 16),
                Text('Audio', style: AppText.heading(size: 32)),
              ],
            ),
            const SizedBox(height: 28),
            const _NormalizationTile(),
            if (Platform.isAndroid) ...[
              const SizedBox(height: AppSpacing.rowGap),
              const _BufferSizeTile(),
            ],
            if (_MonoTile.isVisible) ...[
              const SizedBox(height: AppSpacing.rowGap),
              const _MonoTile(),
            ],
            if (AudioEffects.isEqualizerSupported) ...[
              const SizedBox(height: AppSpacing.rowGap),
              const _EqualizerSection(),
            ],
          ],
        ),
      ),
    );
  }
}

class _NormalizationTile extends StatefulWidget {
  const _NormalizationTile();

  @override
  State<_NormalizationTile> createState() => _NormalizationTileState();
}

class _NormalizationTileState extends State<_NormalizationTile> {
  late bool _on = Hive.box('AppPrefs').get('loudnessNormalization') == true;

  @override
  Widget build(BuildContext context) {
    void set(bool v) {
      setState(() => _on = v);
      Get.find<PlayerController>()
          .audioHandler
          .customAction('toggleLoudnessNormalization', {'enable': v});
    }

    return _Card(
      child: _ToggleRow(
        title: 'Loudness normalization',
        subtitle: 'Even out volume differences between tracks',
        value: _on,
        onChanged: set,
      ),
    );
  }
}

/// How far ahead Android reads while streaming. Android only: desktop's
/// libmpv already reads far ahead on its own. Fixed when the player is built,
/// so a change applies on the next app start.
class _BufferSizeTile extends StatefulWidget {
  const _BufferSizeTile();

  @override
  State<_BufferSizeTile> createState() => _BufferSizeTileState();
}

class _BufferSizeTileState extends State<_BufferSizeTile> {
  // What the running player was built with, to say when a restart is due.
  static final BufferSize _active =
      BufferSize.fromPref(Hive.box('AppPrefs').get('bufferSize'));

  late BufferSize _selected = _active;

  void _select(BufferSize size) {
    setState(() => _selected = size);
    Hive.box('AppPrefs').put('bufferSize', size.name);
  }

  @override
  Widget build(BuildContext context) {
    return _Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Buffer size', style: AppText.trackTitle()),
          const SizedBox(height: 2),
          Text(
            _selected == _active
                ? 'How far ahead to load while streaming. Large rides out '
                    'patchy connections but wastes more data when you skip'
                : 'Restart the app to apply',
            style: AppText.subtitle(),
          ),
          const SizedBox(height: 16),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final (size, label) in const [
                (BufferSize.standard, 'Standard · 30s'),
                (BufferSize.large, 'Large · 2 min'),
              ])
                _Chip(
                  label: label,
                  selected: _selected == size,
                  onTap: () => _select(size),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Mono audio, an accessibility setting: both channels through each speaker,
/// so nothing is lost with single-sided hearing or one earbud in.
///
/// Two very different tiles behind one name, because the capability differs by
/// platform. Desktop downmixes in-app (mpv filter graph). Android already
/// provides mono system-wide under Accessibility and only lets a privileged
/// app change it, so there the tile is an honest signpost to that screen
/// rather than a switch that would lie about what it controls.
class _MonoTile extends StatelessWidget {
  const _MonoTile();

  static bool get isVisible =>
      AudioEffects.isMonoSupported || Platform.isAndroid;

  static const _title = 'Mono audio';

  @override
  Widget build(BuildContext context) {
    return _Card(
      child: AudioEffects.isMonoSupported ? _buildSwitch() : _buildSystemLink(),
    );
  }

  Widget _buildSwitch() {
    final effects = Get.find<AudioEffectsController>();
    return Obx(() => _ToggleRow(
          title: _title,
          subtitle: 'Play both channels through every speaker',
          value: effects.mono.value,
          onChanged: effects.setMono,
        ));
  }

  Widget _buildSystemLink() {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: SystemSettings.openAccessibility,
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(_title, style: AppText.trackTitle()),
                const SizedBox(height: 2),
                Text(
                  'Android controls this for every app. Open Accessibility settings',
                  style: AppText.subtitle(),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          const Icon(Icons.open_in_new_rounded,
              color: AppColors.textTertiary, size: 20),
        ],
      ),
    );
  }
}

class _EqualizerSection extends StatelessWidget {
  const _EqualizerSection();

  static String _label(int hz) => hz >= 1000 ? '${hz ~/ 1000}k' : '$hz';

  @override
  Widget build(BuildContext context) {
    final eq = Get.find<AudioEffectsController>();
    return _Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Obx(() => Row(
                children: [
                  Expanded(
                    child: Text('Equalizer', style: AppText.trackTitle()),
                  ),
                  AppToggle(value: eq.enabled.value, onChanged: eq.setEnabled),
                ],
              )),
          const SizedBox(height: 16),
          // Presets — the row bleeds through the card's 16px padding so chips
          // scroll off the card edge instead of being cut mid-word inside it.
          SizedBox(
            height: 36,
            child: LayoutBuilder(
              builder: (context, c) => OverflowBox(
                minWidth: c.maxWidth + 32,
                maxWidth: c.maxWidth + 32,
                child: Obx(() {
                  final names = kEqPresets.keys.toList();
                  // Read the observable SYNCHRONOUSLY here, not inside itemBuilder.
                  // ListView calls itemBuilder lazily, so a read in there happens
                  // after this closure returns and Obx tracks nothing — GetX then
                  // throws ObxError, which a release build renders as a blank grey
                  // box. (Same trap as the lyrics list: lazy builders don't count.)
                  final current = eq.preset.value;
                  return ListView.separated(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    itemCount: names.length,
                    separatorBuilder: (_, __) => const SizedBox(width: 8),
                    itemBuilder: (_, i) {
                      final name = names[i];
                      final selected = current == name;
                      return _Chip(
                        label: name,
                        selected: selected,
                        onTap: () => eq.applyPreset(name),
                      );
                    },
                  );
                }),
              ),
            ),
          ),
          const SizedBox(height: 12),
          // Bands
          SizedBox(
            height: 190,
            child: Row(
              children: List.generate(kEqFrequencies.length, (i) {
                return Expanded(
                  child: Obx(() => Column(
                        children: [
                          Expanded(
                            child: RotatedBox(
                              quarterTurns: 3,
                              child: Slider(
                                min: kEqMinGain,
                                max: kEqMaxGain,
                                value: eq.bands[i],
                                activeColor: AppColors.accent,
                                inactiveColor: AppColors.surfaceSelected,
                                thumbColor: Colors.white,
                                onChanged: eq.enabled.value
                                    ? (v) => eq.setBand(i, v)
                                    : null,
                              ),
                            ),
                          ),
                          Text(
                            _label(kEqFrequencies[i]),
                            style: AppText.caption().copyWith(fontSize: 11),
                          ),
                        ],
                      )),
                );
              }),
            ),
          ),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: eq.reset,
              child: Text('Reset', style: AppText.subtitle(size: 15)),
            ),
          ),
        ],
      ),
    );
  }
}

/// A settings card (v2): solid #15151B, 20px corners, 16px padding.
class _Card extends StatelessWidget {
  final Widget child;
  const _Card({required this.child});

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: AppColors.card,
          borderRadius: BorderRadius.circular(AppRadius.card),
        ),
        child: child,
      );
}

/// Title + explanation with an [AppToggle]; the whole row toggles.
class _ToggleRow extends StatelessWidget {
  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;
  const _ToggleRow({
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) => GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => onChanged(!value),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: AppText.trackTitle()),
                  const SizedBox(height: 2),
                  Text(subtitle, style: AppText.subtitle()),
                ],
              ),
            ),
            const SizedBox(width: 12),
            AppToggle(value: value, onChanged: onChanged),
          ],
        ),
      );
}

/// A 36px choice pill: coral with dark text when selected, quiet otherwise.
class _Chip extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;
  const _Chip(
      {required this.label, required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        selected: selected,
        child: GestureDetector(
          onTap: () {
            AppHaptics.selection();
            onTap();
          },
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            height: 36,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: selected ? AppColors.accent : AppColors.surfaceSelected,
              borderRadius: BorderRadius.circular(AppRadius.pill),
            ),
            child: Text(label,
                style: AppText.trackTitle(
                    size: 14,
                    color: selected
                        ? AppColors.onAccent
                        : AppColors.textSecondary)),
          ),
        ),
      );
}
