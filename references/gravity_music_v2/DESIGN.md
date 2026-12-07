---
name: "Gravity Music"
description: "Airy dark OLED music streaming design system with obsidian surfaces, Inter typography, suspended glass chrome, and a single soft coral accent."
---

## Overview

Gravity Music is a calm, minimal, dark OLED music streaming interface designed to feel airy rather than heavy. Generous whitespace, zero divider lines, soft diffused shadows, and album artwork as the hero keep the interface out of the way of the music.

The aesthetic pairs deep obsidian (`#0B0B0F`) and elevated charcoal surfaces (`#15151B`, `#1E1E26`) with suspended frosted glass navigation and a single restrained accent—soft coral (`#FF6B5E`)—reserved strictly for primary playback, progress indicators, active navigation, active toggles, and the live equaliser.

## Colors

- **Obsidian & Surfaces:** `#0B0B0F` background, `#15151B` raised surface, and `#1E1E26` selected or pressed surface. Never use pure `#000000`.
- **Text Hierarchy:** Primary `#F5F5F7`, secondary `#9A9AA5`, tertiary `#5C5C66` (used for timestamps, rank numbers, inactive icons, and small-caps section labels).
- **Single Accent (Soft Coral `#FF6B5E`):** Used exclusively for the main play button, progress bars, active nav indicator, active toggles, and the "now playing" equaliser. Everything else stays neutral.
- **Offline Mint (`#5BE3B0`):** Reserved strictly for downloaded / offline states and download progress rings.
- **Mood Glow:** Player screens take one large, very soft blurred colour glow (~15% opacity) behind the album artwork, fading smoothly into obsidian. No neon, no gradient text, and no decorative glow spots.

```yaml
colors:
  obsidian: "#0B0B0F"
  surface-raised: "#15151B"
  surface-selected: "#1E1E26"
  on-surface: "#F5F5F7"
  on-surface-secondary: "#9A9AA5"
  on-surface-tertiary: "#82828D"
  icon-inactive: "#5C5C66"
  primary: "#FF6B5E"
  on-primary: "#0B0B0F"
  coral-container: "#410002"
  mint: "#5BE3B0"
  on-mint: "#0B0B0F"
  mint-container: "#003827"
  white-action: "#FFFFFF"
  on-white-action: "#0B0B0F"
  tint-violet: "#7C5CFF"
  tint-violet-bg: "#231B42"
  tint-amber: "#F59E0B"
  tint-amber-bg: "#3A280A"
  tint-teal: "#14B8A6"
  tint-teal-bg: "#0B2F2B"
  tint-crimson: "#EF4444"
  tint-crimson-bg: "#3B1414"
  tint-peach: "#FB923C"
  tint-peach-bg: "#3B2110"
  tint-rose: "#F43F5E"
  tint-rose-bg: "#3B121B"
  tint-sage: "#4ADE80"
  tint-sage-bg: "#133320"
  tint-saffron: "#EAB308"
  tint-saffron-bg: "#362B0A"
```

## Typography

**Inter** is used across the entire product for crisp legibility on OLED displays. Text is left-aligned everywhere except the hero of the Mix detail page and empty states. Timestamps and counts use `tabular-nums`.

All icons are inline `<svg>` rounded line icons (`24px`, `stroke-width: 1.75`, `stroke-linecap: round`, `stroke-linejoin: round`). Do not load or use Material Symbols or emoji as icons.

```yaml
typography:
  screen-title:
    fontFamily: "Inter"
    fontSize: 32px
    fontWeight: 700
    lineHeight: 40px
    letterSpacing: -0.5px
  player-title:
    fontFamily: "Inter"
    fontSize: 26px
    fontWeight: 700
    lineHeight: 32px
    letterSpacing: -0.3px
  lyrics-line:
    fontFamily: "Inter"
    fontSize: 24px
    fontWeight: 600
    lineHeight: 34px
    letterSpacing: -0.2px
  section-title:
    fontFamily: "Inter"
    fontSize: 20px
    fontWeight: 600
    lineHeight: 28px
    letterSpacing: -0.1px
  song-title:
    fontFamily: "Inter"
    fontSize: 16px
    fontWeight: 500
    lineHeight: 22px
    letterSpacing: 0px
  body-md:
    fontFamily: "Inter"
    fontSize: 14px
    fontWeight: 400
    lineHeight: 20px
    letterSpacing: 0px
  tile-title:
    fontFamily: "Inter"
    fontSize: 14px
    fontWeight: 500
    lineHeight: 18px
    letterSpacing: 0px
  label-caps:
    fontFamily: "Inter"
    fontSize: 12px
    fontWeight: 600
    lineHeight: 16px
    letterSpacing: 1.5px
  caption-sm:
    fontFamily: "Inter"
    fontSize: 12px
    fontWeight: 400
    lineHeight: 16px
    letterSpacing: 0px
```

## Layout & Spacing

Built on a strict **8pt grid** for a `390×844` mobile frame with `20px` side margins, `32px` between vertical sections, and `12px` between cards in a horizontal row. Horizontal carousels start at the `20px` margin and bleed off the right edge so the next card peeks in.

Every scrolling screen includes generous bottom padding (`164px`+) so the last item clears the floating mini player and navigation pill completely.

```yaml
spacing:
  xs: 4px
  sm: 8px
  row-gap: 12px
  md: 16px
  page-margin: 20px
  lg: 24px
  section: 32px
```

## Elevation & Depth

No divider lines anywhere; generous negative space separates rows and sections. Depth comes from two restrained techniques:

- **Soft Ambient Shadows:** Large, low-opacity blurred shadows (`0 20px 50px rgba(0, 0, 0, 0.55)`) instead of borders on hero artwork and cards.
- **Suspended Glass Chrome:** Floating navigation, mini player, and top glass controls never touch screen edges. They use `#15151B` at `70%` opacity (`rgba(21, 21, 27, 0.70)`), `backdrop-filter: blur(30px)`, and a `1px` hairline border of white at `6%` (`rgba(255, 255, 255, 0.06)`).

## Shapes

Corner radii follow a nested hierarchy: `28px` top corners on modal sheets, `24px` on hero cards and Now Playing artwork, `20px` on standard cards and genre tiles, `14px` on list thumbnails and compact tiles, and `9999px` on pills, toggles, and circular icon buttons.

```yaml
rounded:
  sm: 8px
  thumb: 14px
  card: 20px
  hero: 24px
  sheet: 28px
  full: 9999px
```

## Motion & Micro-interaction

Interactions feel calm and immediate. Button presses and toggle switches respond in `120ms` with `ease-out`; bottom sheets and player transitions decelerate smoothly over `260ms`. The live equaliser bars animate subtly on the currently playing track only.

```yaml
motion:
  state-change:
    duration: 120ms
    delay: 0ms
    timingFunction: ease-out
  surface-enter:
    duration: 260ms
    delay: 0ms
    timingFunction: cubic-bezier(0.2, 0, 0, 1)
  surface-exit:
    duration: 180ms
    delay: 0ms
    timingFunction: cubic-bezier(0.3, 0, 1, 1)
```

## Voice & Content Strategy

Copy is calm, direct, and lowercase-friendly in sentence case ("Good afternoon", "Jump back in", "Your top songs"). Section eyebrows use uppercase small caps with `1.5px` letter spacing ("MADE FOR YOU", "NEXT UP", "PLAYBACK"). Actions use clear verbs ("Create playlist", "Sign in to sync", "Send feedback").

## Components

Component implementations live as individual HTML sticker sheet files in
`components/`. Each file contains the canonical, styled HTML components with
`<!-- COMPONENT: name -->` comment markers. Read each file before use.

- **Button** → `@components/button.html` — `button-primary`, `button-icon`, `button-with-icon`
- **Card** → `@components/card.html` — `card-elevated`, `card-action`, `card-interactive`, `card-interactive-2`
- **List** → `@components/list.html` — `list-single`, `list-two-line`, `list-leading-icon`, `list-trailing-action`, `list-interactive`, `list-interactive-2`
- **Toggle** → `@components/toggle.html` — `toggle-standard`, `toggle-label`, `toggle-description`
- **Typography** → `@components/typography.html` — `typography-display`, `typography-body`, `typography-label`
