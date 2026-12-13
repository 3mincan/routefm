# RouteFM

A keyboard-first, dual-pane file manager for macOS and iOS, with an AI that plans and you who decide.

- **Two panes, Finder keys.** Tab between panes, copy across with one shortcut, and keep every Finder
  shortcut and context-menu command you already know.
- **AI that asks first.** Type what you want in plain words ("move the installers to the Trash"). RouteFM
  shows every change it plans before anything happens; trashed items come back with ⌘Z. Bring your own
  Claude or OpenAI key, or any compatible server such as Ollama.
- **Servers as panes.** SFTP, WebDAV and S3 next to your local folders, and a terminal one tab away.
- **iPhone to Mac.** Open RouteFM on your iPhone and its photos appear on your Mac over Wi‑Fi.

Website: [routefm.com](https://routefm.com/)

## Install

**Mac** (macOS 26 or later), with [Homebrew](https://brew.sh/):

```sh
brew trust --cask 3mincan/routefm/routefm && brew install --cask 3mincan/routefm/routefm
```

or download the [DMG](https://github.com/3mincan/homebrew-routefm/releases/latest/download/RouteFM.dmg).

**iPhone and iPad** (iOS 26 or later): [RouteFM on the App Store](https://apps.apple.com/app/routefm/id6821637710).

## Build from source

You need Xcode 26 and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).

```sh
xcodebuild -downloadComponent MetalToolchain   # once; the terminal (SwiftTerm) needs it
xcodebuild -project RouteFM.xcodeproj -scheme RouteFM-macOS -skipPackagePluginValidation build CODE_SIGNING_ALLOWED=NO
xcodebuild -project RouteFM.xcodeproj -scheme RouteFM-iOS -destination 'generic/platform=iOS Simulator' build CODE_SIGNING_ALLOWED=NO
```

To run a signed build from Xcode, set your own team in `project.yml` (`DEVELOPMENT_TEAM`) and run
`xcodegen generate`.

Tests for the shared logic:

```sh
cd Packages/RouteFMKit && swift test
swift scripts/check-localizations.swift
```

## Layout

| Path | What's there |
| --- | --- |
| `project.yml` | XcodeGen spec, the source of truth for `RouteFM.xcodeproj` |
| `Packages/RouteFMKit` | Shared logic without UI: `FileCore` (listing, file operations), `AICore` (AI planning), `RemoteCore` (SFTP, WebDAV, S3) |
| `Apps/Shared` | SwiftUI models and views shared by both apps |
| `Apps/macOS`, `Apps/iOS` | Platform UI |
| `Website` | The [Astro](https://astro.build) site at routefm.com |
| `metadata/ios` | App Store listing |

[CLAUDE.md](CLAUDE.md) has the project's working rules: how the AI is kept from changing files on its
own, sandboxing on iOS, localization (seven languages) and release steps.

## Contributing

Issues and pull requests are welcome. Please keep business logic in `RouteFMKit` with tests, give every
new user-facing string all its translations, and run the tests and both builds before opening a pull request.

## License

[MIT](LICENSE). "RouteFM" and its icon identify the official builds; please use a different name and icon
for builds you distribute yourself.
