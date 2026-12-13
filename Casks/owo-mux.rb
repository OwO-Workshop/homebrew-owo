# frozen_string_literal: true

cask "owo-mux" do
  version "2.0.0"
  # shortcut: pending v2.0.0 zip publish, replace with SHA256SUMS.txt digest on first release tag
  sha256 "4f678d800a36672e4191fd15a44cd48b9d5f67f97ba06b85630628eb3c5d3a8e"

  url "https://github.com/OwO-Workshop/homebrew-owo-v2/releases/download/v#{version}/OwO-Mux-#{version}-aarch64-apple-darwin.zip",
      verified: "github.com/OwO-Workshop/homebrew-owo-v2/"
  name "OwO Mux"
  desc "Native 120Hz Apple Silicon terminal multiplexer and control-plane shell"
  homepage "https://github.com/OwO-Workshop/owo-core-v2"

  depends_on arch: :arm64
  depends_on macos: :sequoia

  app "OwO Mux.app"

  zap trash: [
    "~/.owo/products/mux",
    "~/Library/Preferences/dev.owo.mux.plist",
  ]

  caveats <<~EOS
    OwO Mux is a relocatable 100% Boring .app bundle with prefix-relative
    Contents/Resources/owo-component.json discovery and zero Fun asset requirements.
    Install the owo-core formula to run the local owod control plane.
  EOS
end
