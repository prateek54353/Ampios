# Ampios

**YOUR MUSIC. YOUR SOUND.**

Ampios is a native iOS player for a personal music collection. It keeps playback on device and brings library browsing, audio controls, synchronized lyrics, artwork, and widgets together in a focused listening interface.

Ampios is a GPL-3.0 licensed native music player that continues the Amp codebase and its Erhu iOS and Android upstream work. Upstream attribution and third-party notices remain in force.

## Features

- Local library scanning, metadata extraction, and organization by songs, albums, artists, playlists, folders, genres, years, and composers.
- Playback queue, bookmarks, stream URLs and playlists, background audio, Lock Screen controls, and interactive Home Screen widgets.
- Album artwork, animated artwork, synchronized and word-timed lyrics, and listening history.
- Graphic and parametric equalization, presets, bass and treble controls, automatic preamp protection, and Music Haptics support.
- Transition Studio, crossfade, waveform seeking, audio analysis, visualizers, and playback diagnostics.
- Tag and artwork editing, Wi-Fi Transfer, metadata lookup, and Last.fm scrobbling.
- Configurable appearance, accessibility, language, and playback preferences.

## Architecture

The iOS app is written in Swift and SwiftUI. `Ampios/Core` contains the library, database, playback, audio DSP, metadata, lyrics, and settings services. `Ampios/Features` contains player, library, settings, artwork, transfer, mixes, and tag repair screens. `WidgetShared` contains the playback snapshot, shared storage, URL launch requests, and App Intents used by the app and WidgetKit extension. `AmpiosTests` and `AmpiosInteractionTests` cover unit and UI behavior.

The Xcode project is generated from `project.yml` with XcodeGen. The existing `Amp` module, target, and source paths remain stable to preserve project and test wiring.

## Requirements and setup

- macOS with Xcode 16 or later and the iOS 17 SDK.
- XcodeGen and a working Swift toolchain.
- Windows can be used for source edits and repository checks, but cannot build or run the iOS app or simulator tests.

On macOS:

```sh
brew install xcodegen
xcodegen generate
xcodebuild -resolvePackageDependencies -project Ampios.xcodeproj -scheme Amp
xcodebuild test -project Ampios.xcodeproj -scheme Amp -destination 'platform=iOS Simulator,name=iPhone 16'
```

See [docs/BUILDING.md](docs/BUILDING.md) for the CI workflows and build details.

## Application identifiers

The project uses these provisional identifiers pending confirmation of the final organization domain:

- App: `com.prateek.ampios`
- Widget extension: `com.prateek.ampios.playerwidget`
- Shared app group: `group.com.prateek.ampios`

They are placeholders, not claims of domain ownership. The old Amp and Erhu URL schemes and app groups remain as compatibility registrations for existing widget payloads and launch links. A bundle identifier change creates a new iOS app sandbox. iOS does not let the new app directly read another bundle ID's private Documents, Application Support, or Keychain items; use Files or a device backup/restore path for user data that does not migrate through an entitled shared container. Existing in-container directory migration remains non-destructive.

## Project documentation

- [Changelog](CHANGELOG.md)
- [Roadmap](ROADMAP.md)
- [Licensing and attribution](LICENSING.md)
- [Build guide](docs/BUILDING.md)
- [Feature notes](docs/FEATURE_UPDATES.md)

## Upstream project links

Official Ampios links: [source](https://github.com/prateek54353/Ampios), [releases](https://github.com/prateek54353/Ampios/releases), and [issues](https://github.com/prateek54353/Ampios/issues).
