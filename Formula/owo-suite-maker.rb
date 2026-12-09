class OwoSuiteMaker < Formula
  desc "Apple Silicon OwO Maker persona suite meta-formula"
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
  depends_on "owo-workshop/owo/owo-maker"
  depends_on "owo-workshop/owo/owo-print"

  def install
    (pkgshare/"suite.txt").write <<~EOS
      suite=owo-suite-maker
      profile=maker
      formulae=owo,owo-maker,owo-print
    EOS
  end

  def caveats
    <<~EOS
      OwO Maker Persona Suite installs the live Apple Silicon formula components
      (owo, owo-maker, owo-print) with zero cloud or internet connections
      (printer traffic stays strictly within your pinned LAN-only RFC 1918
      boundary) and zero silent mutation of ~/.claude, ~/.codex, ~/.gemini, or
      your shell rc files.

      Run the Maker MCP profile or open the local dashboards:
        owo mcp --profile maker
        owo ui maker
        owo ui print

      Pair alongside the official Figma MCP directly (no OwO wrapper).
    EOS
  end

  test do
    assert_path_exists pkgshare/"suite.txt"
    assert_match "profile=maker", (pkgshare/"suite.txt").read
    assert_path_exists formula_opt_bin("owo-workshop/owo/owo")/"owo"
    assert_path_exists formula_opt_libexec("owo-workshop/owo/owo-maker")/"owo-maker"
    assert_path_exists formula_opt_libexec("owo-workshop/owo/owo-print")/"owo-printd"
  end
end
