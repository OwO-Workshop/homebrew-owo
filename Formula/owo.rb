class Owo < Formula
  desc "Zero-network Apple Silicon CLI and standalone MCP gateway for The OwO Line"
  homepage "https://github.com/OwO-Workshop/owo-control"
  url "https://github.com/OwO-Workshop/owo-control/archive/fb2428de071520dfd47a563745ff23b814524346.tar.gz"
  version "0.1.0"
  sha256 "964b30d8b6d92e342c5966ea8c008ef4df31810089f37a06dc4a6cde1700a45f"
  license "Apache-2.0"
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

      Inspect installed OwO components and MCP status:
        owo status
        owo mcp print --agent all
    EOS
  end

  test do
    assert_path_exists bin/"owo"
    assert_predicate bin/"owo", :executable?
    assert_match "arm64", shell_output("file #{bin}/owo")
    assert_match version.to_s, shell_output("#{bin}/owo --version")
    assert_match "owo status", shell_output("#{bin}/owo --help")
  end
end
