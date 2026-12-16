# frozen_string_literal: true

# Optional Option A Fun companion daemon and default sprite packs for The OwO Line v2.
class OwoBuddy < Formula
  desc "Optional Fun companion daemon and default sprite packs for The OwO Line v2"
  homepage "https://github.com/OwO-Workshop/owo-core"
  url "https://github.com/OwO-Workshop/homebrew-owo/releases/download/v2.0.0/owo-buddy-2.0.0-aarch64-apple-darwin.tar.gz"
  # shortcut: pending v2.0.0 tarball publish, replace with SHA256SUMS.txt digest on first release tag
  sha256 "d8ee7d3b50fb8b4ce59b530a74b6d15fb6c03b79efc5ac40c673516b9fa57b54"
  license "Apache-2.0"

  depends_on arch: :arm64
  depends_on :macos
  depends_on "owo-workshop/owo/owo-core"

  def install
    libexec.install "libexec/owo-buddyd"
    (pkgshare/"components").install "share/owo-buddy/components/owo-buddy.json"
    (pkgshare/"buddies").install Dir["share/owo-buddy/buddies/*"] if Dir.exist?("share/owo-buddy/buddies")
    if Dir.exist?("share/owo-buddy/packs/biomes")
      (pkgshare/"packs/biomes").install Dir["share/owo-buddy/packs/biomes/*"]
    end
  end

  def caveats
    <<~EOS
      owo-buddy is an optional Option A Fun plugin (owo-buddyd, buddy sprites, and 10 biome packs)
      and does not modify owo-core binaries.

      Activate staged binaries, manifests, and packs into ~/.owo/ (single-authority, non-symlink layout):
        owo activate --from-homebrew && owo doctor --fix

      For the native menu-bar and Studio app, also install the optional cask:
        brew install --cask owo-workshop/owo/owo-buddy

      Optional local Metal LLM chat uses a user-supplied Qwen2.5-1.5B GGUF model (zero network).
      When display.mode is set to "boring", owo-buddyd self-exits to 0 MB RAM.
    EOS
  end

  test do
    assert_predicate libexec/"owo-buddyd", :executable?
    assert_path_exists pkgshare/"components/owo-buddy.json"
    assert_path_exists pkgshare/"packs/biomes/ancient-temple/biome.json"
  end
end
