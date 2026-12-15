# VoxelPulse

A music-reactive live wallpaper for macOS, with word-by-word synced lyrics
from Apple Music, spread across all of your displays.

- **New in 2.0: Article lyrics.** Each lyric line appears inside a huge,
  tilted page of magazine text, and a yellow highlighter sweeps across each
  word as it's sung, like a highlighted article in a video explainer.
- **17 scenes rendered in Metal**: seven voxel worlds (Neon Avenue, Pulse
  Terrain, Spectrum Field, Bass Tunnel, Resonance Orb, Voxel Rain and the new
  **Ripple Planet**), the new **Kaleidoscope** and **Vortex**, and eight
  atmospheric backdrops made for lyrics (**Aura**, **Silk**, **Liquid**, **Bokeh Lights**, **Aurora**, **Waves**, **Nebula**, and **Album Glow**, which turns the song's cover art into the background).
- **Reacts to everything your Mac plays**: Apple Music, Spotify, YouTube,
  anything. A Core Audio system tap analyses it on-device into 32 bands,
  bass/mid/treble and beats. Nothing is recorded.
- **Synced lyrics from Apple Music**: VoxelPulse reads the current song and
  playback position from the Music app, then fetches time-synced lyrics from
  [LRCLIB](https://lrclib.net). The style picker focuses on nine distinct
  looks: Spotlight, Streak, Wave, Neon, Cinematic, Karaoke, Gradient, Stars
  and Article.
  Older saved style preferences are safely mapped to the closest retained layout.
- **Lyric colours**: pick one of 12 colours, or **Album Artwork** to take the
  colours from the song's cover.
- **Edge glow**: light flows around the edges of each screen in the lyric
  colours, breathing with the music. Brightness, width, speed and sparkles are
  adjustable.
- **Floating lyrics**: show lyrics on the desktop behind your windows, or
  floating above everything (clicks pass through).
- **Import your own lyrics**: an `.lrc` file (timed) or `.txt` file for the song
  that's playing. Imported lyrics are always used first for that song.
- **Multi-display**: each display picks its own lyric style. By default the
  main display gets Spotlight and the others get Karaoke. Backgrounds can
  be the same on every display, different per display, or one scene spanning
  all of them.
- Lives in the menu bar. Pauses when a full-screen app covers the desktop,
  when the screens sleep, and optionally on battery.

## Build & run (macOS 14.4+)

You need Xcode or the Command Line Tools (`xcode-select --install`).

```bash
cd VoxelPulse
./build.sh
open build/VoxelPulse.app
```

A cube icon appears in the menu bar. Drag `build/VoxelPulse.app` to
`/Applications` and turn on **Open at Login** if you want it to start with your Mac.

## Updating from inside the app

Use **Updates › Check for Updates…** in the menu bar (it also checks on its own
every 6 hours). When a new version exists, the app shows what's new and offers
**Install and Relaunch**. It downloads the new build, checks its Ed25519
signature against the key built into the app, swaps itself and restarts.

How new versions are made (one-time setup):

1. Put this folder in a **public** GitHub repository (the app downloads releases without logging in).
2. On a Mac, run `swift scripts/generate-update-key.swift`.
   - Put the **public** key and `owner/repo` in `release.config`.
   - Add the **private** key as the repository secret `UPDATE_PRIVATE_KEY`
     (Settings › Secrets and variables › Actions). Never commit it.
3. Build once with `./build.sh` and use that app. From then on it updates itself.

To publish a new version, change the number in `VERSION` (e.g. `1.0.1`) and push
to `main`. GitHub Actions builds the app on a Mac, signs it and publishes the release.

## Permissions macOS will ask for

| Prompt | Why |
| --- | --- |
| **System Audio Recording** | To react to the music (Privacy & Security › Screen & System Audio Recording) |
| **Control "Music"** | To read the song and playback position for the lyrics (Privacy & Security › Automation) |
| Microphone | Only if you pick Microphone as the audio source |

## Lyrics in sync

- **Tap to Sync** (menu, Settings, or ⌃⌥T anywhere): press it the moment you hear a line start.
  VoxelPulse lines the lyrics up and remembers it for that song.
- Bluetooth headphones, AirPods and AirPlay play the sound late; VoxelPulse reads the delay
  from macOS and shifts the lyrics to match (turn off under Advanced › Lyrics).

## Screens

One tap under **Screens** (menu or Settings):

| Preset | What you get |
|---|---|
| One Screen | Lyrics and visuals on the main screen only |
| Duo | Main: one big word at a time · other: the whole line |
| Visuals + Lyrics | Main: visuals only · other: karaoke |
| Panorama | One background across both screens, lyrics on each |
| Mirror | The same thing everywhere |

## Settings window

Choose **Settings…** (⌘,) in the menu-bar icon, or press ⌃⌥, anywhere. It opens on a simple
page (background, lyrics, colour, size, Tap to Sync, screens). **Advanced Settings…** has every
option, in tabs:

- **Look:** scene, auto-change, palette, layout over several displays.
- **Lyrics:** style per display, random style per song, colours, font, size, position,
  desktop or floating, next-line preview, hide while paused, **sync slider**, search again, import.
- **Sound:** audio source, sensitivity, reactivity.
- **Edge Glow:** brightness, width, speed, sparkles.
- **Performance:** resolution, frame rate, energy saver, battery pause.
- **General:** open at login, keyboard shortcuts, permissions, updates.

## Keyboard shortcuts (work in any app)

| Keys | Action |
|---|---|
| ⌃⌥ → / ⌃⌥ ← | Next / previous scene |
| ⌃⌥ L | Show or hide lyrics |
| ⌃⌥ S | Next lyric style |
| ⌃⌥ ] / ⌃⌥ [ | Lyrics earlier / later (0.1 s) |
| ⌃⌥ P | Pause the wallpaper |
| ⌃⌥ , | Settings |
| ⌃⌥ T | Tap to Sync |
| ⌃⌥ Space | Play / pause the music |
| ⌃⌥ N / ⌃⌥ B | Next / previous song |

## Tips

- **Lyrics › Show Lyrics Earlier/Later** nudges the timing in 0.1 s steps.
- **Lyrics › *display name*** picks that display's style.
- **Lyrics › Lyric Colours › Album Artwork** matches the text and edge glow to each song's cover.
- **Edge Glow** sets the glow's brightness, width, speed and sparkles; choose **Off** to hide it.
- **Display Setup › Span One Scene Across Displays** draws one continuous world over every screen.
- The smooth scenes (Aura, Silk, Liquid, Bokeh Lights, Aurora) suit lyrics best; voxel scenes darken slightly while lyrics are shown.

## Privacy

Audio analysis stays on your Mac. To find lyrics, the song's title, artist,
album and length are sent to lrclib.net. Turn off **Show Lyrics** to stop that.

## Limits

- Lyrics need Apple Music (or Spotify) playing in its desktop app. Music
  playing in a browser still drives the visuals, but there are no lyrics for it.
- LRCLIB timings are per line. Unless a song has word-level timings, VoxelPulse
  estimates word timing within each line.
- If a song has no synced lyrics, the lyrics stored in your Music library are
  spread across the song, so their timing is only approximate.
- No lock-screen mode.
