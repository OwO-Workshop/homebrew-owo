#!/usr/bin/env bash
# TDD test suite for scripts/bump-cask.sh.
# Compatible with macOS /bin/bash 3.2; never uses /tmp or /private/tmp.
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
REPO_ROOT="$(cd -- "${SCRIPT_DIR}/.." && pwd -P)"
BUMP_SCRIPT="${SCRIPT_DIR}/bump-cask.sh"

TMP_BASE="${OWO_TAP_TEST_TMPDIR:-${RUNNER_TEMP:-${REPO_ROOT}/.test-tmp}}"
mkdir -p -- "$TMP_BASE"
umask 077
TEST_WORK="$(mktemp -d "${TMP_BASE%/}/bump-cask-test.XXXXXX")"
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

assert_eq() {
  local label="$1"
  local expected="$2"
  local actual="$3"
  if [ "$expected" = "$actual" ]; then
    pass "$label"
  else
    fail "${label} (expected '${expected}', got '${actual}')"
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
  mkdir -p -- "${dir}/Casks/templates"
  cat > "${dir}/Casks/templates/owo-demo.rb.tmpl" <<'EOF'
cask "owo-demo" do
  arch arm: "arm64"

  version "__VERSION__"
  sha256 "__SHA256__"

  url "https://github.com/OwO-Workshop/owo-demo/releases/download/v#{version}/OwO-Demo-#{version}-#{arch}.dmg"
  name "OwO Demo"
  desc "Demo Apple Silicon cask template for testing"
  homepage "https://github.com/OwO-Workshop/owo-demo"

  depends_on arch: :arm64
  depends_on formula: "owo-workshop/owo/owo"
  depends_on macos: :ventura

  app "OwO Demo.app"

  uninstall quit: "dev.constdecimalserrno.owo-demo"

  zap trash: [
    "~/Library/Application Support/owo-demo",
  ]
end
EOF
}

VALID_SHA1="0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
VALID_SHA2="fedcba9876543210fedcba9876543210fedcba9876543210fedcba9876543210"

# Test 1: bump-cask.sh must exist and be executable
if [ -x "$BUMP_SCRIPT" ]; then
  pass "bump-cask.sh exists and is executable"
else
  fail "bump-cask.sh is missing or not executable: ${BUMP_SCRIPT}"
  printf 'Summary: %d passed, %d failed\n' "$PASS_COUNT" "$FAIL_COUNT" >&2
  exit 1
fi

# Test 2: --dry-run renders from template without writing Casks/<name>.rb
TAP1="${TEST_WORK}/tap1"
setup_fixture_tap "$TAP1"
DRY_OUT="$("$BUMP_SCRIPT" --tap-dir "$TAP1" --cask owo-demo --version 0.2.0 --sha256 "$VALID_SHA1" --dry-run)"
if [ ! -e "${TAP1}/Casks/owo-demo.rb" ] && grep -q 'version "0.2.0"' <<< "$DRY_OUT" && grep -q "sha256 \"${VALID_SHA1}\"" <<< "$DRY_OUT"; then
  pass "--dry-run previews rendered cask without writing file"
else
  fail "--dry-run wrote file or omitted expected version/sha256"
fi

# Test 3: Activate a new Cask from Casks/templates/<name>.rb.tmpl
"$BUMP_SCRIPT" --tap-dir "$TAP1" --cask owo-demo --version 0.2.0 --sha256 "$VALID_SHA1" >/dev/null
if [ -f "${TAP1}/Casks/owo-demo.rb" ] \
  && grep -q 'version "0.2.0"' "${TAP1}/Casks/owo-demo.rb" \
  && grep -q "sha256 \"${VALID_SHA1}\"" "${TAP1}/Casks/owo-demo.rb" \
  && ! grep -q '__VERSION__\|__SHA256__' "${TAP1}/Casks/owo-demo.rb" \
  && ruby -c "${TAP1}/Casks/owo-demo.rb" >/dev/null 2>&1; then
  pass "activates valid Ruby cask from template"
else
  fail "failed to activate valid cask from template"
fi

# Test 4: Bump an already-active Casks/<name>.rb in place
"$BUMP_SCRIPT" --tap-dir "$TAP1" --cask owo-demo --version 0.3.1-rc.1 --sha256 "$VALID_SHA2" >/dev/null
if grep -q 'version "0.3.1-rc.1"' "${TAP1}/Casks/owo-demo.rb" \
  && grep -q "sha256 \"${VALID_SHA2}\"" "${TAP1}/Casks/owo-demo.rb" \
  && ! grep -q "$VALID_SHA1" "${TAP1}/Casks/owo-demo.rb" \
  && ruby -c "${TAP1}/Casks/owo-demo.rb" >/dev/null 2>&1; then
  pass "bumps existing live cask to new version and sha256"
else
  fail "failed to bump existing live cask cleanly"
fi

# Test 5: Reject invalid inputs (bad sha256, :no_check, leading v in version, traversal in cask name)
assert_fails "rejects :no_check sha256" \
  "$BUMP_SCRIPT" --tap-dir "$TAP1" --cask owo-demo --version 0.4.0 --sha256 ":no_check"
assert_fails "rejects short sha256" \
  "$BUMP_SCRIPT" --tap-dir "$TAP1" --cask owo-demo --version 0.4.0 --sha256 "deadbeef"
assert_fails "rejects uppercase sha256" \
  "$BUMP_SCRIPT" --tap-dir "$TAP1" --cask owo-demo --version 0.4.0 --sha256 "0123456789ABCDEF0123456789ABCDEF0123456789ABCDEF0123456789ABCDEF"
assert_fails "rejects version with leading v" \
  "$BUMP_SCRIPT" --tap-dir "$TAP1" --cask owo-demo --version v0.4.0 --sha256 "$VALID_SHA1"
assert_fails "rejects path traversal in cask name" \
  "$BUMP_SCRIPT" --tap-dir "$TAP1" --cask "../evil" --version 0.4.0 --sha256 "$VALID_SHA1"
assert_fails "rejects unknown cask" \
  "$BUMP_SCRIPT" --tap-dir "$TAP1" --cask "owo-nonexistent" --version 0.4.0 --sha256 "$VALID_SHA1"

# Test 6: Reject symlink destination in Casks/
TAP2="${TEST_WORK}/tap2"
setup_fixture_tap "$TAP2"
ln -s "${TEST_WORK}/outside.rb" "${TAP2}/Casks/owo-demo.rb"
assert_fails "rejects symlink destination cask file" \
  "$BUMP_SCRIPT" --tap-dir "$TAP2" --cask owo-demo --version 0.2.0 --sha256 "$VALID_SHA1"

# Test 7: Reject template missing depends_on arch: :arm64
TAP3="${TEST_WORK}/tap3"
mkdir -p -- "${TAP3}/Casks/templates"
cat > "${TAP3}/Casks/templates/owo-bad.rb.tmpl" <<'EOF'
cask "owo-bad" do
  version "__VERSION__"
  sha256 "__SHA256__"
  url "https://example.com/bad-#{version}.dmg"
  app "Bad.app"
  uninstall quit: "dev.constdecimalserrno.owo-bad"
  zap trash: ["~/Library/Application Support/owo-bad"]
end
EOF
assert_fails "rejects template missing depends_on arch: :arm64" \
  "$BUMP_SCRIPT" --tap-dir "$TAP3" --cask owo-bad --version 0.1.0 --sha256 "$VALID_SHA1"

# Test 8: Reject template missing required depends_on formula: "owo-workshop/owo/owo"
TAP4A="${TEST_WORK}/tap4a"
mkdir -p -- "${TAP4A}/Casks/templates"
cat > "${TAP4A}/Casks/templates/owo-nocore.rb.tmpl" <<'EOF'
cask "owo-nocore" do
  version "__VERSION__"
  sha256 "__SHA256__"
  url "https://example.com/nocore-#{version}.dmg"
  depends_on arch: :arm64
  app "NoCore.app"
  uninstall quit: "dev.constdecimalserrno.owo-nocore"
  zap trash: ["~/Library/Application Support/owo-nocore"]
end
EOF
assert_fails "rejects template missing depends_on formula: \"owo-workshop/owo/owo\"" \
  "$BUMP_SCRIPT" --tap-dir "$TAP4A" --cask owo-nocore --version 0.1.0 --sha256 "$VALID_SHA1"

# Test 8b: Reject template with forced sibling owo-* dependency (even when core dep is present)
TAP4="${TEST_WORK}/tap4"
mkdir -p -- "${TAP4}/Casks/templates"
cat > "${TAP4}/Casks/templates/owo-coupled.rb.tmpl" <<'EOF'
cask "owo-coupled" do
  version "__VERSION__"
  sha256 "__SHA256__"
  url "https://example.com/coupled-#{version}.dmg"
  depends_on formula: "owo-workshop/owo/owo"
  depends_on arch: :arm64
  depends_on cask: "owo-mux"
  app "Coupled.app"
  uninstall quit: "dev.constdecimalserrno.owo-coupled"
  zap trash: ["~/Library/Application Support/owo-coupled"]
end
EOF
assert_fails "rejects template with forced sibling cask owo-mux dependency" \
  "$BUMP_SCRIPT" --tap-dir "$TAP4" --cask owo-coupled --version 0.1.0 --sha256 "$VALID_SHA1"

# Test 8c: Reject template with tap-qualified sibling formula dependency
TAP4B="${TEST_WORK}/tap4b"
mkdir -p -- "${TAP4B}/Casks/templates"
cat > "${TAP4B}/Casks/templates/owo-coupled-formula.rb.tmpl" <<'EOF'
cask "owo-coupled-formula" do
  version "__VERSION__"
  sha256 "__SHA256__"
  url "https://example.com/coupled-formula-#{version}.dmg"
  depends_on formula: "owo-workshop/owo/owo"
  depends_on formula: "owo-workshop/owo/owo-harness"
  depends_on arch: :arm64
  app "CoupledFormula.app"
  uninstall quit: "dev.constdecimalserrno.owo-coupled-formula"
  zap trash: ["~/Library/Application Support/owo-coupled-formula"]
end
EOF
assert_fails "rejects template with forced sibling formula owo-harness dependency" \
  "$BUMP_SCRIPT" --tap-dir "$TAP4B" --cask owo-coupled-formula --version 0.1.0 --sha256 "$VALID_SHA1"

# Test 8d: Reject array-form or single-quoted sibling dependency
TAP4C="${TEST_WORK}/tap4c"
mkdir -p -- "${TAP4C}/Casks/templates"
cat > "${TAP4C}/Casks/templates/owo-coupled-array.rb.tmpl" <<'EOF'
cask "owo-coupled-array" do
  version "__VERSION__"
  sha256 "__SHA256__"
  url "https://example.com/coupled-array-#{version}.dmg"
  depends_on arch: :arm64
  depends_on formula: "owo-workshop/owo/owo"
  depends_on cask: ["owo-mux"]
  app "CoupledArray.app"
  uninstall quit: "dev.constdecimalserrno.owo-coupled-array"
  zap trash: ["~/Library/Application Support/owo-coupled-array"]
end
EOF
assert_fails "rejects template with array-form sibling cask dependency" \
  "$BUMP_SCRIPT" --tap-dir "$TAP4C" --cask owo-coupled-array --version 0.1.0 --sha256 "$VALID_SHA1"

# Test 8e: Reject template using legacy tap slug instead of owo-workshop/owo/owo
TAP4D="${TEST_WORK}/tap4d"
mkdir -p -- "${TAP4D}/Casks/templates"
cat > "${TAP4D}/Casks/templates/owo-legacy-tap.rb.tmpl" <<'EOF'
cask "owo-legacy-tap" do
  version "__VERSION__"
  sha256 "__SHA256__"
  url "https://example.com/legacy-tap-#{version}.dmg"
  depends_on arch: :arm64
  depends_on formula: "owo-workshop/legacy/owo"
  app "LegacyTap.app"
  uninstall quit: "dev.constdecimalserrno.owo-legacy-tap"
  zap trash: ["~/Library/Application Support/owo-legacy-tap"]
end
EOF
assert_fails "rejects template using non-canonical tap slug for owo core" \
  "$BUMP_SCRIPT" --tap-dir "$TAP4D" --cask owo-legacy-tap --version 0.1.0 --sha256 "$VALID_SHA1"

# Test 9: Real tap templates must be exactly owo-macros, owo-mux, and owo-speak
REAL_TEMPLATES=""
while IFS= read -r tmpl_path; do
  [ -z "$tmpl_path" ] && continue
  token="$(basename -- "$tmpl_path" .rb.tmpl)"
  if [ -z "$REAL_TEMPLATES" ]; then
    REAL_TEMPLATES="$token"
  else
    REAL_TEMPLATES="${REAL_TEMPLATES} ${token}"
  fi
done < <(find "${REPO_ROOT}/Casks/templates" -maxdepth 1 -type f -name '*.rb.tmpl' | LC_ALL=C sort)
assert_eq "real tap has exactly 3 cask templates" "owo-macros owo-mux owo-speak" "$REAL_TEMPLATES"

for token in owo-macros owo-mux owo-speak; do
  if "$BUMP_SCRIPT" --tap-dir "$REPO_ROOT" --cask "$token" --version 0.1.0 --sha256 "$VALID_SHA1" --dry-run >/dev/null 2>&1; then
    pass "real tap template ${token} validates via --dry-run"
  else
    fail "real tap template ${token} failed --dry-run validation"
  fi
done

# Test 10: Retired owo-control and owo-helper casks must be rejected
assert_fails "rejects retired owo-control cask" \
  "$BUMP_SCRIPT" --tap-dir "$REPO_ROOT" --cask "owo-control" --version 0.1.0 --sha256 "$VALID_SHA1" --dry-run
assert_fails "rejects retired owo-helper cask" \
  "$BUMP_SCRIPT" --tap-dir "$REPO_ROOT" --cask "owo-helper" --version 0.1.0 --sha256 "$VALID_SHA1" --dry-run

# Test 11: Rejects top-level binary stanza
TAP5="${TEST_WORK}/tap5"
mkdir -p -- "${TAP5}/Casks/templates"
cat > "${TAP5}/Casks/templates/owo-bin.rb.tmpl" <<'EOF'
cask "owo-bin" do
  version "__VERSION__"
  sha256 "__SHA256__"
  url "https://github.com/OwO-Workshop/owo-bin/releases/download/v#{version}/OwO-Bin-#{version}-arm64.dmg"
  depends_on arch: :arm64
  depends_on formula: "owo-workshop/owo/owo"
  app "OwO Bin.app"
  binary "#{appdir}/OwO Bin.app/Contents/MacOS/owo-bin"
  uninstall quit: "dev.constdecimalserrno.owo-bin"
  zap trash: ["~/Library/Application Support/owo-bin"]
end
EOF
assert_fails "rejects top-level binary stanza" \
  "$BUMP_SCRIPT" --tap-dir "$TAP5" --cask owo-bin --version 0.1.0 --sha256 "$VALID_SHA1"

# Test 12: Rejects uninstall_preflight and uninstall_postflight stanzas
TAP6="${TEST_WORK}/tap6"
mkdir -p -- "${TAP6}/Casks/templates"
cat > "${TAP6}/Casks/templates/owo-upre.rb.tmpl" <<'EOF'
cask "owo-upre" do
  version "__VERSION__"
  sha256 "__SHA256__"
  url "https://github.com/OwO-Workshop/owo-upre/releases/download/v#{version}/OwO-Upre-#{version}-arm64.dmg"
  depends_on arch: :arm64
  depends_on formula: "owo-workshop/owo/owo"
  app "OwO Upre.app"
  uninstall_preflight do
    system_command "/usr/bin/true"
  end
  uninstall quit: "dev.constdecimalserrno.owo-upre"
  zap trash: ["~/Library/Application Support/owo-upre"]
end
EOF
assert_fails "rejects uninstall_preflight stanza" \
  "$BUMP_SCRIPT" --tap-dir "$TAP6" --cask owo-upre --version 0.1.0 --sha256 "$VALID_SHA1"

cat > "${TAP6}/Casks/templates/owo-upost.rb.tmpl" <<'EOF'
cask "owo-upost" do
  version "__VERSION__"
  sha256 "__SHA256__"
  url "https://github.com/OwO-Workshop/owo-upost/releases/download/v#{version}/OwO-Upost-#{version}-arm64.dmg"
  depends_on arch: :arm64
  depends_on formula: "owo-workshop/owo/owo"
  app "OwO Upost.app"
  uninstall_postflight do
    system_command "/usr/bin/true"
  end
  uninstall quit: "dev.constdecimalserrno.owo-upost"
  zap trash: ["~/Library/Application Support/owo-upost"]
end
EOF
assert_fails "rejects uninstall_postflight stanza" \
  "$BUMP_SCRIPT" --tap-dir "$TAP6" --cask owo-upost --version 0.1.0 --sha256 "$VALID_SHA1"

# Test 13: Rejects brace-block syntax where do ... end is required
TAP7="${TEST_WORK}/tap7"
mkdir -p -- "${TAP7}/Casks/templates"
cat > "${TAP7}/Casks/templates/owo-brace-pf.rb.tmpl" <<'EOF'
cask "owo-brace-pf" do
  version "__VERSION__"
  sha256 "__SHA256__"
  url "https://github.com/OwO-Workshop/owo-brace/releases/download/v#{version}/OwO-Brace-#{version}-arm64.dmg"
  depends_on arch: :arm64
  depends_on formula: "owo-workshop/owo/owo"
  app "OwO Brace.app"
  postflight { system_command "/usr/bin/true" }
  uninstall quit: "dev.constdecimalserrno.owo-brace"
  zap trash: ["~/Library/Application Support/owo-brace"]
end
EOF
assert_fails "rejects brace-block postflight syntax" \
  "$BUMP_SCRIPT" --tap-dir "$TAP7" --cask owo-brace-pf --version 0.1.0 --sha256 "$VALID_SHA1"

cat > "${TAP7}/Casks/templates/owo-brace-cav.rb.tmpl" <<'EOF'
cask "owo-brace-cav" do
  version "__VERSION__"
  sha256 "__SHA256__"
  url "https://github.com/OwO-Workshop/owo-brace/releases/download/v#{version}/OwO-Brace-#{version}-arm64.dmg"
  depends_on arch: :arm64
  depends_on formula: "owo-workshop/owo/owo"
  app "OwO Brace.app"
  uninstall quit: "dev.constdecimalserrno.owo-brace"
  zap trash: ["~/Library/Application Support/owo-brace"]
  caveats { "inline brace caveats" }
end
EOF
assert_fails "rejects brace-block caveats syntax" \
  "$BUMP_SCRIPT" --tap-dir "$TAP7" --cask owo-brace-cav --version 0.1.0 --sha256 "$VALID_SHA1"

# Test 14: Rejects .app/Contents/Resources/ mutation
TAP8="${TEST_WORK}/tap8"
mkdir -p -- "${TAP8}/Casks/templates"
cat > "${TAP8}/Casks/templates/owo-res.rb.tmpl" <<'EOF'
cask "owo-res" do
  version "__VERSION__"
  sha256 "__SHA256__"
  url "https://github.com/OwO-Workshop/owo-res/releases/download/v#{version}/OwO-Res-#{version}-arm64.dmg"
  depends_on arch: :arm64
  depends_on formula: "owo-workshop/owo/owo"
  app "OwO Res.app"
  artifact "#{appdir}/OwO Res.app/Contents/Resources/owo-component.json", target: "#{HOMEBREW_PREFIX}/share/owo/components/res.json"
  uninstall quit: "dev.constdecimalserrno.owo-res"
  zap trash: ["~/Library/Application Support/owo-res"]
end
EOF
assert_fails "rejects .app/Contents/Resources/ mutation" \
  "$BUMP_SCRIPT" --tap-dir "$TAP8" --cask owo-res --version 0.1.0 --sha256 "$VALID_SHA1"

printf 'Summary: %d passed, %d failed\n' "$PASS_COUNT" "$FAIL_COUNT"
if [ "$FAIL_COUNT" -ne 0 ]; then
  exit 1
fi
