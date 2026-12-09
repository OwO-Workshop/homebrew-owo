class OwoMonitor < Formula
  desc "Native Apple Silicon Rust TUI dashboard for dev machines and coding agents"
  homepage "https://github.com/OwO-Workshop/owo-harness"
  url "https://github.com/OwO-Workshop/owo-harness/releases/download/companions-v0.2.0/owo-monitor-0.2.0-aarch64-apple-darwin.tar.gz"
  sha256 "13655e1929860c3283eb43318f36cfc53222bb5911cac4f42c53133193ddd7ef"
  license "MIT"

  depends_on arch: :arm64
  depends_on :macos
  depends_on "owo-workshop/owo/owo"

  def install
    libexec.install "bin/owo-monitor"
  end

  def caveats
    <<~EOS
      `owo-monitor` is installed off PATH at #{opt_libexec}/owo-monitor
      (invoked via `owo monitor` / `owo harness`).
    EOS
  end

  test do
    assert_path_exists libexec/"owo-monitor"
    assert_predicate libexec/"owo-monitor", :executable?
    assert_match "arm64", shell_output("file #{libexec}/owo-monitor")
  end
end
