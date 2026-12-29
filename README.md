<p align="center"><img src="docs/icon.png" width="128" alt="Reverbird icon"></p>

# Reverbird

A music player for macOS, inspired by the feature set of AIMP on Windows. Written in Swift with SwiftUI and AVAudioEngine, with no third-party Swift packages. The interface is available in English and Polish.

Reverbird is an independent project and is not affiliated with AIMP.

## Features

- **Playback:** playlists, queue, bookmarks, ratings, shuffle and repeat, gapless CUE sheets
- **Formats:** MP3, AAC, ALAC, FLAC, WAV and AIFF natively; Ogg Vorbis, Opus, APE, WavPack, WMA, Musepack, DSD, AC-3, DTS and more through FFmpeg; MIDI; tracker modules through libopenmpt
- **Sound:** 20-band equalizer, effects (echo, reverb, chorus, flanger, enhancer, bass), tempo, pitch and speed control, voice removal
- **Plugins:** Audio Unit effects (the macOS plugin format, not VST), chained after the equalizer, each with its own window; a plugin that brings the app down while being turned on is switched off at the next launch
- **Mixing:** ReplayGain normalization, crossfade, fades, silence trimming
- **Library:** music folders, search, smart playlists
- **Tools:** tag editor, audio converter, and a check that finds "lossless" files converted from MP3 or other lossy formats
- **Online:** internet radio with recording and a station directory ([radio-browser.info](https://www.radio-browser.info)), podcasts, scrobbling to ListenBrainz, Last.fm and Libre.fm
- **YouTube:** saves the audio of a single video (MP3, the original stream, FLAC or WAV) and adds it to the library, through yt-dlp
- **Cloud:** iCloud Drive, Google Drive, Dropbox and OneDrive through their sync folders, plus WebDAV servers (Nextcloud, ownCloud, NAS)
- **Automation:** sleep timer, scheduler and alarm, global keyboard shortcuts, media keys
- **Looks:** four skins and a custom accent color

## Requirements

- macOS 14 or later
- A Swift 6 toolchain (the Xcode Command Line Tools are enough)
- [FFmpeg](https://ffmpeg.org), for the non-native formats, the converter, the tag editor and parts of internet radio
- Optional: libopenmpt, for tracker modules
- Optional: [yt-dlp](https://github.com/yt-dlp/yt-dlp) and a JavaScript runtime (Deno, Node, Bun or QuickJS), for YouTube. Download only what you have the right to; YouTube's terms restrict downloading.

```bash
xcode-select --install
```

```bash
brew install ffmpeg libopenmpt yt-dlp deno
```

## Build and run

```bash
git clone https://github.com/FLYYP64/reverbird.git
```

```bash
cd reverbird && ./build.sh && open Reverbird.app
```

`build.sh` creates `Reverbird.app` in the project folder. It is signed ad hoc and not notarized, so it is meant to be built on the machine that runs it.

## Keyboard shortcuts

| Action | Shortcut |
|---|---|
| Play / pause | Space or ⌘P |
| Stop | ⌘. |
| Next / previous track | ⌘→ / ⌘← |
| Seek forward / back | ⌥→ / ⌥← |
| Volume up / down | ⌘↑ / ⌘↓ |
| Open files | ⌘O |
| New playlist | ⌘T |
| Add to queue / remove | ⌘D |
| Add bookmark | ⌘B |
| Library | ⌘L |
| Equalizer and effects | ⌘E |
| Radio and podcasts | ⌘R |
| Scheduler | ⌘U |
| Settings | ⌘, |

Global shortcuts (⌃⌥⌘ with P, S or an arrow key) are off by default. Turn them on in Settings.

## Development

```bash
./test.sh
```

Some tests need FFmpeg and measure playback timing, so they run one at a time.

```bash
./check-l10n.sh
```

This checks that every interface string has an English translation. Polish is the source language of the strings.

- `Sources/PlayerCore`: audio engine, library, formats, network features
- `Sources/Reverbird`: SwiftUI interface
- `Tests/PlayerCoreTests`: tests
- `Resources`: translations and the icon (`swift Resources/make-icon.swift` redraws it)

## Status

This is a young project. The core is covered by tests, but scrobbling and WebDAV have only been tested against a local test server, not against the real services.

## License

[MIT](LICENSE)
