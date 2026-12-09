class OwoPrint < Formula
  desc "Apple Silicon LAN-only 3D printer CLI, owo-printd daemon, and MCP bridge"
  homepage "https://github.com/OwO-Workshop/owo-print"
  url "https://github.com/OwO-Workshop/owo-print/releases/download/v0.1.0/owo-print-0.1.0-aarch64-apple-darwin.tar.gz"
  sha256 "c7cf7650c4733e6eb6fd9a5ce5a3c73660888fe5adbdef2446136b0830be9c14"
  license "Apache-2.0"

  depends_on arch: :arm64
  depends_on :macos
  depends_on "owo-workshop/owo/owo"

  def install
    libexec.install "owo-printd"
  end

  def caveats
    <<~EOS
      `owo-print` runs with zero forced sibling installs, zero cloud or
      internet connections (printer traffic stays strictly within your pinned
      LAN-only RFC 1918 boundary), and never modifies ~/.claude, ~/.codex,
      ~/.gemini, or your shell rc files automatically.

      `owo-printd` is installed off PATH at #{opt_libexec}/owo-printd.
      Printer profiles live in ~/.config/owo/print.toml; printer access codes
      live only in the macOS Keychain, never in that file.
      Invoke OwO Print through the unified `owo` CLI or WebView:
        owo print --help
        owo mcp --service print
        owo ui print
    EOS
  end

  test do
    assert_path_exists libexec/"owo-printd"
    assert_predicate libexec/"owo-printd", :executable?
    assert_match "arm64", shell_output("file #{libexec}/owo-printd")
  end
end
