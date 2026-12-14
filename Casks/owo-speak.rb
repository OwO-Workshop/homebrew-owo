# frozen_string_literal: true

cask "owo-speak" do
  version "2.0.0"
  # shortcut: pending v2.0.0 zip publish, replace with SHA256SUMS.txt digest on first release tag
  sha256 "f7c53f71fc4db94ddd839d8cba92edb8a21d23a52e7087534ebbdabeff106c5d"

  url "https://github.com/OwO-Workshop/homebrew-owo-v2/releases/download/v#{version}/OwO-Speak-#{version}-aarch64-apple-darwin.zip",
      verified: "github.com/OwO-Workshop/homebrew-owo-v2/"
  name "OwO Speak"
  desc "Local Apple Silicon voice dictation and meeting transcription over owod"
  homepage "https://github.com/OwO-Workshop/owo-speak-v2"

  depends_on arch: :arm64
  depends_on macos: :sequoia

  app "OwO Speak.app"

  uninstall quit: "dev.owo-workshop.owo-speak"

  zap trash: [
    "~/.owo/products/speak",
    "~/Library/Preferences/dev.owo-workshop.owo-speak.plist",
  ]

  caveats <<~EOS
    OwO Speak is a relocatable .app bundle (owo-speak + owo-core-xpc) with
    prefix-relative Contents/Resources/owo-component.json discovery over owod.sock.
  EOS
end
