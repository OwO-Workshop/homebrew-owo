class OwoMaker < Formula
  desc "Apple Silicon local-only CAD, ECAD, Blender, and offline DFM CLI"
  homepage "https://github.com/OwO-Workshop/owo-maker"
  url "https://github.com/OwO-Workshop/owo-maker/releases/download/v0.1.0/owo-maker-0.1.0-aarch64-apple-darwin.tar.gz"
  sha256 "a162f476fc6cadb24d3f794c41fc96d12dc85ae68d9422ad9127bc3478ebbfe3"
  license "Apache-2.0"

  depends_on arch: :arm64
  depends_on :macos
  depends_on "owo-workshop/owo/owo"

  def install
    libexec.install "owo-maker"
  end

  def caveats
    <<~EOS
      `owo-maker` runs with zero forced sibling installs, zero cloud or
      internet connections (100% local FOSS CAD/ECAD/Blender/DFM per ADR-0014),
      and never modifies ~/.claude, ~/.codex, ~/.gemini, or your shell rc files
      automatically.

      `owo-maker` is installed off PATH at #{opt_libexec}/owo-maker.
      Config lives in ~/.config/owo/maker.toml (0600).
      Invoke OwO Maker through the unified `owo` CLI, MCP bridge, or WebView:
        owo maker doctor
        owo mcp --service maker
        owo ui maker
    EOS
  end

  test do
    assert_path_exists libexec/"owo-maker"
    assert_predicate libexec/"owo-maker", :executable?
    assert_match "arm64", shell_output("file #{libexec}/owo-maker")
    assert_match version.to_s, shell_output("#{libexec}/owo-maker --version")
    assert_match "doctor", shell_output("#{libexec}/owo-maker --help")
  end
end
