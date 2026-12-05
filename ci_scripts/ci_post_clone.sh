#!/bin/zsh
# Xcode Cloud: SwiftTerm ships a build-tool plugin; CI cannot click "Trust & Enable".
set -euo pipefail

defaults write com.apple.dt.Xcode IDESkipPackagePluginFingerprintValidatation -bool YES

# Fail the build before it starts when a string is untranslated or a String(localized:) literal
# has no catalog entry (Xcode does not extract strings from package code).
swift "$CI_PRIMARY_REPOSITORY_PATH/scripts/check-localizations.swift" "$CI_PRIMARY_REPOSITORY_PATH"
