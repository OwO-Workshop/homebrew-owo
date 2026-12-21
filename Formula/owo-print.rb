# frozen_string_literal: true

# Optional thermal receipt printer daemon for The OwO Line v2.
class OwoPrint < Formula
  desc "Optional thermal receipt printer daemon for The OwO Line v2"
  homepage "https://github.com/OwO-Workshop/owo-core"
  url "https://github.com/OwO-Workshop/homebrew-owo/releases/download/v2.0.0/owo-print-2.0.0-aarch64-apple-darwin.tar.gz"
  # shortcut: pending v2.0.0 tarball publish, replace with SHA256SUMS.txt digest on first release tag
  sha256 "0000000000000000000000000000000000000000000000000000000000000000"
  license "Apache-2.0"

  depends_on arch: :arm64
  depends_on :macos
  depends_on "owo-workshop/owo/owo-core"

  def install
    libexec.install "libexec/owo-printd"
    (pkgshare/"components").install "share/owo-print/components/owo-print.json"
  end

  def caveats
    <<~EOS
      owo-print is an optional plugin (owo-printd) and does not modify owo-core binaries.

      Activate staged binaries and manifests into ~/.owo/ (single-authority, non-symlink layout):
        owo activate --from-homebrew && owo doctor --fix
    EOS
  end

  test do
    assert_predicate libexec/"owo-printd", :executable?
    assert_path_exists pkgshare/"components/owo-print.json"
  end
end
