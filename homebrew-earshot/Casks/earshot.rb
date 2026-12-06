cask "earshot" do
  version "1.0.0"
  sha256 :no_check # Replace with Earshot-1.0.0.dmg SHA-256 on stable release

  url "https://github.com/shivambhotika/nothing-pilot/releases/download/v#{version}/Earshot-#{version}.dmg"
  name "Earshot"
  desc "Walk away from your desk. Your AI agents keep working."
  homepage "https://nothing-pilot.vercel.app"

  depends_on macos: ">= :sonoma"

  app "Earshot.app"
  binary "#{appdir}/Earshot.app/Contents/Resources/bin/earshot"
  binary "#{appdir}/Earshot.app/Contents/Resources/bin/pilot"

  zap trash: [
    "~/Library/Application Support/NothingPilot",
    "~/Library/Preferences/com.nothingpilot.app.plist",
    "~/Library/Caches/com.nothingpilot.app",
    "~/Library/LaunchAgents/com.nothingpilot.app.plist",
    "~/.local/bin/earshot",
    "~/.local/bin/pilot",
  ]
end
