#!/usr/bin/env bash
# Fail-closed verification gate for downloaded OwO-Workshop release artifacts.
# Checks SHA256SUMS.txt, shasum -a 256 -c, offline .sigstore.json bundles,
# and gh attestation verify against OwO-Workshop/<repo>.
# Compatible with macOS /bin/bash 3.2.
set -euo pipefail

REPO=""
ARTIFACT=""
SHA256=""
WORK_DIR=""

usage() {
  cat <<'EOF'
Usage: verify-release-artifact.sh --repo <repo> --artifact <file> --sha256 <64-hex> --dir <dir>

Fails closed unless all of the following hold:
  1. <dir>/<artifact>, <dir>/SHA256SUMS.txt, <dir>/<artifact>.sigstore.json,
     and <dir>/SHA256SUMS.txt.sigstore.json exist as non-empty regular files.
  2. SHA256SUMS.txt contains a unique matching entry for <artifact> equal to --sha256.
  3. shasum -a 256 -c verifies <artifact> against --sha256.
  4. gh attestation verify --repo OwO-Workshop/<repo> passes for both
     <artifact> and SHA256SUMS.txt.
EOF
}

die() {
  printf 'verify-release-artifact.sh: error: %s\n' "$1" >&2
  exit 1
}

while [ "$#" -gt 0 ]; do
  case "$1" in
    --repo)
      [ "$#" -ge 2 ] || die "--repo requires a value"
      REPO="$2"
      shift 2
      ;;
    --artifact)
      [ "$#" -ge 2 ] || die "--artifact requires a value"
      ARTIFACT="$2"
      shift 2
      ;;
    --sha256)
      [ "$#" -ge 2 ] || die "--sha256 requires a value"
      SHA256="$2"
      shift 2
      ;;
    --dir)
      [ "$#" -ge 2 ] || die "--dir requires a directory"
      WORK_DIR="$2"
      shift 2
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      die "unknown argument: $1"
      ;;
  esac
done

[ -n "$REPO" ] || die "missing required --repo <repo>"
[ -n "$ARTIFACT" ] || die "missing required --artifact <file>"
[ -n "$SHA256" ] || die "missing required --sha256 <64-hex>"
[ -n "$WORK_DIR" ] || die "missing required --dir <dir>"

reject_multiline() {
  local label="$1"
  local val="$2"
  case "$val" in
    *$'\n'*|*$'\r'*)
      die "${label} must be single-line"
      ;;
  esac
}

reject_multiline "--repo" "$REPO"
reject_multiline "--artifact" "$ARTIFACT"
reject_multiline "--sha256" "$SHA256"
reject_multiline "--dir" "$WORK_DIR"

if ! grep -qE '^[a-z0-9][a-z0-9-]*$' <<< "$REPO"; then
  die "invalid --repo '${REPO}'"
fi
if ! grep -qE '^[A-Za-z0-9][A-Za-z0-9._-]*$' <<< "$ARTIFACT"; then
  die "invalid --artifact '${ARTIFACT}'"
fi
if ! grep -qE '^[0-9a-f]{64}$' <<< "$SHA256"; then
  die "invalid --sha256 '${SHA256}' (expected 64 lowercase hex characters)"
fi
if [ -L "$WORK_DIR" ] || [ ! -d "$WORK_DIR" ]; then
  die "--dir must be an existing non-symlink directory: ${WORK_DIR}"
fi
if [ "$WORK_DIR" != "/" ]; then
  WORK_DIR="${WORK_DIR%/}"
fi

require_file() {
  local path="$1"
  if [ -L "$path" ] || [ ! -f "$path" ] || [ ! -s "$path" ]; then
    die "missing, symlinked, or empty required release file: ${path}"
  fi
}

ARTIFACT_PATH="${WORK_DIR}/${ARTIFACT}"
SUMS_PATH="${WORK_DIR}/SHA256SUMS.txt"
ARTIFACT_BUNDLE="${WORK_DIR}/${ARTIFACT}.sigstore.json"
SUMS_BUNDLE="${WORK_DIR}/SHA256SUMS.txt.sigstore.json"

require_file "$ARTIFACT_PATH"
require_file "$SUMS_PATH"
require_file "$ARTIFACT_BUNDLE"
require_file "$SUMS_BUNDLE"

# Extract exact SHA256SUMS.txt entry for this artifact (fail on 0 or >1 matches)
MATCH_LINES="$(awk -v art="$ARTIFACT" '
  /^[0-9a-f]{64}  [^[:space:]]+$/ && $2 == art { print $1 }
' "$SUMS_PATH")"
MATCH_COUNT="$(printf '%s\n' "$MATCH_LINES" | grep -cE '^[0-9a-f]{64}$' || true)"
if [ "$MATCH_COUNT" -ne 1 ]; then
  die "expected exactly 1 SHA256SUMS.txt entry for ${ARTIFACT}, found ${MATCH_COUNT}"
fi
if [ "$MATCH_LINES" != "$SHA256" ]; then
  die "SHA-256 mismatch: SHA256SUMS.txt has ${MATCH_LINES}, expected ${SHA256}"
fi

# Verify artifact bytes via shasum -a 256 -c
if ! (cd -- "$WORK_DIR" && printf '%s  %s\n' "$SHA256" "$ARTIFACT" | shasum -a 256 -c - >/dev/null); then
  die "shasum -a 256 -c verification failed for ${ARTIFACT}"
fi

# Verify Sigstore build provenance attestations against downloaded offline bundles
command -v gh >/dev/null 2>&1 || die "gh CLI is required for attestation verification"
gh attestation verify "$ARTIFACT_PATH" --repo "OwO-Workshop/${REPO}" --bundle "$ARTIFACT_BUNDLE" >/dev/null \
  || die "gh attestation verify failed for ${ARTIFACT} (OwO-Workshop/${REPO})"
gh attestation verify "$SUMS_PATH" --repo "OwO-Workshop/${REPO}" --bundle "$SUMS_BUNDLE" >/dev/null \
  || die "gh attestation verify failed for SHA256SUMS.txt (OwO-Workshop/${REPO})"

printf 'OK: verified %s (%s) from OwO-Workshop/%s\n' "$ARTIFACT" "$SHA256" "$REPO"
