cask "elsewhen" do
  version "1.0.0"
  sha256 "8fd395b1b2212d3799819d72a9e34b0f3daeddd7994a0bbc2c68f3a90ba17c6e"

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
