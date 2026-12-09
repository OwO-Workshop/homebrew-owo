#!/usr/bin/env bash
# Bump an existing live Formula's tagged GitHub Release URL and verified SHA-256
# digest atomically (dropping any stale revision stanza).
# Compatible with macOS /bin/bash 3.2.
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
DEFAULT_TAP_DIR="$(cd -- "${SCRIPT_DIR}/.." && pwd -P)"

TAP_DIR="$DEFAULT_TAP_DIR"
FORMULA_NAME=""
URL=""
VERSION=""
SHA256=""
DRY_RUN="0"
TMP_STAGE=""

usage() {
  cat <<'EOF'
Usage: bump-formula.sh --formula <name> --url <release-url> --sha256 <64-hex> [OPTIONS]

Updates Formula/<name>.rb with a tagged OwO-Workshop GitHub Release asset URL
and verified SHA-256 digest (updating explicit version if present and removing
any stale revision stanza), enforcing OwO tap invariants before writing.

Options:
  --formula <name>    Formula token (e.g. owo, owo-harness, owo-print)
  --url <url>         Tagged OwO-Workshop GitHub Release asset URL
  --sha256 <hex>      Lowercase 64-character SHA-256 hex digest
  --version <semver>  Release semver without leading 'v' (required if formula sets explicit version)
  --tap-dir <dir>     Tap root directory (default: repo root)
  --dry-run           Validate and print rendered formula without modifying disk
  -h, --help          Show this help
EOF
}

die() {
  printf 'bump-formula.sh: error: %s\n' "$1" >&2
  exit 1
}

cleanup() {
  if [ -n "$TMP_STAGE" ] && [ -e "$TMP_STAGE" ]; then
    rm -f -- "$TMP_STAGE"
  fi
}
trap cleanup EXIT INT TERM

reject_multiline() {
  local label="$1"
  local val="$2"
  case "$val" in
    *$'\n'*|*$'\r'*)
      die "${label} must be single-line"
      ;;
  esac
}

reject_traversal() {
  local label="$1"
  local path="$2"
  if [ -z "$path" ]; then
    die "${label} must not be empty"
  fi
  reject_multiline "$label" "$path"
  if grep -qE '(^|/)\.\.(/|$)' <<< "$path"; then
    die "${label} contains disallowed path traversal ('..'): ${path}"
  fi
}

while [ "$#" -gt 0 ]; do
  case "$1" in
    --formula)
      [ "$#" -ge 2 ] || die "--formula requires a value"
      FORMULA_NAME="$2"
      shift 2
      ;;
    --url)
      [ "$#" -ge 2 ] || die "--url requires a value"
      URL="$2"
      shift 2
      ;;
    --version)
      [ "$#" -ge 2 ] || die "--version requires a value"
      VERSION="$2"
      shift 2
      ;;
    --sha256)
      [ "$#" -ge 2 ] || die "--sha256 requires a value"
      SHA256="$2"
      shift 2
      ;;
    --tap-dir)
      [ "$#" -ge 2 ] || die "--tap-dir requires a directory"
      TAP_DIR="$2"
      shift 2
      ;;
    --dry-run)
      DRY_RUN="1"
      shift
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

[ -n "$FORMULA_NAME" ] || die "missing required --formula <name>"
[ -n "$URL" ] || die "missing required --url <release-url>"
[ -n "$SHA256" ] || die "missing required --sha256 <64-hex>"

reject_multiline "--formula" "$FORMULA_NAME"
reject_multiline "--url" "$URL"
reject_multiline "--sha256" "$SHA256"
reject_multiline "--version" "$VERSION"

if ! grep -qE '^[a-z0-9]+(-[a-z0-9]+)*$' <<< "$FORMULA_NAME"; then
  die "invalid --formula token '${FORMULA_NAME}' (expected lowercase kebab-case)"
fi

if ! grep -qE '^https://github\.com/OwO-Workshop/[a-z0-9][a-z0-9-]*/releases/download/([a-z0-9-]+-)?v[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.-]+)?/[A-Za-z0-9][A-Za-z0-9._-]*$' <<< "$URL"; then
  die "invalid --url '${URL}' (expected tagged https://github.com/OwO-Workshop/<repo>/releases/download/<tag>/<artifact>)"
fi

if ! grep -qE '^[0-9a-f]{64}$' <<< "$SHA256"; then
  die "invalid --sha256 '${SHA256}' (expected 64 lowercase hex characters)"
fi

if [ -n "$VERSION" ]; then
  if ! grep -qE '^[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.-]+)?$' <<< "$VERSION"; then
    die "invalid --version '${VERSION}' (expected semver without leading 'v', e.g. 0.1.0)"
  fi
fi

reject_traversal "--tap-dir" "$TAP_DIR"
if [ "$TAP_DIR" != "/" ]; then
  TAP_DIR="${TAP_DIR%/}"
fi
if [ -L "$TAP_DIR" ] || [ ! -d "$TAP_DIR" ]; then
  die "tap directory must be an existing non-symlink directory: ${TAP_DIR}"
fi

FORMULAS_DIR="${TAP_DIR}/Formula"
LIVE_PATH="${FORMULAS_DIR}/${FORMULA_NAME}.rb"

if [ -L "$FORMULAS_DIR" ] || [ ! -d "$FORMULAS_DIR" ]; then
  die "Formula/ directory missing or symlink: ${FORMULAS_DIR}"
fi
if [ -L "$LIVE_PATH" ]; then
  die "refusing symlink formula destination: ${LIVE_PATH}"
fi
if [ ! -f "$LIVE_PATH" ]; then
  die "formula does not exist: ${LIVE_PATH}"
fi

HAS_EXPLICIT_VERSION="0"
if grep -qE '^[[:space:]]*version[[:space:]]+"[^"]*"[[:space:]]*$' "$LIVE_PATH"; then
  HAS_EXPLICIT_VERSION="1"
  [ -n "$VERSION" ] || die "formula sets explicit version; --version <semver> is required"
fi

umask 077
TMP_STAGE="$(mktemp "${FORMULAS_DIR}/.${FORMULA_NAME}.rb.stage.XXXXXX")"

BUMP_URL="$URL" BUMP_VER="$VERSION" BUMP_SHA="$SHA256" BUMP_HAS_VER="$HAS_EXPLICIT_VERSION" \
awk '
  BEGIN {
    url = ENVIRON["BUMP_URL"]
    ver = ENVIRON["BUMP_VER"]
    sha = ENVIRON["BUMP_SHA"]
    has_ver = ENVIRON["BUMP_HAS_VER"]
    url_done = 0; sha_done = 0; ver_done = 0
  }
  /^[[:space:]]*revision[[:space:]]+[0-9]+[[:space:]]*$/ {
    next
  }
  /^[[:space:]]*url[[:space:]]+"[^"]*"[[:space:]]*$/ {
    match($0, /^[[:space:]]*/)
    print substr($0, 1, RLENGTH) "url \"" url "\""
    url_done++
    next
  }
  /^[[:space:]]*version[[:space:]]+"[^"]*"[[:space:]]*$/ {
    match($0, /^[[:space:]]*/)
    print substr($0, 1, RLENGTH) "version \"" ver "\""
    ver_done++
    next
  }
  /^[[:space:]]*sha256[[:space:]]+"[^"]*"[[:space:]]*$/ {
    match($0, /^[[:space:]]*/)
    print substr($0, 1, RLENGTH) "sha256 \"" sha "\""
    sha_done++
    next
  }
  { print }
  END {
    if (url_done != 1 || sha_done != 1) {
      exit 42
    }
    if (has_ver == "1" && ver_done != 1) {
      exit 43
    }
  }
' "$LIVE_PATH" > "$TMP_STAGE" || die "failed to locate unique url/sha256/version lines in ${LIVE_PATH}"

# Validate rendered formula against OwO tap invariants before writing
if grep -qE '/archive/[0-9a-f]{7,40}\.tar\.gz' "$TMP_STAGE"; then
  die "rendered formula still contains raw commit-SHA archive URL"
fi

if ! grep -qE '^[[:space:]]*depends_on[[:space:]]+arch:[[:space:]]*:arm64([[:space:]]|$)' "$TMP_STAGE"; then
  die "rendered formula missing required 'depends_on arch: :arm64'"
fi

case "$FORMULA_NAME" in
  owo)
    ;;
  *)
    if ! grep -qE '^[[:space:]]*depends_on[[:space:]]+"(owo-workshop/owo/)?owo"[[:space:]]*$' "$TMP_STAGE"; then
      die 'rendered formula missing required shared runtime core dependency ("owo-workshop/owo/owo")'
    fi
    ;;
esac

OWO_DEPS="$(grep -E '^[[:space:]]*depends_on[[:space:]]+.*["'\'']([^"'\'']*/)?(owo(-|["'\''])|control-panel["'\''])' "$TMP_STAGE" || true)"
if [ -n "$OWO_DEPS" ]; then
  case "$FORMULA_NAME" in
    owo)
      BAD_DEPS="$OWO_DEPS"
      ;;
    owo-suite-dev)
      BAD_DEPS="$(printf '%s\n' "$OWO_DEPS" | grep -vE '^[[:space:]]*depends_on[[:space:]]+"(owo-workshop/owo/)?(owo|owo-harness|owo-monitor)"[[:space:]]*$' || true)"
      ;;
    owo-suite-maker)
      BAD_DEPS="$(printf '%s\n' "$OWO_DEPS" | grep -vE '^[[:space:]]*depends_on[[:space:]]+"(owo-workshop/owo/)?(owo|owo-print|owo-maker)"[[:space:]]*$' || true)"
      ;;
    owo-suite-hardware)
      BAD_DEPS="$(printf '%s\n' "$OWO_DEPS" | grep -vE '^[[:space:]]*depends_on[[:space:]]+"(owo-workshop/owo/)?owo"[[:space:]]*$' || true)"
      ;;
    *)
      BAD_DEPS="$(printf '%s\n' "$OWO_DEPS" | grep -vE '^[[:space:]]*depends_on[[:space:]]+"(owo-workshop/owo/)?owo"[[:space:]]*$' || true)"
      ;;
  esac
  if [ -n "$BAD_DEPS" ]; then
    die "rendered formula violates à-la-carte independence with forced sibling OwO dependency"
  fi
fi

if ! ruby -c "$TMP_STAGE" >/dev/null 2>&1; then
  ruby -c "$TMP_STAGE" >&2 || true
  die "rendered formula failed ruby -c syntax check"
fi

if [ "$DRY_RUN" = "1" ]; then
  cat -- "$TMP_STAGE"
  exit 0
fi

chmod 644 "$TMP_STAGE"
mv -f -- "$TMP_STAGE" "$LIVE_PATH"
TMP_STAGE=""

printf 'OK: %s -> %s (sha256 %s)\n' "$LIVE_PATH" "$URL" "$SHA256"
