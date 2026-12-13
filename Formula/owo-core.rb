# frozen_string_literal: true

# 100% Boring base control plane and core daemons for The OwO Line v2.
class OwoCore < Formula
  desc "100% Boring Apple Silicon control plane and core daemons for The OwO Line v2"
  homepage "https://github.com/OwO-Workshop/owo-core-v2"
  url "https://github.com/OwO-Workshop/homebrew-owo-v2/releases/download/v2.0.0/owo-core-2.0.0-aarch64-apple-darwin.tar.gz"
  # shortcut: pending v2.0.0 tarball publish, replace with SHA256SUMS.txt digest on first release tag
  sha256 "977cd2ff75fdce2de0bce2b9be6b84d03f3fc0e0d982012eea87cc74d4d0d03e"
  license "Apache-2.0"

  depends_on arch: :arm64
  depends_on :macos

  def install
    bin.install "bin/owo", "bin/owod"
    libexec.install "libexec/owo-ptyd",
                    "libexec/owo-authd",
                    "libexec/owo-hw-broker",
                    "libexec/owo-stats",
                    "libexec/owo-ssh-bridge"

    (pkgshare/"components").install Dir["share/owo/components/*.json"] if Dir.exist?("share/owo/components")
    (pkgshare/"fonts").install Dir["share/owo/fonts/*"] if Dir.exist?("share/owo/fonts")
    pkgshare.install "db-versions.json" if File.exist?("db-versions.json")
  end

  service do
    run [opt_bin/"owod", "serve"]
    keep_alive true
    log_path var/"log/owod.log"
    error_log_path var/"log/owod.err.log"
  end

  def caveats
    <<~EOS
      owo-core installs the 100% Boring base (zero Fun assets, zero companion daemon).
      State lives under ~/.owo/ (mode 0700) with 0600 databases and sockets.

      Start the control-plane daemon:
        brew services start owo-core

      Verify permissions and component manifests:
        owo doctor --fix
    EOS
  end

  test do
    assert_match "owod", shell_output("#{bin}/owod --health")
    assert_predicate libexec/"owo-ptyd", :executable?
    assert_predicate libexec/"owo-authd", :executable?
    assert_predicate libexec/"owo-hw-broker", :executable?
    assert_predicate libexec/"owo-stats", :executable?
    assert_predicate libexec/"owo-ssh-bridge", :executable?
  end
end
