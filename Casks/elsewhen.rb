cask "elsewhen" do
  version "1.2.0"
  sha256 "a0b3fef4c9b9f52bcd3c8ae18e545627af802312f87346b9e8f74bb05b1da71d"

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
