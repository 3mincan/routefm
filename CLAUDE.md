# RouteFM

AI-assisted, keyboard-first dual-pane file manager for macOS and iOS. The **iOS app ships on the App Store** (sandboxed). The **Mac app is not on the Mac App Store**: it is Developer ID–signed, notarized, unsandboxed and distributed directly: `scripts/release-macos.sh --publish` notarizes it, attaches the DMG to a release of the public tap `3mincan/homebrew-routefm` and updates its cask (`scripts/routefm.cask.rb`), so users run `brew trust --cask 3mincan/routefm/routefm && brew install --cask 3mincan/routefm/routefm` (Homebrew 7 refuses casks from untrusted taps). The Mac's Phone pane browses an iPhone wirelessly only when the iOS app is installed on it, so the Mac app links to the iOS listing.

## Layout
- `project.yml` — XcodeGen spec, the source of truth. Run `xcodegen generate` after changing it or adding/removing files under `Apps/`. The generated `RouteFM.xcodeproj` is committed (Xcode Cloud builds it as-is).
- `Packages/RouteFMKit` — shared logic, no UI: `FileCore` (listing, bookmarks), `AICore` (AI planning), `RemoteCore` (SFTP/SMB/S3).
- `Apps/Shared` — SwiftUI models shared by both apps; `Apps/macOS`, `Apps/iOS` — platform UI.
- `ci_scripts/` — Xcode Cloud hooks. `RouteFM.xctestplan` — shared test plan.
- `metadata/ios` — iOS App Store metadata in the canonical `asc` JSON layout (there is no Mac listing). The primary locale is `en-GB`, not `en-US`.

## Rules
- Sandbox: on iOS every location outside the container comes from a user pick and is reopened via `BookmarkStore`; never assume arbitrary path access in shared or iOS code. The Mac build is unsandboxed, but protected folders still need Full Disk Access.
- AI never mutates files directly: it produces an `OperationPlan` that the user previews and confirms; deletions go to Trash and are undoable.
- Business logic goes in the package (testable with `swift test`); app targets stay thin.
- Swift 6 with complete strict concurrency.
- Localized in en (base), tr, de, ja, fr, es, zh-Hans via `Apps/Shared/Localizable.xcstrings` (+ `InfoPlist.xcstrings` per app). Every new user-facing string needs all six translations. Package code uses `String(localized:)`, which resolves in the app's main bundle; Xcode doesn't extract those, so add them to the catalog by hand (marked `manual`).

## Commands
- Package tests: `cd Packages/RouteFMKit && swift test`
- Localization check: `swift scripts/check-localizations.swift` — fails on a missing or empty translation, a translated format string whose specifiers changed, and a `String(localized:)` literal with no catalog entry.
- Metadata check: `asc metadata validate --dir metadata/ios --check-urls`, and preview remote changes with `asc metadata push --app 6821637710 --version 1.0 --platform IOS --dir metadata/ios --dry-run`.
- macOS build: `xcodebuild -project RouteFM.xcodeproj -scheme RouteFM-macOS -skipPackagePluginValidation build CODE_SIGNING_ALLOWED=NO` (SwiftTerm needs the Metal Toolchain: `xcodebuild -downloadComponent MetalToolchain`)
- iOS build: `xcodebuild -project RouteFM.xcodeproj -scheme RouteFM-iOS -destination 'generic/platform=iOS Simulator' build CODE_SIGNING_ALLOWED=NO`
