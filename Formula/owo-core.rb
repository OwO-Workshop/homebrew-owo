# frozen_string_literal: true

# 100% Boring base control plane and core daemons for The OwO Line v2.
class OwoCore < Formula
  desc "100% Boring Apple Silicon control plane and core daemons for The OwO Line v2"
  homepage "https://github.com/OwO-Workshop/owo-core"
  url "https://github.com/OwO-Workshop/homebrew-owo/releases/download/v2.0.0/owo-core-2.0.0-aarch64-apple-darwin.tar.gz"
  # shortcut: pending v2.0.0 tarball publish, replace with SHA256SUMS.txt digest on first release tag
  sha256 "977cd2ff75fdce2de0bce2b9be6b84d03f3fc0e0d982012eea87cc74d4d0d03e"
  license "Apache-2.0"

  depends_on arch: :arm64
  depends_on :macos

  def install
    bin.install "bin/owo", "bin/owod"
    libexec.install "libexec/owo-ptyd",
                    "libexec/owo-authd",
                    "libexec/owo-auth-probe",
                    "libexec/owo-hw-broker",
                    "libexec/owo-stats",
                    "libexec/owo-ssh-bridge"

    (share/"owo/components").install Dir["share/owo/components/*.json"] if Dir.exist?("share/owo/components")
    (share/"owo/fonts").install Dir["share/owo/fonts/*"] if Dir.exist?("share/owo/fonts")
    pkgshare.install "db-versions.json" if File.exist?("db-versions.json")
  end

  def caveats
    <<~EOS
      owo-core installs the 100% Boring base (zero Fun assets, zero companion daemon).
      State lives under ~/.owo/ (mode 0700) with 0600 databases and sockets.

      Activate this Homebrew release into ~/.owo/ (single-authority, non-symlink layout),
      verify component manifests, and install the socket-activated owod LaunchAgent:
        owo activate --from-homebrew && owo doctor --fix && owo daemon install
    EOS
  end

  test do
    assert_match "owod", shell_output("#{bin}/owod --health")
    assert_predicate libexec/"owo-ptyd", :executable?
    assert_predicate libexec/"owo-authd", :executable?
    assert_predicate libexec/"owo-auth-probe", :executable?
    assert_predicate libexec/"owo-hw-broker", :executable?
    assert_predicate libexec/"owo-stats", :executable?
    assert_predicate libexec/"owo-ssh-bridge", :executable?
  end
end
