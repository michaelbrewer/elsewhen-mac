cask "elsewhen" do
  version "1.1.0"
  sha256 "5162eeac568104b768cb1fec1fa94cdceaf58aa9cda807743f376570e9d4d6c8"

  url "https://github.com/michaelbrewer/elsewhen-mac/releases/download/v#{version}/Elsewhen-#{version}-universal.dmg"
  name "Elsewhen"
  desc "Native macOS menu bar world clock and spinnable 3D orthographic globe"
  homepage "https://github.com/michaelbrewer/elsewhen-mac"

  depends_on macos: ">= :sonoma"

  app "Elsewhen.app"

  zap trash: [
    "~/Library/Preferences/io.github.michaelbrewer.elsewhen.plist",
  ]

  caveats <<~EOS
    Elsewhen is currently ad-hoc signed (not notarized with an Apple Developer ID).
    If macOS Gatekeeper blocks the first launch, clear the quarantine attribute:
      xattr -dr com.apple.quarantine /Applications/Elsewhen.app
  EOS
end
