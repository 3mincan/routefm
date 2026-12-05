cask "routefm" do
  version "@VERSION@"
  sha256 "@SHA256@"

  url "https://github.com/@TAP_REPO@/releases/download/v#{version}/RouteFM.dmg"
  name "RouteFM"
  desc "Keyboard-first dual-pane file manager with an AI assistant"
  homepage "https://routefm.com/"

  livecheck do
    url :url
    strategy :github_latest
  end

  depends_on macos: :tahoe

  app "RouteFM.app"

  zap trash: [
    "~/Library/Application Support/RouteFM",
    "~/Library/Caches/com.redsoft.routefm",
    "~/Library/HTTPStorages/com.redsoft.routefm",
    "~/Library/Preferences/com.redsoft.routefm.plist",
    "~/Library/Saved Application State/com.redsoft.routefm.savedState",
  ]
end
