class OwoMonitor < Formula
  desc "Native Apple Silicon Rust TUI dashboard for dev machines and coding agents"
  homepage "https://github.com/OwO-Workshop/owo-harness"
  url "https://github.com/OwO-Workshop/owo-harness/releases/download/companions-v0.2.0/owo-monitor-0.2.0-aarch64-apple-darwin.tar.gz"
  sha256 "13655e1929860c3283eb43318f36cfc53222bb5911cac4f42c53133193ddd7ef"
  license "MIT"

  depends_on arch: :arm64
  depends_on :macos
  depends_on "owo-workshop/tap/owo"

  def install
    bin.install "bin/owo-monitor"
  end

  def caveats
    <<~EOS
      statusline.py no longer ships in this formula's libexec. If your status line
      ran #{opt_libexec}/statusline.py, install OwO-Workshop/tap/owo-statusline and
      point it at #{HOMEBREW_PREFIX}/bin/owo-statusline instead.
    EOS
  end

  test do
    assert_match "arm64", shell_output("file #{bin}/owo-monitor")
  end
end
