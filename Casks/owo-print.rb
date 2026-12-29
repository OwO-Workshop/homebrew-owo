# frozen_string_literal: true

cask "owo-print" do
  version "2.0.0"
  # shortcut: pending v2.0.0 zip publish, replace with SHA256SUMS.txt digest on first release tag
  sha256 "7b9980565960b910538de24fcbc62d4bc2c3b005e8ad74de55760eef609cdaae"

  url "https://github.com/OwO-Workshop/homebrew-owo/releases/download/v#{version}/OwO-Print-#{version}-aarch64-apple-darwin.zip"
  name "OwO Print"
  desc "LAN-only Bambu Lab H2C 3D printer daemon, slicer, and camera bridge"
  homepage "https://github.com/OwO-Workshop/owo-core"

  depends_on arch: :arm64
  depends_on macos: :sequoia

  app "OwO Print.app"

  uninstall quit: "dev.owo.printd"

  zap trash: [
    "~/.owo/products/print",
    "~/Library/Preferences/dev.owo.printd.plist",
  ]

  caveats <<~EOS
    OwO Print is a relocatable .app bundle (owo-printd) with prefix-relative
    Contents/Resources/owo-component.json discovery over owod.sock.
    Install the owo-core formula to run the local owod control plane.
  EOS
end
