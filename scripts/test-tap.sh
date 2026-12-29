#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"
unset OWO_TEAM_ID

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

echo "==> Running homebrew-owo tap verification suite"

REQUIRED_FILES=(
  "Formula/owo-core.rb"
  "Formula/owo-buddy.rb"
  "Casks/owo-mux.rb"
  "Casks/owo-buddy.rb"
  "Casks/owo-speak.rb"
  "Casks/owo-macros.rb"
  "Casks/owo-print.rb"
  "db-versions.json"
  "scripts/lint-entitlements.sh"
  "scripts/release.py"
  "scripts/test-release.py"
  "scripts/test-core-install.rb"
  "scripts/test-buddy-install.rb"
  "scripts/cutover-verify.sh"
  "docs/cutover-checklist.md"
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

if [ -e "Formula/owo-print.rb" ]; then
  fail "stale Formula/owo-print.rb must be removed (replaced by Casks/owo-print.rb)"
else
  pass "stale Formula/owo-print.rb is absent"
fi

expect_ok "ruby -c on Formula/ and Casks/" \
  ruby -c Formula/owo-core.rb Formula/owo-buddy.rb Casks/owo-mux.rb Casks/owo-buddy.rb Casks/owo-speak.rb Casks/owo-macros.rb Casks/owo-print.rb

expect_ok "bash -n on scripts" \
  bash -n scripts/lint-entitlements.sh scripts/cutover-verify.sh scripts/test-tap.sh

expect_ok "jq empty db-versions.json" jq empty db-versions.json
expect_ok "python3 json.tool db-versions.json" python3 -m json.tool db-versions.json

expect_ok "YAML parse .github/workflows/release.yml" \
  ruby -ryaml -e 'YAML.safe_load(File.read(".github/workflows/release.yml"))'

expect_ok "offline Core formula installs the refresh helper beside owo-authd" ruby scripts/test-core-install.rb
expect_ok "offline Buddy formula installs daemon, manifest, buddies, and all 10 biome packs" ruby scripts/test-buddy-install.rb
expect_ok "offline release tag and checksum fixtures" python3 scripts/test-release.py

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
if python3 -B - <<'PY'
import glob
import importlib.util
import os

core = open("Formula/owo-core.rb", encoding="utf-8").read()
buddy = open("Formula/owo-buddy.rb", encoding="utf-8").read()
mux = open("Casks/owo-mux.rb", encoding="utf-8").read()
buddy_cask = open("Casks/owo-buddy.rb", encoding="utf-8").read()
speak = open("Casks/owo-speak.rb", encoding="utf-8").read()
macros = open("Casks/owo-macros.rb", encoding="utf-8").read()
print_cask = open("Casks/owo-print.rb", encoding="utf-8").read()
readme = open("README.md", encoding="utf-8").read()
workflow = open(".github/workflows/release.yml", encoding="utf-8").read()

assert not os.path.exists("Formula/owo-print.rb"), "stale Formula/owo-print.rb must not exist"

# owo-core: 100% Boring base, real core binaries, share/owo paths, no conflicting service block, zero buddy references.
for token in ("owo", "owod", "owo-ptyd", "owo-authd", "owo-auth-probe", "owo-hw-broker", "owo-stats", "owo-ssh-bridge"):
    assert token in core, f"Formula/owo-core.rb missing expected binary '{token}'"
assert 'share/"owo/components"' in core, 'Formula/owo-core.rb must install manifests to share/"owo/components"'
assert 'share/"owo/fonts"' in core, 'Formula/owo-core.rb must install fonts to share/"owo/fonts"'
assert 'pkgshare/"components"' not in core, 'Formula/owo-core.rb must not install manifests to pkgshare/"components"'
assert 'pkgshare/"fonts"' not in core, 'Formula/owo-core.rb must not install fonts to pkgshare/"fonts"'
assert "service do" not in core, "Formula/owo-core.rb must not define a conflicting non-socket-activated service block"
assert "brew services" not in core, "Formula/owo-core.rb caveats must not instruct brew services"
assert "owo activate --from-homebrew && owo doctor --fix && owo daemon install" in core, (
    "Formula/owo-core.rb caveats must align with single-authority owo activate --from-homebrew && owo doctor --fix && owo daemon install"
)
for forbidden in ("owo-buddy", "owo-buddyd", "buddy.db", "spec/buddies", "packs/biomes", "OwO Buddy.app"):
    assert forbidden not in core, f"Formula/owo-core.rb must not reference '{forbidden}'"

# owo-buddy: optional Fun plugin, depends on owo-core, ships owo-buddyd + 10 biome packs (caveats verified by test-buddy-install.rb).
for token in ("owo-buddyd", "owo-core", "owo-buddy.json", 'pkgshare/"packs/biomes"'):
    assert token in buddy, f"Formula/owo-buddy.rb missing '{token}'"

# Casks: real .app bundles, arm64, prefix-relative owo-component.json, zero buddy requirement on mux.
for name, cask in (("mux", mux), ("buddy", buddy_cask), ("speak", speak), ("macros", macros), ("print", print_cask)):
    assert "verified:" not in cask, f"Casks/owo-{name}.rb must use Homebrew default URL verification"
assert 'app "OwO Mux.app"' in mux, "Casks/owo-mux.rb must install OwO Mux.app"
for forbidden in ("owo-buddy", "OwO Buddy.app", "packs/biomes"):
    assert forbidden not in mux, f"Casks/owo-mux.rb must not reference '{forbidden}'"
assert "owo-component.json" in mux, "Casks/owo-mux.rb must document/verify owo-component.json"
assert "arch: :arm64" in mux, "Casks/owo-mux.rb must pin arm64"

assert 'app "OwO Buddy.app"' in buddy_cask, "Casks/owo-buddy.rb must install OwO Buddy.app"
assert 'uninstall quit: "dev.owo.buddy"' in buddy_cask, "Casks/owo-buddy.rb must quit OwO Buddy on uninstall/upgrade"
assert "owo-component.json" in buddy_cask, "Casks/owo-buddy.rb must reference owo-component.json"
assert "arch: :arm64" in buddy_cask, "Casks/owo-buddy.rb must pin arm64"

assert 'app "OwO Speak.app"' in speak, "Casks/owo-speak.rb must install OwO Speak.app"
assert 'homepage "https://github.com/OwO-Workshop/owo-core"' in speak, (
    "Casks/owo-speak.rb homepage must point to OwO-Workshop/owo-core monorepo"
)
assert 'uninstall quit: "dev.owo-workshop.owo-speak"' in speak, "Casks/owo-speak.rb must quit OwO Speak on uninstall/upgrade"
assert "owo-component.json" in speak, "Casks/owo-speak.rb must reference owo-component.json"
assert "arch: :arm64" in speak, "Casks/owo-speak.rb must pin arm64"

assert 'app "OwO Macros.app"' in macros, "Casks/owo-macros.rb must install OwO Macros.app"
assert 'homepage "https://github.com/OwO-Workshop/owo-core"' in macros, (
    "Casks/owo-macros.rb homepage must point to OwO-Workshop/owo-core monorepo"
)
assert "owo-component.json" in macros, "Casks/owo-macros.rb must reference owo-component.json"
assert "arch: :arm64" in macros, "Casks/owo-macros.rb must pin arm64"

assert 'app "OwO Print.app"' in print_cask, "Casks/owo-print.rb must install OwO Print.app"
assert 'homepage "https://github.com/OwO-Workshop/owo-core"' in print_cask, (
    "Casks/owo-print.rb homepage must point to OwO-Workshop/owo-core monorepo"
)
assert 'OwO-Print-#{version}-aarch64-apple-darwin.zip' in print_cask, (
    "Casks/owo-print.rb must download OwO-Print-#{version}-aarch64-apple-darwin.zip"
)
assert 'uninstall quit: "dev.owo.printd"' in print_cask, (
    "Casks/owo-print.rb must quit OwO Print on uninstall/upgrade"
)
assert "~/.owo/products/print" in print_cask, "Casks/owo-print.rb zap must cover ~/.owo/products/print"
assert "~/Library/Preferences/dev.owo.printd.plist" in print_cask, (
    "Casks/owo-print.rb zap must cover dev.owo.printd.plist"
)
assert "owo-component.json" in print_cask, "Casks/owo-print.rb must reference owo-component.json"
assert "arch: :arm64" in print_cask, "Casks/owo-print.rb must pin arm64"
assert "macos: :sequoia" in print_cask, "Casks/owo-print.rb must pin sequoia"
assert "thermal" not in print_cask.lower(), "Casks/owo-print.rb must not contain stale thermal-printer text"
assert ("0" * 64) not in print_cask, "Casks/owo-print.rb must not contain an all-zero placeholder sha256"

for legacy_url in (
    "https://github.com/OwO-Workshop/owo-speak",
    "https://github.com/OwO-Workshop/owo-macros",
):
    assert legacy_url not in readme, f"README.md must not reference standalone repo URL '{legacy_url}'"
assert "Core, Speak and Macros" not in readme, (
    "README.md tag-pinning instructions must not require separate Speak and Macros tags"
)
assert "OwO Print.app" in readme and "apps/owo-print" in readme, (
    "README.md must document the owo-print cask (OwO Print.app from apps/owo-print)"
)
assert "all five casks" in readme and "all four casks" not in readme, (
    "README.md tag-pinning instructions must cover all five casks"
)

# Release workflow required security/provenance elements.
for token in (
    "macos-15",
    "refs/tags/${{ steps.ver.outputs.tag }}",
    'python3 tap/scripts/release.py checkout "$VER" "https://github.com/OwO-Workshop/owo-core.git" "src/owo-core"',
    "actions/upload-artifact@",
    "actions/download-artifact@",
    "--verify-tag",
    '"$CORE_BIN/owo-auth-probe"',
    '"$STAGE/owo-core/libexec/owo-auth-probe:dev.owo.auth-probe"',
    "codesign",
    "notarytool",
    "stapler",
    "SHA256SUMS.txt",
    ".sigstore.json",
    "lint-entitlements.sh",
    "id-token: write",
    "attestations: write",
    "OWO_TEAM_ID:",
    "package-mux-app.sh",
    "package-buddy-app.sh",
    "OwO Buddy.app",
    "OwO-Buddy-${VER}-aarch64-apple-darwin.zip",
    "src/owo-core/apps/owo-print/scripts/package-app.sh",
    '"$CORE_BIN/owo-printd"',
    '"OwO Print.app"',
    "OwO-Print-${VER}-aarch64-apple-darwin.zip",
    'notarize_and_staple_app "OwO Print.app" "OwO-Print-${VER}-aarch64-apple-darwin.zip"',
    "Casks/owo-print.rb",
    "share/owo-buddy/packs/biomes",
    "src/owo-core/swift/owo-speak/Packaging/OwOSpeak-Dev.entitlements",
    "src/owo-core/swift/owo-speak/Packaging/OwOSpeak.entitlements",
    "src/owo-core/swift/owo-speak/Packaging/OwOSpeakCameraExtension.entitlements",
    "com.apple.security.device.audio-input",
    "com.apple.security.device.camera",
    "anchor apple generic",
    "1.2.840.113635.100.6.2.6",
    "1.2.840.113635.100.6.1.13",
    "1.2.840.113635.100.6.2.1",
    "1.2.840.113635.100.6.1.2",
    "certificate leaf[subject.OU]",
    "(cd src/owo-core/swift/owo-speak && swift build -c release --arch arm64)",
    "(cd src/owo-core/swift/owo-macros && swift build -c release --arch arm64)",
    "src/owo-core/swift/owo-speak/Xcode/OwOSpeak.xcodeproj",
    "src/owo-core/swift/owo-speak/scripts/build-release-app.sh",
    "src/owo-core/swift/owo-speak/scripts/bundle-app.sh",
    "src/owo-core/swift/owo-macros/scripts/bundle-app.sh",
    "chmod -R go-w",
    "APPLE_NOTARY_KEY_P8_BASE64",
    "APPLE_NOTARY_KEY_ID",
    "APPLE_NOTARY_ISSUER_ID",
    "--output-format json",
    '"Accepted"',
    "scripts/fetch-libghostty-vt.sh",
    "Casks/owo-buddy.rb",
    "src/owo-core/swift/owo-macros/Packaging/OwOMacros.entitlements",
    "$RUNNER_TEMP/OwOMacros.entitlements",
    'sign_preserving_or_applying_entitlements "$app_dir" "$app_id" "$MACROS_ENT"',
    'sign_preserving_or_applying_entitlements "$app_dir" "$app_id" ""',
    '[[ "$ent_xml" == *"<plist"* && "$ent_xml" == *"<key>"* ]]',
):
    assert token in workflow, f".github/workflows/release.yml missing '{token}'"

# Regression guard: release.yml must use single-repo OwO-Workshop/owo-core checkout and monorepo swift/ paths.
for legacy_monorepo in (
    "for repo in owo-core owo-speak owo-macros",
    "src/owo-speak",
    "src/owo-macros",
    "OwO-Workshop/owo-speak",
    "OwO-Workshop/owo-macros",
    "Formula/owo-print.rb",
    "owo-print-${VER}-aarch64-apple-darwin.tar.gz",
):
    assert legacy_monorepo not in workflow, (
        f".github/workflows/release.yml must not reference legacy multi-repo or stale formula path '{legacy_monorepo}'"
    )

# Verify Formula/, Casks/, scripts/release.py, and .github/workflows/release.yml agree 100% on every package.
rel_spec = importlib.util.spec_from_file_location("tap_release", "scripts/release.py")
rel_mod = importlib.util.module_from_spec(rel_spec)
rel_spec.loader.exec_module(rel_mod)
formula_files = sorted(os.path.basename(p) for p in glob.glob("Formula/*.rb"))
cask_files = sorted(os.path.basename(p) for p in glob.glob("Casks/*.rb"))
assert sorted(f"owo-{name}.rb" for name in rel_mod.FORMULAS) == formula_files, (
    f"scripts/release.py FORMULAS {rel_mod.FORMULAS} != Formula/ {formula_files}"
)
assert sorted(f"owo-{name}.rb" for name in rel_mod.CASKS) == cask_files, (
    f"scripts/release.py CASKS {rel_mod.CASKS} != Casks/ {cask_files}"
)
for fname in rel_mod.FORMULAS:
    archive_pat = f"owo-{fname}-${{VER}}-aarch64-apple-darwin.tar.gz"
    assert f"Formula/owo-{fname}.rb" in workflow, f".github/workflows/release.yml missing Formula/owo-{fname}.rb"
    assert archive_pat in workflow, f".github/workflows/release.yml missing formula archive '{archive_pat}'"
for cname in rel_mod.CASKS:
    app_name = f"OwO {cname.title()}.app"
    archive_pat = f"OwO-{cname.title()}-${{VER}}-aarch64-apple-darwin.zip"
    assert f"Casks/owo-{cname}.rb" in workflow, f".github/workflows/release.yml missing Casks/owo-{cname}.rb"
    assert f'notarize_and_staple_app "{app_name}" "{archive_pat}"' in workflow, (
        f".github/workflows/release.yml missing notarization for {app_name} -> {archive_pat}"
    )

# Verify sign_app_inside_out never strips per-app entitlements via bare codesign_release "$app_dir" "$app_id".
assert 'codesign_release "$app_dir" "$app_id"\n' not in workflow, (
    ".github/workflows/release.yml must preserve per-app entitlements via sign_preserving_or_applying_entitlements"
)

# Verify all 10 shipped biome packs are staged in release.yml.
for biome in (
    "ancient-temple",
    "christmas",
    "cozy-studio",
    "cyber-arcade",
    "deep-ocean",
    "enchanted-forest",
    "fourth-of-july",
    "halloween",
    "sakura-shrine",
    "space",
):
    assert biome in workflow, f".github/workflows/release.yml missing shipped biome pack '{biome}'"

# Verify every signing codesign invocation (including backslash-continued lines) places --sign BEFORE --options runtime.
logical_lines = []
buf = ""
start_line = 1
for lineno, raw in enumerate(workflow.splitlines(), 1):
    stripped = raw.strip()
    if not buf:
        if stripped.startswith("#"):
            continue
        start_line = lineno
    if stripped.endswith("\\"):
        buf += stripped[:-1] + " "
    else:
        logical_lines.append((start_line, buf + stripped))
        buf = ""
if buf:
    logical_lines.append((start_line, buf))
for lineno, cmd in logical_lines:
    if "--options runtime" in cmd and "--sign" in cmd:
        assert cmd.index("--sign") < cmd.index("--options runtime"), (
            f".github/workflows/release.yml:{lineno} places --options runtime before --sign: {cmd}"
        )
    if "codesign --verify" in cmd:
        tokens = cmd.split()
        assert "--deep" in tokens and "--strict" in tokens and "-v" in tokens, (
            f".github/workflows/release.yml:{lineno} codesign --verify must enforce --deep --strict -v: {cmd}"
        )
assert workflow.index("python3 scripts/release.py verify") < workflow.index("gh release create")
assert "owo-hardware" not in workflow, ".github/workflows/release.yml must not clone paused owo-hardware"
assert "owo-hardware-v2" not in workflow, ".github/workflows/release.yml must not clone unused owo-hardware-v2"
for legacy in (
    "owo-core-v2",
    "owo-speak-v2",
    "owo-macros-v2",
    "homebrew-owo-v2",
    "owo-workshop/owo-v2",
):
    assert legacy not in workflow, f".github/workflows/release.yml must not reference legacy slug '{legacy}'"
assert workflow.index("Import Apple Developer ID signing certificate") < workflow.index("build-release-app.sh"), (
    ".github/workflows/release.yml must import Developer ID cert before build-release-app.sh"
)
assert workflow.index("bash scripts/fetch-libghostty-vt.sh") < workflow.index("cargo build --workspace --release --locked"), (
    ".github/workflows/release.yml must stage libghostty-vt via scripts/fetch-libghostty-vt.sh before cargo build"
)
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

write_plist() {
  local dest="$1"
  local body="$2"
  printf '<?xml version="1.0" encoding="UTF-8"?>\n<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">\n<plist version="1.0">\n<dict>\n%s\n</dict>\n</plist>\n' "$body" > "$dest"
}

write_plist "$TMP_DIR/clean.entitlements" '<key>com.apple.security.hardened-runtime</key><true/>'
write_plist "$TMP_DIR/net-client.entitlements" '<key>com.apple.security.network.client</key><true/>'
write_plist "$TMP_DIR/net-server.entitlements" '<key>com.apple.security.network.server</key><true/>'
write_plist "$TMP_DIR/debug.entitlements" '<key>com.apple.security.get-task-allow</key><true/>'
write_plist "$TMP_DIR/temp-sbpl.entitlements" '<key>com.apple.security.temporary-exception.sbpl</key><array><string>(allow default)</string></array>'
write_plist "$TMP_DIR/temp-fs-ro.entitlements" '<key>com.apple.security.temporary-exception.files.absolute-path.read-only</key><array><string>/etc/</string></array>'
write_plist "$TMP_DIR/temp-mach.entitlements" '<key>com.apple.security.temporary-exception.mach-lookup.global-name</key><array><string>com.example.service</string></array>'
write_plist "$TMP_DIR/temp-ae.entitlements" '<key>com.apple.security.temporary-exception.apple-events</key><array><string>com.apple.finder</string></array>'
write_plist "$TMP_DIR/unexpanded.entitlements" '<key>com.apple.security.app-sandbox</key><true/><key>com.apple.security.application-groups</key><array><string>$(TeamIdentifierPrefix)dev.owo-workshop.owo-speak</string></array>'
write_plist "$TMP_DIR/sysx-install.entitlements" '<key>com.apple.developer.system-extension.install</key><true/>'
write_plist "$TMP_DIR/sysx-clean.entitlements" '<key>com.apple.security.app-sandbox</key><true/><key>com.apple.security.application-groups</key><array><string>TEAMID0000.dev.owo-workshop.owo-speak</string></array>'
write_plist "$TMP_DIR/sysx-no-sandbox.entitlements" '<key>com.apple.security.application-groups</key><array><string>TEAMID0000.dev.owo-workshop.owo-speak</string></array>'
write_plist "$TMP_DIR/sysx-net.entitlements" '<key>com.apple.security.app-sandbox</key><true/><key>com.apple.security.network.client</key><true/>'
write_plist "$TMP_DIR/sysx-mic.entitlements" '<key>com.apple.security.app-sandbox</key><true/><key>com.apple.security.device.audio-input</key><true/>'
write_plist "$TMP_DIR/speak-dev.entitlements" '<key>com.apple.security.device.audio-input</key><true/><key>com.apple.security.device.camera</key><true/>'
write_plist "$TMP_DIR/macros-clean.entitlements" '<key>com.apple.security.device.audio-input</key><true/>'
write_plist "$TMP_DIR/macros-empty.entitlements" ''
write_plist "$TMP_DIR/macros-audio-int.entitlements" '<key>com.apple.security.device.audio-input</key><integer>1</integer>'
write_plist "$TMP_DIR/macros-audio-false.entitlements" '<key>com.apple.security.device.audio-input</key><false/>'
write_plist "$TMP_DIR/macros-net.entitlements" '<key>com.apple.security.device.audio-input</key><true/><key>com.apple.security.network.client</key><true/>'
write_plist "$TMP_DIR/macros-sysx.entitlements" '<key>com.apple.security.device.audio-input</key><true/><key>com.apple.developer.system-extension.install</key><true/>'

expect_ok "lint-entitlements accepts clean plist" \
  bash scripts/lint-entitlements.sh --plist "$TMP_DIR/clean.entitlements"
expect_fail "lint-entitlements rejects network.client plist" \
  bash scripts/lint-entitlements.sh --plist "$TMP_DIR/net-client.entitlements"
expect_fail "lint-entitlements rejects network.server plist" \
  bash scripts/lint-entitlements.sh --plist "$TMP_DIR/net-server.entitlements"
expect_fail "lint-entitlements rejects get-task-allow plist" \
  bash scripts/lint-entitlements.sh --plist "$TMP_DIR/debug.entitlements"
expect_fail "lint-entitlements rejects temporary-exception.sbpl plist" \
  bash scripts/lint-entitlements.sh --plist "$TMP_DIR/temp-sbpl.entitlements"
expect_fail "lint-entitlements rejects temporary-exception.files.absolute-path.read-only plist" \
  bash scripts/lint-entitlements.sh --plist "$TMP_DIR/temp-fs-ro.entitlements"
expect_fail "lint-entitlements rejects temporary-exception.mach-lookup.global-name plist" \
  bash scripts/lint-entitlements.sh --plist "$TMP_DIR/temp-mach.entitlements"
expect_fail "lint-entitlements rejects temporary-exception.apple-events plist" \
  bash scripts/lint-entitlements.sh --plist "$TMP_DIR/temp-ae.entitlements"
expect_fail "lint-entitlements rejects unexpanded Xcode build variable in plist" \
  bash scripts/lint-entitlements.sh --plist "$TMP_DIR/unexpanded.entitlements"
expect_fail "lint-entitlements rejects system-extension.install on generic B1 plist" \
  bash scripts/lint-entitlements.sh --plist "$TMP_DIR/sysx-install.entitlements"

# Real Mach-O codesign tests on macOS.
if command -v codesign >/dev/null 2>&1 && [ -x /usr/bin/true ]; then
  TEST_TEAM_ID="ABCDE12345"
  build_test_dr() {
    local ident="$1"
    printf '=designated => identifier "%s" and anchor apple generic and ((certificate 1[field.1.2.840.113635.100.6.2.6] /* exists */ and certificate leaf[field.1.2.840.113635.100.6.1.13]) or (certificate 1[field.1.2.840.113635.100.6.2.1] /* exists */ and certificate leaf[field.1.2.840.113635.100.6.1.2])) and certificate leaf[subject.OU] = "%s"' "$ident" "$TEST_TEAM_ID"
  }
  sign_test_bin() {
    local target="$1"
    local ident="$2"
    shift 2
    codesign --force --sign - --options runtime --identifier "$ident" --requirements "$(build_test_dr "$ident")" "$@" "$target" >/dev/null 2>&1
  }

  mkdir -p "$TMP_DIR/clean-artifacts" "$TMP_DIR/bad-artifacts" "$TMP_DIR/bad-app/OwO Mux.app/Contents/MacOS"
  cp /usr/bin/true "$TMP_DIR/clean-artifacts/owod"
  sign_test_bin "$TMP_DIR/clean-artifacts/owod" "dev.owo.owod" --entitlements "$TMP_DIR/clean.entitlements"

  # Default release mode MUST fail closed on ad-hoc TeamIdentifier=not set and on empty --team-id.
  expect_fail "lint-entitlements rejects ad-hoc signed binary in default release mode" \
    bash scripts/lint-entitlements.sh --artifacts "$TMP_DIR/clean-artifacts"
  expect_fail "lint-entitlements rejects empty --team-id argument" \
    bash scripts/lint-entitlements.sh --allow-adhoc --team-id "" --artifacts "$TMP_DIR/clean-artifacts"
  expect_fail "lint-entitlements honors OWO_TEAM_ID mismatch on --artifacts" \
    env OWO_TEAM_ID="ZZZZZ99999" bash scripts/lint-entitlements.sh --allow-adhoc --artifacts "$TMP_DIR/clean-artifacts"

  expect_ok "lint-entitlements accepts clean signed Zone B1 binary with --allow-adhoc" \
    bash scripts/lint-entitlements.sh --allow-adhoc --team-id "$TEST_TEAM_ID" --artifacts "$TMP_DIR/clean-artifacts"

  # Negative real codesign signature checks (even with --allow-adhoc).
  mkdir -p "$TMP_DIR/sig-no-hr" "$TMP_DIR/sig-bad-id" "$TMP_DIR/sig-no-dr"
  cp /usr/bin/true "$TMP_DIR/sig-no-hr/owod"
  codesign --force --sign - --identifier dev.owo.owod --requirements "$(build_test_dr dev.owo.owod)" "$TMP_DIR/sig-no-hr/owod" >/dev/null 2>&1
  expect_fail "lint-entitlements rejects binary without Hardened Runtime (0x10000)" \
    bash scripts/lint-entitlements.sh --allow-adhoc --artifacts "$TMP_DIR/sig-no-hr"

  cp /usr/bin/true "$TMP_DIR/sig-bad-id/owod"
  sign_test_bin "$TMP_DIR/sig-bad-id/owod" "com.example.owod"
  expect_fail "lint-entitlements rejects binary with non-canonical Identifier" \
    bash scripts/lint-entitlements.sh --allow-adhoc --artifacts "$TMP_DIR/sig-bad-id"

  cp /usr/bin/true "$TMP_DIR/sig-no-dr/owod"
  codesign --force --sign - --options runtime --identifier dev.owo.owod "$TMP_DIR/sig-no-dr/owod" >/dev/null 2>&1
  expect_fail "lint-entitlements rejects binary without anchor apple generic DR" \
    bash scripts/lint-entitlements.sh --allow-adhoc --artifacts "$TMP_DIR/sig-no-dr"

  # Synthetic Developer ID codesign fixture verifying release-only branches (no --allow-adhoc).
  FAKE_CS_DIR="$TMP_DIR/fake-codesign"
  mkdir -p "$FAKE_CS_DIR" "$TMP_DIR/rel-bin" "$TMP_DIR/rel-app/OwO Macros.app/Contents/MacOS"
  cp /usr/bin/true "$TMP_DIR/rel-bin/owod"
  cp /usr/bin/true "$TMP_DIR/rel-app/OwO Macros.app/Contents/MacOS/owo-macrosd"
  printf '<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>CFBundleIdentifier</key><string>dev.owo.macrosd</string></dict></plist>\n' \
    > "$TMP_DIR/rel-app/OwO Macros.app/Contents/Info.plist"
  cat > "$FAKE_CS_DIR/codesign" <<'SH'
#!/usr/bin/env bash
set -euo pipefail
case "$*" in
  *"--verify"*)
    has_deep=0
    has_strict=0
    has_v=0
    for arg in "$@"; do
      case "$arg" in
        --deep) has_deep=1 ;;
        --strict) has_strict=1 ;;
        -v|-vv) has_v=1 ;;
      esac
    done
    if [ -n "${FAKE_CS_VERIFY_LOG:-}" ]; then
      printf '%s\n' "$*" >> "$FAKE_CS_VERIFY_LOG"
    fi
    if [ "$has_deep" -ne 1 ] || [ "$has_strict" -ne 1 ] || [ "$has_v" -ne 1 ]; then
      echo "fake-codesign: expected --deep --strict -v in: $*" >&2
      exit 99
    fi
    if [ "${FAKE_CS_VERIFY_FAIL:-0}" = "1" ]; then
      echo "test target: does not satisfy its designated Requirement" >&2
      exit 3
    fi
    exit 0
    ;;
  *"--entitlements"*)
    if [ -n "${FAKE_CS_ENT_FILE:-}" ] && [ -f "$FAKE_CS_ENT_FILE" ]; then
      cat "$FAKE_CS_ENT_FILE"
    fi
    exit 0
    ;;
  *"-r -"*)
    default_id="${FAKE_CS_ID:-dev.owo.owod}"
    printf '%s\n' "${FAKE_CS_DR:-designated => identifier \"${default_id}\" and anchor apple generic and (certificate 1[field.1.2.840.113635.100.6.2.6] /* exists */ and certificate leaf[field.1.2.840.113635.100.6.1.13] /* exists */ or certificate 1[field.1.2.840.113635.100.6.2.1] /* exists */ and certificate leaf[field.1.2.840.113635.100.6.1.2] /* exists */) and certificate leaf[subject.OU] = ABCDE12345}"
    exit 0
    ;;
  *"-dv"*)
    cat >&2 <<EOF
Executable=${@: -1}
Identifier=${FAKE_CS_ID:-dev.owo.owod}
Format=Mach-O thin (arm64)
CodeDirectory v=20500 size=400 flags=${FAKE_CS_FLAGS:-0x10000(runtime)} hashes=5+2 location=embedded
TeamIdentifier=${FAKE_CS_TEAM:-ABCDE12345}
EOF
    exit 0
    ;;
esac
exit 0
SH
  chmod 0755 "$FAKE_CS_DIR/codesign"

  VERIFY_LOG="$TMP_DIR/fake-cs-verify.log"
  : > "$VERIFY_LOG"
  expect_ok "lint-entitlements accepts valid Developer ID binary in default release mode" \
    env PATH="$FAKE_CS_DIR:$PATH" FAKE_CS_VERIFY_LOG="$VERIFY_LOG" bash scripts/lint-entitlements.sh --team-id ABCDE12345 --artifacts "$TMP_DIR/rel-bin"
  expect_ok "lint-entitlements release mode invokes codesign --verify --deep --strict -v on binary" \
    grep -Fq -- "--verify --deep --strict -v" "$VERIFY_LOG"
  expect_fail "lint-entitlements release mode fails closed when codesign --verify --deep --strict -v exits 3" \
    env PATH="$FAKE_CS_DIR:$PATH" FAKE_CS_VERIFY_FAIL=1 bash scripts/lint-entitlements.sh --team-id ABCDE12345 --artifacts "$TMP_DIR/rel-bin"

  APP_VERIFY_LOG="$TMP_DIR/fake-cs-app-verify.log"
  : > "$APP_VERIFY_LOG"
  expect_ok "lint-entitlements release mode verifies OwO Macros.app bundle and binary with -v and audio-input" \
    env PATH="$FAKE_CS_DIR:$PATH" FAKE_CS_ID="dev.owo.macrosd" FAKE_CS_ENT_FILE="$TMP_DIR/macros-clean.entitlements" FAKE_CS_VERIFY_LOG="$APP_VERIFY_LOG" \
    bash scripts/lint-entitlements.sh --team-id ABCDE12345 --artifacts "$TMP_DIR/rel-app"
  expect_ok "lint-entitlements release mode invokes codesign --verify --deep --strict -v on .app bundle root" \
    grep -Eq -- 'OwO Macros\.app$' "$APP_VERIFY_LOG"
  expect_fail "lint-entitlements release mode fails closed on .app bundle when codesign --verify -v exits 3" \
    env PATH="$FAKE_CS_DIR:$PATH" FAKE_CS_ID="dev.owo.macrosd" FAKE_CS_ENT_FILE="$TMP_DIR/macros-clean.entitlements" FAKE_CS_VERIFY_FAIL=1 \
    bash scripts/lint-entitlements.sh --team-id ABCDE12345 --artifacts "$TMP_DIR/rel-app"
  expect_fail "lint-entitlements release mode rejects OwO Macros.app with stripped entitlements" \
    env PATH="$FAKE_CS_DIR:$PATH" FAKE_CS_ID="dev.owo.macrosd" \
    bash scripts/lint-entitlements.sh --team-id ABCDE12345 --artifacts "$TMP_DIR/rel-app"

  expect_fail "lint-entitlements release mode rejects TeamIdentifier=not set" \
    env PATH="$FAKE_CS_DIR:$PATH" FAKE_CS_TEAM="not set" bash scripts/lint-entitlements.sh --team-id ABCDE12345 --artifacts "$TMP_DIR/rel-bin"
  expect_fail "lint-entitlements release mode rejects mismatched --team-id" \
    env PATH="$FAKE_CS_DIR:$PATH" FAKE_CS_TEAM="ZZZZZ99999" bash scripts/lint-entitlements.sh --team-id ABCDE12345 --artifacts "$TMP_DIR/rel-bin"
  expect_fail "lint-entitlements release mode rejects DR with mismatched subject.OU" \
    env PATH="$FAKE_CS_DIR:$PATH" FAKE_CS_DR='designated => identifier "dev.owo.owod" and anchor apple generic and (certificate 1[field.1.2.840.113635.100.6.2.6] /* exists */ and certificate leaf[field.1.2.840.113635.100.6.1.13] /* exists */ or certificate 1[field.1.2.840.113635.100.6.2.1] /* exists */ and certificate leaf[field.1.2.840.113635.100.6.1.2] /* exists */) and certificate leaf[subject.OU] = ZZZZZ99999' \
    bash scripts/lint-entitlements.sh --team-id ABCDE12345 --artifacts "$TMP_DIR/rel-bin"
  expect_fail "lint-entitlements release mode rejects DR with overlong 11-char subject.OU" \
    env PATH="$FAKE_CS_DIR:$PATH" FAKE_CS_DR='designated => identifier "dev.owo.owod" and anchor apple generic and (certificate 1[field.1.2.840.113635.100.6.2.6] /* exists */ and certificate leaf[field.1.2.840.113635.100.6.1.13] /* exists */ or certificate 1[field.1.2.840.113635.100.6.2.1] /* exists */ and certificate leaf[field.1.2.840.113635.100.6.1.2] /* exists */) and certificate leaf[subject.OU] = ABCDE123456' \
    bash scripts/lint-entitlements.sh --team-id ABCDE12345 --artifacts "$TMP_DIR/rel-bin"
  expect_fail "lint-entitlements release mode rejects non-unified DR missing Apple Development OIDs" \
    env PATH="$FAKE_CS_DIR:$PATH" FAKE_CS_DR='designated => identifier "dev.owo.owod" and anchor apple generic and certificate 1[field.1.2.840.113635.100.6.2.6] /* exists */ and certificate leaf[field.1.2.840.113635.100.6.1.13] /* exists */ and certificate leaf[subject.OU] = ABCDE12345' \
    bash scripts/lint-entitlements.sh --team-id ABCDE12345 --artifacts "$TMP_DIR/rel-bin"
  expect_fail "lint-entitlements release mode rejects DR with spoofed subject.OU inside /* comment */" \
    env PATH="$FAKE_CS_DIR:$PATH" FAKE_CS_DR='designated => identifier "dev.owo.owod" and anchor apple generic /* certificate leaf[subject.OU] = ABCDE12345 */ and (certificate 1[field.1.2.840.113635.100.6.2.6] /* exists */ and certificate leaf[field.1.2.840.113635.100.6.1.13] /* exists */ or certificate 1[field.1.2.840.113635.100.6.2.1] /* exists */ and certificate leaf[field.1.2.840.113635.100.6.1.2] /* exists */) and certificate leaf[subject.OU] = ZZZZZ99999' \
    bash scripts/lint-entitlements.sh --team-id ABCDE12345 --artifacts "$TMP_DIR/rel-bin"
  expect_fail "lint-entitlements release mode rejects DR with conflicting duplicate subject.OU clauses" \
    env PATH="$FAKE_CS_DIR:$PATH" FAKE_CS_DR='designated => identifier "dev.owo.owod" and anchor apple generic and (certificate 1[field.1.2.840.113635.100.6.2.6] /* exists */ and certificate leaf[field.1.2.840.113635.100.6.1.13] /* exists */ and certificate leaf[subject.OU] = ABCDE12345 or certificate 1[field.1.2.840.113635.100.6.2.1] /* exists */ and certificate leaf[field.1.2.840.113635.100.6.1.2] /* exists */ and certificate leaf[subject.OU] = ZZZZZ99999)' \
    bash scripts/lint-entitlements.sh --team-id ABCDE12345 --artifacts "$TMP_DIR/rel-bin"
  expect_fail "lint-entitlements release mode rejects DR with malformed trailing subject.OU token" \
    env PATH="$FAKE_CS_DIR:$PATH" FAKE_CS_DR='designated => identifier "dev.owo.owod" and anchor apple generic and (certificate 1[field.1.2.840.113635.100.6.2.6] /* exists */ and certificate leaf[field.1.2.840.113635.100.6.1.13] /* exists */ or certificate 1[field.1.2.840.113635.100.6.2.1] /* exists */ and certificate leaf[field.1.2.840.113635.100.6.1.2] /* exists */) and certificate leaf[subject.OU] = ABCDE12345;evil' \
    bash scripts/lint-entitlements.sh --team-id ABCDE12345 --artifacts "$TMP_DIR/rel-bin"
  expect_ok "lint-entitlements release mode accepts quoted DR subject.OU" \
    env PATH="$FAKE_CS_DIR:$PATH" FAKE_CS_DR='designated => identifier "dev.owo.owod" and anchor apple generic and (certificate 1[field.1.2.840.113635.100.6.2.6] /* exists */ and certificate leaf[field.1.2.840.113635.100.6.1.13] /* exists */ or certificate 1[field.1.2.840.113635.100.6.2.1] /* exists */ and certificate leaf[field.1.2.840.113635.100.6.1.2] /* exists */) and certificate leaf[subject.OU] = "ABCDE12345"' \
    bash scripts/lint-entitlements.sh --team-id ABCDE12345 --artifacts "$TMP_DIR/rel-bin"
  expect_ok "lint-entitlements release mode accepts matching duplicate DR subject.OU clauses" \
    env PATH="$FAKE_CS_DIR:$PATH" FAKE_CS_DR='designated => identifier "dev.owo.owod" and anchor apple generic and (certificate 1[field.1.2.840.113635.100.6.2.6] /* exists */ and certificate leaf[field.1.2.840.113635.100.6.1.13] /* exists */ and certificate leaf[subject.OU] = ABCDE12345 or certificate 1[field.1.2.840.113635.100.6.2.1] /* exists */ and certificate leaf[field.1.2.840.113635.100.6.1.2] /* exists */ and certificate leaf[subject.OU] = "ABCDE12345")' \
    bash scripts/lint-entitlements.sh --team-id ABCDE12345 --artifacts "$TMP_DIR/rel-bin"

  # Quoted trailing garbage, negated leaf OU, and quoted string spoof checks.
  expect_fail "lint-entitlements release mode rejects DR with malformed trailing token after quoted subject.OU" \
    env PATH="$FAKE_CS_DIR:$PATH" FAKE_CS_DR='designated => identifier "dev.owo.owod" and anchor apple generic and (certificate 1[field.1.2.840.113635.100.6.2.6] /* exists */ and certificate leaf[field.1.2.840.113635.100.6.1.13] /* exists */ or certificate 1[field.1.2.840.113635.100.6.2.1] /* exists */ and certificate leaf[field.1.2.840.113635.100.6.1.2] /* exists */) and certificate leaf[subject.OU] = "ABCDE12345";evil' \
    bash scripts/lint-entitlements.sh --team-id ABCDE12345 --artifacts "$TMP_DIR/rel-bin"
  expect_fail "lint-entitlements release mode rejects DR with negated !certificate leaf[subject.OU]" \
    env PATH="$FAKE_CS_DIR:$PATH" FAKE_CS_DR='designated => identifier "dev.owo.owod" and anchor apple generic and (certificate 1[field.1.2.840.113635.100.6.2.6] /* exists */ and certificate leaf[field.1.2.840.113635.100.6.1.13] /* exists */ or certificate 1[field.1.2.840.113635.100.6.2.1] /* exists */ and certificate leaf[field.1.2.840.113635.100.6.1.2] /* exists */) and !certificate leaf[subject.OU] = "ABCDE12345"' \
    bash scripts/lint-entitlements.sh --team-id ABCDE12345 --artifacts "$TMP_DIR/rel-bin"
  expect_fail "lint-entitlements release mode rejects DR with negated 'not certificate leaf[subject.OU]'" \
    env PATH="$FAKE_CS_DIR:$PATH" FAKE_CS_DR='designated => identifier "dev.owo.owod" and anchor apple generic and (certificate 1[field.1.2.840.113635.100.6.2.6] /* exists */ and certificate leaf[field.1.2.840.113635.100.6.1.13] /* exists */ or certificate 1[field.1.2.840.113635.100.6.2.1] /* exists */ and certificate leaf[field.1.2.840.113635.100.6.1.2] /* exists */) and not certificate leaf[subject.OU] = ABCDE12345' \
    bash scripts/lint-entitlements.sh --team-id ABCDE12345 --artifacts "$TMP_DIR/rel-bin"
  expect_fail "lint-entitlements release mode rejects DR with spoofed subject.OU inside quoted string literal" \
    env PATH="$FAKE_CS_DIR:$PATH" FAKE_CS_ID='dev.owo.owod' FAKE_CS_DR='designated => identifier "dev.owo.owod" and info[CFBundleName] = "certificate leaf[subject.OU] = ABCDE12345" and anchor apple generic and (certificate 1[field.1.2.840.113635.100.6.2.6] /* exists */ and certificate leaf[field.1.2.840.113635.100.6.1.13] /* exists */ or certificate 1[field.1.2.840.113635.100.6.2.1] /* exists */ and certificate leaf[field.1.2.840.113635.100.6.1.2] /* exists */) and certificate leaf[subject.OU] = ZZZZZ99999' \
    bash scripts/lint-entitlements.sh --team-id ABCDE12345 --artifacts "$TMP_DIR/rel-bin"

  cp /usr/bin/true "$TMP_DIR/bad-artifacts/owod"
  sign_test_bin "$TMP_DIR/bad-artifacts/owod" "dev.owo.owod" --entitlements "$TMP_DIR/net-client.entitlements"
  expect_fail "lint-entitlements rejects signed Zone B1 binary with network.client" \
    bash scripts/lint-entitlements.sh --allow-adhoc --artifacts "$TMP_DIR/bad-artifacts"

  chmod 0700 "$TMP_DIR/bad-artifacts/owod"
  expect_fail "lint-entitlements rejects 0700 signed Zone B1 binary with network.client" \
    bash scripts/lint-entitlements.sh --allow-adhoc --artifacts "$TMP_DIR/bad-artifacts"

  cp /usr/bin/true "$TMP_DIR/bad-app/OwO Mux.app/Contents/MacOS/owo-mux"
  sign_test_bin "$TMP_DIR/bad-app/OwO Mux.app/Contents/MacOS/owo-mux" "dev.owo.mux" --entitlements "$TMP_DIR/net-server.entitlements"
  expect_fail "lint-entitlements rejects signed Zone B1 .app bundle with network.server" \
    bash scripts/lint-entitlements.sh --allow-adhoc --artifacts "$TMP_DIR/bad-app"

  # Positive SwiftPM OwO Speak.app with non-restricted OwOSpeak-Dev.entitlements (audio-input + camera).
  mkdir -p "$TMP_DIR/speak-dev-ok/OwO Speak.app/Contents/MacOS"
  cp /usr/bin/true "$TMP_DIR/speak-dev-ok/OwO Speak.app/Contents/MacOS/owo-speak"
  sign_test_bin "$TMP_DIR/speak-dev-ok/OwO Speak.app/Contents/MacOS/owo-speak" "dev.owo-workshop.owo-speak" --entitlements "$TMP_DIR/speak-dev.entitlements"
  expect_ok "lint-entitlements accepts SwiftPM B1_SPEAK_HOST with audio-input and camera entitlements" \
    bash scripts/lint-entitlements.sh --allow-adhoc --artifacts "$TMP_DIR/speak-dev-ok"

  # Positive B1_SYSX + B1_SPEAK_HOST + Info.plist/version.plist skip test.
  SYSX_REL="OwO Speak.app/Contents/Library/SystemExtensions/dev.owo-workshop.owo-speak.camera-extension.systemextension"
  mkdir -p "$TMP_DIR/sysx-ok/OwO Speak.app/Contents/MacOS" "$TMP_DIR/sysx-ok/$SYSX_REL/Contents/MacOS"
  printf '<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>CFBundleIdentifier</key><string>dev.owo-workshop.owo-speak</string></dict></plist>\n' \
    > "$TMP_DIR/sysx-ok/OwO Speak.app/Contents/Info.plist"
  printf '<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>CFBundleVersion</key><string>2.0.0</string></dict></plist>\n' \
    > "$TMP_DIR/sysx-ok/$SYSX_REL/Contents/version.plist"
  if command -v plutil >/dev/null 2>&1; then
    plutil -convert binary1 "$TMP_DIR/sysx-ok/$SYSX_REL/Contents/version.plist"
  fi
  cp /usr/bin/true "$TMP_DIR/sysx-ok/OwO Speak.app/Contents/MacOS/owo-speak"
  cp /usr/bin/true "$TMP_DIR/sysx-ok/$SYSX_REL/Contents/MacOS/camera-ext"
  sign_test_bin "$TMP_DIR/sysx-ok/OwO Speak.app/Contents/MacOS/owo-speak" "dev.owo-workshop.owo-speak" --entitlements "$TMP_DIR/sysx-install.entitlements"
  sign_test_bin "$TMP_DIR/sysx-ok/$SYSX_REL/Contents/MacOS/camera-ext" "dev.owo-workshop.owo-speak.camera-extension" --entitlements "$TMP_DIR/sysx-clean.entitlements"
  expect_ok "lint-entitlements accepts sandboxed zero-network B1_SYSX + B1_SPEAK_HOST (skipping Info.plist/version.plist)" \
    bash scripts/lint-entitlements.sh --allow-adhoc --artifacts "$TMP_DIR/sysx-ok"

  # Negative B1_SYSX: missing app-sandbox (empty entitlements, 0700 mode, and non-sandboxed dict).
  mkdir -p "$TMP_DIR/sysx-empty/$SYSX_REL/Contents/MacOS"
  cp /usr/bin/true "$TMP_DIR/sysx-empty/$SYSX_REL/Contents/MacOS/camera-ext"
  sign_test_bin "$TMP_DIR/sysx-empty/$SYSX_REL/Contents/MacOS/camera-ext" "dev.owo-workshop.owo-speak.camera-extension"
  chmod 0700 "$TMP_DIR/sysx-empty/$SYSX_REL/Contents/MacOS/camera-ext"
  expect_fail "lint-entitlements rejects 0700 B1_SYSX with empty entitlements (missing app-sandbox)" \
    bash scripts/lint-entitlements.sh --allow-adhoc --artifacts "$TMP_DIR/sysx-empty"

  mkdir -p "$TMP_DIR/sysx-no-sb/$SYSX_REL/Contents/MacOS"
  cp /usr/bin/true "$TMP_DIR/sysx-no-sb/$SYSX_REL/Contents/MacOS/camera-ext"
  sign_test_bin "$TMP_DIR/sysx-no-sb/$SYSX_REL/Contents/MacOS/camera-ext" "dev.owo-workshop.owo-speak.camera-extension" --entitlements "$TMP_DIR/sysx-no-sandbox.entitlements"
  expect_fail "lint-entitlements rejects B1_SYSX without app-sandbox" \
    bash scripts/lint-entitlements.sh --allow-adhoc --artifacts "$TMP_DIR/sysx-no-sb"

  # Negative B1_SYSX: network.client.
  mkdir -p "$TMP_DIR/sysx-net/$SYSX_REL/Contents/MacOS"
  cp /usr/bin/true "$TMP_DIR/sysx-net/$SYSX_REL/Contents/MacOS/camera-ext"
  sign_test_bin "$TMP_DIR/sysx-net/$SYSX_REL/Contents/MacOS/camera-ext" "dev.owo-workshop.owo-speak.camera-extension" --entitlements "$TMP_DIR/sysx-net.entitlements"
  expect_fail "lint-entitlements rejects B1_SYSX with network.client" \
    bash scripts/lint-entitlements.sh --allow-adhoc --artifacts "$TMP_DIR/sysx-net"

  # Negative B1_SYSX: device.audio-input (both MacOS/ and nested Helpers/).
  mkdir -p "$TMP_DIR/sysx-mic/$SYSX_REL/Contents/MacOS"
  cp /usr/bin/true "$TMP_DIR/sysx-mic/$SYSX_REL/Contents/MacOS/camera-ext"
  sign_test_bin "$TMP_DIR/sysx-mic/$SYSX_REL/Contents/MacOS/camera-ext" "dev.owo-workshop.owo-speak.camera-extension" --entitlements "$TMP_DIR/sysx-mic.entitlements"
  expect_fail "lint-entitlements rejects B1_SYSX with device.audio-input" \
    bash scripts/lint-entitlements.sh --allow-adhoc --artifacts "$TMP_DIR/sysx-mic"

  mkdir -p "$TMP_DIR/sysx-helper/$SYSX_REL/Contents/Helpers"
  cp /usr/bin/true "$TMP_DIR/sysx-helper/$SYSX_REL/Contents/Helpers/helper"
  sign_test_bin "$TMP_DIR/sysx-helper/$SYSX_REL/Contents/Helpers/helper" "dev.owo-workshop.owo-speak.camera-extension.helper" --entitlements "$TMP_DIR/sysx-mic.entitlements"
  expect_fail "lint-entitlements rejects nested helper inside .systemextension with device.audio-input" \
    bash scripts/lint-entitlements.sh --allow-adhoc --artifacts "$TMP_DIR/sysx-helper"

  # Negative non-Speak B1: owod with system-extension.install.
  mkdir -p "$TMP_DIR/bad-owod-sysx"
  cp /usr/bin/true "$TMP_DIR/bad-owod-sysx/owod"
  sign_test_bin "$TMP_DIR/bad-owod-sysx/owod" "dev.owo.owod" --entitlements "$TMP_DIR/sysx-install.entitlements"
  expect_fail "lint-entitlements rejects non-Speak B1 binary (owod) with system-extension.install" \
    bash scripts/lint-entitlements.sh --allow-adhoc --artifacts "$TMP_DIR/bad-owod-sysx"

  # Positive B1_MACROS_HOST: OwO Macros.app with OwOMacros.entitlements (audio-input = true).
  mkdir -p "$TMP_DIR/macros-ok/OwO Macros.app/Contents/MacOS"
  cp /usr/bin/true "$TMP_DIR/macros-ok/OwO Macros.app/Contents/MacOS/owo-macrosd"
  sign_test_bin "$TMP_DIR/macros-ok/OwO Macros.app/Contents/MacOS/owo-macrosd" "dev.owo.macrosd" --entitlements "$TMP_DIR/macros-clean.entitlements"
  expect_ok "lint-entitlements accepts B1_MACROS_HOST with OwOMacros.entitlements (audio-input)" \
    bash scripts/lint-entitlements.sh --allow-adhoc --artifacts "$TMP_DIR/macros-ok"

  # Negative B1_MACROS_HOST: stripped entitlements, audio-input=false, network.client, system-extension.install.
  mkdir -p "$TMP_DIR/macros-stripped/OwO Macros.app/Contents/MacOS"
  cp /usr/bin/true "$TMP_DIR/macros-stripped/OwO Macros.app/Contents/MacOS/owo-macrosd"
  sign_test_bin "$TMP_DIR/macros-stripped/OwO Macros.app/Contents/MacOS/owo-macrosd" "dev.owo.macrosd"
  expect_fail "lint-entitlements rejects B1_MACROS_HOST with stripped entitlements (missing audio-input)" \
    bash scripts/lint-entitlements.sh --allow-adhoc --artifacts "$TMP_DIR/macros-stripped"

  mkdir -p "$TMP_DIR/macros-empty/OwO Macros.app/Contents/MacOS"
  cp /usr/bin/true "$TMP_DIR/macros-empty/OwO Macros.app/Contents/MacOS/owo-macrosd"
  sign_test_bin "$TMP_DIR/macros-empty/OwO Macros.app/Contents/MacOS/owo-macrosd" "dev.owo.macrosd" --entitlements "$TMP_DIR/macros-empty.entitlements"
  expect_fail "lint-entitlements rejects B1_MACROS_HOST with empty <dict/> entitlements" \
    bash scripts/lint-entitlements.sh --allow-adhoc --artifacts "$TMP_DIR/macros-empty"

  mkdir -p "$TMP_DIR/macros-int/OwO Macros.app/Contents/MacOS"
  cp /usr/bin/true "$TMP_DIR/macros-int/OwO Macros.app/Contents/MacOS/owo-macrosd"
  sign_test_bin "$TMP_DIR/macros-int/OwO Macros.app/Contents/MacOS/owo-macrosd" "dev.owo.macrosd" --entitlements "$TMP_DIR/macros-audio-int.entitlements"
  expect_fail "lint-entitlements rejects B1_MACROS_HOST with non-bool audio-input (<integer>1</integer>)" \
    bash scripts/lint-entitlements.sh --allow-adhoc --artifacts "$TMP_DIR/macros-int"

  mkdir -p "$TMP_DIR/macros-false/OwO Macros.app/Contents/MacOS"
  cp /usr/bin/true "$TMP_DIR/macros-false/OwO Macros.app/Contents/MacOS/owo-macrosd"
  sign_test_bin "$TMP_DIR/macros-false/OwO Macros.app/Contents/MacOS/owo-macrosd" "dev.owo.macrosd" --entitlements "$TMP_DIR/macros-audio-false.entitlements"
  expect_fail "lint-entitlements rejects B1_MACROS_HOST with audio-input=false" \
    bash scripts/lint-entitlements.sh --allow-adhoc --artifacts "$TMP_DIR/macros-false"

  mkdir -p "$TMP_DIR/macros-net/OwO Macros.app/Contents/MacOS"
  cp /usr/bin/true "$TMP_DIR/macros-net/OwO Macros.app/Contents/MacOS/owo-macrosd"
  sign_test_bin "$TMP_DIR/macros-net/OwO Macros.app/Contents/MacOS/owo-macrosd" "dev.owo.macrosd" --entitlements "$TMP_DIR/macros-net.entitlements"
  expect_fail "lint-entitlements rejects B1_MACROS_HOST with network.client" \
    bash scripts/lint-entitlements.sh --allow-adhoc --artifacts "$TMP_DIR/macros-net"

  mkdir -p "$TMP_DIR/macros-sysx/OwO Macros.app/Contents/MacOS"
  cp /usr/bin/true "$TMP_DIR/macros-sysx/OwO Macros.app/Contents/MacOS/owo-macrosd"
  sign_test_bin "$TMP_DIR/macros-sysx/OwO Macros.app/Contents/MacOS/owo-macrosd" "dev.owo.macrosd" --entitlements "$TMP_DIR/macros-sysx.entitlements"
  expect_fail "lint-entitlements rejects B1_MACROS_HOST with system-extension.install" \
    bash scripts/lint-entitlements.sh --allow-adhoc --artifacts "$TMP_DIR/macros-sysx"

  # Negative B1_SPEAK_HOST: network.client still forbidden.
  mkdir -p "$TMP_DIR/bad-speak-net/OwO Speak.app/Contents/MacOS"
  cp /usr/bin/true "$TMP_DIR/bad-speak-net/OwO Speak.app/Contents/MacOS/owo-speak"
  sign_test_bin "$TMP_DIR/bad-speak-net/OwO Speak.app/Contents/MacOS/owo-speak" "dev.owo-workshop.owo-speak" --entitlements "$TMP_DIR/net-client.entitlements"
  expect_fail "lint-entitlements rejects B1_SPEAK_HOST with network.client" \
    bash scripts/lint-entitlements.sh --allow-adhoc --artifacts "$TMP_DIR/bad-speak-net"

  # OwO Print.app (Zone B2, LAN-only Bambu printer daemon): release -v DR verification + entitlement bans.
  mkdir -p "$TMP_DIR/rel-print/OwO Print.app/Contents/MacOS"
  cp /usr/bin/true "$TMP_DIR/rel-print/OwO Print.app/Contents/MacOS/owo-printd"
  printf '<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>CFBundleIdentifier</key><string>dev.owo.printd</string></dict></plist>\n' \
    > "$TMP_DIR/rel-print/OwO Print.app/Contents/Info.plist"
  PRINT_VERIFY_LOG="$TMP_DIR/fake-cs-print-verify.log"
  : > "$PRINT_VERIFY_LOG"
  expect_ok "lint-entitlements release mode verifies OwO Print.app bundle and binary with -v DR check" \
    env PATH="$FAKE_CS_DIR:$PATH" FAKE_CS_ID="dev.owo.printd" FAKE_CS_VERIFY_LOG="$PRINT_VERIFY_LOG" \
    bash scripts/lint-entitlements.sh --team-id ABCDE12345 --artifacts "$TMP_DIR/rel-print"
  expect_ok "lint-entitlements release mode invokes codesign --verify --deep --strict -v on OwO Print.app root" \
    grep -Eq -- 'OwO Print\.app$' "$PRINT_VERIFY_LOG"
  expect_fail "lint-entitlements release mode fails closed on OwO Print.app when codesign --verify -v exits 3" \
    env PATH="$FAKE_CS_DIR:$PATH" FAKE_CS_ID="dev.owo.printd" FAKE_CS_VERIFY_FAIL=1 \
    bash scripts/lint-entitlements.sh --team-id ABCDE12345 --artifacts "$TMP_DIR/rel-print"

  mkdir -p "$TMP_DIR/print-ok/OwO Print.app/Contents/MacOS"
  cp /usr/bin/true "$TMP_DIR/print-ok/OwO Print.app/Contents/MacOS/owo-printd"
  sign_test_bin "$TMP_DIR/print-ok/OwO Print.app/Contents/MacOS/owo-printd" "dev.owo.printd"
  expect_ok "lint-entitlements accepts clean signed Zone B2 OwO Print.app" \
    bash scripts/lint-entitlements.sh --allow-adhoc --artifacts "$TMP_DIR/print-ok"

  mkdir -p "$TMP_DIR/print-bad-srv/OwO Print.app/Contents/MacOS"
  cp /usr/bin/true "$TMP_DIR/print-bad-srv/OwO Print.app/Contents/MacOS/owo-printd"
  sign_test_bin "$TMP_DIR/print-bad-srv/OwO Print.app/Contents/MacOS/owo-printd" "dev.owo.printd" --entitlements "$TMP_DIR/net-server.entitlements"
  expect_fail "lint-entitlements rejects OwO Print.app with network.server" \
    bash scripts/lint-entitlements.sh --allow-adhoc --artifacts "$TMP_DIR/print-bad-srv"

  mkdir -p "$TMP_DIR/print-bad-sysx/OwO Print.app/Contents/MacOS"
  cp /usr/bin/true "$TMP_DIR/print-bad-sysx/OwO Print.app/Contents/MacOS/owo-printd"
  sign_test_bin "$TMP_DIR/print-bad-sysx/OwO Print.app/Contents/MacOS/owo-printd" "dev.owo.printd" --entitlements "$TMP_DIR/sysx-install.entitlements"
  expect_fail "lint-entitlements rejects OwO Print.app with system-extension.install" \
    bash scripts/lint-entitlements.sh --allow-adhoc --artifacts "$TMP_DIR/print-bad-sysx"

  mkdir -p "$TMP_DIR/print-bad-debug/OwO Print.app/Contents/MacOS"
  cp /usr/bin/true "$TMP_DIR/print-bad-debug/OwO Print.app/Contents/MacOS/owo-printd"
  sign_test_bin "$TMP_DIR/print-bad-debug/OwO Print.app/Contents/MacOS/owo-printd" "dev.owo.printd" --entitlements "$TMP_DIR/debug.entitlements"
  expect_fail "lint-entitlements rejects OwO Print.app with get-task-allow" \
    bash scripts/lint-entitlements.sh --allow-adhoc --artifacts "$TMP_DIR/print-bad-debug"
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

# Cutover checklist structural contract check.
if python3 - <<'PY'
doc = open("docs/cutover-checklist.md", encoding="utf-8").read()
required_tokens = (
    "scripts/cutover-verify.sh",
    "owo daemon install",
    "owo doctor",
    "owo rollback",
    "db-versions.json",
    ".pre-v<N>.bak",
    "dev.owo.control-ui.plist",
    "ui.sock",
    "owo-core",
    "owo-speak",
    "owo-macros",
    "owo-hardware",
    "homebrew-owo",
    "homebrew-owo-v1",
    "brew tap owo-workshop/owo",
    "paused post-MVP",
)
for token in required_tokens:
    assert token in doc, f"docs/cutover-checklist.md missing required token '{token}'"
PY
then
  pass "docs/cutover-checklist.md covers cutover, rollback, cleanup, and canonical rename"
else
  fail "docs/cutover-checklist.md missing required operational sections"
fi

# Sandbox tests for scripts/cutover-verify.sh (never touches live daemons or personal paths).
CUTOVER_SANDBOX="$TMP_DIR/cv"
mkdir -p "$CUTOVER_SANDBOX/bin"

make_fake_owo() {
  local dest="$1"
  cat > "$dest" <<'SH'
#!/usr/bin/env bash
set -euo pipefail
if [ -n "${FAKE_OWO_LOG:-}" ]; then
  printf '%s\n' "$*" >> "$FAKE_OWO_LOG"
fi
case "${1:-}" in
  daemon)
    if [ "${2:-}" = "install" ]; then
      if [ "${3:-}" = "--dry-run" ]; then
        printf '{"action":"install","dry_run":true,"plist_installed":false,"legacy_removed":false}\n'
        exit 0
      fi
      if [ -n "${FAKE_OWO_INSTALL_FAIL:-}" ]; then
        echo "Error: daemon install failed" >&2
        exit 1
      fi
      printf '{"action":"install","dry_run":false,"plist_installed":true,"legacy_removed":false}\n'
      exit 0
    fi
    exit 2
    ;;
  doctor)
    if [ "${2:-}" = "--strict" ]; then
      if [ "${FAKE_OWO_DOCTOR_MODE:-v2_compat}" = "strict_supported" ]; then
        printf '{"ok":true,"failed_count":0,"checks":[]}\n'
        exit 0
      elif [ "${FAKE_OWO_DOCTOR_MODE:-v2_compat}" = "strict_fail" ]; then
        printf '{"ok":false,"failed_count":1,"checks":[{"ok":false}]}\n'
        exit 1
      else
        printf 'Error: invalid argument\nCause: usage: owo doctor [--fix]\n' >&2
        exit 1
      fi
    fi
    if [ "${FAKE_OWO_DOCTOR_MODE:-v2_compat}" = "fail" ]; then
      printf '{"ok":false,"failed_count":1,"checks":[{"ok":false}]}\n'
      exit 1
    fi
    printf '{"ok":true,"failed_count":0,"checks":[]}\n'
    exit 0
    ;;
  rollback)
    if [ "${FAKE_OWO_ROLLBACK_FAIL:-}" = "1" ]; then
      echo "Error: rollback failed" >&2
      exit 1
    fi
    shift
    db_dir=""
    dry_run=0
    while [ $# -gt 0 ]; do
      case "$1" in
        --db-dir) db_dir="$2"; shift 2 ;;
        --dry-run) dry_run=1; shift ;;
        *) shift ;;
      esac
    done
    [ "$dry_run" -eq 1 ] || { echo "Error: expected --dry-run" >&2; exit 1; }
    if [ -n "$db_dir" ]; then
      python3 - "$db_dir" <<'PY'
import json, os, struct, sys

db_dir = sys.argv[1]
versions = json.load(open(os.path.join(db_dir, "db-versions.json"), encoding="utf-8"))
entries = []
for db_name, rec in versions.items():
    db_path = os.path.join(db_dir, db_name)
    bak_name = rec.get("pre_migration_backup")
    with open(db_path, "rb") as f:
        hdr = f.read(100)
    assert hdr[:16] == b"SQLite format 3\x00", "invalid live SQLite header"
    live_v = struct.unpack(">I", hdr[60:64])[0]
    bak_path = os.path.join(db_dir, bak_name)
    with open(bak_path, "rb") as f:
        bhdr = f.read(100)
    assert bhdr[:16] == b"SQLite format 3\x00", "invalid backup SQLite header"
    bak_v = struct.unpack(">I", bhdr[60:64])[0]
    assert bak_v < live_v and bak_v <= rec["user_version"]
    entries.append({
        "db_path": db_path,
        "previous_header_version": live_v,
        "ledger_version": rec["user_version"],
        "restored_version": bak_v,
        "backup_path": bak_path,
        "status": "would_restore",
    })
print(json.dumps({"ok": True, "dry_run": True, "databases": entries}))
PY
    else
      printf '{"ok":true,"dry_run":true,"databases":[]}\n'
    fi
    exit 0
    ;;
  *)
    echo "Error: unexpected command $*" >&2
    exit 2
    ;;
esac
SH
  chmod 0755 "$dest"
}

make_fake_launchctl() {
  local dest="$1"
  cat > "$dest" <<'SH'
#!/usr/bin/env bash
set -euo pipefail
if [ "${1:-}" = "print" ] && [ "${FAKE_LEGACY_LOADED:-0}" = "1" ]; then
  echo "gui/501/dev.owo.control-ui = { state = running }"
  exit 0
fi
exit 113
SH
  chmod 0755 "$dest"
}

setup_clean_sandbox() {
  local base="$1"
  rm -rf "$base"
  mkdir -p "$base/oh" "$base/la"
  chmod 0700 "$base/oh" "$base/la"
  for sub in global global/db global/components global/captures global/run global/releases products buddy; do
    mkdir -p "$base/oh/$sub"
    chmod 0700 "$base/oh/$sub"
  done
  python3 - "$base/oh" <<'PY'
import json, os, socket, struct, sys

oh = sys.argv[1]
hdr = bytearray(100)
hdr[:16] = b"SQLite format 3\x00"
struct.pack_into(">I", hdr, 60, 1)
db_path = os.path.join(oh, "global", "db", "owo.db")
with open(db_path, "wb") as f:
    f.write(hdr)
os.chmod(db_path, 0o600)

ver_path = os.path.join(oh, "global", "db", "db-versions.json")
with open(ver_path, "w", encoding="utf-8") as f:
    json.dump({"owo.db": {"user_version": 1, "pre_migration_backup": None, "updated_ts_ms": 0}}, f)
os.chmod(ver_path, 0o600)

key_path = os.path.join(oh, "products", "authd.key")
with open(key_path, "w", encoding="utf-8") as f:
    f.write("synthetic-key-material\n")
os.chmod(key_path, 0o600)

sock_path = os.path.join(oh, "global", "run", "owod.sock")
s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
s.bind(sock_path)
s.close()
os.chmod(sock_path, 0o600)
PY
}

FAKE_OWO="$CUTOVER_SANDBOX/bin/owo"
FAKE_LAUNCHCTL="$CUTOVER_SANDBOX/bin/launchctl"
make_fake_owo "$FAKE_OWO"
make_fake_launchctl "$FAKE_LAUNCHCTL"

SB_CLEAN="$CUTOVER_SANDBOX/s1"
setup_clean_sandbox "$SB_CLEAN"
FAKE_OWO_LOG="$SB_CLEAN/owo.log"
expect_ok "cutover-verify passes clean sandbox in --dry-run mode (v2 doctor compat)" \
  env FAKE_OWO_LOG="$FAKE_OWO_LOG" bash scripts/cutover-verify.sh \
    --dry-run \
    --owo-home "$SB_CLEAN/oh" \
    --launch-agents-dir "$SB_CLEAN/la" \
    --owo-bin "$FAKE_OWO" \
    --launchctl-bin "$FAKE_LAUNCHCTL"
expect_ok "cutover-verify --dry-run invokes owo daemon install --dry-run" \
  grep -qx "daemon install --dry-run" "$FAKE_OWO_LOG"

expect_ok "cutover-verify passes live-mode invocation when doctor --strict is supported" \
  env FAKE_OWO_DOCTOR_MODE=strict_supported bash scripts/cutover-verify.sh \
    --owo-home "$SB_CLEAN/oh" \
    --launch-agents-dir "$SB_CLEAN/la" \
    --owo-bin "$FAKE_OWO" \
    --launchctl-bin "$FAKE_LAUNCHCTL"

# Negative cutover tests: fail closed on every legacy artifact, permission drift, symlink, doctor, or rollback error.
SB_LEGACY_PLIST="$CUTOVER_SANDBOX/s2"
setup_clean_sandbox "$SB_LEGACY_PLIST"
touch "$SB_LEGACY_PLIST/la/dev.owo.control-ui.plist"
expect_fail "cutover-verify rejects leftover dev.owo.control-ui.plist" \
  bash scripts/cutover-verify.sh --dry-run --owo-home "$SB_LEGACY_PLIST/oh" --launch-agents-dir "$SB_LEGACY_PLIST/la" --owo-bin "$FAKE_OWO" --launchctl-bin "$FAKE_LAUNCHCTL"

expect_fail "cutover-verify rejects loaded legacy dev.owo.control-ui LaunchAgent" \
  env FAKE_LEGACY_LOADED=1 bash scripts/cutover-verify.sh --dry-run --owo-home "$SB_CLEAN/oh" --launch-agents-dir "$SB_CLEAN/la" --owo-bin "$FAKE_OWO" --launchctl-bin "$FAKE_LAUNCHCTL"

SB_UI_SOCK="$CUTOVER_SANDBOX/s3"
setup_clean_sandbox "$SB_UI_SOCK"
touch "$SB_UI_SOCK/oh/global/run/ui.sock"
chmod 0600 "$SB_UI_SOCK/oh/global/run/ui.sock"
expect_fail "cutover-verify rejects legacy ui.sock" \
  bash scripts/cutover-verify.sh --dry-run --owo-home "$SB_UI_SOCK/oh" --launch-agents-dir "$SB_UI_SOCK/la" --owo-bin "$FAKE_OWO" --launchctl-bin "$FAKE_LAUNCHCTL"

SB_SIDE_SOCK="$CUTOVER_SANDBOX/s4"
setup_clean_sandbox "$SB_SIDE_SOCK"
touch "$SB_SIDE_SOCK/oh/global/run/stale-v1.sock"
chmod 0600 "$SB_SIDE_SOCK/oh/global/run/stale-v1.sock"
expect_fail "cutover-verify rejects stale non-owod socket under OWO_HOME" \
  bash scripts/cutover-verify.sh --dry-run --owo-home "$SB_SIDE_SOCK/oh" --launch-agents-dir "$SB_SIDE_SOCK/la" --owo-bin "$FAKE_OWO" --launchctl-bin "$FAKE_LAUNCHCTL"

SB_BAD_DIR="$CUTOVER_SANDBOX/s5"
setup_clean_sandbox "$SB_BAD_DIR"
chmod 0755 "$SB_BAD_DIR/oh/global/db"
expect_fail "cutover-verify rejects 0755 runtime directory under OWO_HOME" \
  bash scripts/cutover-verify.sh --dry-run --owo-home "$SB_BAD_DIR/oh" --launch-agents-dir "$SB_BAD_DIR/la" --owo-bin "$FAKE_OWO" --launchctl-bin "$FAKE_LAUNCHCTL"

SB_BAD_DB="$CUTOVER_SANDBOX/s6"
setup_clean_sandbox "$SB_BAD_DB"
chmod 0644 "$SB_BAD_DB/oh/global/db/owo.db"
expect_fail "cutover-verify rejects 0644 SQLite DB under OWO_HOME" \
  bash scripts/cutover-verify.sh --dry-run --owo-home "$SB_BAD_DB/oh" --launch-agents-dir "$SB_BAD_DB/la" --owo-bin "$FAKE_OWO" --launchctl-bin "$FAKE_LAUNCHCTL"

SB_BAD_KEY="$CUTOVER_SANDBOX/s7"
setup_clean_sandbox "$SB_BAD_KEY"
chmod 0644 "$SB_BAD_KEY/oh/products/authd.key"
expect_fail "cutover-verify rejects 0644 key file under OWO_HOME" \
  bash scripts/cutover-verify.sh --dry-run --owo-home "$SB_BAD_KEY/oh" --launch-agents-dir "$SB_BAD_KEY/la" --owo-bin "$FAKE_OWO" --launchctl-bin "$FAKE_LAUNCHCTL"

SB_BAD_SOCK="$CUTOVER_SANDBOX/s8"
setup_clean_sandbox "$SB_BAD_SOCK"
chmod 0644 "$SB_BAD_SOCK/oh/global/run/owod.sock"
expect_fail "cutover-verify rejects 0644 owod.sock permissions" \
  bash scripts/cutover-verify.sh --dry-run --owo-home "$SB_BAD_SOCK/oh" --launch-agents-dir "$SB_BAD_SOCK/la" --owo-bin "$FAKE_OWO" --launchctl-bin "$FAKE_LAUNCHCTL"

SB_FAKE_SOCK="$CUTOVER_SANDBOX/s8b"
setup_clean_sandbox "$SB_FAKE_SOCK"
rm -f "$SB_FAKE_SOCK/oh/global/run/owod.sock"
touch "$SB_FAKE_SOCK/oh/global/run/owod.sock"
chmod 0600 "$SB_FAKE_SOCK/oh/global/run/owod.sock"
expect_fail "cutover-verify rejects regular file masquerading as owod.sock" \
  bash scripts/cutover-verify.sh --dry-run --owo-home "$SB_FAKE_SOCK/oh" --launch-agents-dir "$SB_FAKE_SOCK/la" --owo-bin "$FAKE_OWO" --launchctl-bin "$FAKE_LAUNCHCTL"

SB_SYMLINK="$CUTOVER_SANDBOX/s9"
setup_clean_sandbox "$SB_SYMLINK"
rm -f "$SB_SYMLINK/oh/global/db/owo.db"
ln -s /dev/null "$SB_SYMLINK/oh/global/db/owo.db"
expect_fail "cutover-verify rejects symlinked SQLite DB" \
  bash scripts/cutover-verify.sh --dry-run --owo-home "$SB_SYMLINK/oh" --launch-agents-dir "$SB_SYMLINK/la" --owo-bin "$FAKE_OWO" --launchctl-bin "$FAKE_LAUNCHCTL"

expect_fail "cutover-verify fails closed when owo doctor fails" \
  env FAKE_OWO_DOCTOR_MODE=fail bash scripts/cutover-verify.sh --dry-run --owo-home "$SB_CLEAN/oh" --launch-agents-dir "$SB_CLEAN/la" --owo-bin "$FAKE_OWO" --launchctl-bin "$FAKE_LAUNCHCTL"

expect_fail "cutover-verify fails closed when owo doctor --strict fails" \
  env FAKE_OWO_DOCTOR_MODE=strict_fail bash scripts/cutover-verify.sh --dry-run --owo-home "$SB_CLEAN/oh" --launch-agents-dir "$SB_CLEAN/la" --owo-bin "$FAKE_OWO" --launchctl-bin "$FAKE_LAUNCHCTL"

expect_fail "cutover-verify fails closed when owo rollback --dry-run fails" \
  env FAKE_OWO_ROLLBACK_FAIL=1 bash scripts/cutover-verify.sh --dry-run --owo-home "$SB_CLEAN/oh" --launch-agents-dir "$SB_CLEAN/la" --owo-bin "$FAKE_OWO" --launchctl-bin "$FAKE_LAUNCHCTL"

if command -v brew >/dev/null 2>&1; then
  expect_ok "brew style Formula/ Casks/" brew style Formula/ Casks/
fi

echo "==> Results: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
