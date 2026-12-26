# Overture

Live, spatial, 6K wallpapers for every display, and a lock screen built around your music.

## What it does

- **Wallpapers.** A library of 78 live scenes in five collections, drawn by the GPU at each display's own resolution, with favorites and search. Add your own photos (up to 8K) and videos. Photos with a clear subject are split into layers and become spatial. They shift with the pointer and with the angle of a MacBook's lid.
- **Lock screen.** A clock cut from Liquid Glass, the song that is playing, and weather, battery and accessories. Click the cover to grow it to the whole screen.
- **Players.** A Dynamic Island on every display, hanging from the notch or floating as a pill where there is none, a tab that grows out of the Dock, the song in the menu bar, and a floating player with large art, lyrics or a compact card. Several apps can play at once, and each gets its own controls.
- **Search.** Finds songs in your library and all of Apple Music, and plays them. ⌃⌥M opens it from anywhere.
- **Live background.** The song's music video, or the album's animated cover, or else the cover art.
- **Lyrics.** They light up word by word, with real timings where LRCLIB has them.
- **Sound.** Waveforms and a glow that follow the real sound, a five-band equalizer for the music player only, and a menu to switch output.
- **Displays.** One wallpaper everywhere or one each. Displays can come and go at any time.

## Install

    curl -fsSL https://raw.githubusercontent.com/Pallepadehat/Overture/main/install.sh | bash

Needs macOS 26 or later. Overture keeps itself up to date with [Sparkle](https://sparkle-project.org); turn that off under About in its settings.

## Build

    brew install xcodegen
    xcodegen
    open Overture.xcodeproj

Needs macOS 26 and Xcode 26 or later. Set your own `DEVELOPMENT_TEAM` in `project.yml`.
A stable signature matters: macOS ties the Automation and audio permissions to it.

Debug builds take `--settings <section>`, `--preview`, `--art`, `--no-art`, `--then-art`, `--as-locked` and `--import <file>`. `--library <collection>` opens the library and `--setup [0-2]` setup, as on a new Mac. For the players: `--demo`, `--floating art|compact`, `--width <points>`, `--lyrics`, `--queue`, `--search <text>`, `--island`, `--announce`, `--notch`, `--dock`, `--dock-search`, `--menu` and `--find`. `--updater` turns on updates, which debug builds leave off. With any of these, settings are not saved.

## How it is put together

| Folder | What is in it |
| --- | --- |
| `Sources/Wallpaper` | Scenes (Metal), image, video and spatial surfaces, desktop windows, power handling |
| `Sources/Music` | Players over AppleScript, other apps, search, lyrics, sound levels, equalizer |
| `Sources/Player` | The island, Dock, menu bar and floating players, and what they share |
| `Sources/Lock` | The lock screen's windows and views, and choosing the macOS wallpaper |
| `WallpaperExtension` | Shows Overture's picture inside the macOS wallpaper, adapted from Phosphene (see `THIRD_PARTY_NOTICES.md`) |
| `Sources/Library` | The wallpaper library |
| `Sources/Setup` | The questions a new Mac is asked |
| `Sources/Settings` | The settings window |

## Good to know

- Drawing on the lock screen uses private WindowServer calls, because macOS has no public way. They are looked up at runtime, so if an update removes them the normal lock screen appears. It also means the app can't go on the Mac App Store.
- Apple's public search only offers 30-second video clips. For whole videos, put `Artist - Title.mp4` files in `~/Movies/Overture`.
- The animated covers are read from Apple Music's web page, which has no official API and may change.
- The login screen is one solid window, so nothing fits between its wallpaper and the password field. Overture therefore becomes the macOS wallpaper while it runs: a small extension (`WallpaperExtension`) shows a live layer from the app. Your own wallpaper, Aerials included, is put back when Overture quits. After a crash it is put back the next time Overture quits normally.
- macOS's own large clock is switched off while Overture's clock is on, also on the screen saver, and put back the same way.
- Music has no public command to play a song that isn't in the library. Overture hands it the song's store id the way Siri does, with a private call, so Music never has to come to the front.
- What other apps play, and exactly which Apple Music song is on, is read with a private framework, through a small `osascript` helper.

## Making a release

1. Raise `MARKETING_VERSION` in `project.yml` and add a section for it to `CHANGELOG.md`, and merge both to `main`.
2. On `main`, run `./scripts/release.sh --without-notarizing`, or without the option if you have a Developer ID certificate. `--dry-run` makes everything but publishes nothing.

The script tests, builds, signs the appcast and publishes a GitHub release. Overture reads `appcast.xml` from the latest one.

The appcast is signed with a key called `Overture` in the maintainer's keychain. **Back it up**, because copies already out there only accept updates signed with it. Keep the file in a password manager and never commit it:

    build/release/SourcePackages/artifacts/sparkle/Sparkle/bin/generate_keys --account Overture -x overture-sparkle-key.txt
