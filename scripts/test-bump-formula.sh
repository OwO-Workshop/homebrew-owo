#!/usr/bin/env bash
# TDD test suite for scripts/bump-formula.sh.
# Compatible with macOS /bin/bash 3.2; never uses /tmp or /private/tmp.
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
REPO_ROOT="$(cd -- "${SCRIPT_DIR}/.." && pwd -P)"
BUMP_SCRIPT="${SCRIPT_DIR}/bump-formula.sh"

TMP_BASE="${OWO_TAP_TEST_TMPDIR:-${RUNNER_TEMP:-${REPO_ROOT}/.test-tmp}}"
mkdir -p -- "$TMP_BASE"
umask 077
TEST_WORK="$(mktemp -d "${TMP_BASE%/}/bump-formula-test.XXXXXX")"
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
  mkdir -p -- "${dir}/Formula"

  cat > "${dir}/Formula/owo.rb" <<'EOF'
class Owo < Formula
  desc "Apple Silicon CLI"
  homepage "https://github.com/OwO-Workshop/owo-control"
  url "https://github.com/OwO-Workshop/owo-control/archive/f65227b7b9df7042ca4021cbfee5624b44e00d95.tar.gz"
  version "0.1.0"
  sha256 "c614ddf1426c199e505321366f6f5dc2f24e40c40cb49d8d758d914aaa55f7d8"
  license "Apache-2.0"
  revision 1
  head "https://github.com/OwO-Workshop/owo-control.git", branch: "main"

  depends_on "rust" => :build
  depends_on arch: :arm64
  depends_on :macos

  def install
    bin.install "owo"
  end
end
EOF

  cat > "${dir}/Formula/owo-monitor.rb" <<'EOF'
class OwoMonitor < Formula
  desc "Native Apple Silicon Rust TUI dashboard"
  homepage "https://github.com/OwO-Workshop/owo-harness"
  url "https://github.com/OwO-Workshop/owo-harness/releases/download/companions-v0.2.0/owo-monitor-0.2.0-aarch64-apple-darwin.tar.gz"
  sha256 "13655e1929860c3283eb43318f36cfc53222bb5911cac4f42c53133193ddd7ef"
  license "MIT"

  depends_on arch: :arm64
  depends_on :macos
  depends_on "owo-workshop/owo/owo"

  def install
    bin.install "bin/owo-monitor"
  end
end
EOF
}

VALID_SHA1="0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
VALID_SHA2="fedcba9876543210fedcba9876543210fedcba9876543210fedcba9876543210"
OWO_RELEASE_URL="https://github.com/OwO-Workshop/owo-control/releases/download/v0.2.0/owo-0.2.0-aarch64-apple-darwin.tar.gz"
MON_RELEASE_URL="https://github.com/OwO-Workshop/owo-harness/releases/download/companions-v0.3.0/owo-monitor-0.3.0-aarch64-apple-darwin.tar.gz"

# Test 1: script exists and is executable
if [ -x "$BUMP_SCRIPT" ]; then
  pass "bump-formula.sh exists and is executable"
else
  fail "bump-formula.sh is missing or not executable: ${BUMP_SCRIPT}"
  printf 'Summary: %d passed, %d failed\n' "$PASS_COUNT" "$FAIL_COUNT" >&2
  exit 1
fi

# Test 2: --dry-run previews without mutating Formula/owo.rb
TAP1="${TEST_WORK}/tap1"
setup_fixture_tap "$TAP1"
DRY_OUT="$("$BUMP_SCRIPT" --tap-dir "$TAP1" --formula owo --url "$OWO_RELEASE_URL" --version 0.2.0 --sha256 "$VALID_SHA1" --dry-run)"
if grep -q 'archive/f65227b7' "${TAP1}/Formula/owo.rb" \
  && grep -q "url \"${OWO_RELEASE_URL}\"" <<< "$DRY_OUT" \
  && grep -q 'version "0.2.0"' <<< "$DRY_OUT" \
  && grep -q "sha256 \"${VALID_SHA1}\"" <<< "$DRY_OUT" \
  && ! grep -q 'revision 1' <<< "$DRY_OUT"; then
  pass "--dry-run previews migrated formula without modifying disk"
else
  fail "--dry-run modified disk or rendered unexpected output"
fi

# Test 3: Migrate commit-SHA formula (owo.rb) to tagged release asset + drop revision
"$BUMP_SCRIPT" --tap-dir "$TAP1" --formula owo --url "$OWO_RELEASE_URL" --version 0.2.0 --sha256 "$VALID_SHA1" >/dev/null
if grep -q "url \"${OWO_RELEASE_URL}\"" "${TAP1}/Formula/owo.rb" \
  && grep -q 'version "0.2.0"' "${TAP1}/Formula/owo.rb" \
  && grep -q "sha256 \"${VALID_SHA1}\"" "${TAP1}/Formula/owo.rb" \
  && ! grep -q 'revision ' "${TAP1}/Formula/owo.rb" \
  && ! grep -q 'archive/f65227b7' "${TAP1}/Formula/owo.rb" \
  && ruby -c "${TAP1}/Formula/owo.rb" >/dev/null 2>&1; then
  pass "migrates commit-SHA formula to tagged release URL and drops revision"
else
  fail "failed to migrate commit-SHA formula cleanly"
fi

# Test 4: Bump formula without explicit version line (owo-monitor.rb)
"$BUMP_SCRIPT" --tap-dir "$TAP1" --formula owo-monitor --url "$MON_RELEASE_URL" --sha256 "$VALID_SHA2" >/dev/null
if grep -q "url \"${MON_RELEASE_URL}\"" "${TAP1}/Formula/owo-monitor.rb" \
  && grep -q "sha256 \"${VALID_SHA2}\"" "${TAP1}/Formula/owo-monitor.rb" \
  && ! grep -q '^[[:space:]]*version[[:space:]]' "${TAP1}/Formula/owo-monitor.rb" \
  && ruby -c "${TAP1}/Formula/owo-monitor.rb" >/dev/null 2>&1; then
  pass "bumps formula without explicit version line cleanly"
else
  fail "failed to bump formula without explicit version line"
fi

# Test 5: Reject invalid inputs (commit-SHA URL, non-OwO URL, HTTP URL, bad sha256, traversal, missing version for versioned formula)
assert_fails "rejects raw commit-SHA archive URL" \
  "$BUMP_SCRIPT" --tap-dir "$TAP1" --formula owo --url "https://github.com/OwO-Workshop/owo-control/archive/f65227b7b9df7042ca4021cbfee5624b44e00d95.tar.gz" --version 0.2.0 --sha256 "$VALID_SHA1"
assert_fails "rejects non-OwO-Workshop URL" \
  "$BUMP_SCRIPT" --tap-dir "$TAP1" --formula owo --url "https://github.com/evil/owo-control/releases/download/v0.2.0/owo-0.2.0-aarch64-apple-darwin.tar.gz" --version 0.2.0 --sha256 "$VALID_SHA1"
assert_fails "rejects HTTP (non-HTTPS) URL" \
  "$BUMP_SCRIPT" --tap-dir "$TAP1" --formula owo --url "http://github.com/OwO-Workshop/owo-control/releases/download/v0.2.0/owo-0.2.0-aarch64-apple-darwin.tar.gz" --version 0.2.0 --sha256 "$VALID_SHA1"
assert_fails "rejects :no_check sha256" \
  "$BUMP_SCRIPT" --tap-dir "$TAP1" --formula owo --url "$OWO_RELEASE_URL" --version 0.2.0 --sha256 ":no_check"
assert_fails "rejects uppercase sha256" \
  "$BUMP_SCRIPT" --tap-dir "$TAP1" --formula owo --url "$OWO_RELEASE_URL" --version 0.2.0 --sha256 "0123456789ABCDEF0123456789ABCDEF0123456789ABCDEF0123456789ABCDEF"
assert_fails "rejects version with leading v" \
  "$BUMP_SCRIPT" --tap-dir "$TAP1" --formula owo --url "$OWO_RELEASE_URL" --version v0.2.0 --sha256 "$VALID_SHA1"
assert_fails "rejects path traversal in formula name" \
  "$BUMP_SCRIPT" --tap-dir "$TAP1" --formula "../evil" --url "$OWO_RELEASE_URL" --version 0.2.0 --sha256 "$VALID_SHA1"
assert_fails "rejects unknown formula" \
  "$BUMP_SCRIPT" --tap-dir "$TAP1" --formula "owo-nonexistent" --url "$OWO_RELEASE_URL" --version 0.2.0 --sha256 "$VALID_SHA1"
assert_fails "rejects missing --version when formula has explicit version line" \
  "$BUMP_SCRIPT" --tap-dir "$TAP1" --formula owo --url "$OWO_RELEASE_URL" --sha256 "$VALID_SHA1"
assert_fails "rejects multiline formula name" \
  "$BUMP_SCRIPT" --tap-dir "$TAP1" --formula "$(printf 'owo\nevil')" --url "$OWO_RELEASE_URL" --version 0.2.0 --sha256 "$VALID_SHA1"

# Test 6: Reject symlink destination in Formula/
TAP2="${TEST_WORK}/tap2"
mkdir -p -- "${TAP2}/Formula"
ln -s "${TEST_WORK}/outside.rb" "${TAP2}/Formula/owo.rb"
assert_fails "rejects symlink destination formula file" \
  "$BUMP_SCRIPT" --tap-dir "$TAP2" --formula owo --url "$OWO_RELEASE_URL" --version 0.2.0 --sha256 "$VALID_SHA1"

# Test 7: Reject policy violations (missing arch: :arm64, missing owo core dep, forced sibling dep)
TAP3="${TEST_WORK}/tap3"
mkdir -p -- "${TAP3}/Formula"
cat > "${TAP3}/Formula/owo-bad-arch.rb" <<'EOF'
class OwoBadArch < Formula
  url "https://github.com/OwO-Workshop/owo-print/releases/download/v0.1.0/owo-print-0.1.0-aarch64-apple-darwin.tar.gz"
  sha256 "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
  depends_on "owo-workshop/owo/owo"
end
EOF
assert_fails "rejects formula missing depends_on arch: :arm64" \
  "$BUMP_SCRIPT" --tap-dir "$TAP3" --formula owo-bad-arch --url "https://github.com/OwO-Workshop/owo-print/releases/download/v0.2.0/owo-print-0.2.0-aarch64-apple-darwin.tar.gz" --sha256 "$VALID_SHA2"

cat > "${TAP3}/Formula/owo-no-core.rb" <<'EOF'
class OwoNoCore < Formula
  url "https://github.com/OwO-Workshop/owo-print/releases/download/v0.1.0/owo-print-0.1.0-aarch64-apple-darwin.tar.gz"
  sha256 "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
  depends_on arch: :arm64
end
EOF
assert_fails "rejects non-core formula missing depends_on owo" \
  "$BUMP_SCRIPT" --tap-dir "$TAP3" --formula owo-no-core --url "https://github.com/OwO-Workshop/owo-print/releases/download/v0.2.0/owo-print-0.2.0-aarch64-apple-darwin.tar.gz" --sha256 "$VALID_SHA2"

cat > "${TAP3}/Formula/owo-sibling.rb" <<'EOF'
class OwoSibling < Formula
  url "https://github.com/OwO-Workshop/owo-print/releases/download/v0.1.0/owo-print-0.1.0-aarch64-apple-darwin.tar.gz"
  sha256 "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
  depends_on arch: :arm64
  depends_on "owo-workshop/owo/owo"
  depends_on "owo-workshop/owo/owo-harness"
end
EOF
assert_fails "rejects formula with forced sibling OwO dependency" \
  "$BUMP_SCRIPT" --tap-dir "$TAP3" --formula owo-sibling --url "https://github.com/OwO-Workshop/owo-print/releases/download/v0.2.0/owo-print-0.2.0-aarch64-apple-darwin.tar.gz" --sha256 "$VALID_SHA2"

cat > "${TAP3}/Formula/owo-mcp.rb" <<'EOF'
class OwoMcp < Formula
  url "https://github.com/OwO-Workshop/owo-control/releases/download/v0.1.0/owo-mcp-0.1.0-aarch64-apple-darwin.tar.gz"
  sha256 "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
  depends_on arch: :arm64
end
EOF
assert_fails "rejects owo-mcp missing depends_on owo (no longer exempted)" \
  "$BUMP_SCRIPT" --tap-dir "$TAP3" --formula owo-mcp --url "https://github.com/OwO-Workshop/owo-control/releases/download/v0.2.0/owo-mcp-0.2.0-aarch64-apple-darwin.tar.gz" --sha256 "$VALID_SHA2"

# Test 8: Persona Suite allowlist (owo-suite-dev, owo-suite-maker, owo-suite-hardware)
TAP4="${TEST_WORK}/tap4"
mkdir -p -- "${TAP4}/Formula"
SUITE_URL="https://github.com/OwO-Workshop/homebrew-owo/releases/download/v0.2.0/homebrew-owo-0.2.0.tar.gz"

cat > "${TAP4}/Formula/owo-suite-dev.rb" <<'EOF'
class OwoSuiteDev < Formula
  url "https://github.com/OwO-Workshop/homebrew-owo/releases/download/v0.1.0/homebrew-owo-0.1.0.tar.gz"
  sha256 "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
  depends_on arch: :arm64
  depends_on "owo-workshop/owo/owo"
  depends_on "owo-workshop/owo/owo-harness"
  depends_on "owo-workshop/owo/owo-monitor"
end
EOF
if "$BUMP_SCRIPT" --tap-dir "$TAP4" --formula owo-suite-dev --url "$SUITE_URL" --sha256 "$VALID_SHA2" --dry-run >/dev/null 2>&1; then
  pass "allows Persona Suite owo-suite-dev allowlisted dependencies"
else
  fail "rejected valid Persona Suite owo-suite-dev dependencies"
fi

cat > "${TAP4}/Formula/owo-suite-maker.rb" <<'EOF'
class OwoSuiteMaker < Formula
  url "https://github.com/OwO-Workshop/homebrew-owo/releases/download/v0.1.0/homebrew-owo-0.1.0.tar.gz"
  sha256 "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
  depends_on arch: :arm64
  depends_on "owo-workshop/owo/owo"
  depends_on "owo-workshop/owo/owo-print"
  depends_on "owo-workshop/owo/owo-maker"
end
EOF
if "$BUMP_SCRIPT" --tap-dir "$TAP4" --formula owo-suite-maker --url "$SUITE_URL" --sha256 "$VALID_SHA2" --dry-run >/dev/null 2>&1; then
  pass "allows Persona Suite owo-suite-maker allowlisted dependencies"
else
  fail "rejected valid Persona Suite owo-suite-maker dependencies"
fi

cat > "${TAP4}/Formula/owo-suite-hardware.rb" <<'EOF'
class OwoSuiteHardware < Formula
  url "https://github.com/OwO-Workshop/homebrew-owo/releases/download/v0.1.0/homebrew-owo-0.1.0.tar.gz"
  sha256 "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
  depends_on arch: :arm64
  depends_on "owo-workshop/owo/owo"
end
EOF
if "$BUMP_SCRIPT" --tap-dir "$TAP4" --formula owo-suite-hardware --url "$SUITE_URL" --sha256 "$VALID_SHA2" --dry-run >/dev/null 2>&1; then
  pass "allows Persona Suite owo-suite-hardware allowlisted dependencies"
else
  fail "rejected valid Persona Suite owo-suite-hardware dependencies"
fi

cat > "${TAP4}/Formula/owo-suite-dev.rb" <<'EOF'
class OwoSuiteDev < Formula
  url "https://github.com/OwO-Workshop/homebrew-owo/releases/download/v0.1.0/homebrew-owo-0.1.0.tar.gz"
  sha256 "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
  depends_on arch: :arm64
  depends_on "owo-workshop/owo/owo"
  depends_on "owo-workshop/owo/owo-print"
end
EOF
assert_fails "rejects non-allowlisted dependency (owo-print) in owo-suite-dev" \
  "$BUMP_SCRIPT" --tap-dir "$TAP4" --formula owo-suite-dev --url "$SUITE_URL" --sha256 "$VALID_SHA2" --dry-run

cat > "${TAP4}/Formula/owo-suite-hardware.rb" <<'EOF'
class OwoSuiteHardware < Formula
  url "https://github.com/OwO-Workshop/homebrew-owo/releases/download/v0.1.0/homebrew-owo-0.1.0.tar.gz"
  sha256 "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
  depends_on arch: :arm64
  depends_on "owo-workshop/owo/owo"
  depends_on "owo-workshop/owo/owo-maker"
end
EOF
assert_fails "rejects non-allowlisted dependency (owo-maker) in owo-suite-hardware" \
  "$BUMP_SCRIPT" --tap-dir "$TAP4" --formula owo-suite-hardware --url "$SUITE_URL" --sha256 "$VALID_SHA2" --dry-run

printf 'Summary: %d passed, %d failed\n' "$PASS_COUNT" "$FAIL_COUNT"
if [ "$FAIL_COUNT" -ne 0 ]; then
  exit 1
fi
