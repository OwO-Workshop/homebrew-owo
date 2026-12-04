class Owo < Formula
  desc "Apple Silicon CLI, owo ui local WebView server, and modular owo mcp gateway"
  homepage "https://github.com/OwO-Workshop/owo-control"
  url "https://github.com/OwO-Workshop/owo-control/archive/f65227b7b9df7042ca4021cbfee5624b44e00d95.tar.gz"
  version "0.1.0"
  sha256 "c614ddf1426c199e505321366f6f5dc2f24e40c40cb49d8d758d914aaa55f7d8"
  license "Apache-2.0"
  revision 1
  head "https://github.com/OwO-Workshop/owo-control.git", branch: "main"

  depends_on "rust" => :build
  depends_on arch: :arm64
  depends_on :macos

  def install
    ENV.append "RUSTFLAGS", "-C target-cpu=apple-m1"
    system "cargo", "install", *std_cargo_args(path: "crates/owo-cli")
  end

  def caveats
    <<~EOS
      `owo` runs standalone with zero forced transitive dependencies, zero host
      network connections, and never modifies ~/.claude, ~/.codex, ~/.gemini,
      or your shell rc files automatically.

      Inspect installed OwO components, open the local WebView UI, or inspect MCP:
        owo status
        owo ui
        owo mcp print --agent all
    EOS
  end

  test do
    assert_path_exists bin/"owo"
    assert_predicate bin/"owo", :executable?
    assert_match "arm64", shell_output("file #{bin}/owo")
    assert_match version.to_s, shell_output("#{bin}/owo --version")
    assert_match "owo status", shell_output("#{bin}/owo --help")
    assert_match "serve-socket", shell_output("#{bin}/owo ui --help")
  end
end
