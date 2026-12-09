#!/usr/bin/env bash
# TDD test suite for scripts/verify-release-artifact.sh (fail-closed verification).
# Compatible with macOS /bin/bash 3.2; never uses /tmp or /private/tmp.
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
REPO_ROOT="$(cd -- "${SCRIPT_DIR}/.." && pwd -P)"
VERIFY_SCRIPT="${SCRIPT_DIR}/verify-release-artifact.sh"

TMP_BASE="${OWO_TAP_TEST_TMPDIR:-${RUNNER_TEMP:-${REPO_ROOT}/.test-tmp}}"
mkdir -p -- "$TMP_BASE"
umask 077
TEST_WORK="$(mktemp -d "${TMP_BASE%/}/verify-artifact-test.XXXXXX")"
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

if [ -x "$VERIFY_SCRIPT" ]; then
  pass "verify-release-artifact.sh exists and is executable"
else
  fail "verify-release-artifact.sh is missing or not executable: ${VERIFY_SCRIPT}"
  printf 'Summary: %d passed, %d failed\n' "$PASS_COUNT" "$FAIL_COUNT" >&2
  exit 1
fi

# Create mock gh binaries (pass and fail)
MOCK_PASS_BIN="${TEST_WORK}/bin-pass"
MOCK_FAIL_BIN="${TEST_WORK}/bin-fail"
MOCK_LOG="${TEST_WORK}/gh-calls.log"
mkdir -p -- "$MOCK_PASS_BIN" "$MOCK_FAIL_BIN"

cat > "${MOCK_PASS_BIN}/gh" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "${MOCK_LOG}"
exit 0
EOF
chmod +x "${MOCK_PASS_BIN}/gh"

cat > "${MOCK_FAIL_BIN}/gh" <<'EOF'
#!/usr/bin/env bash
printf 'mock attestation verification failed\n' >&2
exit 1
EOF
chmod +x "${MOCK_FAIL_BIN}/gh"

# Setup a valid fixture directory
FIXTURE="${TEST_WORK}/valid"
mkdir -p -- "$FIXTURE"
ARTIFACT="owo-0.2.0-aarch64-apple-darwin.tar.gz"
printf 'deterministic release tarball bytes\n' > "${FIXTURE}/${ARTIFACT}"
GOOD_SHA="$(shasum -a 256 "${FIXTURE}/${ARTIFACT}" | awk '{print $1}')"
printf '%s  %s\n' "$GOOD_SHA" "$ARTIFACT" > "${FIXTURE}/SHA256SUMS.txt"
printf '{"mediaType":"application/vnd.dev.sigstore.bundle+json;version=0.3"}\n' > "${FIXTURE}/${ARTIFACT}.sigstore.json"
printf '{"mediaType":"application/vnd.dev.sigstore.bundle+json;version=0.3"}\n' > "${FIXTURE}/SHA256SUMS.txt.sigstore.json"

# Test 1: Passes when artifact, SHA256SUMS.txt, .sigstore.json bundles, and gh attestation verify all succeed
: > "$MOCK_LOG"
if PATH="${MOCK_PASS_BIN}:${PATH}" "$VERIFY_SCRIPT" \
  --repo "owo-control" \
  --artifact "$ARTIFACT" \
  --sha256 "$GOOD_SHA" \
  --dir "$FIXTURE" >/dev/null 2>&1 \
  && grep -q "attestation verify ${FIXTURE}/${ARTIFACT} --repo OwO-Workshop/owo-control --bundle ${FIXTURE}/${ARTIFACT}.sigstore.json" "$MOCK_LOG" \
  && grep -q "attestation verify ${FIXTURE}/SHA256SUMS.txt --repo OwO-Workshop/owo-control --bundle ${FIXTURE}/SHA256SUMS.txt.sigstore.json" "$MOCK_LOG"; then
  pass "verifies valid artifact, SHA256SUMS.txt, bundles, and both attestations"
else
  fail "failed to verify valid release fixture"
fi

# Test 2: Fails closed when gh attestation verify fails
assert_fails "fails closed when gh attestation verify fails" \
  env PATH="${MOCK_FAIL_BIN}:${PATH}" "$VERIFY_SCRIPT" \
  --repo "owo-control" --artifact "$ARTIFACT" --sha256 "$GOOD_SHA" --dir "$FIXTURE"

# Test 3: Fails closed when artifact bytes are tampered
TAMPERED="${TEST_WORK}/tampered"
cp -R -- "$FIXTURE" "$TAMPERED"
printf 'tampered bytes\n' >> "${TAMPERED}/${ARTIFACT}"
assert_fails "fails closed on tampered artifact bytes" \
  env PATH="${MOCK_PASS_BIN}:${PATH}" "$VERIFY_SCRIPT" \
  --repo "owo-control" --artifact "$ARTIFACT" --sha256 "$GOOD_SHA" --dir "$TAMPERED"

# Test 4: Fails closed when claimed --sha256 disagrees with SHA256SUMS.txt
WRONG_SHA="fedcba9876543210fedcba9876543210fedcba9876543210fedcba9876543210"
assert_fails "fails closed when --sha256 disagrees with SHA256SUMS.txt" \
  env PATH="${MOCK_PASS_BIN}:${PATH}" "$VERIFY_SCRIPT" \
  --repo "owo-control" --artifact "$ARTIFACT" --sha256 "$WRONG_SHA" --dir "$FIXTURE"

# Test 5: Fails closed when SHA256SUMS.txt is missing
NO_SUMS="${TEST_WORK}/no-sums"
cp -R -- "$FIXTURE" "$NO_SUMS"
rm -f -- "${NO_SUMS}/SHA256SUMS.txt"
assert_fails "fails closed when SHA256SUMS.txt is missing" \
  env PATH="${MOCK_PASS_BIN}:${PATH}" "$VERIFY_SCRIPT" \
  --repo "owo-control" --artifact "$ARTIFACT" --sha256 "$GOOD_SHA" --dir "$NO_SUMS"

# Test 6: Fails closed when artifact .sigstore.json bundle is missing
NO_BUNDLE="${TEST_WORK}/no-bundle"
cp -R -- "$FIXTURE" "$NO_BUNDLE"
rm -f -- "${NO_BUNDLE}/${ARTIFACT}.sigstore.json"
assert_fails "fails closed when artifact .sigstore.json is missing" \
  env PATH="${MOCK_PASS_BIN}:${PATH}" "$VERIFY_SCRIPT" \
  --repo "owo-control" --artifact "$ARTIFACT" --sha256 "$GOOD_SHA" --dir "$NO_BUNDLE"

# Test 7: Fails closed when SHA256SUMS.txt.sigstore.json bundle is missing
NO_SUMS_BUNDLE="${TEST_WORK}/no-sums-bundle"
cp -R -- "$FIXTURE" "$NO_SUMS_BUNDLE"
rm -f -- "${NO_SUMS_BUNDLE}/SHA256SUMS.txt.sigstore.json"
assert_fails "fails closed when SHA256SUMS.txt.sigstore.json is missing" \
  env PATH="${MOCK_PASS_BIN}:${PATH}" "$VERIFY_SCRIPT" \
  --repo "owo-control" --artifact "$ARTIFACT" --sha256 "$GOOD_SHA" --dir "$NO_SUMS_BUNDLE"

# Test 8: Fails closed on invalid repo / traversal / leading dash / multiline / symlink artifact
assert_fails "fails closed on path traversal in artifact name" \
  env PATH="${MOCK_PASS_BIN}:${PATH}" "$VERIFY_SCRIPT" \
  --repo "owo-control" --artifact "../evil.tar.gz" --sha256 "$GOOD_SHA" --dir "$FIXTURE"
assert_fails "fails closed on leading dash in artifact name" \
  env PATH="${MOCK_PASS_BIN}:${PATH}" "$VERIFY_SCRIPT" \
  --repo "owo-control" --artifact "-evil.tar.gz" --sha256 "$GOOD_SHA" --dir "$FIXTURE"
assert_fails "fails closed on multiline repo input" \
  env PATH="${MOCK_PASS_BIN}:${PATH}" "$VERIFY_SCRIPT" \
  --repo "$(printf 'owo-control\nevil')" --artifact "$ARTIFACT" --sha256 "$GOOD_SHA" --dir "$FIXTURE"
assert_fails "fails closed on invalid repo name" \
  env PATH="${MOCK_PASS_BIN}:${PATH}" "$VERIFY_SCRIPT" \
  --repo "evil/repo" --artifact "$ARTIFACT" --sha256 "$GOOD_SHA" --dir "$FIXTURE"

SYMLINK_DIR="${TEST_WORK}/symlink-art"
cp -R -- "$FIXTURE" "$SYMLINK_DIR"
rm -f -- "${SYMLINK_DIR}/${ARTIFACT}"
ln -s "${FIXTURE}/${ARTIFACT}" "${SYMLINK_DIR}/${ARTIFACT}"
assert_fails "fails closed on symlinked artifact file" \
  env PATH="${MOCK_PASS_BIN}:${PATH}" "$VERIFY_SCRIPT" \
  --repo "owo-control" --artifact "$ARTIFACT" --sha256 "$GOOD_SHA" --dir "$SYMLINK_DIR"

# Helper to build a real ad-hoc signed .dmg fixture containing an .app bundle
build_dmg_fixture() {
  local out_dir="$1"
  local dmg_name="$2"
  local mode="$3" # valid | missing-manifest | invalid-manifest | tampered-manifest

  local stage="${TEST_WORK}/dmg-stage-${mode}"
  local app_dir="${stage}/OwO Mux.app"
  mkdir -p -- "$out_dir" "${app_dir}/Contents/MacOS" "${app_dir}/Contents/Resources"

  cat > "${app_dir}/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN"
  "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key>
  <string>owo-mux</string>
  <key>CFBundleIdentifier</key>
  <string>dev.constdecimalserrno.owo-mux</string>
  <key>CFBundleName</key>
  <string>OwO Mux</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>0.1.0</string>
  <key>CFBundleVersion</key>
  <string>1</string>
</dict>
</plist>
PLIST

  cp -- /usr/bin/true "${app_dir}/Contents/MacOS/owo-mux"
  chmod 755 "${app_dir}/Contents/MacOS/owo-mux"

  if [ "$mode" = "valid" ] || [ "$mode" = "tampered-manifest" ]; then
    cat > "${app_dir}/Contents/Resources/owo-component.json" <<'JSON'
{
  "schema_version": 1,
  "service_id": "mux",
  "display_name": "OwO Mux",
  "binary_path": "Contents/MacOS/owo-mux",
  "config_file": "mux.toml",
  "default_policy_tier": "read-only",
  "purge_metadata": {
    "runtime_dir": "mux",
    "bundle_id": "dev.constdecimalserrno.owo-mux",
    "tcc_reset": false
  }
}
JSON
  elif [ "$mode" = "invalid-manifest" ]; then
    cat > "${app_dir}/Contents/Resources/owo-component.json" <<'JSON'
{
  "schema_version": 1,
  "service_id": "owo",
  "display_name": "OwO Mux",
  "binary_path": "Contents/MacOS/owo-mux",
  "default_policy_tier": "read-only",
  "purge_metadata": { "runtime_dir": "mux" }
}
JSON
  fi

  codesign --force --deep --sign - "$app_dir" >/dev/null 2>&1

  if [ "$mode" = "tampered-manifest" ]; then
    printf '\n' >> "${app_dir}/Contents/Resources/owo-component.json"
  fi

  hdiutil create -quiet -volname "OwO Mux" -srcfolder "$stage" -ov -format UDZO "${out_dir}/${dmg_name}"
  local dmg_sha
  dmg_sha="$(shasum -a 256 "${out_dir}/${dmg_name}" | awk '{print $1}')"
  printf '%s  %s\n' "$dmg_sha" "$dmg_name" > "${out_dir}/SHA256SUMS.txt"
  printf '{"mediaType":"application/vnd.dev.sigstore.bundle+json;version=0.3"}\n' > "${out_dir}/${dmg_name}.sigstore.json"
  printf '{"mediaType":"application/vnd.dev.sigstore.bundle+json;version=0.3"}\n' > "${out_dir}/SHA256SUMS.txt.sigstore.json"
  printf '%s\n' "$dmg_sha"
}

DMG_NAME="OwO-Mux-0.1.0-arm64.dmg"

# Test 9: --verify-cask-bundle passes on signed .dmg with valid Contents/Resources/owo-component.json
DMG_VALID="${TEST_WORK}/dmg-valid"
DMG_VALID_SHA="$(build_dmg_fixture "$DMG_VALID" "$DMG_NAME" "valid")"
if env PATH="${MOCK_PASS_BIN}:${PATH}" "$VERIFY_SCRIPT" \
  --repo "owo-mux" \
  --artifact "$DMG_NAME" \
  --sha256 "$DMG_VALID_SHA" \
  --dir "$DMG_VALID" \
  --verify-cask-bundle >/dev/null 2>&1; then
  pass "--verify-cask-bundle verifies signed .dmg with valid Contents/Resources/owo-component.json"
else
  fail "--verify-cask-bundle rejected valid signed .dmg fixture"
fi

# Test 10: --verify-cask-bundle fails closed when Contents/Resources/owo-component.json is missing
DMG_MISSING="${TEST_WORK}/dmg-missing"
DMG_MISSING_SHA="$(build_dmg_fixture "$DMG_MISSING" "$DMG_NAME" "missing-manifest")"
assert_fails "--verify-cask-bundle fails closed when owo-component.json is missing" \
  env PATH="${MOCK_PASS_BIN}:${PATH}" "$VERIFY_SCRIPT" \
  --repo "owo-mux" --artifact "$DMG_NAME" --sha256 "$DMG_MISSING_SHA" --dir "$DMG_MISSING" --verify-cask-bundle

# Test 11: --verify-cask-bundle fails closed on invalid owo-component.json schema
DMG_INVALID="${TEST_WORK}/dmg-invalid"
DMG_INVALID_SHA="$(build_dmg_fixture "$DMG_INVALID" "$DMG_NAME" "invalid-manifest")"
assert_fails "--verify-cask-bundle fails closed on non-conforming owo-component.json" \
  env PATH="${MOCK_PASS_BIN}:${PATH}" "$VERIFY_SCRIPT" \
  --repo "owo-mux" --artifact "$DMG_NAME" --sha256 "$DMG_INVALID_SHA" --dir "$DMG_INVALID" --verify-cask-bundle

# Test 12: --verify-cask-bundle fails closed when owo-component.json is tampered post-signing
DMG_TAMPERED="${TEST_WORK}/dmg-tampered"
DMG_TAMPERED_SHA="$(build_dmg_fixture "$DMG_TAMPERED" "$DMG_NAME" "tampered-manifest")"
assert_fails "--verify-cask-bundle fails closed when owo-component.json is tampered post-codesign" \
  env PATH="${MOCK_PASS_BIN}:${PATH}" "$VERIFY_SCRIPT" \
  --repo "owo-mux" --artifact "$DMG_NAME" --sha256 "$DMG_TAMPERED_SHA" --dir "$DMG_TAMPERED" --verify-cask-bundle

# Test 13: --verify-cask-bundle fails closed when artifact is not a .dmg
assert_fails "--verify-cask-bundle fails closed when artifact is not a .dmg" \
  env PATH="${MOCK_PASS_BIN}:${PATH}" "$VERIFY_SCRIPT" \
  --repo "owo-control" --artifact "$ARTIFACT" --sha256 "$GOOD_SHA" --dir "$FIXTURE" --verify-cask-bundle

printf 'Summary: %d passed, %d failed\n' "$PASS_COUNT" "$FAIL_COUNT"
if [ "$FAIL_COUNT" -ne 0 ]; then
  exit 1
fi
