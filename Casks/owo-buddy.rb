# frozen_string_literal: true

cask "owo-buddy" do
  version "2.0.0"
  # shortcut: pending v2.0.0 zip publish, replace with SHA256SUMS.txt digest on first release tag
  sha256 "9b6f0f023c6c97f9f5d7c6a1d5126f41e8ef6b4b38be9647a9ec14e046e8e02a"

  url "https://github.com/OwO-Workshop/homebrew-owo/releases/download/v#{version}/OwO-Buddy-#{version}-aarch64-apple-darwin.zip"
  name "OwO Buddy"
  desc "Optional Fun companion menu-bar and Studio app for The OwO Line v2"
  homepage "https://github.com/OwO-Workshop/owo-core"

  depends_on arch: :arm64
  depends_on macos: :sequoia

  app "OwO Buddy.app"

  uninstall quit: "dev.owo.buddy"

  zap trash: [
    "~/.owo/buddy",
    "~/Library/Preferences/dev.owo.buddy.plist",
  ]

  caveats <<~EOS
    OwO Buddy is an optional Option A Fun .app bundle (owo-buddy-app) with
    prefix-relative Contents/Resources/owo-component.json discovery over owod.sock.
    Install the owo-buddy formula for owo-buddyd, buddy sprites, and the 10 biome packs:
      brew install owo-workshop/owo/owo-buddy && owo activate --from-homebrew && owo doctor --fix
  EOS
end
