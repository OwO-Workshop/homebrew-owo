#!/usr/bin/env bash
# Activate a staged Cask template (Casks/templates/<cask>.rb.tmpl -> Casks/<cask>.rb)
# or bump an existing live Cask's version and verified SHA-256 digest atomically.
# Compatible with macOS /bin/bash 3.2.
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
DEFAULT_TAP_DIR="$(cd -- "${SCRIPT_DIR}/.." && pwd -P)"

TAP_DIR="$DEFAULT_TAP_DIR"
CASK_NAME=""
VERSION=""
SHA256=""
DRY_RUN="0"
TMP_STAGE=""

usage() {
  cat <<'EOF'
Usage: bump-cask.sh --cask <name> --version <semver> --sha256 <64-hex> [OPTIONS]

Activates Casks/templates/<name>.rb.tmpl into Casks/<name>.rb (or updates an
existing Casks/<name>.rb) with verified version and SHA-256, enforcing OwO tap
invariants (ruby -c, depends_on arch: :arm64, depends_on formula: "owo-workshop/owo/owo",
zero sibling owo-* deps, uninstall + zap stanzas, zero postflight mutations).

Options:
  --cask <name>       Cask token (e.g. owo-macros, owo-mux, owo-speak)
  --version <semver>  Release semver without leading 'v' (e.g. 0.1.0, 1.2.3-rc.1)
  --sha256 <hex>      Lowercase 64-character SHA-256 hex digest (never :no_check)
  --tap-dir <dir>     Tap root directory (default: repo root)
  --dry-run           Validate and print rendered cask without modifying disk
  -h, --help          Show this help
EOF
}

die() {
  printf 'bump-cask.sh: error: %s\n' "$1" >&2
  exit 1
}

cleanup() {
  if [ -n "$TMP_STAGE" ] && [ -e "$TMP_STAGE" ]; then
    rm -f -- "$TMP_STAGE"
  fi
}
trap cleanup EXIT INT TERM

reject_traversal() {
  local label="$1"
  local path="$2"
  if [ -z "$path" ]; then
    die "${label} must not be empty"
  fi
  if grep -qE '(^|/)\.\.(/|$)' <<< "$path"; then
    die "${label} contains disallowed path traversal ('..'): ${path}"
  fi
}

while [ "$#" -gt 0 ]; do
  case "$1" in
    --cask)
      [ "$#" -ge 2 ] || die "--cask requires a value"
      CASK_NAME="$2"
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

[ -n "$CASK_NAME" ] || die "missing required --cask <name>"
[ -n "$VERSION" ] || die "missing required --version <semver>"
[ -n "$SHA256" ] || die "missing required --sha256 <64-hex>"

if ! grep -qE '^[a-z0-9]+(-[a-z0-9]+)*$' <<< "$CASK_NAME"; then
  die "invalid --cask token '${CASK_NAME}' (expected lowercase kebab-case)"
fi

if ! grep -qE '^[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.-]+)?$' <<< "$VERSION"; then
  die "invalid --version '${VERSION}' (expected semver without leading 'v', e.g. 0.1.0)"
fi

if ! grep -qE '^[0-9a-f]{64}$' <<< "$SHA256"; then
  die "invalid --sha256 '${SHA256}' (expected 64 lowercase hex characters)"
fi

reject_traversal "--tap-dir" "$TAP_DIR"
if [ "$TAP_DIR" != "/" ]; then
  TAP_DIR="${TAP_DIR%/}"
fi
if [ -L "$TAP_DIR" ] || [ ! -d "$TAP_DIR" ]; then
  die "tap directory must be an existing non-symlink directory: ${TAP_DIR}"
fi

CASKS_DIR="${TAP_DIR}/Casks"
TEMPLATES_DIR="${CASKS_DIR}/templates"
LIVE_PATH="${CASKS_DIR}/${CASK_NAME}.rb"
TEMPLATE_PATH="${TEMPLATES_DIR}/${CASK_NAME}.rb.tmpl"

if [ -L "$CASKS_DIR" ] || [ ! -d "$CASKS_DIR" ]; then
  die "Casks/ directory missing or symlink: ${CASKS_DIR}"
fi

if [ -L "$LIVE_PATH" ]; then
  die "refusing symlink cask destination: ${LIVE_PATH}"
fi
if [ -L "$TEMPLATE_PATH" ]; then
  die "refusing symlink cask template: ${TEMPLATE_PATH}"
fi

SOURCE_MODE=""
SOURCE_PATH=""
if [ -f "$LIVE_PATH" ]; then
  SOURCE_MODE="bump"
  SOURCE_PATH="$LIVE_PATH"
elif [ -f "$TEMPLATE_PATH" ]; then
  SOURCE_MODE="activate"
  SOURCE_PATH="$TEMPLATE_PATH"
else
  die "neither live cask (${LIVE_PATH}) nor template (${TEMPLATE_PATH}) exists"
fi

umask 077
TMP_STAGE="$(mktemp "${CASKS_DIR}/.${CASK_NAME}.rb.stage.XXXXXX")"
chmod 600 "$TMP_STAGE"

if [ "$SOURCE_MODE" = "activate" ]; then
  awk -v ver="$VERSION" -v sha="$SHA256" '
    {
      gsub(/__VERSION__/, ver)
      gsub(/__SHA256__/, sha)
      print
    }
  ' "$SOURCE_PATH" > "$TMP_STAGE"
else
  awk -v ver="$VERSION" -v sha="$SHA256" '
    BEGIN { ver_done = 0; sha_done = 0 }
    /^[[:space:]]*version[[:space:]]+"[^"]*"[[:space:]]*$/ {
      sub(/"[^"]*"/, "\"" ver "\"")
      ver_done++
    }
    /^[[:space:]]*sha256[[:space:]]+"[^"]*"[[:space:]]*$/ {
      sub(/"[^"]*"/, "\"" sha "\"")
      sha_done++
    }
    { print }
    END {
      if (ver_done != 1 || sha_done != 1) {
        exit 42
      }
    }
  ' "$SOURCE_PATH" > "$TMP_STAGE" || die "failed to locate unique version and sha256 lines in ${SOURCE_PATH}"
fi

# Validate rendered cask against all OwO tap invariants before writing
if grep -qE '__VERSION__|__SHA256__' "$TMP_STAGE"; then
  die "rendered cask still contains template placeholders"
fi

if ! grep -qE '^[[:space:]]*version[[:space:]]+"'"${VERSION}"'"[[:space:]]*$' "$TMP_STAGE"; then
  die "rendered cask did not set expected version \"${VERSION}\""
fi

if ! grep -qE '^[[:space:]]*sha256[[:space:]]+"'"${SHA256}"'"[[:space:]]*$' "$TMP_STAGE"; then
  die "rendered cask did not set expected sha256 \"${SHA256}\""
fi

if ! grep -qE '^[[:space:]]*depends_on[[:space:]]+arch:[[:space:]]*:arm64([[:space:]]|$)' "$TMP_STAGE"; then
  die "rendered cask missing required 'depends_on arch: :arm64'"
fi

if ! grep -qE '^[[:space:]]*depends_on[[:space:]]+formula:[[:space:]]*"owo-workshop/owo/owo"[[:space:]]*$' "$TMP_STAGE"; then
  die 'rendered cask missing required '\''depends_on formula: "owo-workshop/owo/owo"'\'''
fi

BAD_DEPS="$(grep -E '^[[:space:]]*depends_on[[:space:]]+.*["'\'']([^"'\'']*/)?(owo(-|["'\''])|control-panel["'\''])' "$TMP_STAGE" | grep -vE '^[[:space:]]*depends_on[[:space:]]+formula:[[:space:]]*"owo-workshop/owo/owo"[[:space:]]*$' || true)"
if [ -n "$BAD_DEPS" ]; then
  die "rendered cask violates à-la-carte independence with forced sibling OwO dependency"
fi

if grep -qE '^[[:space:]]*(uninstall_)?(pre|post)flight([[:space:]]+do|[[:space:]]*\{)' "$TMP_STAGE"; then
  die "rendered cask contains forbidden preflight/postflight/uninstall hook"
fi

if ! ruby -e '
  path = ARGV[0]
  in_heredoc = nil
  in_caveats = false
  File.readlines(path).each_with_index do |line, idx|
    if in_heredoc
      in_heredoc = nil if line.strip == in_heredoc
      next
    end
    if line =~ /^\s*caveats\s+do\b/
      in_caveats = true
    end
    if (m = line.match(/<<[-~]?[\x27"]?([A-Z_]+)[\x27"]?/))
      in_heredoc = m[1]
      next
    end
    if in_caveats && line =~ /^  end\s*$/
      in_caveats = false
      next
    end
    next if in_caveats || line.lstrip.start_with?("#")
    code = line.sub(/(?:^|\s)#.*$/, "")
    code_no_strings = code.gsub(/"(?:\\.|[^"\\])*"|\x27(?:\\.|[^\x27\\])*\x27/, "\"\"")
    if code =~ /^\s*binary\b/
      warn "#{path}:#{idx + 1}: forbidden top-level binary stanza (One-CLI PATH policy)"
      exit 1
    end
    if code_no_strings =~ /^\s*(cask|caveats|livecheck|on_arm|on_intel|on_macos|on_sequoia|on_sonoma|on_ventura)\b.*\{/
      warn "#{path}:#{idx + 1}: brace-block syntax forbidden where do ... end is required"
      exit 1
    end
    if code =~ %r{Contents/Resources\b|\bowo-component\.json\b}
      warn "#{path}:#{idx + 1}: forbidden .app/Contents/Resources/ reference or mutation"
      exit 1
    end
  end
' "$TMP_STAGE"; then
  die "rendered cask violates One-CLI binary, block syntax, or Contents/Resources policy"
fi

if ! grep -qE '^[[:space:]]*uninstall[[:space:]]+' "$TMP_STAGE"; then
  die "rendered cask missing required uninstall stanza"
fi

if ! grep -qE '^[[:space:]]*zap[[:space:]]+trash:' "$TMP_STAGE"; then
  die "rendered cask missing required zap trash: stanza"
fi

if ! ruby -c "$TMP_STAGE" >/dev/null 2>&1; then
  ruby -c "$TMP_STAGE" >&2 || true
  die "rendered cask failed ruby -c syntax check"
fi

if [ "$DRY_RUN" = "1" ]; then
  cat -- "$TMP_STAGE"
  exit 0
fi

chmod 644 "$TMP_STAGE"
mv -f -- "$TMP_STAGE" "$LIVE_PATH"
TMP_STAGE=""

printf 'OK (%s): %s -> version %s (sha256 %s)\n' "$SOURCE_MODE" "$LIVE_PATH" "$VERSION" "$SHA256"
