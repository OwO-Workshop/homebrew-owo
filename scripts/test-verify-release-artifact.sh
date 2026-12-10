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
  elif [ "$mode" = "valid-nested" ]; then
    cat > "${app_dir}/Contents/Resources/owo-component.json" <<'JSON'
{
  "schema_version": 1,
  "service_id": "mux",
  "display_name": "OwO Mux",
  "binary_path": "Contents/MacOS/owo-mux",
  "config_file": "mux.toml",
  "default_policy_tier": "read-only",
  "ui_surface": {
    "surface": "mux",
    "title": "OwO Mux",
    "description": "Multiplexer UI",
    "bundle_dir": "ui/mux",
    "icon": "mux.svg"
  },
  "purge_metadata": {
    "runtime_dir": "mux",
    "bundle_id": "dev.constdecimalserrno.owo-mux",
    "keychain_service": "owo-mux",
    "tcc_reset": false
  },
  "cold_start": {
    "kind": "app_bundle",
    "label": "dev.constdecimalserrno.owo-mux"
  }
}
JSON
  elif [ "$mode" = "bad-ui-surface" ]; then
    cat > "${app_dir}/Contents/Resources/owo-component.json" <<'JSON'
{
  "schema_version": 1,
  "service_id": "mux",
  "display_name": "OwO Mux",
  "binary_path": "Contents/MacOS/owo-mux",
  "default_policy_tier": "read-only",
  "ui_surface": {
    "surface": "mux",
    "title": "OwO Mux",
    "description": "Multiplexer UI",
    "bundle_dir": "../escape"
  },
  "purge_metadata": { "runtime_dir": "mux" }
}
JSON
  elif [ "$mode" = "bad-cold-start" ]; then
    cat > "${app_dir}/Contents/Resources/owo-component.json" <<'JSON'
{
  "schema_version": 1,
  "service_id": "mux",
  "display_name": "OwO Mux",
  "binary_path": "Contents/MacOS/owo-mux",
  "default_policy_tier": "read-only",
  "purge_metadata": { "runtime_dir": "mux" },
  "cold_start": { "kind": "systemd" }
}
JSON
  elif [ "$mode" = "bad-purge-meta" ]; then
    cat > "${app_dir}/Contents/Resources/owo-component.json" <<'JSON'
{
  "schema_version": 1,
  "service_id": "mux",
  "display_name": "OwO Mux",
  "binary_path": "Contents/MacOS/owo-mux",
  "default_policy_tier": "read-only",
  "purge_metadata": { "runtime_dir": "mux", "unknown_field": true }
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

# Helper to build PATH-injected mock shims for Developer ID signing, spctl, xcrun stapler, and lipo
make_signing_shims() {
  local bin_dir="$1"
  local scenario="${2:-valid}" # valid | non-dev-id | no-runtime | no-timestamp | spctl-fail | stapler-dmg-fail | stapler-app-fail | net-client-app | net-server-nested | net-client-bin | net-server-bin | non-arm64

  mkdir -p -- "$bin_dir"
  cp -- "${MOCK_PASS_BIN}/gh" "${bin_dir}/gh"

  cat > "${bin_dir}/codesign" <<EOF
#!/usr/bin/env bash
set -euo pipefail
SCENARIO="${scenario}"
args="\$*"
target="\${!#}"

case "\$args" in
  *"--verify"*)
    exit 0
    ;;
  *"-dvv"*)
    printf 'Executable=%s\n' "\$target"
    printf 'Identifier=dev.constdecimalserrno.owo\n'
    printf 'Format=Mach-O thin (arm64)\n'
    if [ "\$SCENARIO" = "no-runtime" ]; then
      printf 'CodeDirectory v=20500 size=512 flags=0x0(none) hashes=10+2 location=embedded\n'
    else
      printf 'CodeDirectory v=20500 size=512 flags=0x10000(runtime) hashes=10+2 location=embedded\n'
    fi
    if [ "\$SCENARIO" = "non-dev-id" ]; then
      printf 'Authority=Apple Development: Test User (ABCD123456)\n'
    else
      printf 'Authority=Developer ID Application: OwO Workshop (ABCD123456)\n'
      printf 'Authority=Developer ID Certification Authority\n'
      printf 'Authority=Apple Root CA\n'
    fi
    if [ "\$SCENARIO" != "no-timestamp" ]; then
      printf 'Timestamp=Dec 9, 2026 at 10:00:00 AM\n'
    fi
    printf 'TeamIdentifier=ABCD123456\n'
    exit 0
    ;;
  *"--entitlements"*)
    case "\$SCENARIO" in
      net-client-app)
        if [[ "\$target" == *.app ]]; then
          printf '<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>com.apple.security.network.client</key><true/></dict></plist>\n'
        fi
        ;;
      net-server-nested)
        if [[ "\$target" != *.app ]]; then
          printf '<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>com.apple.security.network.server</key><true/></dict></plist>\n'
        fi
        ;;
      net-client-bin)
        printf '<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>com.apple.security.network.client</key><true/></dict></plist>\n'
        ;;
      net-server-bin)
        printf '<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>com.apple.security.network.server</key><true/></dict></plist>\n'
        ;;
      net-both-bin)
        printf '<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>com.apple.security.network.client</key><true/><key>com.apple.security.network.server</key><true/></dict></plist>\n'
        ;;
      p2p-tcc-camera)
        printf '<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>com.apple.security.network.client</key><true/><key>com.apple.security.device.camera</key><true/></dict></plist>\n'
        ;;
      p2p-tcc-audio)
        printf '<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>com.apple.security.network.client</key><true/><key>com.apple.security.device.audio-input</key><true/></dict></plist>\n'
        ;;
      p2p-tcc-personal)
        printf '<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>com.apple.security.network.client</key><true/><key>com.apple.security.personal-information.location</key><true/></dict></plist>\n'
        ;;
      p2p-tcc-apple-events)
        printf '<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>com.apple.security.network.client</key><true/><key>com.apple.security.automation.apple-events</key><true/></dict></plist>\n'
        ;;
      p2p-allow-jit)
        printf '<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>com.apple.security.network.client</key><true/><key>com.apple.security.cs.allow-jit</key><true/></dict></plist>\n'
        ;;
      p2p-unsigned-mem)
        printf '<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>com.apple.security.network.client</key><true/><key>com.apple.security.cs.allow-unsigned-executable-memory</key><true/></dict></plist>\n'
        ;;
      p2p-disable-lib-val)
        printf '<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>com.apple.security.network.client</key><true/><key>com.apple.security.cs.disable-library-validation</key><true/></dict></plist>\n'
        ;;
      p2p-get-task-allow)
        printf '<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>com.apple.security.network.client</key><true/><key>com.apple.security.get-task-allow</key><true/></dict></plist>\n'
        ;;
      p2p-dyld-env)
        printf '<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>com.apple.security.network.client</key><true/><key>com.apple.security.cs.allow-dyld-environment-variables</key><true/></dict></plist>\n'
        ;;
      *)
        printf '<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>com.apple.security.app-sandbox</key><true/></dict></plist>\n'
        ;;
    esac
    exit 0
    ;;
esac
exec /usr/bin/codesign "\$@"
EOF
  chmod +x "${bin_dir}/codesign"

  cat > "${bin_dir}/spctl" <<EOF
#!/usr/bin/env bash
set -euo pipefail
if [ "${scenario}" = "spctl-fail" ]; then
  printf 'rejected (unnotarized)\n' >&2
  exit 3
fi
printf 'accepted\nsource=Notarized Developer ID\n'
exit 0
EOF
  chmod +x "${bin_dir}/spctl"

  cat > "${bin_dir}/xcrun" <<EOF
#!/usr/bin/env bash
set -euo pipefail
target="\${!#}"
if [ "\${1:-}" = "stapler" ] && [ "\${2:-}" = "validate" ]; then
  if [ "${scenario}" = "stapler-dmg-fail" ] && [[ "\$target" == *.dmg ]]; then
    printf 'The validate action failed on dmg\n' >&2
    exit 65
  fi
  if [ "${scenario}" = "stapler-app-fail" ] && [[ "\$target" == *.app ]]; then
    printf 'The validate action failed on app\n' >&2
    exit 65
  fi
  printf 'The validate action worked!\n'
  exit 0
fi
exec /usr/bin/xcrun "\$@"
EOF
  chmod +x "${bin_dir}/xcrun"

  if [ "$scenario" = "non-arm64" ]; then
    cat > "${bin_dir}/lipo" <<'EOF'
#!/usr/bin/env bash
printf 'x86_64\n'
exit 0
EOF
    chmod +x "${bin_dir}/lipo"
  fi
}

SHIM_VALID="${TEST_WORK}/shim-valid"
make_signing_shims "$SHIM_VALID" "valid"

# Test 9: Real ad-hoc signed .dmg MUST fail closed (Signature=adhoc rejected)
DMG_VALID="${TEST_WORK}/dmg-valid"
DMG_VALID_SHA="$(build_dmg_fixture "$DMG_VALID" "$DMG_NAME" "valid")"
assert_fails "--verify-cask-bundle fails closed on real ad-hoc signed .dmg" \
  env PATH="${MOCK_PASS_BIN}:${PATH}" "$VERIFY_SCRIPT" \
  --repo "owo-mux" --artifact "$DMG_NAME" --sha256 "$DMG_VALID_SHA" --dir "$DMG_VALID" --verify-cask-bundle

# Test 9b: --verify-cask-bundle passes with valid Developer ID, Hardened Runtime, spctl, dual-stapled notarization, clean entitlements, and --team-id
if env PATH="${SHIM_VALID}:${PATH}" "$VERIFY_SCRIPT" \
  --repo "owo-mux" \
  --artifact "$DMG_NAME" \
  --sha256 "$DMG_VALID_SHA" \
  --dir "$DMG_VALID" \
  --team-id "ABCD123456" \
  --verify-cask-bundle >/dev/null 2>&1; then
  pass "--verify-cask-bundle passes with valid Developer ID, Hardened Runtime, spctl, dual stapler, zero-network entitlements, and --team-id"
else
  fail "--verify-cask-bundle rejected valid Developer ID / notarized .dmg fixture"
fi

# Test 9c: --team-id mismatch and invalid format fail closed
assert_fails "--verify-cask-bundle fails closed on mismatched --team-id" \
  env PATH="${SHIM_VALID}:${PATH}" "$VERIFY_SCRIPT" \
  --repo "owo-mux" --artifact "$DMG_NAME" --sha256 "$DMG_VALID_SHA" --dir "$DMG_VALID" --team-id "ZZZZ999999" --verify-cask-bundle
assert_fails "fails closed on invalid --team-id format" \
  env PATH="${SHIM_VALID}:${PATH}" "$VERIFY_SCRIPT" \
  --repo "owo-mux" --artifact "$DMG_NAME" --sha256 "$DMG_VALID_SHA" --dir "$DMG_VALID" --team-id "bad-team" --verify-cask-bundle

# Test 9d: Negative Developer ID / Hardened Runtime / Timestamp / spctl / dual stapler / zero-network entitlement checks
for neg_case in non-dev-id no-runtime no-timestamp spctl-fail stapler-dmg-fail stapler-app-fail net-client-app net-server-nested; do
  SHIM_NEG="${TEST_WORK}/shim-${neg_case}"
  make_signing_shims "$SHIM_NEG" "$neg_case"
  assert_fails "--verify-cask-bundle fails closed on ${neg_case}" \
    env PATH="${SHIM_NEG}:${PATH}" "$VERIFY_SCRIPT" \
    --repo "owo-mux" --artifact "$DMG_NAME" --sha256 "$DMG_VALID_SHA" --dir "$DMG_VALID" --verify-cask-bundle
done

# Test 10: --verify-cask-bundle fails closed when Contents/Resources/owo-component.json is missing
DMG_MISSING="${TEST_WORK}/dmg-missing"
DMG_MISSING_SHA="$(build_dmg_fixture "$DMG_MISSING" "$DMG_NAME" "missing-manifest")"
assert_fails "--verify-cask-bundle fails closed when owo-component.json is missing" \
  env PATH="${SHIM_VALID}:${PATH}" "$VERIFY_SCRIPT" \
  --repo "owo-mux" --artifact "$DMG_NAME" --sha256 "$DMG_MISSING_SHA" --dir "$DMG_MISSING" --verify-cask-bundle

# Test 11: --verify-cask-bundle fails closed on invalid owo-component.json schema
DMG_INVALID="${TEST_WORK}/dmg-invalid"
DMG_INVALID_SHA="$(build_dmg_fixture "$DMG_INVALID" "$DMG_NAME" "invalid-manifest")"
assert_fails "--verify-cask-bundle fails closed on non-conforming owo-component.json" \
  env PATH="${SHIM_VALID}:${PATH}" "$VERIFY_SCRIPT" \
  --repo "owo-mux" --artifact "$DMG_NAME" --sha256 "$DMG_INVALID_SHA" --dir "$DMG_INVALID" --verify-cask-bundle

# Test 11b: --verify-cask-bundle validates nested ui_surface, cold_start, and purge_metadata fields
DMG_NESTED_OK="${TEST_WORK}/dmg-nested-ok"
DMG_NESTED_OK_SHA="$(build_dmg_fixture "$DMG_NESTED_OK" "$DMG_NAME" "valid-nested")"
if env PATH="${SHIM_VALID}:${PATH}" "$VERIFY_SCRIPT" \
  --repo "owo-mux" --artifact "$DMG_NAME" --sha256 "$DMG_NESTED_OK_SHA" --dir "$DMG_NESTED_OK" --verify-cask-bundle >/dev/null 2>&1; then
  pass "--verify-cask-bundle accepts valid nested ui_surface, cold_start, and purge_metadata"
else
  fail "--verify-cask-bundle rejected valid nested owo-component.json"
fi

for bad_nested in bad-ui-surface bad-cold-start bad-purge-meta; do
  DMG_BAD_NESTED="${TEST_WORK}/dmg-${bad_nested}"
  DMG_BAD_NESTED_SHA="$(build_dmg_fixture "$DMG_BAD_NESTED" "$DMG_NAME" "$bad_nested")"
  assert_fails "--verify-cask-bundle rejects ${bad_nested} in owo-component.json" \
    env PATH="${SHIM_VALID}:${PATH}" "$VERIFY_SCRIPT" \
    --repo "owo-mux" --artifact "$DMG_NAME" --sha256 "$DMG_BAD_NESTED_SHA" --dir "$DMG_BAD_NESTED" --verify-cask-bundle
done

# Test 12: --verify-cask-bundle fails closed when owo-component.json is tampered post-signing (real codesign detects tamper)
DMG_TAMPERED="${TEST_WORK}/dmg-tampered"
DMG_TAMPERED_SHA="$(build_dmg_fixture "$DMG_TAMPERED" "$DMG_NAME" "tampered-manifest")"
assert_fails "--verify-cask-bundle fails closed when owo-component.json is tampered post-codesign" \
  env PATH="${MOCK_PASS_BIN}:${PATH}" "$VERIFY_SCRIPT" \
  --repo "owo-mux" --artifact "$DMG_NAME" --sha256 "$DMG_TAMPERED_SHA" --dir "$DMG_TAMPERED" --verify-cask-bundle

# Test 13: --verify-cask-bundle fails closed when artifact is not a .dmg
assert_fails "--verify-cask-bundle fails closed when artifact is not a .dmg" \
  env PATH="${SHIM_VALID}:${PATH}" "$VERIFY_SCRIPT" \
  --repo "owo-control" --artifact "$ARTIFACT" --sha256 "$GOOD_SHA" --dir "$FIXTURE" --verify-cask-bundle

# Helper to build a formula .tar.gz fixture containing Mach-O binaries or scripts
build_formula_tarball() {
  local out_dir="$1"
  local tar_name="$2"
  local bin_name="$3" # empty for pure-script tarball

  local stage="${TEST_WORK}/tar-stage-${tar_name}-${bin_name:-script}"
  rm -rf -- "$stage"
  mkdir -p -- "$out_dir" "$stage"

  if [ -n "$bin_name" ]; then
    cp -- /usr/bin/true "${stage}/${bin_name}"
    chmod 755 "${stage}/${bin_name}"
    codesign --force --sign - "${stage}/${bin_name}" >/dev/null 2>&1
  else
    printf '#!/usr/bin/env bash\necho ok\n' > "${stage}/run.sh"
    chmod 755 "${stage}/run.sh"
  fi

  tar -czf "${out_dir}/${tar_name}" -C "$stage" .
  local tar_sha
  tar_sha="$(shasum -a 256 "${out_dir}/${tar_name}" | awk '{print $1}')"
  printf '%s  %s\n' "$tar_sha" "$tar_name" > "${out_dir}/SHA256SUMS.txt"
  printf '{"mediaType":"application/vnd.dev.sigstore.bundle+json;version=0.3"}\n' > "${out_dir}/${tar_name}.sigstore.json"
  printf '{"mediaType":"application/vnd.dev.sigstore.bundle+json;version=0.3"}\n' > "${out_dir}/SHA256SUMS.txt.sigstore.json"
  printf '%s\n' "$tar_sha"
}

# Test 14: --verify-formula-archive passes on valid arm64 Developer ID signed Mach-O .tar.gz
FORMULA_TAR="owo-0.2.0-aarch64-apple-darwin.tar.gz"
FORMULA_VALID="${TEST_WORK}/formula-valid"
FORMULA_VALID_SHA="$(build_formula_tarball "$FORMULA_VALID" "$FORMULA_TAR" "owo")"
if env PATH="${SHIM_VALID}:${PATH}" "$VERIFY_SCRIPT" \
  --repo "owo-control" \
  --artifact "$FORMULA_TAR" \
  --sha256 "$FORMULA_VALID_SHA" \
  --dir "$FORMULA_VALID" \
  --team-id "ABCD123456" \
  --verify-formula-archive >/dev/null 2>&1; then
  pass "--verify-formula-archive verifies valid arm64 Developer ID Mach-O tarball"
else
  fail "--verify-formula-archive rejected valid arm64 Developer ID Mach-O tarball"
fi

# Test 15: --verify-formula-archive fails closed on real ad-hoc signed Mach-O binary
assert_fails "--verify-formula-archive fails closed on ad-hoc signed Mach-O binary" \
  env PATH="${MOCK_PASS_BIN}:${PATH}" "$VERIFY_SCRIPT" \
  --repo "owo-control" --artifact "$FORMULA_TAR" --sha256 "$FORMULA_VALID_SHA" --dir "$FORMULA_VALID" --verify-formula-archive

# Test 16: --verify-formula-archive fails closed on non-arm64 Mach-O binary
SHIM_NON_ARM64="${TEST_WORK}/shim-non-arm64"
make_signing_shims "$SHIM_NON_ARM64" "non-arm64"
assert_fails "--verify-formula-archive fails closed on non-arm64 Mach-O binary" \
  env PATH="${SHIM_NON_ARM64}:${PATH}" "$VERIFY_SCRIPT" \
  --repo "owo-control" --artifact "$FORMULA_TAR" --sha256 "$FORMULA_VALID_SHA" --dir "$FORMULA_VALID" --verify-formula-archive

# Test 17: --verify-formula-archive fails closed on forbidden network entitlements for regular Zone B1 binary (owo)
SHIM_NET_CLIENT="${TEST_WORK}/shim-net-client-bin"
SHIM_NET_SERVER="${TEST_WORK}/shim-net-server-bin"
make_signing_shims "$SHIM_NET_CLIENT" "net-client-bin"
make_signing_shims "$SHIM_NET_SERVER" "net-server-bin"
assert_fails "--verify-formula-archive rejects network.client on Zone B1 binary (owo)" \
  env PATH="${SHIM_NET_CLIENT}:${PATH}" "$VERIFY_SCRIPT" \
  --repo "owo-control" --artifact "$FORMULA_TAR" --sha256 "$FORMULA_VALID_SHA" --dir "$FORMULA_VALID" --verify-formula-archive
assert_fails "--verify-formula-archive rejects network.server on Zone B1 binary (owo)" \
  env PATH="${SHIM_NET_SERVER}:${PATH}" "$VERIFY_SCRIPT" \
  --repo "owo-control" --artifact "$FORMULA_TAR" --sha256 "$FORMULA_VALID_SHA" --dir "$FORMULA_VALID" --verify-formula-archive

# Test 18: --verify-formula-archive allows network.client (not network.server) on Zone B2 owo-fetch
FETCH_TAR="owo-fetch-0.2.0-aarch64-apple-darwin.tar.gz"
FETCH_DIR="${TEST_WORK}/formula-fetch"
FETCH_SHA="$(build_formula_tarball "$FETCH_DIR" "$FETCH_TAR" "owo-fetch")"
if env PATH="${SHIM_NET_CLIENT}:${PATH}" "$VERIFY_SCRIPT" \
  --repo "owo-control" --artifact "$FETCH_TAR" --sha256 "$FETCH_SHA" --dir "$FETCH_DIR" --verify-formula-archive >/dev/null 2>&1; then
  pass "--verify-formula-archive allows network.client exception for owo-fetch"
else
  fail "--verify-formula-archive rejected allowed network.client on owo-fetch"
fi
assert_fails "--verify-formula-archive rejects network.server on owo-fetch" \
  env PATH="${SHIM_NET_SERVER}:${PATH}" "$VERIFY_SCRIPT" \
  --repo "owo-control" --artifact "$FETCH_TAR" --sha256 "$FETCH_SHA" --dir "$FETCH_DIR" --verify-formula-archive
assert_fails "--verify-formula-archive rejects owo-fetch exception when repo is not owo-control" \
  env PATH="${SHIM_NET_CLIENT}:${PATH}" "$VERIFY_SCRIPT" \
  --repo "owo-maker" --artifact "$FETCH_TAR" --sha256 "$FETCH_SHA" --dir "$FETCH_DIR" --verify-formula-archive

# Test 19: --verify-formula-archive allows LAN peripheral network entitlements on owo-printd
PRINTD_TAR="owo-print-0.2.0-aarch64-apple-darwin.tar.gz"
PRINTD_DIR="${TEST_WORK}/formula-printd"
PRINTD_SHA="$(build_formula_tarball "$PRINTD_DIR" "$PRINTD_TAR" "owo-printd")"
if env PATH="${SHIM_NET_CLIENT}:${PATH}" "$VERIFY_SCRIPT" \
  --repo "owo-print" --artifact "$PRINTD_TAR" --sha256 "$PRINTD_SHA" --dir "$PRINTD_DIR" --verify-formula-archive >/dev/null 2>&1 \
  && env PATH="${SHIM_NET_SERVER}:${PATH}" "$VERIFY_SCRIPT" \
  --repo "owo-print" --artifact "$PRINTD_TAR" --sha256 "$PRINTD_SHA" --dir "$PRINTD_DIR" --verify-formula-archive >/dev/null 2>&1; then
  pass "--verify-formula-archive allows LAN peripheral network exception for owo-printd"
else
  fail "--verify-formula-archive rejected allowed LAN network exception on owo-printd"
fi

# Test 20: --verify-formula-archive fails closed when aarch64 binary tarball has 0 Mach-O binaries, but allows script-only owo-harness tarball
EMPTY_BIN_TAR="owo-0.2.0-aarch64-apple-darwin.tar.gz"
EMPTY_BIN_DIR="${TEST_WORK}/formula-empty-bin"
EMPTY_BIN_SHA="$(build_formula_tarball "$EMPTY_BIN_DIR" "$EMPTY_BIN_TAR" "")"
assert_fails "--verify-formula-archive fails closed when aarch64 tarball contains no Mach-O binaries" \
  env PATH="${SHIM_VALID}:${PATH}" "$VERIFY_SCRIPT" \
  --repo "owo-control" --artifact "$EMPTY_BIN_TAR" --sha256 "$EMPTY_BIN_SHA" --dir "$EMPTY_BIN_DIR" --verify-formula-archive

HARNESS_TAR="owo-harness-0.2.3.tar.gz"
HARNESS_DIR="${TEST_WORK}/formula-harness"
HARNESS_SHA="$(build_formula_tarball "$HARNESS_DIR" "$HARNESS_TAR" "")"
if env PATH="${SHIM_VALID}:${PATH}" "$VERIFY_SCRIPT" \
  --repo "owo-harness" --artifact "$HARNESS_TAR" --sha256 "$HARNESS_SHA" --dir "$HARNESS_DIR" --verify-formula-archive >/dev/null 2>&1; then
  pass "--verify-formula-archive allows script-only tarball (owo-harness)"
else
  fail "--verify-formula-archive rejected script-only tarball (owo-harness)"
fi

# Test 21: --verify-formula-archive fails closed when artifact is not a .tar.gz or combined with --verify-cask-bundle
assert_fails "--verify-formula-archive fails closed when artifact is not a .tar.gz" \
  env PATH="${SHIM_VALID}:${PATH}" "$VERIFY_SCRIPT" \
  --repo "owo-mux" --artifact "$DMG_NAME" --sha256 "$DMG_VALID_SHA" --dir "$DMG_VALID" --verify-formula-archive
assert_fails "fails closed when both --verify-cask-bundle and --verify-formula-archive are passed" \
  env PATH="${SHIM_VALID}:${PATH}" "$VERIFY_SCRIPT" \
  --repo "owo-control" --artifact "$FORMULA_TAR" --sha256 "$FORMULA_VALID_SHA" --dir "$FORMULA_VALID" --verify-cask-bundle --verify-formula-archive

# Test 22: --verify-formula-archive allows scoped-p2p (network.client + network.server) for owo-room:owo-roomd and lists it in --help
HELP_OUT="$("$VERIFY_SCRIPT" --help)"
if grep -q 'owo-roomd \[scoped-p2p\]' <<< "$HELP_OUT"; then
  pass "--help documents owo-roomd [scoped-p2p] policy exception"
else
  fail "--help missing owo-roomd [scoped-p2p] policy exception"
fi

SHIM_NET_BOTH="${TEST_WORK}/shim-net-both-bin"
make_signing_shims "$SHIM_NET_BOTH" "net-both-bin"

ROOMD_TAR="owo-room-0.1.0-aarch64-apple-darwin.tar.gz"
ROOMD_DIR="${TEST_WORK}/formula-roomd"
ROOMD_SHA="$(build_formula_tarball "$ROOMD_DIR" "$ROOMD_TAR" "owo-roomd")"
if env PATH="${SHIM_NET_CLIENT}:${PATH}" "$VERIFY_SCRIPT" \
  --repo "owo-room" --artifact "$ROOMD_TAR" --sha256 "$ROOMD_SHA" --dir "$ROOMD_DIR" --verify-formula-archive >/dev/null 2>&1 \
  && env PATH="${SHIM_NET_SERVER}:${PATH}" "$VERIFY_SCRIPT" \
  --repo "owo-room" --artifact "$ROOMD_TAR" --sha256 "$ROOMD_SHA" --dir "$ROOMD_DIR" --verify-formula-archive >/dev/null 2>&1 \
  && env PATH="${SHIM_NET_BOTH}:${PATH}" "$VERIFY_SCRIPT" \
  --repo "owo-room" --artifact "$ROOMD_TAR" --sha256 "$ROOMD_SHA" --dir "$ROOMD_DIR" --verify-formula-archive >/dev/null 2>&1; then
  pass "--verify-formula-archive allows scoped-p2p network.client + network.server on owo-room:owo-roomd"
else
  fail "--verify-formula-archive rejected allowed scoped-p2p network entitlements on owo-room:owo-roomd"
fi

# Test 23: --verify-formula-archive fails closed on TCC and dangerous runtime/sandbox entitlements for owo-room:owo-roomd
for p2p_bad in \
  p2p-tcc-camera \
  p2p-tcc-audio \
  p2p-tcc-personal \
  p2p-tcc-apple-events \
  p2p-allow-jit \
  p2p-unsigned-mem \
  p2p-disable-lib-val \
  p2p-get-task-allow \
  p2p-dyld-env; do
  SHIM_P2P_BAD="${TEST_WORK}/shim-${p2p_bad}"
  make_signing_shims "$SHIM_P2P_BAD" "$p2p_bad"
  assert_fails "--verify-formula-archive rejects ${p2p_bad} on owo-room:owo-roomd" \
    env PATH="${SHIM_P2P_BAD}:${PATH}" "$VERIFY_SCRIPT" \
    --repo "owo-room" --artifact "$ROOMD_TAR" --sha256 "$ROOMD_SHA" --dir "$ROOMD_DIR" --verify-formula-archive
done

# Test 24: --verify-formula-archive rejects cross-repo and cross-binary spoofing of scoped-p2p
assert_fails "--verify-formula-archive rejects owo-roomd scoped-p2p exception when repo is not owo-room" \
  env PATH="${SHIM_NET_BOTH}:${PATH}" "$VERIFY_SCRIPT" \
  --repo "owo-maker" --artifact "$ROOMD_TAR" --sha256 "$ROOMD_SHA" --dir "$ROOMD_DIR" --verify-formula-archive

ROOM_SPOOF_TAR="owo-room-0.1.0-aarch64-apple-darwin.tar.gz"
ROOM_SPOOF_DIR="${TEST_WORK}/formula-room-spoof"
ROOM_SPOOF_SHA="$(build_formula_tarball "$ROOM_SPOOF_DIR" "$ROOM_SPOOF_TAR" "owo-room-helper")"
assert_fails "--verify-formula-archive rejects non-owo-roomd binary in owo-room repo with network entitlements" \
  env PATH="${SHIM_NET_CLIENT}:${PATH}" "$VERIFY_SCRIPT" \
  --repo "owo-room" --artifact "$ROOM_SPOOF_TAR" --sha256 "$ROOM_SPOOF_SHA" --dir "$ROOM_SPOOF_DIR" --verify-formula-archive

printf 'Summary: %d passed, %d failed\n' "$PASS_COUNT" "$FAIL_COUNT"
if [ "$FAIL_COUNT" -ne 0 ]; then
  exit 1
fi
