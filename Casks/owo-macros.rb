# frozen_string_literal: true

cask "owo-macros" do
  version "2.0.0"
  # shortcut: pending v2.0.0 zip publish, replace with SHA256SUMS.txt digest on first release tag
  sha256 "e00b6bcbe8c26c601bcadfff3838cd217e922cbef29bbb145601bf2fc4bbb680"

  url "https://github.com/OwO-Workshop/homebrew-owo-v2/releases/download/v#{version}/OwO-Macros-#{version}-aarch64-apple-darwin.zip",
      verified: "github.com/OwO-Workshop/homebrew-owo-v2/"
  name "OwO Macros"
  desc "Global hotkey and hardware input macro router for The OwO Line"
  homepage "https://github.com/OwO-Workshop/owo-macros-v2"

  depends_on arch: :arm64
  depends_on macos: :sequoia

  app "OwO Macros.app"

  zap trash: [
    "~/.owo/products/macros",
    "~/Library/Preferences/dev.owo.macrosd.plist",
  ]

  caveats <<~EOS
    OwO Macros is a relocatable .app bundle (owo-macrosd) with prefix-relative
    Contents/Resources/owo-component.json discovery over owod.sock.
  EOS
end
