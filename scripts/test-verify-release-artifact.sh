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

printf 'Summary: %d passed, %d failed\n' "$PASS_COUNT" "$FAIL_COUNT"
if [ "$FAIL_COUNT" -ne 0 ]; then
  exit 1
fi
