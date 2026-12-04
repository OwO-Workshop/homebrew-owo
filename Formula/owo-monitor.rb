class OwoMonitor < Formula
  desc "Native Apple Silicon Rust TUI dashboard for dev machines and coding agents"
  homepage "https://github.com/OwO-Workshop/owo-harness"
  url "https://github.com/OwO-Workshop/owo-harness/archive/4a4dcc125faf846f6622821ffdda9f78d9973f30.tar.gz"
  version "0.1.0"
  sha256 "43aa85a18b59646868f690890759f824127be0ecceb3ba14f47b27755f78859c"
  license "MIT"
  head "https://github.com/OwO-Workshop/owo-harness.git", branch: "main"

  depends_on "rust" => :build
  depends_on arch: :arm64
  depends_on :macos

  def install
    ENV.append "RUSTFLAGS", "-C target-cpu=apple-m1"
    system "cargo", "install", *std_cargo_args(path: "tools/monitor")

    libexec.install "tools/statusline/statusline.py"
    chmod 0755, libexec/"statusline.py"
    (pkgshare/"statusline").install "tools/statusline/README.md"
  end

  def caveats
    <<~EOS
      OwO Monitor runs standalone with zero forced transitive dependencies and
      never modifies ~/.claude, ~/.codex, ~/.gemini, or your shell rc files.

      Run the native TUI dashboard:
        owo-monitor

      Optional stdlib Python status-line writer (writes $OWO_HOME/cache/usage.txt):
        #{opt_libexec}/statusline.py
    EOS
  end

  test do
    assert_path_exists bin/"owo-monitor"
    assert_predicate bin/"owo-monitor", :executable?
    assert_match "arm64", shell_output("file #{bin}/owo-monitor")

    payload = '{"model":{"display_name":"TestModel"},"context_window":{"used_percentage":42},' \
              '"rate_limits":{"five_hour":{"used_percentage":15}}}'
    env = { "NO_COLOR" => "1", "OWO_HOME" => (testpath/"owo").to_s }
    output = pipe_output(env, "/usr/bin/python3 #{libexec}/statusline.py", payload)
    assert_match "TestModel", output
    assert_match "ctx 42%", output
    assert_path_exists testpath/"owo/cache/usage.txt"
  end
end
