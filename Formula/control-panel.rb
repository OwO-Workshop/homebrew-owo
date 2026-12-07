class ControlPanel < Formula
  desc "Local browser control panel and agent CLI for coding agents"
  homepage "https://github.com/OwO-Workshop/owo-harness"
  url "https://github.com/OwO-Workshop/owo-harness/releases/download/companions-v0.2.0/control-panel-0.2.0-aarch64-apple-darwin.tar.gz"
  sha256 "04c74f91f2d97054b817994b062f1f4a6896a1040f66ec588193201fdf8d233b"
  license "MIT"

  depends_on arch: :arm64
  depends_on :macos
  depends_on "owo-workshop/owo/owo"

  def install
    bin.install "bin/control-panel"
    pkgshare.install "web"
  end

  def caveats
    <<~EOS
      The page ships at #{opt_pkgshare}/web. Point serve at it unless
      $OWO_HOME/harness/tools/control-panel/web exists:
        control-panel serve --web #{opt_pkgshare}/web
    EOS
  end

  test do
    assert_match "arm64", shell_output("file #{bin}/control-panel")
    assert_path_exists pkgshare/"web/index.html"
    assert_match '"running":false', shell_output("#{bin}/control-panel status --state #{testpath}/state").delete(" ")
  end
end
