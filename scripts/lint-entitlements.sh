#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF'
Usage: scripts/lint-entitlements.sh [OPTIONS]

Enforces Zone B1 zero-network/restricted macOS entitlements, ADR-0002 zero personal
or hardcoded prefix path hygiene, Option A owo-core/owo-buddy separation, and
db-versions.json rollback schema validity.

Options:
  --artifacts <dir>     Inspect built Mach-O binaries, .app bundles, plists, and manifests under <dir>
  --verify-target <p>   Verify codesign -v, Hardened Runtime, canonical ID, and DR OU == TeamID on one binary/bundle
  --team-id <id>        Require matching 10-char Apple TeamIdentifier & DR subject.OU (or set OWO_TEAM_ID)
  --allow-adhoc         Allow ad-hoc TeamIdentifier=not set in cert-less fixture tests (still checks HR 0x10000, ID, DR)
  --plist <file>        Validate a single .entitlements or .plist file against Zone B1 policy
  --scan-dir <dir>      Scan text files under <dir> for ADR-0002 path leaks (instead of repo-wide check)
  --db-versions <file>  Validate a specific db-versions.json file
  -h, --help            Show this help message
EOF
}

die() {
  echo "Error: $1" >&2
  [ -n "${2:-}" ] && echo "Cause: $2" >&2
  [ -n "${3:-}" ] && echo "Fix: $3" >&2
  exit 1
}

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

TMP_ENT=""
cleanup_tmp() {
  [ -n "${TMP_ENT:-}" ] && rm -f "$TMP_ENT" || true
}
trap cleanup_tmp EXIT

ARTIFACTS_DIR=""
VERIFY_TARGET=""
PLIST_FILE=""
SCAN_DIR=""
DB_VERSIONS_FILE=""
EXPECTED_TEAM_ID=""
TEAM_ID_EXPLICIT=0
ALLOW_ADHOC=0
MODE="repo"

while [ $# -gt 0 ]; do
  case "$1" in
    --artifacts)
      [ $# -ge 2 ] || die "--artifacts requires a directory argument" "missing value after --artifacts." "pass --artifacts <dir>."
      ARTIFACTS_DIR="$2"
      MODE="targeted"
      shift 2
      ;;
    --verify-target)
      [ $# -ge 2 ] && [ -n "$2" ] || die "--verify-target requires a binary or bundle path" "missing value after --verify-target." "pass --verify-target <path>."
      VERIFY_TARGET="$2"
      MODE="targeted"
      shift 2
      ;;
    --team-id)
      [ $# -ge 2 ] && [ -n "$2" ] || die "--team-id requires a 10-character Apple Team ID" "missing or empty value after --team-id." "pass --team-id <TEAM_ID>."
      EXPECTED_TEAM_ID="$2"
      TEAM_ID_EXPLICIT=1
      shift 2
      ;;
    --allow-adhoc)
      ALLOW_ADHOC=1
      shift
      ;;
    --plist)
      [ $# -ge 2 ] || die "--plist requires a file argument" "missing value after --plist." "pass --plist <file>."
      PLIST_FILE="$2"
      MODE="targeted"
      shift 2
      ;;
    --scan-dir)
      [ $# -ge 2 ] || die "--scan-dir requires a directory argument" "missing value after --scan-dir." "pass --scan-dir <dir>."
      SCAN_DIR="$2"
      MODE="targeted"
      shift 2
      ;;
    --db-versions)
      [ $# -ge 2 ] || die "--db-versions requires a file argument" "missing value after --db-versions." "pass --db-versions <file>."
      DB_VERSIONS_FILE="$2"
      MODE="targeted"
      shift 2
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      usage >&2
      die "unknown option '$1'" "unsupported CLI argument." "run with --help for supported options."
      ;;
  esac
done

if [ "$TEAM_ID_EXPLICIT" -eq 0 ] && { [ -n "$ARTIFACTS_DIR" ] || [ -n "$VERIFY_TARGET" ]; } && [ -n "${OWO_TEAM_ID:-}" ]; then
  EXPECTED_TEAM_ID="$OWO_TEAM_ID"
fi

if [ -n "$EXPECTED_TEAM_ID" ] && [[ ! "$EXPECTED_TEAM_ID" =~ ^[A-Z0-9]{10}$ ]]; then
  die "invalid Apple Team ID '$EXPECTED_TEAM_ID'" "expected 10 uppercase alphanumeric characters." "pass a valid 10-character Apple Team ID via --team-id or OWO_TEAM_ID."
fi

command -v python3 >/dev/null 2>&1 || die "python3 not found" "python3 is required for plist and schema verification." "install python3 and ensure it is on PATH."

# Validate a plist XML file against Zone B1/B2 forbidden entitlements.
check_entitlements_xml() {
  local target_label="$1"
  local xml_file="$2"
  local zone="${3:-B1}"

  python3 - "$target_label" "$xml_file" "$zone" <<'PY'
import plistlib
import sys

label, source, zone = sys.argv[1], sys.argv[2], sys.argv[3]
raw = open(source, "rb").read().strip()
if not raw:
    if zone == "B1_SYSX":
        print(f"Error: missing required sandbox entitlements on Zone {zone} artifact '{label}'", file=sys.stderr)
        print("Cause: B1_SYSX system extensions must carry com.apple.security.app-sandbox == True.", file=sys.stderr)
        print("Fix: sign the .systemextension with its sandboxed allowlisted .entitlements plist.", file=sys.stderr)
        sys.exit(1)
    if zone == "B1_MACROS_HOST":
        print(f"Error: missing required OwOMacros entitlements on Zone {zone} artifact '{label}'", file=sys.stderr)
        print("Cause: OwO Macros.app requires com.apple.security.device.audio-input == True under Hardened Runtime.", file=sys.stderr)
        print("Fix: preserve or apply Packaging/OwOMacros.entitlements when signing OwO Macros.app.", file=sys.stderr)
        sys.exit(1)
    sys.exit(0)

# codesign -d --entitlements :- may emit a binary blob prefix before <?xml; slice to XML root.
xml_start = raw.find(b"<?xml")
if xml_start > 0:
    raw = raw[xml_start:]
elif xml_start < 0:
    plist_start = raw.find(b"<plist")
    if plist_start >= 0:
        raw = raw[plist_start:]
    else:
        print(f"Error: unreadable entitlements payload on '{label}'", file=sys.stderr)
        print("Cause: entitlements output is not valid XML plist data.", file=sys.stderr)
        print("Fix: re-sign the binary with a valid XML .entitlements plist.", file=sys.stderr)
        sys.exit(1)

try:
    entitlements = plistlib.loads(raw)
except Exception as exc:
    print(f"Error: malformed entitlements plist on '{label}'", file=sys.stderr)
    print(f"Cause: XML plist parse failed: {exc}", file=sys.stderr)
    print("Fix: repair the XML syntax of the entitlements plist.", file=sys.stderr)
    sys.exit(1)

if not isinstance(entitlements, dict):
    print(f"Error: invalid entitlements root type on '{label}'", file=sys.stderr)
    print("Cause: entitlements root must be a plist <dict>.", file=sys.stderr)
    print("Fix: replace the entitlements file with a top-level <dict>.", file=sys.stderr)
    sys.exit(1)

# Zone B1 binaries carry zero network entitlements and zero insecure code-signing/debug relaxations.
# Zone B1_SPEAK_HOST permits com.apple.developer.system-extension.install while remaining zero-network.
# Zone B1_SYSX (*.systemextension) requires App Sandbox and enforces a strict 6-key allowlist.
# Zone B2 (owo-ssh-bridge) still forbids server/JIT/debug/unrestricted-FS/system-extension entitlements.
common_forbidden = {
    "com.apple.security.network.server",
    "com.apple.security.cs.allow-jit",
    "com.apple.security.cs.allow-unsigned-executable-memory",
    "com.apple.security.cs.disable-executable-page-protection",
    "com.apple.security.cs.disable-library-validation",
    "com.apple.security.get-task-allow",
    "com.apple.security.files.all",
    "com.apple.security.temporary-exception.files.absolute-path.read-write",
    "com.apple.security.temporary-exception.sbpl",
    "com.apple.security.temporary-exception.files.absolute-path.read-only",
    "com.apple.security.temporary-exception.mach-lookup.global-name",
}

def has_unexpanded_var(val):
    if isinstance(val, str):
        return "$(" in val
    if isinstance(val, list):
        return any(has_unexpanded_var(item) for item in val)
    if isinstance(val, dict):
        return any(has_unexpanded_var(v) for v in val.values())
    return False

unexpanded = sorted(k for k, v in entitlements.items() if has_unexpanded_var(v))
if unexpanded:
    print(f"Error: unexpanded Xcode build variable in entitlements on '{label}'", file=sys.stderr)
    print(f"Cause: literal '$(' detected in entitlement key(s): {', '.join(unexpanded)}", file=sys.stderr)
    print("Fix: resolve build variables via Xcode/provisioning profile or preserve merged entitlements before re-signing.", file=sys.stderr)
    sys.exit(1)

if zone == "B1_SYSX":
    if entitlements.get("com.apple.security.app-sandbox") is not True:
        print(f"Error: missing required App Sandbox entitlement on Zone {zone} artifact '{label}'", file=sys.stderr)
        print("Cause: B1_SYSX system extensions require com.apple.security.app-sandbox == True.", file=sys.stderr)
        print("Fix: enable com.apple.security.app-sandbox in the .systemextension entitlements and re-sign.", file=sys.stderr)
        sys.exit(1)
    sysx_allowlist = {
        "com.apple.security.app-sandbox",
        "com.apple.security.application-groups",
        "com.apple.security.device.camera",
        "com.apple.application-identifier",
        "com.apple.developer.team-identifier",
        "com.apple.security.cs.hardened-runtime",
    }
    disallowed = sorted(k for k in entitlements if k not in sysx_allowlist)
    if disallowed:
        print(f"Error: non-allowlisted macOS entitlement(s) on Zone {zone} artifact '{label}'", file=sys.stderr)
        print(f"Cause: detected keys outside B1_SYSX allowlist: {', '.join(disallowed)}", file=sys.stderr)
        print("Fix: restrict the .systemextension entitlements strictly to the B1_SYSX allowlist and re-sign.", file=sys.stderr)
        sys.exit(1)
    sys.exit(0)

if zone == "B1_MACROS_HOST":
    if entitlements.get("com.apple.security.device.audio-input") is not True:
        print(f"Error: missing required audio-input entitlement on Zone {zone} artifact '{label}'", file=sys.stderr)
        print("Cause: OwO Macros.app requires com.apple.security.device.audio-input == True under Hardened Runtime.", file=sys.stderr)
        print("Fix: preserve or apply Packaging/OwOMacros.entitlements when signing OwO Macros.app.", file=sys.stderr)
        sys.exit(1)

if zone == "B1_SPEAK_HOST":
    forbidden = common_forbidden | {"com.apple.security.network.client"}
elif zone == "B2":
    forbidden = common_forbidden | {"com.apple.developer.system-extension.install"}
else:
    forbidden = common_forbidden | {
        "com.apple.security.network.client",
        "com.apple.developer.system-extension.install",
    }

def is_enabled(val):
    if isinstance(val, bool):
        return val
    if isinstance(val, (list, dict, str)):
        return len(val) > 0
    return bool(val)

violations = sorted(
    k for k, v in entitlements.items()
    if (k in forbidden or k.startswith("com.apple.security.temporary-exception.")) and is_enabled(v)
)
if violations:
    print(f"Error: forbidden macOS entitlement(s) on Zone {zone} artifact '{label}'", file=sys.stderr)
    print(f"Cause: detected disallowed entitlement keys: {', '.join(violations)}", file=sys.stderr)
    print("Fix: remove all network, JIT, debug, and unrestricted-FS entitlements and re-sign.", file=sys.stderr)
    sys.exit(1)
PY
}

# Scan a directory (or git-tracked repo files when target_dir is empty) for ADR-0002 path leaks.
check_adr0002_paths() {
  local target_dir="${1:-}"

  python3 - "$ROOT_DIR" "$target_dir" <<'PY'
import os
import re
import subprocess
import sys

root_dir, target_dir = sys.argv[1], sys.argv[2]

# Build forbidden tokens dynamically so this linter itself stays ADR-0002 clean.
forbidden_patterns = [
    ("personal home path", re.compile("/" + "Users/[A-Za-z0-9._-]+")),
    ("mounted volume path", re.compile("/" + "Volumes/[A-Za-z0-9._-]+")),
    ("hardcoded Homebrew arm64 prefix", re.compile("/" + "opt/" + "homebrew")),
    ("hardcoded Homebrew Intel Cellar prefix", re.compile("/" + "usr/local/Cellar")),
    ("hardcoded Linuxbrew prefix", re.compile("/" + "home/linuxbrew")),
    ("Tailscale CGNAT IP", re.compile(r"\b100\.(6[4-9]|[7-9][0-9]|1[01][0-9]|12[0-7])\.[0-9]{1,3}\.[0-9]{1,3}\b")),
]

files = []
if target_dir:
    if not os.path.isdir(target_dir):
        print(f"Error: scan directory '{target_dir}' does not exist", file=sys.stderr)
        print("Cause: invalid --scan-dir path.", file=sys.stderr)
        print("Fix: pass an existing directory path to --scan-dir.", file=sys.stderr)
        sys.exit(1)
    for base, _, names in os.walk(target_dir):
        for name in sorted(names):
            files.append(os.path.join(base, name))
else:
    if os.path.isdir(os.path.join(root_dir, ".git")) or os.path.isfile(os.path.join(root_dir, ".git")):
        out = subprocess.check_output(
            ["git", "-C", root_dir, "ls-files", "--cached", "--others", "--exclude-standard"],
            text=True,
        )
        for rel in out.splitlines():
            full = os.path.join(root_dir, rel)
            if os.path.isfile(full):
                files.append(full)
    else:
        for base, dirs, names in os.walk(root_dir):
            dirs[:] = [d for d in dirs if d != ".git"]
            for name in sorted(names):
                files.append(os.path.join(base, name))

skip_exts = {".ttf", ".otf", ".png", ".jpg", ".jpeg", ".icns", ".zip", ".gz", ".tar", ".dmg"}
hits = []
for path in files:
    if os.path.splitext(path)[1].lower() in skip_exts:
        continue
    try:
        data = open(path, "rb").read()
    except OSError:
        continue
    if b"\x00" in data[:4096]:
        continue
    try:
        text = data.decode("utf-8")
    except UnicodeDecodeError:
        continue
    for lineno, line in enumerate(text.splitlines(), 1):
        for label, pat in forbidden_patterns:
            if pat.search(line):
                rel = os.path.relpath(path, target_dir or root_dir)
                hits.append(f"{rel}:{lineno}: {label}")

if hits:
    print("Error: ADR-0002 path hygiene violation detected", file=sys.stderr)
    print("Cause: forbidden machine/personal/prefix path(s):\n  " + "\n  ".join(hits), file=sys.stderr)
    print("Fix: replace hardcoded paths with prefix-relative paths or Homebrew prefix/libexec/bin helpers.", file=sys.stderr)
    sys.exit(1)
PY
}

# Validate db-versions.json against owo_cli::lifecycle::read_db_versions_file expectations.
check_db_versions() {
  local path="$1"
  [ -f "$path" ] || die "db-versions file '$path' not found" "missing rollback version manifest." "commit db-versions.json at the repository root or pass --db-versions <path>."

  python3 - "$path" <<'PY'
import json
import os
import re
import sys

path = sys.argv[1]
max_bytes = 65536
size = os.path.getsize(path)
if size > max_bytes:
    print(f"Error: '{path}' exceeds owo rollback 64 KiB cap ({size} bytes)", file=sys.stderr)
    print("Cause: owo-cli rejects db-versions.json files larger than 65536 bytes.", file=sys.stderr)
    print("Fix: trim non-essential metadata from db-versions.json.", file=sys.stderr)
    sys.exit(1)

try:
    data = json.load(open(path, "r", encoding="utf-8"))
except Exception as exc:
    print(f"Error: invalid JSON in '{path}'", file=sys.stderr)
    print(f"Cause: {exc}", file=sys.stderr)
    print("Fix: fix JSON syntax errors and re-run jq empty.", file=sys.stderr)
    sys.exit(1)

if not isinstance(data, dict) or not data:
    print(f"Error: '{path}' must be a non-empty JSON object", file=sys.stderr)
    print("Cause: owo rollback expects a top-level map of database filename to record.", file=sys.stderr)
    print("Fix: key entries by database filename (e.g. owo.db, owo-log.db, ptyd.db, authd.db, buddy.db).", file=sys.stderr)
    sys.exit(1)

safe_re = re.compile(r"^[A-Za-z0-9._-]{1,128}$")
for db_name, rec in data.items():
    if db_name in (".", "..") or not safe_re.match(db_name):
        print(f"Error: unsafe database filename key '{db_name}' in '{path}'", file=sys.stderr)
        print("Cause: owo rollback rejects path separators and traversal tokens in db-versions.json keys.", file=sys.stderr)
        print("Fix: use bare database filenames matching [A-Za-z0-9._-]+.", file=sys.stderr)
        sys.exit(1)
    if not isinstance(rec, dict):
        print(f"Error: db-versions entry '{db_name}' must be a JSON object", file=sys.stderr)
        print("Cause: owo rollback deserializes each value as DbVersionRecord.", file=sys.stderr)
        print("Fix: provide an object containing user_version, pre_migration_backup, and updated_ts_ms.", file=sys.stderr)
        sys.exit(1)
    uv = rec.get("user_version")
    if type(uv) is not int or uv < 1 or uv > 0xFFFFFFFF:
        print(f"Error: invalid user_version for '{db_name}' in '{path}'", file=sys.stderr)
        print(f"Cause: expected u32 >= 1 matching SQLite header [60..64], got {uv!r}.", file=sys.stderr)
        print("Fix: set user_version to the database PRAGMA user_version integer.", file=sys.stderr)
        sys.exit(1)
    bak = rec.get("pre_migration_backup")
    if bak is not None and (not isinstance(bak, str) or bak in (".", "..") or not safe_re.match(bak)):
        print(f"Error: invalid pre_migration_backup for '{db_name}' in '{path}'", file=sys.stderr)
        print(f"Cause: expected null or safe filename, got {bak!r}.", file=sys.stderr)
        print("Fix: set pre_migration_backup to null or a bare .pre-v<N>.bak filename.", file=sys.stderr)
        sys.exit(1)
    ts = rec.get("updated_ts_ms")
    if ts is not None and (type(ts) is not int or ts < 0):
        print(f"Error: invalid updated_ts_ms for '{db_name}' in '{path}'", file=sys.stderr)
        print(f"Cause: expected unsigned integer milliseconds, got {ts!r}.", file=sys.stderr)
        print("Fix: set updated_ts_ms to a non-negative integer.", file=sys.stderr)
        sys.exit(1)
PY
}

# Verify Option A packaging isolation in Formula/owo-core.rb and Casks/owo-mux.rb.
check_option_a_separation() {
  python3 - "$ROOT_DIR" <<'PY'
import os
import sys

root = sys.argv[1]
core_path = os.path.join(root, "Formula", "owo-core.rb")
mux_path = os.path.join(root, "Casks", "owo-mux.rb")

if os.path.isfile(core_path):
    core_text = open(core_path, "r", encoding="utf-8").read()
    for forbidden in ("owo-buddy", "owo-buddyd", "buddy.db", "spec/buddies", "packs/biomes", "OwO Buddy.app"):
        if forbidden in core_text:
            print(f"Error: Option A violation in Formula/owo-core.rb ('{forbidden}')", file=sys.stderr)
            print("Cause: owo-core must ship 100% Boring with zero Fun assets or buddy daemon dependencies.", file=sys.stderr)
            print("Fix: move buddy binaries and packs to Formula/owo-buddy.rb or Casks/owo-buddy.rb.", file=sys.stderr)
            sys.exit(1)

if os.path.isfile(mux_path):
    mux_text = open(mux_path, "r", encoding="utf-8").read()
    for forbidden in ("owo-buddy", "OwO Buddy.app", "packs/biomes"):
        if forbidden in mux_text:
            print(f"Error: Option A violation in Casks/owo-mux.rb ('{forbidden}')", file=sys.stderr)
            print("Cause: OwO Mux must never require owo-buddy or Fun biome packs.", file=sys.stderr)
            print("Fix: remove Fun/buddy references from Casks/owo-mux.rb.", file=sys.stderr)
            sys.exit(1)
PY
}

# Verify Hardened Runtime (0x10000), canonical Identifier, non-adhoc TeamIdentifier,
# and unified Dev<->Prod anchor apple generic Designated Requirement on a signed Mach-O binary.
check_codesign_metadata() {
  local bin_path="$1"
  local allow_adhoc="$2"
  local expected_team="$3"

  python3 - "$bin_path" "$allow_adhoc" "$expected_team" <<'PY'
import re
import subprocess
import sys

bin_path, allow_adhoc_arg, expected_team = sys.argv[1], sys.argv[2], sys.argv[3]
allow_adhoc = allow_adhoc_arg == "1"

def fail(err, cause, fix):
    print(f"Error: {err}", file=sys.stderr)
    print(f"Cause: {cause}", file=sys.stderr)
    print(f"Fix: {fix}", file=sys.stderr)
    sys.exit(1)

if not allow_adhoc:
    verify_cmd = ["codesign", "--verify", "--deep", "--strict", "-v", bin_path]
else:
    verify_cmd = ["codesign", "--verify", "--strict", bin_path]
vr = subprocess.run(verify_cmd, capture_output=True, text=True)
if vr.returncode != 0:
    fail(
        f"code signature verification failed on '{bin_path}'",
        f"{' '.join(verify_cmd)} exited with status {vr.returncode}: {(vr.stderr or vr.stdout).strip()}",
        "sign inside-out with valid Developer ID, matching unified -r DR subject.OU, and verify with codesign --verify --deep --strict -v.",
    )

dv = subprocess.run(["codesign", "-dv", bin_path], capture_output=True, text=True)
if dv.returncode != 0:
    fail(
        f"unsigned or invalid code signature on '{bin_path}'",
        f"codesign -dv exited with status {dv.returncode}: {dv.stderr.strip() or dv.stdout.strip()}",
        "sign every release binary with Developer ID, --sign before --options runtime --timestamp, canonical -i, and unified -r DR.",
    )

meta = (dv.stderr or "") + "\n" + (dv.stdout or "")

ident_match = re.search(r"^Identifier=(.+)$", meta, re.M)
if not ident_match:
    fail(
        f"missing code signing Identifier on '{bin_path}'",
        "codesign -dv output did not contain an Identifier= line.",
        "re-sign with explicit --identifier dev.owo.* or dev.owo-workshop.*.",
    )
ident = ident_match.group(1).strip()
if not re.fullmatch(r"(dev\.owo\.|dev\.owo-workshop\.)[A-Za-z0-9._-]+", ident):
    fail(
        f"non-canonical code signing Identifier '{ident}' on '{bin_path}'",
        "release artifacts must carry canonical dev.owo.* or dev.owo-workshop.* identifiers.",
        "pass --identifier dev.owo.<name> (or dev.owo-workshop.<name>) to codesign.",
    )

flags_match = re.search(r"^CodeDirectory\b[^\n]*\bflags=0x([0-9a-fA-F]+)", meta, re.M)
if not flags_match:
    fail(
        f"missing CodeDirectory flags on '{bin_path}'",
        "codesign -dv output did not include a CodeDirectory flags=0x... field.",
        "re-sign with --sign before --options runtime --timestamp.",
    )
flags = int(flags_match.group(1), 16)
if (flags & 0x10000) == 0:
    fail(
        f"Hardened Runtime (0x10000) missing on '{bin_path}'",
        f"CodeDirectory flags=0x{flags:x} does not have the 0x10000 runtime bit set.",
        "place --sign BEFORE --options runtime --timestamp on every codesign call.",
    )

team_match = re.search(r"^TeamIdentifier=(.+)$", meta, re.M)
team_id = team_match.group(1).strip() if team_match else ""
sig_match = re.search(r"^Signature=(.+)$", meta, re.M)
sig_kind = sig_match.group(1).strip() if sig_match else ""

if not allow_adhoc:
    if (flags & 0x2) != 0 or sig_kind == "adhoc":
        fail(
            f"ad-hoc code signature rejected on release artifact '{bin_path}'",
            f"flags=0x{flags:x} / Signature={sig_kind or 'unknown'} indicates ad-hoc signing.",
            "sign release artifacts with an Apple Developer ID Application certificate.",
        )
    if not re.fullmatch(r"[A-Z0-9]{10}", team_id):
        fail(
            f"non-release TeamIdentifier '{team_id or 'missing'}' on '{bin_path}'",
            "release artifacts require a valid 10-character Apple TeamIdentifier (not 'not set').",
            "sign with Developer ID Application belonging to the OwO Apple Team ID.",
        )
    if expected_team and team_id != expected_team:
        fail(
            f"TeamIdentifier mismatch on '{bin_path}'",
            f"expected TeamIdentifier={expected_team}, got '{team_id}'.",
            "sign all release artifacts with the same Apple Developer ID Team.",
        )

dr = subprocess.run(["codesign", "-d", "-r", "-", bin_path], capture_output=True, text=True)
if dr.returncode != 0:
    fail(
        f"failed to read Designated Requirement on '{bin_path}'",
        f"codesign -d -r - exited with status {dr.returncode}: {dr.stderr.strip()}",
        "re-sign with the unified Dev<->Prod --requirements (-r) template.",
    )
dr_text = dr.stdout or ""
designated_lines = [
    line.strip() for line in dr_text.splitlines() if line.strip().startswith("designated =>")
]
if len(designated_lines) != 1:
    fail(
        f"missing or ambiguous Designated Requirement on '{bin_path}'",
        f"expected exactly one 'designated =>' line from codesign -d -r -, got {len(designated_lines)}.",
        "pass --requirements '=designated => ...' binding anchor apple generic and subject.OU.",
    )
designated = designated_lines[0]
if f'identifier "{ident}"' not in designated:
    fail(
        f"Designated Requirement identifier mismatch on '{bin_path}'",
        f"DR does not bind identifier \"{ident}\": {designated}",
        "pass the same canonical identifier to both --identifier and --requirements.",
    )
if "anchor apple generic" not in designated:
    fail(
        f"Designated Requirement missing 'anchor apple generic' on '{bin_path}'",
        f"DR output: {designated}",
        "stamp the unified Dev<->Prod DR binding anchor apple generic and certificate leaf[subject.OU].",
    )

required_oids = (
    ("Developer ID CA", "certificate 1[field.1.2.840.113635.100.6.2.6]"),
    ("Developer ID Application", "certificate leaf[field.1.2.840.113635.100.6.1.13]"),
    ("Apple WWDR CA", "certificate 1[field.1.2.840.113635.100.6.2.1]"),
    ("Apple Development", "certificate leaf[field.1.2.840.113635.100.6.1.2]"),
)
missing_oids = [f"{name} ({clause})" for name, clause in required_oids if clause not in designated]
if missing_oids:
    fail(
        f"Designated Requirement missing unified Dev<->Prod OID(s) on '{bin_path}'",
        f"missing {', '.join(missing_oids)} in DR: {designated}",
        "include both Developer ID (6.2.6/6.1.13) and Apple Development (6.2.1/6.1.2) OIDs in -r DR.",
    )

def extract_dr_subject_ou(dr_str):
    # Quote/comment-aware fail-closed lexer matching owo-core's extract_dr_subject_ou:
    # skips string literals and /* ... */ comments, rejects malformed or disagreeing clauses,
    # and requires at least one certificate leaf[subject.OU] binding.
    key = "subject.OU"
    n = len(dr_str)
    i = 0
    found = None
    saw_leaf = False

    while i < n:
        ch = dr_str[i]
        if ch == '"':
            i += 1
            closed = False
            while i < n:
                if dr_str[i] == "\\" and i + 1 < n:
                    i += 2
                    continue
                if dr_str[i] == '"':
                    i += 1
                    closed = True
                    break
                i += 1
            if not closed:
                return None
            continue
        if ch == "/" and i + 1 < n and dr_str[i + 1] == "*":
            close = dr_str.find("*/", i + 2)
            if close < 0:
                return None
            i = close + 2
            continue
        if dr_str.startswith(key, i):
            if i == 0 or dr_str[i - 1] != "[":
                return None
            after = i + len(key)
            if after >= n or dr_str[after] != "]":
                return None
            prefix = dr_str[: i - 1].rstrip()
            if re.search(r"\bcertificate\s+leaf$", prefix):
                saw_leaf = True
            j = after + 1
            while j < n and dr_str[j].isspace():
                j += 1
            if j >= n or dr_str[j] != "=":
                return None
            j += 1
            while j < n and dr_str[j].isspace():
                j += 1
            if j < n and dr_str[j] == '"':
                j += 1
                end = dr_str.find('"', j)
                if end < 0:
                    return None
                tok = dr_str[j:end]
                j = end + 1
            else:
                start = j
                while j < n and dr_str[j].isalnum():
                    j += 1
                tok = dr_str[start:j]
                if j < n and not (dr_str[j].isspace() or dr_str[j] == ")" or dr_str.startswith("/*", j)):
                    return None
            if not tok or not tok.isalnum():
                return None
            if found is not None and found != tok:
                return None
            found = tok
            i = j
            continue
        i += 1

    return found if saw_leaf else None

dr_ou = extract_dr_subject_ou(designated) or ""
if not re.fullmatch(r"[A-Z0-9]{10}", dr_ou):
    fail(
        f"Designated Requirement missing valid 10-char certificate leaf[subject.OU] Team ID on '{bin_path}'",
        f"parsed subject.OU={dr_ou!r} from DR: {designated}",
        "bind certificate leaf[subject.OU] = \"<TEAM_ID>\" in --requirements.",
    )
if not allow_adhoc and dr_ou != team_id:
    fail(
        f"Designated Requirement subject.OU mismatch on '{bin_path}'",
        f"DR binds subject.OU={dr_ou} but binary TeamIdentifier={team_id}.",
        "use the signing certificate's exact Team ID in --requirements.",
    )
if expected_team and dr_ou != expected_team:
    fail(
        f"Designated Requirement subject.OU does not match expected Team ID on '{bin_path}'",
        f"DR binds subject.OU={dr_ou}, expected {expected_team}.",
        "stamp --requirements with APPLE_TEAM_ID / OWO_TEAM_ID.",
    )
PY
}

# Inspect built Mach-O binaries, .app bundles, and plists under an artifact staging directory.
inspect_artifacts_dir() {
  local dir="$1"
  [ -d "$dir" ] || die "artifacts directory '$dir' does not exist" "invalid --artifacts path." "pass an existing staged artifacts directory."

  check_adr0002_paths "$dir"

  # 1. Check any standalone .entitlements or .plist files (skipping non-entitlement bundle metadata plists).
  while IFS= read -r -d '' plist_path; do
    case "$(basename "$plist_path")" in
      Info.plist|version.plist) continue ;;
    esac
    check_entitlements_xml "$plist_path" "$plist_path" "B1"
  done < <(find "$dir" -type f \( -name "*.entitlements" -o -name "*.plist" \) -print0)

  # 1b. Enforce zero legacy direct_socket_path/unix_path in staged owo-component.json manifests.
  python3 - "$dir" <<'PY'
import json
import os
import sys

for base, _, names in os.walk(sys.argv[1]):
    for name in sorted(names):
        if name != "owo-component.json" and not name.endswith(".json"):
            continue
        path = os.path.join(base, name)
        try:
            doc = json.load(open(path, "r", encoding="utf-8"))
        except Exception:
            continue
        if not isinstance(doc, dict) or "service_id" not in doc:
            continue
        for banned in ("direct_socket_path", "unix_path"):
            if banned in doc:
                print(f"Error: legacy socket field '{banned}' in '{path}'", file=sys.stderr)
                print("Cause: CHARTER.md §10.2 forbids side sockets; all services route over owod.sock.", file=sys.stderr)
                print(f"Fix: remove '{banned}' from '{path}'.", file=sys.stderr)
                sys.exit(1)
PY

  # 2. Inspect .app bundle roots (in release mode) and Mach-O binaries via file + codesign (macOS).
  command -v file >/dev/null 2>&1 || die "file not found" "cannot detect Mach-O binaries without file(1)." "ensure /usr/bin/file is on PATH."
  command -v codesign >/dev/null 2>&1 || die "codesign not found" "cannot inspect Mach-O entitlements without macOS codesign." "run --artifacts inspection on macOS."

  local bundles_inspected=0
  if [ "$ALLOW_ADHOC" -eq 0 ]; then
    while IFS= read -r -d '' app_bundle; do
      check_codesign_metadata "$app_bundle" "$ALLOW_ADHOC" "$EXPECTED_TEAM_ID"
      bundles_inspected=$((bundles_inspected + 1))
    done < <(find "$dir" -type d -name "*.app" -print0)
  fi

  local inspected=0
  TMP_ENT="$(mktemp)"

  while IFS= read -r -d '' bin_path; do
    local file_desc
    file_desc="$(file -b "$bin_path" 2>/dev/null || true)"
    [[ "$file_desc" == *"Mach-O"* ]] || continue
    local zone rc
    zone="B1"
    case "$bin_path" in
      *.systemextension/*)
        zone="B1_SYSX"
        ;;
      */"OwO Speak.app/Contents/MacOS/owo-speak"|"OwO Speak.app/Contents/MacOS/owo-speak")
        zone="B1_SPEAK_HOST"
        ;;
      */"OwO Macros.app/Contents/MacOS/owo-macrosd"|"OwO Macros.app/Contents/MacOS/owo-macrosd")
        zone="B1_MACROS_HOST"
        ;;
      */libexec/owo-ssh-bridge|libexec/owo-ssh-bridge|owo-ssh-bridge)
        zone="B2"
        ;;
    esac

    check_codesign_metadata "$bin_path" "$ALLOW_ADHOC" "$EXPECTED_TEAM_ID"

    : > "$TMP_ENT"
    set +e
    codesign -d --entitlements - --xml "$bin_path" >"$TMP_ENT" 2>/dev/null
    rc=$?
    set -e

    if [ "$rc" -ne 0 ]; then
      die "failed to extract entitlements from signed binary '$bin_path'" "codesign -d --entitlements - --xml exited with status $rc." "verify the binary signature with codesign --verify --deep --strict -v."
    fi

    if [ -s "$TMP_ENT" ] || [ "$zone" = "B1_SYSX" ] || [ "$zone" = "B1_MACROS_HOST" ]; then
      check_entitlements_xml "$bin_path" "$TMP_ENT" "$zone"
    fi
    inspected=$((inspected + 1))
  done < <(find "$dir" -type f -print0)

  echo "Inspected $inspected Mach-O binary/bundle executable(s) and $bundles_inspected .app bundle(s) under $dir (0 signature/entitlement violations)."
}

if [ "$MODE" = "targeted" ]; then
  if [ -n "$PLIST_FILE" ]; then
    [ -f "$PLIST_FILE" ] || die "plist file '$PLIST_FILE' not found" "invalid --plist path." "pass an existing XML .entitlements or .plist file."
    check_entitlements_xml "$PLIST_FILE" "$PLIST_FILE" "B1"
  fi
  if [ -n "$SCAN_DIR" ]; then
    check_adr0002_paths "$SCAN_DIR"
  fi
  if [ -n "$DB_VERSIONS_FILE" ]; then
    check_db_versions "$DB_VERSIONS_FILE"
  fi
  if [ -n "$VERIFY_TARGET" ]; then
    [ -e "$VERIFY_TARGET" ] || die "verify target '$VERIFY_TARGET' not found" "invalid --verify-target path." "pass an existing signed binary or bundle path."
    command -v codesign >/dev/null 2>&1 || die "codesign not found" "cannot verify code signature without macOS codesign." "run --verify-target on macOS."
    check_codesign_metadata "$VERIFY_TARGET" "$ALLOW_ADHOC" "$EXPECTED_TEAM_ID"
  fi
  if [ -n "$ARTIFACTS_DIR" ]; then
    inspect_artifacts_dir "$ARTIFACTS_DIR"
  fi
  exit 0
fi

# Default repo-wide lint mode.
check_adr0002_paths ""
check_option_a_separation
check_db_versions "$ROOT_DIR/db-versions.json"

while IFS= read -r -d '' repo_plist; do
  check_entitlements_xml "$repo_plist" "$repo_plist" "B1"
done < <(find "$ROOT_DIR" -maxdepth 3 -type f -name "*.entitlements" -print0)

echo "lint-entitlements: PASS (ADR-0002 clean, Option A verified, Zone B1 entitlements clean, db-versions.json valid)."
