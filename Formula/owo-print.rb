class OwoPrint < Formula
  desc "Apple Silicon LAN-only 3D printer CLI, owo-printd daemon, and MCP bridge"
  homepage "https://github.com/OwO-Workshop/owo-print"
  url "https://github.com/OwO-Workshop/owo-print/archive/bf2ada191217af65a2fb33ee1a1291f29a4953af.tar.gz"
  version "0.1.0"
  sha256 "ea542c2cf069ce64d53b9b3b7d4a10164c2b71f44b11678cf6a2bfd24a1deae4"
  license "Apache-2.0"
  head "https://github.com/OwO-Workshop/owo-print.git", branch: "main"

  depends_on "rust" => :build
  depends_on arch: :arm64
  depends_on :macos
  depends_on "owo-workshop/owo/owo"

  def install
    ENV.append "RUSTFLAGS", "-C target-cpu=apple-m1"
    system "cargo", "install", *std_cargo_args(path: "crates/owo-print-cli")
  end

  def caveats
    <<~EOS
      `owo-print` runs with zero forced sibling installs, zero cloud or
      internet connections (printer traffic stays strictly within your pinned
      LAN-only RFC 1918 boundary), and never modifies ~/.claude, ~/.codex,
      ~/.gemini, or your shell rc files automatically.

      Printer profiles live in ~/.config/owo/print.toml; printer access codes live only in
      the macOS Keychain, never in that file (see the owo-print README).
      Run the daemon, then use the CLI or the MCP bridge:
        owo-printd
        owo-print queue list
        owo-print mcp

      Run `owo ui print` to open the dashboard once owo-control ships it.
    EOS
  end

  test do
    assert_path_exists bin/"owo-print"
    assert_path_exists bin/"owo-printd"
    assert_predicate bin/"owo-print", :executable?
    assert_predicate bin/"owo-printd", :executable?
    assert_match "arm64", shell_output("file #{bin}/owo-print")
    assert_match "arm64", shell_output("file #{bin}/owo-printd")
    assert_match version.to_s, shell_output("#{bin}/owo-print --version")
    assert_match "queue", shell_output("#{bin}/owo-print --help")
  end
end
