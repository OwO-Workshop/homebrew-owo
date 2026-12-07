class Owo < Formula
  desc "Apple Silicon CLI, owo ui server, owo mcp, owo-fetch, and owo-hw-broker"
  homepage "https://github.com/OwO-Workshop/owo-control"
  url "https://github.com/OwO-Workshop/owo-control/archive/287b259ea945fd1d309092c3e6d46cf22a52ce59.tar.gz"
  version "0.1.0"
  sha256 "ddd3e3e4ad016f3693e62112929a3408cc4edb9e18aabb265b9ad5db068a7933"
  license "Apache-2.0"
  revision 2
  head "https://github.com/OwO-Workshop/owo-control.git", branch: "main"

  depends_on "rust" => :build
  depends_on arch: :arm64
  depends_on :macos

  def install
    ENV.append "RUSTFLAGS", "-C target-cpu=apple-m1"
    system "cargo", "install", *std_cargo_args(path: "crates/owo-cli")
    system "cargo", "install", *std_cargo_args(path: "crates/owo-hw-broker")
    system "cargo", "install", *std_cargo_args(path: "crates/owo-fetch")
  end

  def caveats
    <<~EOS
      `owo` bundles the OwO Control plane (`owo`, `owo-hw-broker`, and `owo-fetch`)
      with zero forced transitive dependencies, zero host network connections, and
      never modifies ~/.claude, ~/.codex, ~/.gemini, or your shell rc files automatically.

      Inspect installed OwO components, open the local WebView UI, or inspect MCP:
        owo status
        owo ui
        owo mcp print --agent all

      Hardware broker and isolated artifact verifier:
        owo-hw-broker --help
        owo-fetch --help
    EOS
  end

  test do
    %w[owo owo-hw-broker owo-fetch].each do |tool|
      assert_path_exists bin/tool
      assert_predicate bin/tool, :executable?
      assert_match "arm64", shell_output("file #{bin}/#{tool}")
      assert_match version.to_s, shell_output("#{bin}/#{tool} --version")
    end
    assert_match "owo status", shell_output("#{bin}/owo --help")
    assert_match "serve-socket", shell_output("#{bin}/owo ui --help")
    assert_match "owo-hw-broker", shell_output("#{bin}/owo-hw-broker --help")
    assert_match "owo-fetch", shell_output("#{bin}/owo-fetch --help")
  end
end
