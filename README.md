# Overture

Live, spatial, 6K wallpapers for every display, and a lock screen built around your music.

## What it does

- **Wallpapers.** Ten scenes drawn by the GPU at each display's own resolution, plus your own photos (up to 8K) and videos. Photos with a clear subject are split into layers and become spatial. They shift with the pointer and with the angle of a MacBook's lid.
- **Lock screen.** A clock cut from Liquid Glass, the song that is playing in Spotify or Apple Music, and weather, battery and accessories. Click the cover to grow it to the whole screen.
- **Live background.** The song's music video, or the album's animated cover, or else the cover art.
- **Lyrics.** They light up word by word, with real timings where LRCLIB has them.
- **Equalizer.** Five bands, applied to the music player only.
- **Displays.** One wallpaper everywhere or one each. Displays can come and go at any time.

## Build

    brew install xcodegen
    xcodegen
    open Overture.xcodeproj

Needs macOS 26 and Xcode 26 or later. Set your own `DEVELOPMENT_TEAM` in `project.yml`.
A stable signature matters: macOS ties the Automation and audio permissions to it.

Debug builds take `--settings <section>`, `--preview`, `--art`, `--no-art`, `--then-art` and `--import <file>`.

## How it is put together

| Folder | What is in it |
| --- | --- |
| `Sources/Wallpaper` | Scenes (Metal), image, video and spatial surfaces, desktop windows, power handling |
| `Sources/Music` | Players over AppleScript, lyrics, catalogue lookups, equalizer |
| `Sources/Lock` | The lock screen's windows and views |
| `Sources/Settings` | The settings window |

## Good to know

- Drawing on the lock screen uses private WindowServer calls, because macOS has no public way. They are looked up at runtime, so if an update removes them the normal lock screen appears. It also means the app can't go on the Mac App Store.
- Apple's public search only offers 30-second video clips. For whole videos, put `Artist - Title.mp4` files in `~/Movies/Overture`.
- The animated covers are read from Apple Music's web page, which has no official API and may change.
