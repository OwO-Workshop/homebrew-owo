class OwoSuiteDev < Formula
  desc "Apple Silicon OwO Dev persona suite meta-formula"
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
  depends_on "owo-workshop/owo/owo-harness"
  depends_on "owo-workshop/owo/owo-monitor"

  def install
    (pkgshare/"suite.txt").write <<~EOS
      suite=owo-suite-dev
      profile=dev
      formulae=owo,owo-harness,owo-monitor
      casks=owo-mux,owo-speak,owo-macros
    EOS
  end

  def caveats
    <<~EOS
      OwO Dev Persona Suite installs the live Apple Silicon formula components
      (owo, owo-harness, owo-monitor) with zero silent mutation of ~/.claude,
      ~/.codex, ~/.gemini, $OWO_HOME, or your shell rc files.

      Run the Dev MCP profile or initialize your local harness explicitly:
        owo mcp --profile dev
        $(brew --prefix owo-harness)/libexec/owo-harness-init --dry-run

      Homebrew formulae cannot depend on Casks. Install companion OwO Dev Casks
      explicitly once signed arm64 .dmg releases are live:
        brew install --cask OwO-Workshop/owo/owo-mux
        brew install --cask OwO-Workshop/owo/owo-speak
        brew install --cask OwO-Workshop/owo/owo-macros
    EOS
  end

  test do
    assert_path_exists pkgshare/"suite.txt"
    assert_match "profile=dev", (pkgshare/"suite.txt").read
    assert_path_exists formula_opt_bin("owo-workshop/owo/owo")/"owo"
    assert_path_exists formula_opt_libexec("owo-workshop/owo/owo-harness")/"owo-harness-init"
    assert_path_exists formula_opt_libexec("owo-workshop/owo/owo-monitor")/"owo-monitor"
  end
end
