#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

PASS=0
FAIL=0

pass() {
  PASS=$((PASS + 1))
  printf '  [PASS] %s\n' "$1"
}

fail() {
  FAIL=$((FAIL + 1))
  printf '  [FAIL] %s\n' "$1" >&2
}

expect_ok() {
  local label="$1"
  shift
  if "$@" >/dev/null 2>&1; then
    pass "$label"
  else
    fail "$label"
  fi
}

expect_fail() {
  local label="$1"
  shift
  if "$@" >/dev/null 2>&1; then
    fail "$label (expected non-zero exit, got 0)"
  else
    pass "$label"
  fi
}

echo "==> Running homebrew-owo-v2 tap verification suite"

REQUIRED_FILES=(
  "Formula/owo-core.rb"
  "Formula/owo-buddy.rb"
  "Casks/owo-mux.rb"
  "Casks/owo-speak.rb"
  "Casks/owo-macros.rb"
  "db-versions.json"
  "scripts/lint-entitlements.sh"
  ".github/workflows/release.yml"
)

for f in "${REQUIRED_FILES[@]}"; do
  if [ -f "$f" ]; then
    pass "file exists: $f"
  else
    fail "missing required file: $f"
  fi
done

if [ "$FAIL" -gt 0 ]; then
  echo "Stopping early: required files missing ($FAIL failures)." >&2
  exit 1
fi

expect_ok "ruby -c on Formula/ and Casks/" \
  ruby -c Formula/owo-core.rb Formula/owo-buddy.rb Casks/owo-mux.rb Casks/owo-speak.rb Casks/owo-macros.rb

expect_ok "bash -n on scripts" \
  bash -n scripts/lint-entitlements.sh scripts/test-tap.sh

expect_ok "jq empty db-versions.json" jq empty db-versions.json
expect_ok "python3 json.tool db-versions.json" python3 -m json.tool db-versions.json

expect_ok "YAML parse .github/workflows/release.yml" \
  ruby -ryaml -e 'YAML.safe_load(File.read(".github/workflows/release.yml"))'

# Validate db-versions.json strictly matches owo_cli::lifecycle::read_db_versions_file expectations.
if python3 - <<'PY'
import json, os, re, sys

path = "db-versions.json"
size = os.path.getsize(path)
assert size <= 65536, f"db-versions.json exceeds 64 KiB cap ({size} bytes)"

data = json.load(open(path, "r", encoding="utf-8"))
assert isinstance(data, dict) and data, "db-versions.json must be a non-empty JSON object"

safe_re = re.compile(r"^[A-Za-z0-9._-]{1,128}$")
required_dbs = {
    "owo.db": ("owod", "owo-core", False),
    "owo-log.db": ("owod", "owo-core", False),
    "ptyd.db": ("owo-ptyd", "owo-core", False),
    "authd.db": ("owo-authd", "owo-core", False),
    "buddy.db": ("owo-buddyd", "owo-buddy", True),
}

for db_name, rec in data.items():
    assert db_name not in (".", "..") and safe_re.match(db_name), f"unsafe db key: {db_name}"
    assert isinstance(rec, dict), f"entry {db_name} must be an object"
    uv = rec.get("user_version")
    assert type(uv) is int and 1 <= uv <= 0xFFFFFFFF, f"{db_name}: invalid user_version {uv!r}"
    bak = rec.get("pre_migration_backup")
    assert bak is None or (isinstance(bak, str) and bak not in (".", "..") and safe_re.match(bak)), (
        f"{db_name}: invalid pre_migration_backup {bak!r}"
    )
    ts = rec.get("updated_ts_ms")
    assert type(ts) is int and ts >= 0, f"{db_name}: invalid updated_ts_ms {ts!r}"
    assert rec.get("sqlite_header_offset") == 60 and rec.get("sqlite_header_length") == 4, (
        f"{db_name}: expected SQLite header [60..64] metadata"
    )

for db_name, (owner, pkg, optional) in required_dbs.items():
    assert db_name in data, f"missing required database record: {db_name}"
    rec = data[db_name]
    assert rec["user_version"] == 1, f"{db_name}: expected genesis user_version 1"
    assert rec.get("owner") == owner, f"{db_name}: expected owner {owner}, got {rec.get('owner')}"
    assert rec.get("package") == pkg, f"{db_name}: expected package {pkg}, got {rec.get('package')}"
    assert rec.get("optional") is optional, f"{db_name}: expected optional={optional}"
    assert rec.get("rollback") is True, f"{db_name}: expected rollback=true"
    assert rec.get("min_binary_version") == "2.0.0", f"{db_name}: expected min_binary_version 2.0.0"
PY
then
  pass "db-versions.json matches owo rollback schema expectations"
else
  fail "db-versions.json schema validation failed"
fi

# Validate Option A packaging split & real binary/app names.
if python3 - <<'PY'
core = open("Formula/owo-core.rb", encoding="utf-8").read()
buddy = open("Formula/owo-buddy.rb", encoding="utf-8").read()
mux = open("Casks/owo-mux.rb", encoding="utf-8").read()
speak = open("Casks/owo-speak.rb", encoding="utf-8").read()
macros = open("Casks/owo-macros.rb", encoding="utf-8").read()
workflow = open(".github/workflows/release.yml", encoding="utf-8").read()

# owo-core: 100% Boring base, real core binaries, zero buddy references.
for token in ("owo", "owod", "owo-ptyd", "owo-authd", "owo-hw-broker", "owo-stats", "owo-ssh-bridge"):
    assert token in core, f"Formula/owo-core.rb missing expected binary '{token}'"
for forbidden in ("owo-buddy", "owo-buddyd", "buddy.db", "spec/buddies"):
    assert forbidden not in core, f"Formula/owo-core.rb must not reference '{forbidden}'"

# owo-buddy: optional Fun plugin, depends on owo-core, ships owo-buddyd.
for token in ("owo-buddyd", "owo-core", "owo-buddy.json"):
    assert token in buddy, f"Formula/owo-buddy.rb missing '{token}'"

# Casks: real .app bundles, arm64, prefix-relative owo-component.json, zero buddy requirement on mux.
assert 'app "OwO Mux.app"' in mux, "Casks/owo-mux.rb must install OwO Mux.app"
assert "owo-buddy" not in mux, "Casks/owo-mux.rb must not depend on owo-buddy"
assert "owo-component.json" in mux, "Casks/owo-mux.rb must document/verify owo-component.json"
assert "arch: :arm64" in mux, "Casks/owo-mux.rb must pin arm64"

assert 'app "OwO Speak.app"' in speak, "Casks/owo-speak.rb must install OwO Speak.app"
assert "owo-component.json" in speak, "Casks/owo-speak.rb must reference owo-component.json"
assert "arch: :arm64" in speak, "Casks/owo-speak.rb must pin arm64"

assert 'app "OwO Macros.app"' in macros, "Casks/owo-macros.rb must install OwO Macros.app"
assert "owo-component.json" in macros, "Casks/owo-macros.rb must reference owo-component.json"
assert "arch: :arm64" in macros, "Casks/owo-macros.rb must pin arm64"

# Release workflow required security/provenance elements.
for token in (
    "macos-15",
    "codesign",
    "notarytool",
    "stapler",
    "SHA256SUMS.txt",
    ".sigstore.json",
    "lint-entitlements.sh",
    "id-token: write",
    "attestations: write",
):
    assert token in workflow, f".github/workflows/release.yml missing '{token}'"
PY
then
  pass "Option A split, real binary names, and release CI contract verified"
else
  fail "Option A split or workflow contract check failed"
fi

# Positive repo-wide lint check.
expect_ok "scripts/lint-entitlements.sh passes on repository" bash scripts/lint-entitlements.sh

# Negative & positive security boundary tests against scripts/lint-entitlements.sh.
TMP_DIR="$(mktemp -d)"
cleanup() {
  rm -rf "$TMP_DIR"
}
trap cleanup EXIT

cat > "$TMP_DIR/clean.entitlements" <<'XML'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>com.apple.security.hardened-runtime</key>
  <true/>
</dict>
</plist>
XML

cat > "$TMP_DIR/net-client.entitlements" <<'XML'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>com.apple.security.network.client</key>
  <true/>
</dict>
</plist>
XML

cat > "$TMP_DIR/net-server.entitlements" <<'XML'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>com.apple.security.network.server</key>
  <true/>
</dict>
</plist>
XML

cat > "$TMP_DIR/debug.entitlements" <<'XML'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>com.apple.security.get-task-allow</key>
  <true/>
</dict>
</plist>
XML

expect_ok "lint-entitlements accepts clean plist" \
  bash scripts/lint-entitlements.sh --plist "$TMP_DIR/clean.entitlements"
expect_fail "lint-entitlements rejects network.client plist" \
  bash scripts/lint-entitlements.sh --plist "$TMP_DIR/net-client.entitlements"
expect_fail "lint-entitlements rejects network.server plist" \
  bash scripts/lint-entitlements.sh --plist "$TMP_DIR/net-server.entitlements"
expect_fail "lint-entitlements rejects get-task-allow plist" \
  bash scripts/lint-entitlements.sh --plist "$TMP_DIR/debug.entitlements"

# Real Mach-O codesign tests on macOS.
if command -v codesign >/dev/null 2>&1 && [ -x /usr/bin/true ]; then
  mkdir -p "$TMP_DIR/clean-artifacts" "$TMP_DIR/bad-artifacts" "$TMP_DIR/bad-app/OwO Mux.app/Contents/MacOS"
  cp /usr/bin/true "$TMP_DIR/clean-artifacts/owod"
  codesign --force --sign - --entitlements "$TMP_DIR/clean.entitlements" "$TMP_DIR/clean-artifacts/owod" >/dev/null 2>&1
  expect_ok "lint-entitlements accepts clean signed Zone B1 binary" \
    bash scripts/lint-entitlements.sh --artifacts "$TMP_DIR/clean-artifacts"

  cp /usr/bin/true "$TMP_DIR/bad-artifacts/owod"
  codesign --force --sign - --entitlements "$TMP_DIR/net-client.entitlements" "$TMP_DIR/bad-artifacts/owod" >/dev/null 2>&1
  expect_fail "lint-entitlements rejects signed Zone B1 binary with network.client" \
    bash scripts/lint-entitlements.sh --artifacts "$TMP_DIR/bad-artifacts"

  cp /usr/bin/true "$TMP_DIR/bad-app/OwO Mux.app/Contents/MacOS/owo-mux"
  codesign --force --sign - --entitlements "$TMP_DIR/net-server.entitlements" "$TMP_DIR/bad-app/OwO Mux.app/Contents/MacOS/owo-mux" >/dev/null 2>&1
  expect_fail "lint-entitlements rejects signed Zone B1 .app bundle with network.server" \
    bash scripts/lint-entitlements.sh --artifacts "$TMP_DIR/bad-app"
fi

# Negative ADR-0002 path leak test (build forbidden string dynamically so this test stays ADR-0002 clean).
mkdir -p "$TMP_DIR/bad-paths"
printf 'prefix = "/%s/alice/work"\n' "Users" > "$TMP_DIR/bad-paths/leaked.rb"
expect_fail "lint-entitlements rejects personal home path (ADR-0002)" \
  bash scripts/lint-entitlements.sh --scan-dir "$TMP_DIR/bad-paths"

mkdir -p "$TMP_DIR/bad-prefix"
printf 'bin = "/%s/%s/bin/owo"\n' "opt" "homebrew" > "$TMP_DIR/bad-prefix/leaked.rb"
expect_fail "lint-entitlements rejects hardcoded package-manager prefix (ADR-0002)" \
  bash scripts/lint-entitlements.sh --scan-dir "$TMP_DIR/bad-prefix"

# Negative legacy side-socket manifest test (CHARTER.md §10.2).
mkdir -p "$TMP_DIR/bad-manifest"
printf '{"schema_version":2,"service_id":"demo","direct_socket_path":"/tmp/side.sock"}\n' > "$TMP_DIR/bad-manifest/owo-component.json"
expect_fail "lint-entitlements rejects legacy direct_socket_path in owo-component.json" \
  bash scripts/lint-entitlements.sh --artifacts "$TMP_DIR/bad-manifest"

# Regression guard: Apple notarytool only accepts .zip/.dmg/.pkg (never .tar.gz).
expect_fail "release.yml never submits .tar.gz directly to notarytool" \
  grep -Eq 'notarytool submit[^|]*\.tar\.gz' .github/workflows/release.yml

# Negative db-versions.json test.
printf '{"../escape.db":{"user_version":1,"updated_ts_ms":0}}\n' > "$TMP_DIR/bad-db-versions.json"
expect_fail "lint-entitlements rejects unsafe db-versions.json key" \
  bash scripts/lint-entitlements.sh --db-versions "$TMP_DIR/bad-db-versions.json"

if command -v brew >/dev/null 2>&1; then
  expect_ok "brew style Formula/ Casks/" brew style Formula/ Casks/
fi

echo "==> Results: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
