class Owo < Formula
  desc "Apple Silicon CLI, owo ui server, owo mcp, owo-fetch, and owo-hw-broker"
  homepage "https://github.com/OwO-Workshop/owo-control"
  url "https://github.com/OwO-Workshop/owo-control/releases/download/v0.1.0/owo-0.1.0-aarch64-apple-darwin.tar.gz"
  sha256 "01a0e32eb68e51197e91a48a72f9474c99492543586e7338657b318b53b7141d"
  license "Apache-2.0"

  depends_on arch: :arm64
  depends_on :macos

  def install
    bin.install "owo", "owo-hw-broker", "owo-fetch"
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
