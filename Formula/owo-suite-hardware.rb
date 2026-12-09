class OwoSuiteHardware < Formula
  desc "Apple Silicon OwO Hardware persona suite meta-formula"
  homepage "https://github.com/OwO-Workshop/homebrew-owo"
  # Pre-v0.1.0 commit-SHA archive URL permitted by policies/release-and-versioning.md:37
  # until OwO-Workshop/homebrew-owo publishes its first v* release tag.
  url "https://github.com/OwO-Workshop/homebrew-owo/archive/e6d73599a528e26804aed06e2c96ca3c2042fbb4.tar.gz"
  version "0.1.0"
  sha256 "9468e6253b0dd0b1fa02a9f6a8029a32669a4a8c2bdd27c44244f467ee3e73d2"
  license "MIT"

  depends_on arch: :arm64
  depends_on :macos
  depends_on "owo-workshop/owo/owo"

  def install
    (pkgshare/"suite.txt").write <<~EOS
      suite=owo-suite-hardware
      profile=hardware
      formulae=owo
      devices=owo-hardware-terminal,owo-hardware-pad
    EOS
  end

  def caveats
    <<~EOS
      OwO Hardware Persona Suite installs the Apple Silicon host runtime core
      (owo, which hosts `owo ui hardware` and `owo-hw-broker` as owo-control
      ships them) for OwO Terminal (ESP32-S3) and OwO Pad (RP2040) with zero
      network runtime and zero silent mutation of ~/.claude, ~/.codex,
      ~/.gemini, or your shell rc files.

      Run the Hardware MCP profile or open the local hardware configurator:
        owo mcp --profile hardware
        owo ui hardware

      A static WebSerial/WebHID demo and recovery fallback is also available in
      OwO-Workshop/owo-hardware (host/web/).
    EOS
  end

  test do
    assert_path_exists pkgshare/"suite.txt"
    assert_match "profile=hardware", (pkgshare/"suite.txt").read
    assert_path_exists formula_opt_bin("owo-workshop/owo/owo")/"owo"
  end
end
