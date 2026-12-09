class Owo < Formula
  desc "Apple Silicon CLI, owo ui server, owo mcp, owo-fetch, and owo-hw-broker"
  homepage "https://github.com/OwO-Workshop/owo-control"
  url "https://github.com/OwO-Workshop/owo-control/releases/download/v0.1.0/owo-0.1.0-aarch64-apple-darwin.tar.gz"
  sha256 "01a0e32eb68e51197e91a48a72f9474c99492543586e7338657b318b53b7141d"
  license "Apache-2.0"

  depends_on arch: :arm64
  depends_on :macos

  def install
    bin.install "owo"
    libexec.install "owo-hw-broker", "owo-fetch"
    libexec.install "owod" if File.exist?("owod")
  end

  def caveats
    <<~EOS
      `owo` is the single user-facing CLI on PATH (`bin/owo`). Internal daemons
      and helpers (`owo-hw-broker`, `owo-fetch`, and `owod` when bundled) live
      off PATH in #{opt_libexec} with zero forced transitive dependencies, zero
      host network connections, and never modify ~/.claude, ~/.codex, ~/.gemini,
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

    %w[owo-hw-broker owo-fetch].each do |helper|
      assert_path_exists libexec/helper
      assert_predicate libexec/helper, :executable?
      assert_match "arm64", shell_output("file #{libexec}/#{helper}")
      assert_match version.to_s, shell_output("#{libexec}/#{helper} --version")
      assert_match helper, shell_output("#{libexec}/#{helper} --help")
    end

    if (libexec/"owod").exist?
      assert_predicate libexec/"owod", :executable?
      assert_match "arm64", shell_output("file #{libexec}/owod")
      assert_match version.to_s, shell_output("#{libexec}/owod --version")
    end
  end
end
