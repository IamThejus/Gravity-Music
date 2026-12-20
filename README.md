# Gravity Music

[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)
[![Platform](https://img.shields.io/badge/platform-Android%20%7C%20Windows%20%7C%20Linux-blue)](#download)
[![Built with Flutter](https://img.shields.io/badge/built%20with-Flutter-02569B?logo=flutter)](https://flutter.dev)

A free and open-source music player with a calm, focused dark design, personalized on-device discovery, community picks, and playlists — built with Flutter and streaming from YouTube. Runs on Android (primary target) and Linux/Windows desktop.

**No ads. No trackers. No accounts. No paywalls.** Every feature is available to everyone, forever — there is no paid tier and nothing is held back. Personalization (mixes, recommendations, taste profile) is computed entirely **on your device**; your listening history never leaves it. Cloud sync is optional and opt-in; if you turn it on, your synced playlists and liked songs also feed anonymous, combined community picks, which you can switch off in Settings → Privacy. Beyond that, the app sends only an anonymous usage heartbeat (a random ID, platform, and app version) and, if you choose to write one, feedback. All of it is documented in [Privacy & Anonymous Usage Stats](#privacy--anonymous-usage-stats).

> **Note:** Gravity Music is a non-commercial, open-source client for educational and personal use. It hosts no audio and is not affiliated with YouTube, Google, Spotify, or Apple. See the [Disclaimer](#disclaimer) before using it.

<img src="media/banner.png" alt="Gravity Music Banner" />

## Screenshots

<table>
  <tr>
    <td><img src="media/home_screen.jpeg" width="250"/></td>
    <td><img src="media/search_screen.jpeg" width="250"/></td>
    <td><img src="media/library_screen.jpeg" width="250"/></td>
  </tr>
  <tr>
    <td align="center"><b>Home</b></td>
    <td align="center"><b>Search</b></td>
    <td align="center"><b>Library</b></td>
  </tr>
  <tr>
    <td><img src="media/now_playing.jpeg" width="250"/></td>
    <td><img src="media/playlist_screen.jpeg" width="250"/></td>
    <td><img src="media/queue_screen.jpeg" width="250"/></td>
  </tr>
  <tr>
    <td align="center"><b>Now Playing</b></td>
    <td align="center"><b>Playlist</b></td>
    <td align="center"><b>Queue</b></td>
  </tr>
</table>

### Android Auto

<table>
  <tr>
    <td><img src="media/andriod_auto(in car).png" width="400"/></td>
    <td><img src="media/andrio_auto(Playlists).png" width="250"/></td>
    <td><img src="media/andriod_auto(Map view).png" width="250"/></td>
  </tr>
  <tr>
    <td align="center"><b>In-car display</b></td>
    <td align="center"><b>Browse Playlists</b></td>
    <td align="center"><b>Map View</b></td>
  </tr>
</table>

### Desktop (Linux)

<table>
  <tr>
    <td><img src="media/Gnome(Manjro)(Wayland) App.png" width="500"/></td>
    <td><img src="media/Gnome(Manjro)(Wayland) PlayBar.png" width="500"/></td>
  </tr>
  <tr>
    <td align="center"><b>App</b></td>
    <td align="center"><b>System Media Controls (MPRIS)</b></td>
  </tr>
</table>

## Download

Grab the latest build for your platform from the [**Releases**](https://github.com/IamThejus/Gravity-Music/releases/latest) page:

| Platform | Package |
|----------|---------|
| **Android** | `.apk` (sideload) |
| **Windows** | `.exe` installer (also available as `.msix`) |
| **Linux** | `.deb` / `.rpm` |

> Builds are signed with a debug / self-signed certificate (not the Play Store or Microsoft Store), so your OS shows a first-run warning — this is expected for a sideloaded, open-source app. On **Windows** choose **More info → Run anyway**; on **Android** allow installs from your browser or file manager.

## Features

- **Calm dark design** — near-black screens, solid cards and a single coral accent, with a floating mini-player and navigation dock
- **Now Playing glow** — the player's background picks up a soft glow from the current track's artwork
- **Home** — recently played, **Your Top Songs** and **Rediscover** (forgotten favourites, rotated daily), personalized "Mixes" generated on-device from your listening history (Artist Mixes, Discovery, Repeat Rewind, Throwbacks, Favorites), **Popular on Gravity**, and your playlists
- **Community picks** — "Popular on Gravity" on Home, "More like this" in the queue, and a few community suggestions mixed into up next, all drawn from songs Gravity listeners keep in their playlists (see [Community recommendations](#community-recommendations))
- **Search** — find songs, artists, and genres on YouTube Music, plus **album results**: open an album for its full tracklist, artwork and metadata, then play or shuffle it like any playlist
- **Library** — liked songs, custom playlists, and offline downloads
- **Offline playlists** — download an entire playlist for offline listening while you keep using the app, with progress and completion badges on the playlist tile. If you close the app halfway, it carries on the next time you open it
- **Playlist import** — import playlists from **YouTube / YouTube Music, Spotify, or Apple Music** links, running in the background while you keep listening. YouTube links import *exactly* (real video IDs, nothing guessed); Spotify and Apple tracks are matched by search
- **Now Playing** — full-screen player with synced lyrics (current line highlighted), an Up next sheet that also shows what you've already played, shuffle/loop, sleep timer, and streaming quality toggle
- **Background playback** — lock-screen and notification controls with high-resolution artwork, loudness normalization, an adjustable buffer size on Android (load up to 2 minutes ahead on patchy connections), and session restore across app restarts
- **Podcast Mode** — follow shows, save and download episodes, resume where you left off, and set playback speed; switch it on in Settings → Podcasts
- **Android Auto** — browse and play your playlists from the car
- **Desktop experience** — sidebar layout, a persistent now-playing bar with a volume slider, and full keyboard shortcuts (see below)
- **Offline-friendly caching** — resolved stream URLs, song downloads, home/playlist/album data are cached locally
- **Cloud sync (optional)** — sign in with Google to back up and sync your liked songs and playlists across devices via Supabase; the app remains fully offline and account-free unless you opt in. Signed-in libraries also count towards the anonymous community picks, unless you switch that off ([details](#community-recommendations))
- **Feedback and reports** — send an idea or bug from Settings → Send feedback, or tap Report when a song won't play, no account needed ([what it sends](#feedback))
- **Service messages and notifications** — a card on Home when something is broken or fixed, and optional Android notifications for those and for new versions ([how it works](#service-messages-and-notifications))

## Privacy & Anonymous Usage Stats

Gravity Music collects **no personal data** unless you choose to send it (a name in the feedback form). There are no analytics SDKs, no trackers, and no account requirement. Personalization runs entirely on your device, and your listening history is never uploaded.

To power the two public counters on the website (🎧 *listening now* / 📱 *installations*), the app sends a tiny anonymous **heartbeat** to a self-hosted [Cloudflare Worker](https://workers.cloudflare.com/) — **only while music is actually playing**, once per minute. Nothing is sent on app open, browsing, searching, or while paused.

Each heartbeat contains exactly three fields:

| Field | Example | Why |
|---|---|---|
| `installation_id` | random UUID v4 | counts each install once — generated on-device from secure random, tied to nothing |
| `platform` | `android` | per-platform counts |
| `app_version` | `1.4.0` | version adoption |

**What the heartbeat never collects:** songs, artists, playlists, listening or search history, user identity, emails, device identifiers (Android ID, IMEI, MAC address, advertising ID, serial number), or location. IP addresses are not persisted. The random ID cannot be traced back to you or your device — it isn't derived from anything — and clearing the app's data simply generates a new one.

The backend stores only: the anonymous ID, platform, app version, and first-seen / last-heartbeat timestamps. The entire client implementation is ~150 lines of open, auditable code: [`lib/services/heartbeat_service.dart`](lib/services/heartbeat_service.dart).

### Community recommendations

This applies **only if you sign in for cloud sync**. Without an account, nothing about your library leaves your device; you still see the community picks, you just don't add to them.

If you are signed in, the playlists and liked songs you already sync are included in a nightly summary that powers "Popular on Gravity", "More like this" and part of up next. It is on by default, the app tells you once when it starts, and you can switch it off at any time in **Settings → Privacy → Contribute to community recommendations**. Switching it off removes your library from the next nightly rebuild, within 24 hours.

How your library is protected:

- **Only combined totals are published.** The app can ask for two things: a list of popular songs, and songs that go well with a given song. Both return song names, artists and artwork only. No user IDs, no account details, no play counts and no per-song numbers are ever returned.
- **Minimum crowd sizes.** A song counts as popular only when at least **5** different listeners have it. Two songs are linked as "goes well together" only when at least **3** different listeners keep both in the same playlist. A song that only you have never appears.
- **Your listening history is not used.** Play counts, search history and what you are playing stay on your device. Only the playlists and likes you chose to sync are counted.
- **The raw data stays locked away.** The summaries live in a private database schema that the app cannot read directly, and your own synced rows remain readable only by you (row-level security).

The full definition is public and auditable: the "Community recommendations" section of [`supabase/schema.sql`](supabase/schema.sql) and [`lib/services/cloud/community_service.dart`](lib/services/cloud/community_service.dart).

### Feedback

**Settings → Send feedback**, and **Report** on a song that won't play, work without an account. Nothing is sent until you press Send, and each submission contains exactly:

| Field | Why |
|---|---|
| `name` | the name you type, shown alongside your message. Any name works; it isn't linked to an account and there's no way to reply to it |
| `category` | idea, bug or other |
| `message` | what you wrote |
| `installation_id` | the same random ID as the heartbeat, so several reports from one install can be read together |
| `app_version`, `platform` | so a bug can be matched to a build |
| `logs` | **only if "Include recent app activity" is on**: the app's last steps, to help find the problem |

"Include recent app activity" is on by default, and you can switch it off before sending. Tap **View** to read exactly what would be sent. It lists steps with times, such as `21:04:12  Opened Search` or `21:04:20  Main source: link refused (403)`, and covers the last five minutes or the last 100 steps, whichever is more. It stays on your device until you send it. Steps from up to an hour before the app was closed are kept too, so you can still report a problem after restarting. It is deleted from the server after 30 days. Code: [`lib/services/activity_log.dart`](lib/services/activity_log.dart).

It never includes your listening history, what's playing, song names, searches, video IDs, links or your account. Submissions go to a table the app can only add to: the public key can't read anyone's feedback back, and each install is limited to 5 submissions an hour. Only the maintainer reads them. Code: [`lib/services/cloud/feedback_service.dart`](lib/services/cloud/feedback_service.dart).

### Service messages and notifications

When the app opens, it downloads one small public file from the project website, [`status.json`](docs/status.json), to see if there is a message to show on Home. On Android, the app checks that file and the latest release on GitHub every few hours while it is closed, but only if notifications for them are on in **Settings → Notifications**.

These are ordinary downloads of public files. There is no push service and no device token, and nothing about you is added to the request. As with any website, GitHub (which hosts both) sees the IP address the request comes from. Code: [`lib/services/status_service.dart`](lib/services/status_service.dart) and [`Notices.kt`](android/app/src/main/kotlin/com/iamthejus/gravitymusic/Notices.kt).

## Keyboard Shortcuts (desktop)

Shortcuts work on every screen. They're automatically disabled while you're typing in the search field, so `Space` still types a space.

| Key | Action |
|-----|--------|
| `Space` | Play / pause |
| `←` / `→` | Seek backward / forward 10s |
| `Ctrl` + `←` / `→` | Previous / next track |
| `↑` / `↓` | Volume up / down |
| `M` | Mute toggle |
| `L` | Like current track |
| `S` / `R` | Shuffle / repeat |
| `Ctrl` + `F` | Jump to search |
| `Esc` | Close lyrics, or go back |

## Tech Stack

- [Flutter](https://flutter.dev) (Dart) — Android primary; Linux/Windows desktop via media_kit
- [GetX](https://pub.dev/packages/get) — state management
- [audio_service](https://pub.dev/packages/audio_service) + [just_audio](https://pub.dev/packages/just_audio) — background playback, lock-screen/notification integration
- [just_audio_media_kit](https://pub.dev/packages/just_audio_media_kit) + [audio_service_mpris](https://pub.dev/packages/audio_service_mpris) — Linux/Windows audio backend and MPRIS system media integration
- [youtube_explode_dart](https://pub.dev/packages/youtube_explode_dart) — YouTube stream resolution
- YouTube Music `youtubei` API (on-device) — search, recommendations, radio/mixes with no external server
- [Hive](https://pub.dev/packages/hive) — local persistence (settings, cache, library, downloads, listening history)
- [palette_generator](https://pub.dev/packages/palette_generator) — dynamic color extraction from album art
- [lrclib.net](https://lrclib.net) — synced lyrics
- [supabase_flutter](https://pub.dev/packages/supabase_flutter) + [google_sign_in](https://pub.dev/packages/google_sign_in) — optional cloud sync and Google authentication
- [Cloudflare Workers](https://workers.cloudflare.com) — anonymous listener/installation counters for the website (random ID + platform + version only; see [Privacy & Anonymous Usage Stats](#privacy--anonymous-usage-stats))

## Getting Started

```bash
flutter pub get           # install dependencies
flutter run               # run on a connected Android device/emulator
flutter run -d linux      # run on Linux desktop
flutter run -d windows    # run on Windows desktop
flutter analyze           # static analysis
flutter test              # run the test suite
flutter build apk         # build a release APK
flutter build windows     # build the Windows release runner
```

## Architecture

**All backend logic runs on-device** — search, recommendations, and mixes call YouTube Music's `youtubei` endpoints directly from the client; there is no Gravity Music server in between.

The playback stack is split into focused layers:

- **`MyAudioHandler`** — `audio_service`-facing layer (notification/lock-screen/MPRIS contract) and command bus for all playback operations
- **`PlaybackEngine`** — owns the `just_audio` player, playback state machine, loudness normalization, auto-advance
- **`QueueManager`** — pure-Dart queue navigation (shuffle, loop, prev/next)
- **`AutoplayOrchestrator`** — predictive queue refill via taste-profile-reranked recommendations
- **`PlayerController`** — GetX controller exposing playback state to the UI, session save/restore, likes, search history, sleep timer; records every play to `ListeningHistoryService`
- **`LyricsController`** — fetches and syncs lyrics from lrclib.net

Personalization:
- **`ListeningHistoryService`** — per-track play counts and timestamps powering the home mixes
- **`TasteProfile`** — on-device artist-affinity model (liked songs + play history) used to re-rank "up next" candidates
- **`MixesService`** / **`PersonalizedMixesService`** — generate "Made For You" mixes entirely on-device; new users get a seeded Discovery Mix so home is never empty

Stream URLs resolve cache-first: downloaded file (`file://`) → cached URL → fresh fetch via an isolate, modeled by `HMStreamingData`.

## Publishing a service message

Edit [`docs/status.json`](docs/status.json) and push it to `main`. No release is needed. Everyone on 3.0.1 or newer sees it on Home the next time they open the app, about 10 minutes after the push at the earliest. `{}` means no message.

```json
{
  "id": "2026-12-17-playback",
  "type": "issue",
  "title": "Some songs aren't playing",
  "message": "YouTube changed something on its side. We're working on a fix.",
  "notify": true,
  "updated": "2026-12-17T21:30:00+05:30",
  "until": "2026-12-20"
}
```

| Field | |
|---|---|
| `id` | required. **Change it for every new message.** People who closed or were notified about a message won't see that `id` again |
| `type` | `issue`, `maintenance`, `fixed` or `info`. Sets the icon |
| `title`, `message` | required. Up to 60 and 240 characters |
| `notify` | `true` also sends an Android notification, within about 4 hours or longer if the phone is asleep. Leave it out for small things |
| `updated` | optional, with a time zone. Shown as "Updated 10 minutes ago" |
| `until` | optional. The last day to show it |
| `minVersion`, `maxVersion` | optional. Show it only on these app versions, for example `"maxVersion": "3.0.1"` when 3.0.2 has the fix |

When it's over, publish a `fixed` message with a new `id`, or put `{}` back. Run `python tool/check_status.py` before pushing; CI runs it too and fails on a mistake.

**Release notes** appear in the app's update screen, so write them for listeners. Put a short bold heading on its own line and one or two plain sentences under it. Add `<!-- important -->` anywhere for a release nobody should skip: the app then leads with the first heading and removes "Skip this version". GitHub hides that comment.

## Contributing

Contributions are welcome — issues, feature ideas, and pull requests all help.

1. Fork the repo and create a branch off `main`
2. Run `flutter analyze` and `flutter test` before opening a PR
3. Match the surrounding code style; most files carry a header comment explaining *why* they're structured the way they are — worth reading before changing one

If you're unsure whether an idea fits, open an issue first and let's talk it through. Bug reports are just as valuable as code: please include your platform, app version, and steps to reproduce.

## License

The **source code** is released under the [MIT License](LICENSE) — free to use, modify, and redistribute. If you build something on top of it, a link back is appreciated but not required.

Note that the MIT license applies to this repository's code, not to the music it plays. The app itself is distributed free of charge and is **not intended for monetization or resale** — see the disclaimer below.

## Disclaimer

**Gravity Music is a non-commercial, open-source client published for educational and personal use.** It is provided free of charge, contains no advertising, and is not monetized in any way.

**No affiliation.** This project is not affiliated with, endorsed by, sponsored by, or in any way officially connected to YouTube, Google LLC, Spotify AB, Apple Inc., or any record label, artist, publisher, or rights holder. All product names, logos, trademarks, and brands are the property of their respective owners and are used here for identification purposes only.

**No hosting, no storage, no redistribution.** This repository contains **source code only**. There is no Gravity Music server, catalogue, index, or content library — nothing is hosted or distributed by this project. The app runs entirely on the end user's own device and plays media served directly by third-party platforms in real time, the same way a web browser does. Stream resolution uses YouTube's own endpoints via [`youtube_explode_dart`](https://pub.dev/packages/youtube_explode_dart); no audio passes through any infrastructure controlled by this project.

**Playlist import** reads only the **public metadata** (track title and artist name) of a link the user supplies, then searches YouTube for a match. No audio is copied, transferred, converted, or extracted from Spotify or Apple Music, and no DRM is circumvented.

**User responsibility.** Anyone who builds, installs, or runs this software does so at their own risk and is solely responsible for complying with the terms of any service they access through it — including [YouTube's Terms of Service](https://www.youtube.com/t/terms) — and with the copyright law of their jurisdiction. Downloading or retaining copyrighted material without the rights holder's permission may be unlawful where you live. The author accepts no liability for any misuse of this software or for any consequences arising from its use.

**Rights holders.** If you are a copyright owner or an authorized representative and believe this project infringes your rights, please [open an issue](https://github.com/IamThejus/Gravity-Music/issues) or contact the maintainer through GitHub. Good-faith requests are reviewed and actioned promptly.

**No warranty.** This software is provided "as is", without warranty of any kind, express or implied, as set out in the [MIT License](LICENSE).
