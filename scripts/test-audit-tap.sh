#!/usr/bin/env bash
# TDD test suite for scripts/audit-tap.sh One-CLI PATH policy enforcement.
# Compatible with macOS /bin/bash 3.2; never uses /tmp or /private/tmp.
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
REPO_ROOT="$(cd -- "${SCRIPT_DIR}/.." && pwd -P)"
AUDIT_SCRIPT="${SCRIPT_DIR}/audit-tap.sh"

TMP_BASE="${OWO_TAP_TEST_TMPDIR:-${RUNNER_TEMP:-${REPO_ROOT}/.test-tmp}}"
mkdir -p -- "$TMP_BASE"
umask 077
TEST_WORK="$(mktemp -d "${TMP_BASE%/}/audit-tap-test.XXXXXX")"
chmod 700 "$TEST_WORK"

cleanup() {
  if [ -n "${TEST_WORK:-}" ] && [ -e "$TEST_WORK" ]; then
    rm -rf -- "$TEST_WORK"
  fi
}
trap cleanup EXIT INT TERM

PASS_COUNT=0
FAIL_COUNT=0

pass() {
  PASS_COUNT=$((PASS_COUNT + 1))
  printf 'PASS: %s\n' "$1"
}

fail() {
  FAIL_COUNT=$((FAIL_COUNT + 1))
  printf 'FAIL: %s\n' "$1" >&2
}

assert_passes() {
  local label="$1"
  shift
  if "$@" >/dev/null 2>&1; then
    pass "$label"
  else
    fail "${label} (expected exit 0, got non-zero)"
  fi
}

assert_fails() {
  local label="$1"
  shift
  if "$@" >/dev/null 2>&1; then
    fail "${label} (expected non-zero exit, got 0)"
  else
    pass "$label"
  fi
}

setup_fixture_tap() {
  local dir="$1"
  mkdir -p -- "${dir}/Formula" "${dir}/Casks/templates"

  cat > "${dir}/Formula/owo.rb" <<'EOF'
class Owo < Formula
  desc "Apple Silicon CLI"
  homepage "https://github.com/OwO-Workshop/owo-control"
  url "https://github.com/OwO-Workshop/owo-control/releases/download/v0.1.0/owo-0.1.0-aarch64-apple-darwin.tar.gz"
  sha256 "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
  license "Apache-2.0"

  depends_on arch: :arm64
  depends_on :macos

  def install
    bin.install "owo"
    libexec.install "owo-hw-broker", "owo-fetch"
    libexec.install "owod" if File.exist?("owod")
  end

  def caveats
    <<~EOS
      Only bin/owo is linked on PATH; helpers live in #{opt_libexec}.
    EOS
  end

  test do
    assert_path_exists bin/"owo"
    assert_path_exists libexec/"owo-hw-broker"
  end
end
EOF

  cat > "${dir}/Formula/owo-print.rb" <<'EOF'
class OwoPrint < Formula
  desc "Apple Silicon LAN-only 3D printer daemon"
  homepage "https://github.com/OwO-Workshop/owo-print"
  url "https://github.com/OwO-Workshop/owo-print/releases/download/v0.1.0/owo-print-0.1.0-aarch64-apple-darwin.tar.gz"
  sha256 "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
  license "Apache-2.0"

  depends_on arch: :arm64
  depends_on :macos
  depends_on "owo-workshop/owo/owo"

  def install
    # Not installed to bin/ — stays off PATH in libexec/
    libexec.install "bin/owo-printd"
  end

  def caveats
    <<~EOS
      owo-printd lives in #{opt_libexec}/owo-printd (never bin/).
    EOS
  end

  test do
    assert_path_exists libexec/"owo-printd"
  end
end
EOF

  local token
  for token in owo-macros owo-mux owo-speak; do
    cat > "${dir}/Casks/templates/${token}.rb.tmpl" <<EOF
cask "${token}" do
  arch arm: "arm64"

  version "__VERSION__"
  sha256 "__SHA256__"

  url "https://github.com/OwO-Workshop/${token}/releases/download/v#{version}/${token}-#{version}-#{arch}.dmg"
  name "${token}"
  desc "Fixture cask template"
  homepage "https://github.com/OwO-Workshop/${token}"

  depends_on arch: :arm64
  depends_on formula: "owo-workshop/owo/owo"
  depends_on macos: :ventura

  app "${token}.app"

  uninstall quit: "dev.constdecimalserrno.${token}"

  zap trash: [
    "~/Library/Application Support/${token}",
  ]
end
EOF
  done

  git -C "$dir" init -q
  git -C "$dir" add .
}

# Test 1: audit-tap.sh exists and is executable
if [ -x "$AUDIT_SCRIPT" ]; then
  pass "audit-tap.sh exists and is executable"
else
  fail "audit-tap.sh is missing or not executable: ${AUDIT_SCRIPT}"
  printf 'Summary: %d passed, %d failed\n' "$PASS_COUNT" "$FAIL_COUNT" >&2
  exit 1
fi

# Test 2: Valid One-CLI fixture tap passes
TAP_OK="${TEST_WORK}/tap-ok"
setup_fixture_tap "$TAP_OK"
assert_passes "valid One-CLI fixture tap passes audit-tap.sh" \
  env OWO_TAP_AUDIT_TMPDIR="$TEST_WORK" /bin/bash "$AUDIT_SCRIPT" --tap-dir "$TAP_OK"

# Test 3: Real tap passes audit-tap.sh
assert_passes "real tap passes audit-tap.sh" \
  env OWO_TAP_AUDIT_TMPDIR="$TEST_WORK" /bin/bash "$AUDIT_SCRIPT"

# Test 4: Rejects non-owo formula calling bin.install
TAP_BIN="${TEST_WORK}/tap-bin-install"
setup_fixture_tap "$TAP_BIN"
cat > "${TAP_BIN}/Formula/owo-rogue.rb" <<'EOF'
class OwoRogue < Formula
  desc "Rogue formula linking into bin"
  homepage "https://github.com/OwO-Workshop/owo-rogue"
  url "https://github.com/OwO-Workshop/owo-rogue/releases/download/v0.1.0/owo-rogue-0.1.0-aarch64-apple-darwin.tar.gz"
  sha256 "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
  license "Apache-2.0"

  depends_on arch: :arm64
  depends_on :macos
  depends_on "owo-workshop/owo/owo"

  def install
    bin.install "owo-rogue"
  end
end
EOF
git -C "$TAP_BIN" add .
assert_fails "rejects non-owo formula calling bin.install" \
  env OWO_TAP_AUDIT_TMPDIR="$TEST_WORK" /bin/bash "$AUDIT_SCRIPT" --tap-dir "$TAP_BIN"

# Test 5: Rejects non-owo formula calling bin.install_symlink
TAP_SYM="${TEST_WORK}/tap-bin-symlink"
setup_fixture_tap "$TAP_SYM"
cat > "${TAP_SYM}/Formula/owo-rogue.rb" <<'EOF'
class OwoRogue < Formula
  desc "Rogue formula symlinking into bin"
  homepage "https://github.com/OwO-Workshop/owo-rogue"
  url "https://github.com/OwO-Workshop/owo-rogue/releases/download/v0.1.0/owo-rogue-0.1.0-aarch64-apple-darwin.tar.gz"
  sha256 "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
  license "Apache-2.0"

  depends_on arch: :arm64
  depends_on :macos
  depends_on "owo-workshop/owo/owo"

  def install
    libexec.install "owo-rogue"
    bin.install_symlink libexec/"owo-rogue" => "owo-rogue"
  end
end
EOF
git -C "$TAP_SYM" add .
assert_fails "rejects non-owo formula calling bin.install_symlink" \
  env OWO_TAP_AUDIT_TMPDIR="$TEST_WORK" /bin/bash "$AUDIT_SCRIPT" --tap-dir "$TAP_SYM"

# Test 6: Rejects non-owo formula writing wrapper into bin/
TAP_WRP="${TEST_WORK}/tap-bin-write"
setup_fixture_tap "$TAP_WRP"
cat > "${TAP_WRP}/Formula/owo-rogue.rb" <<'EOF'
class OwoRogue < Formula
  desc "Rogue formula writing wrapper into bin"
  homepage "https://github.com/OwO-Workshop/owo-rogue"
  url "https://github.com/OwO-Workshop/owo-rogue/releases/download/v0.1.0/owo-rogue-0.1.0-aarch64-apple-darwin.tar.gz"
  sha256 "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
  license "Apache-2.0"

  depends_on arch: :arm64
  depends_on :macos
  depends_on "owo-workshop/owo/owo"

  def install
    (bin/"owo-rogue").write "#!/bin/sh\n"
  end
end
EOF
git -C "$TAP_WRP" add .
assert_fails "rejects non-owo formula writing directly into bin/" \
  env OWO_TAP_AUDIT_TMPDIR="$TEST_WORK" /bin/bash "$AUDIT_SCRIPT" --tap-dir "$TAP_WRP"

# Test 7: Rejects non-owo formula calling std_cargo_args without root: libexec
TAP_CARGO="${TEST_WORK}/tap-cargo-bin"
setup_fixture_tap "$TAP_CARGO"
cat > "${TAP_CARGO}/Formula/owo-rogue.rb" <<'EOF'
class OwoRogue < Formula
  desc "Rogue formula using cargo install into prefix/bin"
  homepage "https://github.com/OwO-Workshop/owo-rogue"
  url "https://github.com/OwO-Workshop/owo-rogue/releases/download/v0.1.0/owo-rogue-0.1.0.tar.gz"
  sha256 "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
  license "Apache-2.0"

  depends_on arch: :arm64
  depends_on :macos
  depends_on "owo-workshop/owo/owo"

  def install
    system "cargo", "install", *std_cargo_args(path: "crates/owo-rogue")
  end
end
EOF
git -C "$TAP_CARGO" add .
assert_fails "rejects non-owo formula calling std_cargo_args without root: libexec" \
  env OWO_TAP_AUDIT_TMPDIR="$TEST_WORK" /bin/bash "$AUDIT_SCRIPT" --tap-dir "$TAP_CARGO"

# Test 8: Accepts non-owo formula calling std_cargo_args with root: libexec
TAP_CARGO_OK="${TEST_WORK}/tap-cargo-libexec"
setup_fixture_tap "$TAP_CARGO_OK"
cat > "${TAP_CARGO_OK}/Formula/owo-good.rb" <<'EOF'
class OwoGood < Formula
  desc "Formula using cargo install into libexec"
  homepage "https://github.com/OwO-Workshop/owo-good"
  url "https://github.com/OwO-Workshop/owo-good/releases/download/v0.1.0/owo-good-0.1.0.tar.gz"
  sha256 "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
  license "Apache-2.0"

  depends_on arch: :arm64
  depends_on :macos
  depends_on "owo-workshop/owo/owo"

  def install
    system "cargo", "install", *std_cargo_args(root: libexec, path: "crates/owo-good")
  end
end
EOF
git -C "$TAP_CARGO_OK" add .
assert_passes "accepts non-owo formula calling std_cargo_args(root: libexec)" \
  env OWO_TAP_AUDIT_TMPDIR="$TEST_WORK" /bin/bash "$AUDIT_SCRIPT" --tap-dir "$TAP_CARGO_OK"

# Test 9: Rejects Formula/owo.rb installing any binary other than "owo" into bin/
TAP_OWO_MULTI="${TEST_WORK}/tap-owo-multi-bin"
setup_fixture_tap "$TAP_OWO_MULTI"
cat > "${TAP_OWO_MULTI}/Formula/owo.rb" <<'EOF'
class Owo < Formula
  desc "Apple Silicon CLI"
  homepage "https://github.com/OwO-Workshop/owo-control"
  url "https://github.com/OwO-Workshop/owo-control/releases/download/v0.1.0/owo-0.1.0-aarch64-apple-darwin.tar.gz"
  sha256 "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
  license "Apache-2.0"

  depends_on arch: :arm64
  depends_on :macos

  def install
    bin.install "owo", "owod"
  end
end
EOF
git -C "$TAP_OWO_MULTI" add .
assert_fails "rejects Formula/owo.rb installing a second binary into bin/" \
  env OWO_TAP_AUDIT_TMPDIR="$TEST_WORK" /bin/bash "$AUDIT_SCRIPT" --tap-dir "$TAP_OWO_MULTI"

# Test 10: Rejects Cask template declaring a binary stanza
TAP_CASK_TMPL="${TEST_WORK}/tap-cask-tmpl-binary"
setup_fixture_tap "$TAP_CASK_TMPL"
cat > "${TAP_CASK_TMPL}/Casks/templates/owo-mux.rb.tmpl" <<'EOF'
cask "owo-mux" do
  arch arm: "arm64"

  version "__VERSION__"
  sha256 "__SHA256__"

  url "https://github.com/OwO-Workshop/owo-mux/releases/download/v#{version}/OwO-Mux-#{version}-#{arch}.dmg"
  name "OwO Mux"
  desc "Fixture cask template with binary stanza"
  homepage "https://github.com/OwO-Workshop/owo-mux"

  depends_on arch: :arm64
  depends_on formula: "owo-workshop/owo/owo"
  depends_on macos: :ventura

  app "OwO Mux.app"
  binary "#{appdir}/OwO Mux.app/Contents/MacOS/owo-mux"

  uninstall quit: "dev.constdecimalserrno.owo-mux"

  zap trash: [
    "~/Library/Application Support/owo-mux",
  ]
end
EOF
git -C "$TAP_CASK_TMPL" add .
assert_fails "rejects Cask template declaring a binary stanza" \
  env OWO_TAP_AUDIT_TMPDIR="$TEST_WORK" /bin/bash "$AUDIT_SCRIPT" --tap-dir "$TAP_CASK_TMPL"

# Test 11: Rejects live Cask declaring a binary stanza
TAP_CASK_LIVE="${TEST_WORK}/tap-cask-live-binary"
setup_fixture_tap "$TAP_CASK_LIVE"
cat > "${TAP_CASK_LIVE}/Casks/owo-mux.rb" <<'EOF'
cask "owo-mux" do
  arch arm: "arm64"

  version "0.1.0"
  sha256 "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"

  url "https://github.com/OwO-Workshop/owo-mux/releases/download/v#{version}/OwO-Mux-#{version}-#{arch}.dmg"
  name "OwO Mux"
  desc "Fixture live cask with binary stanza"
  homepage "https://github.com/OwO-Workshop/owo-mux"

  depends_on arch: :arm64
  depends_on formula: "owo-workshop/owo/owo"
  depends_on macos: :ventura

  app "OwO Mux.app"

  uninstall quit: "dev.constdecimalserrno.owo-mux"

  zap trash: [
    "~/Library/Application Support/owo-mux",
  ]

  caveats <<~EOS
    OwO Mux caveats before a trailing binary stanza.
  EOS

  binary "#{appdir}/OwO Mux.app/Contents/MacOS/owo-mux"
end
EOF
git -C "$TAP_CASK_LIVE" add .
assert_fails "rejects live Cask declaring a binary stanza even after caveats heredoc" \
  env OWO_TAP_AUDIT_TMPDIR="$TEST_WORK" /bin/bash "$AUDIT_SCRIPT" --tap-dir "$TAP_CASK_LIVE"

printf 'Summary: %d passed, %d failed\n' "$PASS_COUNT" "$FAIL_COUNT"
if [ "$FAIL_COUNT" -ne 0 ]; then
  exit 1
fi
