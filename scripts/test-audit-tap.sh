#!/usr/bin/env bash
# TDD test suite for scripts/audit-tap.sh policy enforcement.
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
    (pkgshare/"launchd/dev.constdecimalserrno.owod.plist.tmpl").write <<~XML
      <?xml version="1.0" encoding="UTF-8"?>
      <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN"
        "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
      <plist version="1.0">
      <dict>
        <key>Label</key>
        <string>dev.constdecimalserrno.owod</string>
        <key>ProgramArguments</key>
        <array>
          <string>#{opt_libexec}/owod</string>
          <string>--launchd</string>
          <string>--idle-timeout-secs</string>
          <string>120</string>
        </array>
        <key>Sockets</key>
        <dict>
          <key>OwoCtlSocket</key>
          <dict>
            <key>SockFamily</key>
            <string>Unix</string>
            <key>SockType</key>
            <string>Stream</string>
            <key>SockPathName</key>
            <string>__OWO_RUNTIME_DIR__/owod.sock</string>
            <key>SockPathMode</key>
            <integer>384</integer>
          </dict>
          <key>OwoUiSocket</key>
          <dict>
            <key>SockFamily</key>
            <string>Unix</string>
            <key>SockType</key>
            <string>Stream</string>
            <key>SockPathName</key>
            <string>__OWO_RUNTIME_DIR__/ui.sock</string>
            <key>SockPathMode</key>
            <integer>384</integer>
          </dict>
        </dict>
        <key>RunAtLoad</key>
        <false/>
        <key>KeepAlive</key>
        <false/>
        <key>ProcessType</key>
        <string>Standard</string>
        <key>ExitTimeOut</key>
        <integer>5</integer>
        <key>ThrottleInterval</key>
        <integer>1</integer>
      </dict>
      </plist>
    XML
    (pkgshare/"launchd/dev.constdecimalserrno.owo-hw-broker.plist.tmpl").write <<~XML
      <?xml version="1.0" encoding="UTF-8"?>
      <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN"
        "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
      <plist version="1.0">
      <dict>
        <key>Label</key>
        <string>dev.constdecimalserrno.owo-hw-broker</string>
        <key>ProgramArguments</key>
        <array>
          <string>#{opt_libexec}/owo-hw-broker</string>
          <string>--launchd</string>
        </array>
        <key>Sockets</key>
        <dict>
          <key>OwoHwBrokerSocket</key>
          <dict>
            <key>SockFamily</key>
            <string>Unix</string>
            <key>SockType</key>
            <string>Stream</string>
            <key>SockPathName</key>
            <string>__OWO_RUNTIME_DIR__/hardware/broker.sock</string>
            <key>SockPathMode</key>
            <integer>384</integer>
          </dict>
        </dict>
        <key>RunAtLoad</key>
        <false/>
        <key>KeepAlive</key>
        <false/>
        <key>ProcessType</key>
        <string>Standard</string>
        <key>ExitTimeOut</key>
        <integer>5</integer>
        <key>ThrottleInterval</key>
        <integer>1</integer>
      </dict>
      </plist>
    XML
    (share/"owo/components/hardware.json").write <<~JSON
      {
        "schema_version": 1,
        "service_id": "hardware",
        "display_name": "OwO Hardware Broker",
        "binary_path": "#{opt_libexec}/owo-hw-broker",
        "direct_socket": "~/Library/Application Support/owo/hardware/broker.sock",
        "config_file": "hardware.toml",
        "config_schema_path": "#{opt_share}/owo/schemas/hardware.schema.json",
        "default_policy_tier": "off",
        "purge_metadata": { "runtime_dir": "hardware" },
        "cold_start": { "kind": "launchd", "label": "dev.constdecimalserrno.owo-hw-broker" }
      }
    JSON
    (share/"owo/schemas/hardware.schema.json").write <<~JSON
      {
        "$schema": "https://json-schema.org/draft/2020-12/schema",
        "$id": "https://owo-workshop.github.io/owo-spec/schemas/v1/hardware.schema.json",
        "title": "OwO Hardware Config",
        "type": "object"
      }
    JSON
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
    (pkgshare/"launchd/dev.constdecimalserrno.owo-printd.plist.tmpl").write <<~XML
      <?xml version="1.0" encoding="UTF-8"?>
      <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN"
        "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
      <plist version="1.0">
      <dict>
        <key>Label</key>
        <string>dev.constdecimalserrno.owo-printd</string>
        <key>ProgramArguments</key>
        <array>
          <string>#{opt_libexec}/owo-printd</string>
          <string>--launchd</string>
        </array>
        <key>Sockets</key>
        <dict>
          <key>OwoPrintSocket</key>
          <dict>
            <key>SockFamily</key>
            <string>Unix</string>
            <key>SockType</key>
            <string>Stream</string>
            <key>SockPathName</key>
            <string>__OWO_RUNTIME_DIR__/print/control.sock</string>
            <key>SockPathMode</key>
            <integer>384</integer>
          </dict>
        </dict>
        <key>RunAtLoad</key>
        <false/>
        <key>KeepAlive</key>
        <false/>
        <key>ProcessType</key>
        <string>Standard</string>
        <key>ExitTimeOut</key>
        <integer>5</integer>
        <key>ThrottleInterval</key>
        <integer>1</integer>
      </dict>
      </plist>
    XML
    (share/"owo/components/print.json").write <<~JSON
      {
        "schema_version": 1,
        "service_id": "print",
        "display_name": "OwO Print",
        "binary_path": "#{opt_libexec}/owo-printd",
        "direct_socket": "~/Library/Application Support/owo/print/control.sock",
        "config_file": "print.toml",
        "config_schema_path": "#{opt_share}/owo/schemas/print.schema.json",
        "default_policy_tier": "off",
        "purge_metadata": { "runtime_dir": "print" },
        "cold_start": { "kind": "launchd", "label": "dev.constdecimalserrno.owo-printd" }
      }
    JSON
    (share/"owo/schemas/print.schema.json").write <<~JSON
      {
        "$schema": "https://json-schema.org/draft/2020-12/schema",
        "$id": "https://owo-workshop.github.io/owo-spec/schemas/v1/print.schema.json",
        "title": "OwO Print Config",
        "type": "object"
      }
    JSON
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

  cat > "${dir}/Formula/owo-maker.rb" <<'EOF'
class OwoMaker < Formula
  desc "Apple Silicon local-only CAD, ECAD, Blender, and offline DFM daemon"
  homepage "https://github.com/OwO-Workshop/owo-maker"
  url "https://github.com/OwO-Workshop/owo-maker/releases/download/v0.1.0/owo-maker-0.1.0-aarch64-apple-darwin.tar.gz"
  sha256 "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
  license "Apache-2.0"

  depends_on arch: :arm64
  depends_on :macos
  depends_on "owo-workshop/owo/owo"

  def install
    libexec.install "owo-maker"
    (pkgshare/"launchd/dev.constdecimalserrno.owo-maker.plist.tmpl").write <<~XML
      <?xml version="1.0" encoding="UTF-8"?>
      <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN"
        "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
      <plist version="1.0">
      <dict>
        <key>Label</key>
        <string>dev.constdecimalserrno.owo-maker</string>
        <key>ProgramArguments</key>
        <array>
          <string>#{opt_libexec}/owo-maker</string>
          <string>serve</string>
          <string>--launchd</string>
        </array>
        <key>Sockets</key>
        <dict>
          <key>OwoMakerSocket</key>
          <dict>
            <key>SockFamily</key>
            <string>Unix</string>
            <key>SockType</key>
            <string>Stream</string>
            <key>SockPathName</key>
            <string>__OWO_RUNTIME_DIR__/maker/control.sock</string>
            <key>SockPathMode</key>
            <integer>384</integer>
          </dict>
        </dict>
        <key>RunAtLoad</key>
        <false/>
        <key>KeepAlive</key>
        <false/>
        <key>ProcessType</key>
        <string>Standard</string>
        <key>ExitTimeOut</key>
        <integer>5</integer>
        <key>ThrottleInterval</key>
        <integer>1</integer>
      </dict>
      </plist>
    XML
    (share/"owo/components/maker.json").write <<~JSON
      {
        "schema_version": 1,
        "service_id": "maker",
        "display_name": "OwO Maker",
        "binary_path": "#{opt_libexec}/owo-maker",
        "direct_socket": "~/Library/Application Support/owo/maker/control.sock",
        "config_file": "maker.toml",
        "config_schema_path": "#{opt_share}/owo/schemas/maker.schema.json",
        "default_policy_tier": "off",
        "purge_metadata": { "runtime_dir": "maker" },
        "cold_start": { "kind": "launchd", "label": "dev.constdecimalserrno.owo-maker" }
      }
    JSON
    (share/"owo/schemas/maker.schema.json").write <<~JSON
      {
        "$schema": "https://json-schema.org/draft/2020-12/schema",
        "$id": "https://owo-workshop.github.io/owo-spec/schemas/v1/maker.schema.json",
        "title": "OwO Maker Config",
        "type": "object"
      }
    JSON
  end

  test do
    assert_path_exists libexec/"owo-maker"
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
    (share/"owo/components/good.json").write <<~JSON
      {
        "schema_version": 1,
        "service_id": "good",
        "display_name": "OwO Good",
        "binary_path": "#{opt_libexec}/owo-good",
        "config_file": "good.toml",
        "config_schema_path": "#{opt_share}/owo/schemas/good.schema.json",
        "default_policy_tier": "off",
        "purge_metadata": { "runtime_dir": "good" }
      }
    JSON
    (share/"owo/schemas/good.schema.json").write <<~JSON
      {
        "$schema": "https://json-schema.org/draft/2020-12/schema",
        "title": "OwO Good Config",
        "type": "object"
      }
    JSON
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

# Test 12: Rejects inline plist template with SockPathMode = 600 (octal mistake)
TAP_MODE600="${TEST_WORK}/tap-sockpathmode-600"
setup_fixture_tap "$TAP_MODE600"
sed -i '' 's/<integer>384<\/integer>/<integer>600<\/integer>/' "${TAP_MODE600}/Formula/owo-print.rb"
git -C "$TAP_MODE600" add .
assert_fails "rejects inline plist template with SockPathMode = 600" \
  env OWO_TAP_AUDIT_TMPDIR="$TEST_WORK" /bin/bash "$AUDIT_SCRIPT" --tap-dir "$TAP_MODE600"

# Test 13: Rejects standalone .plist.tmpl with SockPathMode = 600
TAP_STANDALONE_600="${TEST_WORK}/tap-standalone-sockpathmode-600"
setup_fixture_tap "$TAP_STANDALONE_600"
mkdir -p -- "${TAP_STANDALONE_600}/launchd"
cat > "${TAP_STANDALONE_600}/launchd/dev.constdecimalserrno.owo-extra.plist.tmpl" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN"
  "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key>
  <string>dev.constdecimalserrno.owo-extra</string>
  <key>Sockets</key>
  <dict>
    <key>ExtraSocket</key>
    <dict>
      <key>SockFamily</key>
      <string>Unix</string>
      <key>SockType</key>
      <string>Stream</string>
      <key>SockPathName</key>
      <string>__OWO_RUNTIME_DIR__/extra.sock</string>
      <key>SockPathMode</key>
      <integer>600</integer>
    </dict>
  </dict>
  <key>RunAtLoad</key>
  <false/>
  <key>KeepAlive</key>
  <false/>
</dict>
</plist>
EOF
git -C "$TAP_STANDALONE_600" add .
assert_fails "rejects standalone .plist.tmpl with SockPathMode = 600" \
  env OWO_TAP_AUDIT_TMPDIR="$TEST_WORK" /bin/bash "$AUDIT_SCRIPT" --tap-dir "$TAP_STANDALONE_600"

# Test 14: Rejects KeepAlive = true in daemon plist template
TAP_KA_PLIST="${TEST_WORK}/tap-keepalive-plist"
setup_fixture_tap "$TAP_KA_PLIST"
ruby -i -e 's = ARGF.read; puts s.sub(%r{<key>KeepAlive</key>\s*<false/>}, "<key>KeepAlive</key>\n        <true/>")' "${TAP_KA_PLIST}/Formula/owo-maker.rb"
git -C "$TAP_KA_PLIST" add .
assert_fails "rejects KeepAlive = true in daemon plist template" \
  env OWO_TAP_AUDIT_TMPDIR="$TEST_WORK" /bin/bash "$AUDIT_SCRIPT" --tap-dir "$TAP_KA_PLIST"

# Test 15: Rejects keep_alive true in service do block
TAP_KA_SVC="${TEST_WORK}/tap-keepalive-service"
setup_fixture_tap "$TAP_KA_SVC"
ruby -i -e 's = ARGF.read; puts s.sub(/^  test do\b/, "  service do\n    run [opt_libexec/\"owo-printd\", \"--launchd\"]\n    keep_alive true\n    run_at_load false\n  end\n\n  test do")' "${TAP_KA_SVC}/Formula/owo-print.rb"
git -C "$TAP_KA_SVC" add .
assert_fails "rejects keep_alive true in service do block" \
  env OWO_TAP_AUDIT_TMPDIR="$TEST_WORK" /bin/bash "$AUDIT_SCRIPT" --tap-dir "$TAP_KA_SVC"

# Test 16: Rejects RunAtLoad = true in daemon plist template
TAP_RAL_PLIST="${TEST_WORK}/tap-runatload-plist"
setup_fixture_tap "$TAP_RAL_PLIST"
ruby -i -e 's = ARGF.read; puts s.sub(%r{<key>RunAtLoad</key>\s*<false/>}, "<key>RunAtLoad</key>\n        <true/>")' "${TAP_RAL_PLIST}/Formula/owo.rb"
git -C "$TAP_RAL_PLIST" add .
assert_fails "rejects RunAtLoad = true in daemon plist template" \
  env OWO_TAP_AUDIT_TMPDIR="$TEST_WORK" /bin/bash "$AUDIT_SCRIPT" --tap-dir "$TAP_RAL_PLIST"

# Test 17: Rejects invalid XML plist via plutil -lint
TAP_BAD_XML="${TEST_WORK}/tap-invalid-plist-xml"
setup_fixture_tap "$TAP_BAD_XML"
sed -i '' 's/<\/plist>/<\/dict>/' "${TAP_BAD_XML}/Formula/owo-maker.rb"
git -C "$TAP_BAD_XML" add .
assert_fails "rejects invalid XML plist via plutil -lint" \
  env OWO_TAP_AUDIT_TMPDIR="$TEST_WORK" /bin/bash "$AUDIT_SCRIPT" --tap-dir "$TAP_BAD_XML"

# Test 18: Continues rejecting preflight/postflight hooks
TAP_POSTFLIGHT="${TEST_WORK}/tap-postflight"
setup_fixture_tap "$TAP_POSTFLIGHT"
cat > "${TAP_POSTFLIGHT}/Casks/owo-mux.rb" <<'EOF'
cask "owo-mux" do
  arch arm: "arm64"

  version "0.1.0"
  sha256 "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"

  url "https://github.com/OwO-Workshop/owo-mux/releases/download/v#{version}/OwO-Mux-#{version}-#{arch}.dmg"
  name "OwO Mux"
  desc "Fixture live cask with forbidden postflight"
  homepage "https://github.com/OwO-Workshop/owo-mux"

  depends_on arch: :arm64
  depends_on formula: "owo-workshop/owo/owo"
  depends_on macos: :ventura

  app "OwO Mux.app"

  postflight do
    system_command "/bin/launchctl", args: ["bootstrap", "gui/501"]
  end

  uninstall quit: "dev.constdecimalserrno.owo-mux"

  zap trash: [
    "~/Library/Application Support/owo-mux",
  ]
end
EOF
git -C "$TAP_POSTFLIGHT" add .
assert_fails "continues rejecting preflight/postflight hooks" \
  env OWO_TAP_AUDIT_TMPDIR="$TEST_WORK" /bin/bash "$AUDIT_SCRIPT" --tap-dir "$TAP_POSTFLIGHT"

# Test 19: Rejects reintroduced Formula/owo-mcp.rb
TAP_MCP_LIVE="${TEST_WORK}/tap-retired-owo-mcp-live"
setup_fixture_tap "$TAP_MCP_LIVE"
cat > "${TAP_MCP_LIVE}/Formula/owo-mcp.rb" <<'EOF'
class OwoMcp < Formula
  desc "Retired standalone MCP router"
  homepage "https://github.com/OwO-Workshop/owo-control"
  url "https://github.com/OwO-Workshop/owo-control/releases/download/v0.1.0/owo-mcp-0.1.0-aarch64-apple-darwin.tar.gz"
  sha256 "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
  license "Apache-2.0"

  depends_on arch: :arm64
  depends_on :macos
  depends_on "owo-workshop/owo/owo"

  def install
    libexec.install "owo-mcp"
  end
end
EOF
git -C "$TAP_MCP_LIVE" add .
assert_fails "rejects reintroduced Formula/owo-mcp.rb" \
  env OWO_TAP_AUDIT_TMPDIR="$TEST_WORK" /bin/bash "$AUDIT_SCRIPT" --tap-dir "$TAP_MCP_LIVE"

# Test 20: Rejects reintroduced Formula/templates/owo-mcp.rb.tmpl
TAP_MCP_TMPL="${TEST_WORK}/tap-retired-owo-mcp-tmpl"
setup_fixture_tap "$TAP_MCP_TMPL"
mkdir -p -- "${TAP_MCP_TMPL}/Formula/templates"
printf '# retired template\n' > "${TAP_MCP_TMPL}/Formula/templates/owo-mcp.rb.tmpl"
git -C "$TAP_MCP_TMPL" add .
assert_fails "rejects reintroduced Formula/templates/owo-mcp.rb.tmpl" \
  env OWO_TAP_AUDIT_TMPDIR="$TEST_WORK" /bin/bash "$AUDIT_SCRIPT" --tap-dir "$TAP_MCP_TMPL"

# Test 21: Rejects reintroduced Formula/owo-cad-mcp.rb
TAP_CAD_MCP_LIVE="${TEST_WORK}/tap-retired-owo-cad-mcp-live"
setup_fixture_tap "$TAP_CAD_MCP_LIVE"
cat > "${TAP_CAD_MCP_LIVE}/Formula/owo-cad-mcp.rb" <<'EOF'
class OwoCadMcp < Formula
  desc "Retired standalone CAD MCP router"
  homepage "https://github.com/OwO-Workshop/owo-maker"
  url "https://github.com/OwO-Workshop/owo-maker/releases/download/v0.1.0/owo-cad-mcp-0.1.0-aarch64-apple-darwin.tar.gz"
  sha256 "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
  license "Apache-2.0"

  depends_on arch: :arm64
  depends_on :macos
  depends_on "owo-workshop/owo/owo"

  def install
    libexec.install "owo-cad-mcp"
  end
end
EOF
git -C "$TAP_CAD_MCP_LIVE" add .
assert_fails "rejects reintroduced Formula/owo-cad-mcp.rb" \
  env OWO_TAP_AUDIT_TMPDIR="$TEST_WORK" /bin/bash "$AUDIT_SCRIPT" --tap-dir "$TAP_CAD_MCP_LIVE"

# Test 22: Rejects reintroduced Formula/templates/owo-cad-mcp.rb.tmpl
TAP_CAD_MCP_TMPL="${TEST_WORK}/tap-retired-owo-cad-mcp-tmpl"
setup_fixture_tap "$TAP_CAD_MCP_TMPL"
mkdir -p -- "${TAP_CAD_MCP_TMPL}/Formula/templates"
printf '# retired template\n' > "${TAP_CAD_MCP_TMPL}/Formula/templates/owo-cad-mcp.rb.tmpl"
git -C "$TAP_CAD_MCP_TMPL" add .
assert_fails "rejects reintroduced Formula/templates/owo-cad-mcp.rb.tmpl" \
  env OWO_TAP_AUDIT_TMPDIR="$TEST_WORK" /bin/bash "$AUDIT_SCRIPT" --tap-dir "$TAP_CAD_MCP_TMPL"

# Test 23: Rejects legacy bin/ installs in owo-harness (no #32 allowlist)
TAP_LEGACY_HARNESS="${TEST_WORK}/tap-legacy-harness-bin"
setup_fixture_tap "$TAP_LEGACY_HARNESS"
cat > "${TAP_LEGACY_HARNESS}/Formula/owo-harness.rb" <<'EOF'
class OwoHarness < Formula
  desc "Legacy harness installing into bin/"
  homepage "https://github.com/OwO-Workshop/owo-harness"
  url "https://github.com/OwO-Workshop/owo-harness/releases/download/v0.2.3/owo-harness-0.2.3.tar.gz"
  sha256 "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
  license "MIT"

  depends_on arch: :arm64
  depends_on :macos
  depends_on "owo-workshop/owo/owo"

  def install
    (bin/"owo-harness-init").write "#!/bin/sh\n"
  end
end
EOF
git -C "$TAP_LEGACY_HARNESS" add .
assert_fails "rejects owo-harness formula installing into bin/ (allowlist removed)" \
  env OWO_TAP_AUDIT_TMPDIR="$TEST_WORK" /bin/bash "$AUDIT_SCRIPT" --tap-dir "$TAP_LEGACY_HARNESS"

# Test 24: Rejects component formula omitting share/owo/components manifest install
TAP_NO_MANIFEST="${TEST_WORK}/tap-no-manifest"
setup_fixture_tap "$TAP_NO_MANIFEST"
cat > "${TAP_NO_MANIFEST}/Formula/owo-widget.rb" <<'EOF'
class OwoWidget < Formula
  desc "Component formula missing drop-in manifest"
  homepage "https://github.com/OwO-Workshop/owo-widget"
  url "https://github.com/OwO-Workshop/owo-widget/releases/download/v0.1.0/owo-widget-0.1.0-aarch64-apple-darwin.tar.gz"
  sha256 "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
  license "Apache-2.0"

  depends_on arch: :arm64
  depends_on :macos
  depends_on "owo-workshop/owo/owo"

  def install
    libexec.install "owo-widget"
    (share/"owo/schemas/widget.schema.json").write '{"type":"object"}'
  end
end
EOF
git -C "$TAP_NO_MANIFEST" add .
assert_fails "rejects component formula omitting share/owo/components manifest" \
  env OWO_TAP_AUDIT_TMPDIR="$TEST_WORK" /bin/bash "$AUDIT_SCRIPT" --tap-dir "$TAP_NO_MANIFEST"

# Test 25: Rejects component formula omitting share/owo/schemas schema install
TAP_NO_SCHEMA="${TEST_WORK}/tap-no-schema"
setup_fixture_tap "$TAP_NO_SCHEMA"
cat > "${TAP_NO_SCHEMA}/Formula/owo-widget.rb" <<'EOF'
class OwoWidget < Formula
  desc "Component formula missing drop-in schema"
  homepage "https://github.com/OwO-Workshop/owo-widget"
  url "https://github.com/OwO-Workshop/owo-widget/releases/download/v0.1.0/owo-widget-0.1.0-aarch64-apple-darwin.tar.gz"
  sha256 "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
  license "Apache-2.0"

  depends_on arch: :arm64
  depends_on :macos
  depends_on "owo-workshop/owo/owo"

  def install
    libexec.install "owo-widget"
    (share/"owo/components/widget.json").write <<~JSON
      {
        "schema_version": 1,
        "service_id": "widget",
        "display_name": "OwO Widget",
        "binary_path": "#{opt_libexec}/owo-widget",
        "default_policy_tier": "off",
        "purge_metadata": { "runtime_dir": "widget" }
      }
    JSON
  end
end
EOF
git -C "$TAP_NO_SCHEMA" add .
assert_fails "rejects component formula omitting share/owo/schemas schema" \
  env OWO_TAP_AUDIT_TMPDIR="$TEST_WORK" /bin/bash "$AUDIT_SCRIPT" --tap-dir "$TAP_NO_SCHEMA"

# Test 26: Rejects inline component manifest with mismatched service_id or invalid schema_version
TAP_BAD_MANIFEST="${TEST_WORK}/tap-bad-manifest"
setup_fixture_tap "$TAP_BAD_MANIFEST"
cat > "${TAP_BAD_MANIFEST}/Formula/owo-widget.rb" <<'EOF'
class OwoWidget < Formula
  desc "Component formula with mismatched manifest service_id"
  homepage "https://github.com/OwO-Workshop/owo-widget"
  url "https://github.com/OwO-Workshop/owo-widget/releases/download/v0.1.0/owo-widget-0.1.0-aarch64-apple-darwin.tar.gz"
  sha256 "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
  license "Apache-2.0"

  depends_on arch: :arm64
  depends_on :macos
  depends_on "owo-workshop/owo/owo"

  def install
    libexec.install "owo-widget"
    (share/"owo/components/widget.json").write <<~JSON
      {
        "schema_version": 1,
        "service_id": "wrong-id",
        "display_name": "OwO Widget",
        "binary_path": "#{opt_libexec}/owo-widget",
        "default_policy_tier": "off",
        "purge_metadata": { "runtime_dir": "widget" }
      }
    JSON
    (share/"owo/schemas/widget.schema.json").write '{"type":"object"}'
  end
end
EOF
git -C "$TAP_BAD_MANIFEST" add .
assert_fails "rejects inline component manifest with mismatched service_id" \
  env OWO_TAP_AUDIT_TMPDIR="$TEST_WORK" /bin/bash "$AUDIT_SCRIPT" --tap-dir "$TAP_BAD_MANIFEST"

# Test 27: Allows suite meta-formulae and standalone companions without share/owo/components
TAP_ALLOWLIST="${TEST_WORK}/tap-allowlist-companions"
setup_fixture_tap "$TAP_ALLOWLIST"
cat > "${TAP_ALLOWLIST}/Formula/owo-suite-dev.rb" <<'EOF'
class OwoSuiteDev < Formula
  desc "Suite meta-formula"
  homepage "https://github.com/OwO-Workshop/homebrew-owo"
  url "https://github.com/OwO-Workshop/homebrew-owo/archive/e6d73599a528e26804aed06e2c96ca3c2042fbb4.tar.gz"
  version "0.1.0"
  sha256 "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
  license "MIT"

  depends_on arch: :arm64
  depends_on :macos
  depends_on "owo-workshop/owo/owo"

  def install
    (pkgshare/"suite.txt").write "profile=dev\n"
  end
end
EOF
cat > "${TAP_ALLOWLIST}/Formula/owo-monitor.rb" <<'EOF'
class OwoMonitor < Formula
  desc "Standalone companion TUI"
  homepage "https://github.com/OwO-Workshop/owo-harness"
  url "https://github.com/OwO-Workshop/owo-harness/releases/download/companions-v0.2.0/owo-monitor-0.2.0-aarch64-apple-darwin.tar.gz"
  sha256 "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
  license "MIT"

  depends_on arch: :arm64
  depends_on :macos
  depends_on "owo-workshop/owo/owo"

  def install
    libexec.install "bin/owo-monitor"
  end
end
EOF
cat > "${TAP_ALLOWLIST}/Formula/owo-statusline.rb" <<'EOF'
class OwoStatusline < Formula
  desc "Standalone companion statusline"
  homepage "https://github.com/OwO-Workshop/owo-harness"
  url "https://github.com/OwO-Workshop/owo-harness/releases/download/companions-v0.2.0/owo-statusline-0.2.0-aarch64-apple-darwin.tar.gz"
  sha256 "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
  license "MIT"

  depends_on arch: :arm64
  depends_on :macos
  depends_on "owo-workshop/owo/owo"

  def install
    libexec.install "statusline.py"
  end
end
EOF
git -C "$TAP_ALLOWLIST" add .
assert_passes "allows suite meta-formulae and standalone companions without share/owo/components" \
  env OWO_TAP_AUDIT_TMPDIR="$TEST_WORK" /bin/bash "$AUDIT_SCRIPT" --tap-dir "$TAP_ALLOWLIST"

# Test 28: Rejects retired files (Formula/owo-macros.rb, control-panel, owo-studio, code-buddy) and retired identifier references
TAP_RETIRED_MACROS="${TEST_WORK}/tap-retired-macros-formula"
setup_fixture_tap "$TAP_RETIRED_MACROS"
cat > "${TAP_RETIRED_MACROS}/Formula/owo-macros.rb" <<'EOF'
class OwoMacros < Formula
  desc "Retired legacy shell formula"
  homepage "https://github.com/OwO-Workshop/owo-macros"
  url "https://github.com/OwO-Workshop/owo-macros/releases/download/v0.1.0/owo-macros-0.1.0.tar.gz"
  sha256 "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
  depends_on arch: :arm64
  depends_on "owo-workshop/owo/owo"
  def install
    libexec.install "owo-macros"
  end
end
EOF
git -C "$TAP_RETIRED_MACROS" add .
assert_fails "rejects retired Formula/owo-macros.rb" \
  env OWO_TAP_AUDIT_TMPDIR="$TEST_WORK" /bin/bash "$AUDIT_SCRIPT" --tap-dir "$TAP_RETIRED_MACROS"

for retired_name in control-panel owo-studio code-buddy; do
  TAP_RET="${TEST_WORK}/tap-retired-${retired_name}"
  setup_fixture_tap "$TAP_RET"
  printf '# retired\n' > "${TAP_RET}/Formula/${retired_name}.rb"
  git -C "$TAP_RET" add .
  assert_fails "rejects retired Formula/${retired_name}.rb" \
    env OWO_TAP_AUDIT_TMPDIR="$TEST_WORK" /bin/bash "$AUDIT_SCRIPT" --tap-dir "$TAP_RET"
done

TAP_RET_REF="${TEST_WORK}/tap-retired-id-ref"
setup_fixture_tap "$TAP_RET_REF"
cat > "${TAP_RET_REF}/Formula/owo-widget.rb" <<'EOF'
class OwoWidget < Formula
  desc "References retired owo-studio identifier"
  homepage "https://github.com/OwO-Workshop/owo-widget"
  url "https://github.com/OwO-Workshop/owo-widget/releases/download/v0.1.0/owo-widget-0.1.0-aarch64-apple-darwin.tar.gz"
  sha256 "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
  license "Apache-2.0"

  depends_on arch: :arm64
  depends_on :macos
  depends_on "owo-workshop/owo/owo"

  def install
    libexec.install "owo-widget"
    (share/"owo/components/widget.json").write <<~JSON
      {
        "schema_version": 1,
        "service_id": "widget",
        "display_name": "OwO Widget",
        "binary_path": "#{opt_libexec}/owo-widget",
        "default_policy_tier": "off",
        "purge_metadata": { "runtime_dir": "widget" }
      }
    JSON
    (share/"owo/schemas/widget.schema.json").write '{"type":"object"}'
  end
end
EOF
git -C "$TAP_RET_REF" add .
assert_fails "rejects retired identifier (owo-studio) referenced inside Formula" \
  env OWO_TAP_AUDIT_TMPDIR="$TEST_WORK" /bin/bash "$AUDIT_SCRIPT" --tap-dir "$TAP_RET_REF"

# Test 29: Fails closed on raw commit-SHA archive URL in product formula (suites remain allowed per Test 27)
TAP_COMMIT_SHA="${TEST_WORK}/tap-product-commit-sha"
setup_fixture_tap "$TAP_COMMIT_SHA"
cat > "${TAP_COMMIT_SHA}/Formula/owo-widget.rb" <<'EOF'
class OwoWidget < Formula
  desc "Product formula with raw commit-SHA archive URL"
  homepage "https://github.com/OwO-Workshop/owo-widget"
  url "https://github.com/OwO-Workshop/owo-widget/archive/e6d73599a528e26804aed06e2c96ca3c2042fbb4.tar.gz"
  version "0.1.0"
  sha256 "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
  license "Apache-2.0"

  depends_on arch: :arm64
  depends_on :macos
  depends_on "owo-workshop/owo/owo"

  def install
    libexec.install "owo-widget"
    (share/"owo/components/widget.json").write <<~JSON
      {
        "schema_version": 1,
        "service_id": "widget",
        "display_name": "OwO Widget",
        "binary_path": "#{opt_libexec}/owo-widget",
        "default_policy_tier": "off",
        "purge_metadata": { "runtime_dir": "widget" }
      }
    JSON
    (share/"owo/schemas/widget.schema.json").write '{"type":"object"}'
  end
end
EOF
git -C "$TAP_COMMIT_SHA" add .
assert_fails "rejects raw commit-SHA archive URL in product formula" \
  env OWO_TAP_AUDIT_TMPDIR="$TEST_WORK" /bin/bash "$AUDIT_SCRIPT" --tap-dir "$TAP_COMMIT_SHA"

# Test 30: Validates nested ui_surface, cold_start, and purge_metadata fields in inline owo-component.json
TAP_NESTED_OK="${TEST_WORK}/tap-nested-manifest-ok"
setup_fixture_tap "$TAP_NESTED_OK"
cat > "${TAP_NESTED_OK}/Formula/owo-widget.rb" <<'EOF'
class OwoWidget < Formula
  desc "Product formula with valid nested manifest fields"
  homepage "https://github.com/OwO-Workshop/owo-widget"
  url "https://github.com/OwO-Workshop/owo-widget/releases/download/v0.1.0/owo-widget-0.1.0-aarch64-apple-darwin.tar.gz"
  sha256 "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
  license "Apache-2.0"

  depends_on arch: :arm64
  depends_on :macos
  depends_on "owo-workshop/owo/owo"

  def install
    libexec.install "owo-widget"
    (share/"owo/components/widget.json").write <<~JSON
      {
        "schema_version": 1,
        "service_id": "widget",
        "display_name": "OwO Widget",
        "binary_path": "#{opt_libexec}/owo-widget",
        "default_policy_tier": "off",
        "ui_surface": {
          "surface": "widget",
          "title": "OwO Widget",
          "description": "Widget panel",
          "bundle_dir": "ui/widget",
          "icon": "widget.svg"
        },
        "purge_metadata": {
          "runtime_dir": "widget",
          "bundle_id": "dev.constdecimalserrno.owo-widget",
          "keychain_service": "owo-widget",
          "tcc_reset": false
        },
        "cold_start": {
          "kind": "launchd",
          "label": "dev.constdecimalserrno.owo-widget"
        }
      }
    JSON
    (share/"owo/schemas/widget.schema.json").write '{"type":"object"}'
  end
end
EOF
git -C "$TAP_NESTED_OK" add .
assert_passes "accepts inline component manifest with valid nested ui_surface, cold_start, and purge_metadata" \
  env OWO_TAP_AUDIT_TMPDIR="$TEST_WORK" /bin/bash "$AUDIT_SCRIPT" --tap-dir "$TAP_NESTED_OK"

TAP_BAD_UI="${TEST_WORK}/tap-bad-ui-surface"
setup_fixture_tap "$TAP_BAD_UI"
cat > "${TAP_BAD_UI}/Formula/owo-widget.rb" <<'EOF'
class OwoWidget < Formula
  desc "Product formula with traversal in ui_surface.bundle_dir"
  homepage "https://github.com/OwO-Workshop/owo-widget"
  url "https://github.com/OwO-Workshop/owo-widget/releases/download/v0.1.0/owo-widget-0.1.0-aarch64-apple-darwin.tar.gz"
  sha256 "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
  license "Apache-2.0"

  depends_on arch: :arm64
  depends_on :macos
  depends_on "owo-workshop/owo/owo"

  def install
    libexec.install "owo-widget"
    (share/"owo/components/widget.json").write <<~JSON
      {
        "schema_version": 1,
        "service_id": "widget",
        "display_name": "OwO Widget",
        "binary_path": "#{opt_libexec}/owo-widget",
        "default_policy_tier": "off",
        "ui_surface": {
          "surface": "widget",
          "title": "OwO Widget",
          "description": "Widget panel",
          "bundle_dir": "../escape"
        },
        "purge_metadata": { "runtime_dir": "widget" }
      }
    JSON
    (share/"owo/schemas/widget.schema.json").write '{"type":"object"}'
  end
end
EOF
git -C "$TAP_BAD_UI" add .
assert_fails "rejects inline component manifest with path traversal in ui_surface.bundle_dir" \
  env OWO_TAP_AUDIT_TMPDIR="$TEST_WORK" /bin/bash "$AUDIT_SCRIPT" --tap-dir "$TAP_BAD_UI"

TAP_BAD_COLD="${TEST_WORK}/tap-bad-cold-start"
setup_fixture_tap "$TAP_BAD_COLD"
cat > "${TAP_BAD_COLD}/Formula/owo-widget.rb" <<'EOF'
class OwoWidget < Formula
  desc "Product formula with invalid cold_start.kind"
  homepage "https://github.com/OwO-Workshop/owo-widget"
  url "https://github.com/OwO-Workshop/owo-widget/releases/download/v0.1.0/owo-widget-0.1.0-aarch64-apple-darwin.tar.gz"
  sha256 "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
  license "Apache-2.0"

  depends_on arch: :arm64
  depends_on :macos
  depends_on "owo-workshop/owo/owo"

  def install
    libexec.install "owo-widget"
    (share/"owo/components/widget.json").write <<~JSON
      {
        "schema_version": 1,
        "service_id": "widget",
        "display_name": "OwO Widget",
        "binary_path": "#{opt_libexec}/owo-widget",
        "default_policy_tier": "off",
        "purge_metadata": { "runtime_dir": "widget" },
        "cold_start": { "kind": "systemd" }
      }
    JSON
    (share/"owo/schemas/widget.schema.json").write '{"type":"object"}'
  end
end
EOF
git -C "$TAP_BAD_COLD" add .
assert_fails "rejects inline component manifest with invalid cold_start.kind" \
  env OWO_TAP_AUDIT_TMPDIR="$TEST_WORK" /bin/bash "$AUDIT_SCRIPT" --tap-dir "$TAP_BAD_COLD"

TAP_BAD_PURGE="${TEST_WORK}/tap-bad-purge-metadata"
setup_fixture_tap "$TAP_BAD_PURGE"
cat > "${TAP_BAD_PURGE}/Formula/owo-widget.rb" <<'EOF'
class OwoWidget < Formula
  desc "Product formula with invalid purge_metadata.tcc_reset"
  homepage "https://github.com/OwO-Workshop/owo-widget"
  url "https://github.com/OwO-Workshop/owo-widget/releases/download/v0.1.0/owo-widget-0.1.0-aarch64-apple-darwin.tar.gz"
  sha256 "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
  license "Apache-2.0"

  depends_on arch: :arm64
  depends_on :macos
  depends_on "owo-workshop/owo/owo"

  def install
    libexec.install "owo-widget"
    (share/"owo/components/widget.json").write <<~JSON
      {
        "schema_version": 1,
        "service_id": "widget",
        "display_name": "OwO Widget",
        "binary_path": "#{opt_libexec}/owo-widget",
        "default_policy_tier": "off",
        "purge_metadata": { "runtime_dir": "widget", "tcc_reset": "yes" }
      }
    JSON
    (share/"owo/schemas/widget.schema.json").write '{"type":"object"}'
  end
end
EOF
git -C "$TAP_BAD_PURGE" add .
assert_fails "rejects inline component manifest with non-boolean purge_metadata.tcc_reset" \
  env OWO_TAP_AUDIT_TMPDIR="$TEST_WORK" /bin/bash "$AUDIT_SCRIPT" --tap-dir "$TAP_BAD_PURGE"

# Test 32: Rejects Cask referencing or mutating .app/Contents/Resources/
TAP_CASK_RES="${TEST_WORK}/tap-cask-resources"
setup_fixture_tap "$TAP_CASK_RES"
cat > "${TAP_CASK_RES}/Casks/owo-mux.rb" <<'EOF'
cask "owo-mux" do
  version "0.1.0"
  sha256 "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
  url "https://github.com/OwO-Workshop/owo-mux/releases/download/v0.1.0/OwO-Mux-0.1.0-arm64.dmg"
  name "OwO Mux"
  desc "Test cask mutating bundle resources"
  homepage "https://github.com/OwO-Workshop/owo-mux"
  depends_on arch: :arm64
  depends_on formula: "owo-workshop/owo/owo"
  app "OwO Mux.app"
  artifact "#{appdir}/OwO Mux.app/Contents/Resources/owo-component.json", target: "#{HOMEBREW_PREFIX}/share/owo/components/mux.json"
  uninstall quit: "dev.constdecimalserrno.owo-mux"
  zap trash: ["~/.config/owo/mux.toml"]
end
EOF
git -C "$TAP_CASK_RES" add .
assert_fails "rejects live Cask copying/mutating .app/Contents/Resources/" \
  env OWO_TAP_AUDIT_TMPDIR="$TEST_WORK" /bin/bash "$AUDIT_SCRIPT" --tap-dir "$TAP_CASK_RES"

# Test 33: Rejects Cask template referencing .app/Contents/Resources/
TAP_TMPL_RES="${TEST_WORK}/tap-cask-tmpl-resources"
setup_fixture_tap "$TAP_TMPL_RES"
cat > "${TAP_TMPL_RES}/Casks/templates/owo-mux.rb.tmpl" <<'EOF'
cask "owo-mux" do
  version "__VERSION__"
  sha256 "__SHA256__"
  url "https://github.com/OwO-Workshop/owo-mux/releases/download/v#{version}/OwO-Mux-#{version}-arm64.dmg"
  name "OwO Mux"
  desc "Test cask template mutating bundle resources"
  homepage "https://github.com/OwO-Workshop/owo-mux"
  depends_on arch: :arm64
  depends_on formula: "owo-workshop/owo/owo"
  app "OwO Mux.app"
  artifact "#{staged_path}/OwO Mux.app/Contents/Resources/owo-component.json", target: "#{HOMEBREW_PREFIX}/share/owo/components/mux.json"
  uninstall quit: "dev.constdecimalserrno.owo-mux"
  zap trash: ["~/.config/owo/mux.toml"]
end
EOF
git -C "$TAP_TMPL_RES" add .
assert_fails "rejects Cask template referencing .app/Contents/Resources/" \
  env OWO_TAP_AUDIT_TMPDIR="$TEST_WORK" /bin/bash "$AUDIT_SCRIPT" --tap-dir "$TAP_TMPL_RES"

# Test 34: Rejects Cask declaring uninstall_preflight / uninstall_postflight or single-line postflight
TAP_CASK_UHOOK="${TEST_WORK}/tap-cask-uninstall-hook"
setup_fixture_tap "$TAP_CASK_UHOOK"
cat > "${TAP_CASK_UHOOK}/Casks/owo-speak.rb" <<'EOF'
cask "owo-speak" do
  version "0.1.0"
  sha256 "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
  url "https://github.com/OwO-Workshop/owo-speak/releases/download/v0.1.0/OwO-Speak-0.1.0-arm64.dmg"
  name "OwO Speak"
  desc "Test cask with uninstall_preflight hook"
  homepage "https://github.com/OwO-Workshop/owo-speak"
  depends_on arch: :arm64
  depends_on formula: "owo-workshop/owo/owo"
  app "OwO Speak.app"
  uninstall_preflight do
    system_command "/usr/bin/security", args: ["delete-generic-password", "-s", "dev.constdecimalserrno.owo-speak"]
  end
  uninstall quit: "dev.constdecimalserrno.owo-speak"
  zap trash: ["~/.config/owo/speak.toml"]
end
EOF
git -C "$TAP_CASK_UHOOK" add .
assert_fails "rejects Cask with uninstall_preflight hook" \
  env OWO_TAP_AUDIT_TMPDIR="$TEST_WORK" /bin/bash "$AUDIT_SCRIPT" --tap-dir "$TAP_CASK_UHOOK"

TAP_CASK_INLINE_PF="${TEST_WORK}/tap-cask-inline-postflight"
setup_fixture_tap "$TAP_CASK_INLINE_PF"
cat > "${TAP_CASK_INLINE_PF}/Casks/owo-speak.rb" <<'EOF'
cask "owo-speak" do
  version "0.1.0"
  sha256 "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
  url "https://github.com/OwO-Workshop/owo-speak/releases/download/v0.1.0/OwO-Speak-0.1.0-arm64.dmg"
  name "OwO Speak"
  desc "Test cask with inline postflight brace block"
  homepage "https://github.com/OwO-Workshop/owo-speak"
  depends_on arch: :arm64
  depends_on formula: "owo-workshop/owo/owo"
  app "OwO Speak.app"
  postflight { system_command "/usr/bin/true" }
  uninstall quit: "dev.constdecimalserrno.owo-speak"
  zap trash: ["~/.config/owo/speak.toml"]
end
EOF
git -C "$TAP_CASK_INLINE_PF" add .
assert_fails "rejects Cask with single-line brace postflight block" \
  env OWO_TAP_AUDIT_TMPDIR="$TEST_WORK" /bin/bash "$AUDIT_SCRIPT" --tap-dir "$TAP_CASK_INLINE_PF"

# Test 35: Rejects live Cask with sha256 :no_check
TAP_CASK_NOCHECK="${TEST_WORK}/tap-cask-no-check"
setup_fixture_tap "$TAP_CASK_NOCHECK"
cat > "${TAP_CASK_NOCHECK}/Casks/owo-macros.rb" <<'EOF'
cask "owo-macros" do
  version "0.1.0"
  sha256 :no_check
  url "https://github.com/OwO-Workshop/owo-macros/releases/download/v0.1.0/OwO-Macros-0.1.0-arm64.dmg"
  name "OwO Macros"
  desc "Test cask with sha256 :no_check"
  homepage "https://github.com/OwO-Workshop/owo-macros"
  depends_on arch: :arm64
  depends_on formula: "owo-workshop/owo/owo"
  app "OwO Macros.app"
  uninstall quit: "dev.constdecimalserrno.owo-macros"
  zap trash: ["~/.config/owo/macros.toml"]
end
EOF
git -C "$TAP_CASK_NOCHECK" add .
assert_fails "rejects live Cask with sha256 :no_check" \
  env OWO_TAP_AUDIT_TMPDIR="$TEST_WORK" /bin/bash "$AUDIT_SCRIPT" --tap-dir "$TAP_CASK_NOCHECK"

# Test 36: Accepts Formula/owo.rb installing bin/owo (nested tarball layout) and still rejects bin/owod
TAP_OWO_NESTED="${TEST_WORK}/tap-owo-nested-bin"
setup_fixture_tap "$TAP_OWO_NESTED"
ruby -e '
  p = ARGV[0]
  s = File.read(p)
  s.sub!(/bin\.install "owo"/, "if File.exist?(\"bin/owo\")\n      bin.install \"bin/owo\"\n    else\n      bin.install \"owo\"\n    end")
  File.write(p, s)
' "${TAP_OWO_NESTED}/Formula/owo.rb"
git -C "$TAP_OWO_NESTED" add .
assert_passes "accepts Formula/owo.rb installing bin/owo from nested tarball" \
  env OWO_TAP_AUDIT_TMPDIR="$TEST_WORK" /bin/bash "$AUDIT_SCRIPT" --tap-dir "$TAP_OWO_NESTED"

TAP_OWO_BAD_NESTED="${TEST_WORK}/tap-owo-bad-nested-bin"
setup_fixture_tap "$TAP_OWO_BAD_NESTED"
ruby -e '
  p = ARGV[0]
  s = File.read(p)
  s.sub!(/bin\.install "owo"/, "bin.install \"bin/owo\"\n    bin.install \"bin/owod\"")
  File.write(p, s)
' "${TAP_OWO_BAD_NESTED}/Formula/owo.rb"
git -C "$TAP_OWO_BAD_NESTED" add .
assert_fails "rejects Formula/owo.rb installing bin/owod into bin/" \
  env OWO_TAP_AUDIT_TMPDIR="$TEST_WORK" /bin/bash "$AUDIT_SCRIPT" --tap-dir "$TAP_OWO_BAD_NESTED"

# Test 37: Real Formula/{owo,owo-maker,owo-print,owo-room}.rb support both nested libexec/bin and flat tarballs + canonical launchd keys
assert_passes "real Formula/{owo,owo-maker,owo-print,owo-room}.rb handle nested & flat tarball layouts and canonical launchd contracts" \
  ruby -e '
    require "fileutils"
    require "pathname"

    class MockDir
      attr_reader :path, :installed
      def initialize(path)
        @path = Pathname.new(path)
        @installed = []
      end
      def install(*args)
        args.flatten.each do |src|
          raise "missing source #{src}" unless File.exist?(src)
          @installed << [src, File.basename(src)]
        end
      end
      def /(sub)
        MockFile.new(@path / sub)
      end
    end

    class MockFile
      attr_reader :path
      def initialize(path)
        @path = Pathname.new(path)
      end
      def write(content)
        FileUtils.mkdir_p(@path.dirname)
        File.write(@path, content)
      end
      def install(*args)
        FileUtils.mkdir_p(@path)
        args.flatten.each do |src|
          raise "missing source #{src}" unless File.exist?(src)
          FileUtils.cp_r(src, @path / File.basename(src))
        end
      end
    end

    class Formula
      class << self
        def desc(_ = nil); end
        def homepage(_ = nil); end
        def url(_ = nil); end
        def sha256(_ = nil); end
        def license(_ = nil); end
        def depends_on(_ = nil); end
        def test(&blk); @test_block = blk; end
      end
      attr_reader :bin, :libexec, :pkgshare, :share
      def initialize(root)
        @root = Pathname.new(root)
        @bin = MockDir.new(@root / "bin")
        @libexec = MockDir.new(@root / "libexec")
        @pkgshare = MockDir.new(@root / "pkgshare")
        @share = MockDir.new(@root / "share")
      end
      def opt_libexec; (@root / "opt_libexec").to_s; end
      def opt_share; (@root / "opt_share").to_s; end
    end

    repo_root, work_root = ARGV
    load File.join(repo_root, "Formula/owo.rb")
    load File.join(repo_root, "Formula/owo-maker.rb")
    load File.join(repo_root, "Formula/owo-print.rb")
    load File.join(repo_root, "Formula/owo-room.rb")

    cases = [
      [Owo, "nested", %w[bin/owo libexec/owod libexec/owo-fetch libexec/owo-hw-broker], %w[owo], %w[owo-hw-broker owo-fetch owod]],
      [Owo, "flat", %w[owo owod owo-fetch owo-hw-broker], %w[owo], %w[owo-hw-broker owo-fetch owod]],
      [OwoMaker, "nested", %w[libexec/owo-maker], [], %w[owo-maker]],
      [OwoMaker, "flat", %w[owo-maker], [], %w[owo-maker]],
      [OwoPrint, "nested", %w[libexec/owo-printd], [], %w[owo-printd]],
      [OwoPrint, "flat", %w[owo-printd], [], %w[owo-printd]],
      [OwoRoom, "nested", %w[libexec/owo-roomd share/owo/ui/room/index.html], [], %w[owo-roomd]],
      [OwoRoom, "flat", %w[owo-roomd], [], %w[owo-roomd]],
    ]

    cases.each do |klass, layout, files, exp_bin, exp_libexec|
      stage = File.join(work_root, "layout-#{klass.name}-#{layout}")
      src_dir = File.join(stage, "src")
      out_dir = File.join(stage, "out")
      FileUtils.rm_rf(stage)
      files.each do |rel|
        full = File.join(src_dir, rel)
        FileUtils.mkdir_p(File.dirname(full))
        File.write(full, "#!/bin/sh\n")
      end
      inst = klass.new(out_dir)
      Dir.chdir(src_dir) { inst.install }
      got_bin = inst.bin.installed.map(&:last).sort
      got_libexec = inst.libexec.installed.map(&:last).sort
      raise "#{klass.name} (#{layout}) bin mismatch: got #{got_bin.inspect}, want #{exp_bin.sort.inspect}" unless got_bin == exp_bin.sort
      raise "#{klass.name} (#{layout}) libexec mismatch: got #{got_libexec.inspect}, want #{exp_libexec.sort.inspect}" unless got_libexec == exp_libexec.sort

      if klass == OwoMaker
        plist = File.read(File.join(out_dir, "pkgshare/launchd/dev.constdecimalserrno.owo-maker.plist.tmpl"))
        raise "OwoMaker plist missing OwoMakerControlSocket" unless plist.include?("<key>OwoMakerControlSocket</key>")
        raise "OwoMaker plist still has OwoMakerSocket" if plist.include?("<key>OwoMakerSocket</key>")
        raise "OwoMaker plist missing --idle-timeout-secs 120" unless plist.include?("<string>--idle-timeout-secs</string>") && plist.include?("<string>120</string>")
      elsif klass == OwoPrint
        plist = File.read(File.join(out_dir, "pkgshare/launchd/dev.constdecimalserrno.owo-printd.plist.tmpl"))
        raise "OwoPrint plist missing OwoPrintControlSocket" unless plist.include?("<key>OwoPrintControlSocket</key>")
        raise "OwoPrint plist still has OwoPrintSocket" if plist.include?("<key>OwoPrintSocket</key>")
      elsif klass == OwoRoom
        plist = File.read(File.join(out_dir, "pkgshare/launchd/dev.constdecimalserrno.owo-roomd.plist.tmpl"))
        raise "OwoRoom plist missing OwoRoomControlSocket" unless plist.include?("<key>OwoRoomControlSocket</key>")
        raise "OwoRoom plist still has OwoRoomSocket" if plist.include?("<key>OwoRoomSocket</key>")
        if layout == "nested"
          ui_index = File.join(out_dir, "share/owo/ui/room/index.html")
          raise "OwoRoom nested layout missing share/owo/ui/room/index.html" unless File.exist?(ui_index)
        end
      end
    end
  ' "$REPO_ROOT" "$TEST_WORK"

# Test 38: dev.constdecimalserrno.owo-roomd launchd plist policy and Formula/owo-room.rb exact-once ownership
write_fixture_owo_room() {
  local tap_dir="$1"
  local keep_alive="${2:-false}"
  local run_at_load="${3:-false}"
  local sock_mode="${4:-384}"
  local prog_path="${5:-#{opt_libexec}/owo-roomd}"
  local include_plist="${6:-1}" # 0 | 1 | 2

  cat > "${tap_dir}/Formula/owo-room.rb" <<EOF
class OwoRoom < Formula
  desc "Apple Silicon user-initiated P2P collaboration daemon"
  homepage "https://github.com/OwO-Workshop/owo-room"
  url "https://github.com/OwO-Workshop/owo-room/releases/download/v0.1.0/owo-room-0.1.0-aarch64-apple-darwin.tar.gz"
  sha256 "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
  license "Apache-2.0"

  depends_on arch: :arm64
  depends_on :macos
  depends_on "owo"

  def install
    libexec.install "owo-roomd"
EOF

  if [ "$include_plist" -ge 1 ]; then
    cat >> "${tap_dir}/Formula/owo-room.rb" <<EOF
    (pkgshare/"launchd/dev.constdecimalserrno.owo-roomd.plist.tmpl").write <<~XML
      <?xml version="1.0" encoding="UTF-8"?>
      <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN"
        "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
      <plist version="1.0">
      <dict>
        <key>Label</key>
        <string>dev.constdecimalserrno.owo-roomd</string>
        <key>ProgramArguments</key>
        <array>
          <string>${prog_path}</string>
          <string>--launchd</string>
        </array>
        <key>Sockets</key>
        <dict>
          <key>OwoRoomControlSocket</key>
          <dict>
            <key>SockFamily</key>
            <string>Unix</string>
            <key>SockType</key>
            <string>Stream</string>
            <key>SockPathName</key>
            <string>__OWO_RUNTIME_DIR__/room/control.sock</string>
            <key>SockPathMode</key>
            <integer>${sock_mode}</integer>
          </dict>
        </dict>
        <key>RunAtLoad</key>
        <${run_at_load}/>
        <key>KeepAlive</key>
        <${keep_alive}/>
      </dict>
      </plist>
    XML
EOF
  fi

  if [ "$include_plist" -ge 2 ]; then
    cat >> "${tap_dir}/Formula/owo-room.rb" <<EOF
    (pkgshare/"launchd/dev.constdecimalserrno.owo-roomd-dup.plist.tmpl").write <<~XML
      <?xml version="1.0" encoding="UTF-8"?>
      <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN"
        "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
      <plist version="1.0">
      <dict>
        <key>Label</key>
        <string>dev.constdecimalserrno.owo-roomd</string>
        <key>ProgramArguments</key>
        <array>
          <string>${prog_path}</string>
          <string>--launchd</string>
        </array>
        <key>Sockets</key>
        <dict>
          <key>OwoRoomControlSocket</key>
          <dict>
            <key>SockFamily</key>
            <string>Unix</string>
            <key>SockType</key>
            <string>Stream</string>
            <key>SockPathName</key>
            <string>__OWO_RUNTIME_DIR__/room/control.sock</string>
            <key>SockPathMode</key>
            <integer>${sock_mode}</integer>
          </dict>
        </dict>
        <key>RunAtLoad</key>
        <${run_at_load}/>
        <key>KeepAlive</key>
        <${keep_alive}/>
      </dict>
      </plist>
    XML
EOF
  fi

  cat >> "${tap_dir}/Formula/owo-room.rb" <<'EOF'
    (share/"owo/components/room.json").write <<~JSON
      {
        "schema_version": 1,
        "service_id": "room",
        "display_name": "OwO Room",
        "binary_path": "#{opt_libexec}/owo-roomd",
        "direct_socket": "~/Library/Application Support/owo/room/control.sock",
        "config_file": "room.toml",
        "config_schema_path": "#{opt_share}/owo/schemas/room.schema.json",
        "default_policy_tier": "prompt-user",
        "purge_metadata": { "runtime_dir": "room" },
        "cold_start": { "kind": "launchd", "label": "dev.constdecimalserrno.owo-roomd" }
      }
    JSON
    (share/"owo/schemas/room.schema.json").write <<~JSON
      {
        "$schema": "https://json-schema.org/draft/2020-12/schema",
        "$id": "https://owo-workshop.github.io/owo-spec/schemas/v1/room.schema.json",
        "title": "OwO Room Config",
        "type": "object"
      }
    JSON
  end

  test do
    assert_path_exists libexec/"owo-roomd"
  end
end
EOF
}

TAP_ROOM_OK="${TEST_WORK}/tap-owo-room-ok"
setup_fixture_tap "$TAP_ROOM_OK"
write_fixture_owo_room "$TAP_ROOM_OK" "false" "false" "384" '#{opt_libexec}/owo-roomd' "1"
git -C "$TAP_ROOM_OK" add .
assert_passes "accepts Formula/owo-room.rb with valid dev.constdecimalserrno.owo-roomd plist" \
  env OWO_TAP_AUDIT_TMPDIR="$TEST_WORK" /bin/bash "$AUDIT_SCRIPT" --tap-dir "$TAP_ROOM_OK"

TAP_ROOM_KA="${TEST_WORK}/tap-owo-room-keepalive"
setup_fixture_tap "$TAP_ROOM_KA"
write_fixture_owo_room "$TAP_ROOM_KA" "true" "false" "384" '#{opt_libexec}/owo-roomd' "1"
git -C "$TAP_ROOM_KA" add .
assert_fails "rejects dev.constdecimalserrno.owo-roomd plist with KeepAlive=true" \
  env OWO_TAP_AUDIT_TMPDIR="$TEST_WORK" /bin/bash "$AUDIT_SCRIPT" --tap-dir "$TAP_ROOM_KA"

TAP_ROOM_RAL="${TEST_WORK}/tap-owo-room-runatload"
setup_fixture_tap "$TAP_ROOM_RAL"
write_fixture_owo_room "$TAP_ROOM_RAL" "false" "true" "384" '#{opt_libexec}/owo-roomd' "1"
git -C "$TAP_ROOM_RAL" add .
assert_fails "rejects dev.constdecimalserrno.owo-roomd plist with RunAtLoad=true" \
  env OWO_TAP_AUDIT_TMPDIR="$TEST_WORK" /bin/bash "$AUDIT_SCRIPT" --tap-dir "$TAP_ROOM_RAL"

TAP_ROOM_MODE="${TEST_WORK}/tap-owo-room-sockmode"
setup_fixture_tap "$TAP_ROOM_MODE"
write_fixture_owo_room "$TAP_ROOM_MODE" "false" "false" "600" '#{opt_libexec}/owo-roomd' "1"
git -C "$TAP_ROOM_MODE" add .
assert_fails "rejects dev.constdecimalserrno.owo-roomd plist with SockPathMode=600" \
  env OWO_TAP_AUDIT_TMPDIR="$TEST_WORK" /bin/bash "$AUDIT_SCRIPT" --tap-dir "$TAP_ROOM_MODE"

TAP_ROOM_BIN="${TEST_WORK}/tap-owo-room-bin-path"
setup_fixture_tap "$TAP_ROOM_BIN"
write_fixture_owo_room "$TAP_ROOM_BIN" "false" "false" "384" '#{opt_bin}/owo-roomd' "1"
git -C "$TAP_ROOM_BIN" add .
assert_fails "rejects dev.constdecimalserrno.owo-roomd plist with non-libexec ProgramArguments[0]" \
  env OWO_TAP_AUDIT_TMPDIR="$TEST_WORK" /bin/bash "$AUDIT_SCRIPT" --tap-dir "$TAP_ROOM_BIN"

TAP_ROOM_MISSING="${TEST_WORK}/tap-owo-room-missing-plist"
setup_fixture_tap "$TAP_ROOM_MISSING"
write_fixture_owo_room "$TAP_ROOM_MISSING" "false" "false" "384" '#{opt_libexec}/owo-roomd' "0"
git -C "$TAP_ROOM_MISSING" add .
assert_fails "rejects Formula/owo-room.rb missing dev.constdecimalserrno.owo-roomd plist" \
  env OWO_TAP_AUDIT_TMPDIR="$TEST_WORK" /bin/bash "$AUDIT_SCRIPT" --tap-dir "$TAP_ROOM_MISSING"

TAP_ROOM_DUP="${TEST_WORK}/tap-owo-room-dup-plist"
setup_fixture_tap "$TAP_ROOM_DUP"
write_fixture_owo_room "$TAP_ROOM_DUP" "false" "false" "384" '#{opt_libexec}/owo-roomd' "2"
git -C "$TAP_ROOM_DUP" add .
assert_fails "rejects Formula/owo-room.rb with duplicate dev.constdecimalserrno.owo-roomd plist" \
  env OWO_TAP_AUDIT_TMPDIR="$TEST_WORK" /bin/bash "$AUDIT_SCRIPT" --tap-dir "$TAP_ROOM_DUP"

printf 'Summary: %d passed, %d failed\n' "$PASS_COUNT" "$FAIL_COUNT"
if [ "$FAIL_COUNT" -ne 0 ]; then
  exit 1
fi
