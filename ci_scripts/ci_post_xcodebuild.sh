#!/bin/zsh
# Xcode Cloud: fills TestFlight "What to Test" with the latest commit messages.
set -euo pipefail

if [[ "${CI_XCODEBUILD_ACTION:-}" == "archive" && -d "${CI_APP_STORE_SIGNED_APP_PATH:-}" ]]; then
  notes_dir="$CI_PRIMARY_REPOSITORY_PATH/TestFlight"
  mkdir -p "$notes_dir"
  git -C "$CI_PRIMARY_REPOSITORY_PATH" log -10 --pretty=format:"- %s" > "$notes_dir/WhatToTest.en-US.txt"
fi
