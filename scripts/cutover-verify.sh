#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF'
Usage: scripts/cutover-verify.sh [OPTIONS]

Verifies live or sandboxed v1 -> v2 cutover state for The OwO Line v2:
  1. Runs `owo daemon install` (or `owo daemon install --dry-run` with --dry-run)
  2. Runs `owo doctor --strict` (with fail-closed read-only `owo doctor` v2.0 fallback)
  3. Confirms legacy v1 LaunchAgent (`dev.owo.control-ui.plist`), `ui.sock`, and
     stale non-`owod.sock` sockets are unloaded and removed
  4. Audits `$OWO_HOME` (`~/.owo/`) `0700` directory and `0600` DB/socket/key/manifest
     permissions with symlink rejection
  5. Exercises `owo rollback --dry-run` against `db-versions.json` and `.pre-v<N>.bak`
     snapshots in an isolated sandbox (plus live `$OWO_HOME` dry-run when present)

Options:
  --dry-run                    Run `owo daemon install --dry-run` (never writes LaunchAgents)
  --owo-home <dir>             Override OWO_HOME (default: ${OWO_HOME:-$HOME/.owo})
  --launch-agents-dir <dir>    Override LaunchAgents directory (default: $HOME/Library/LaunchAgents)
  --owo-bin <path>             Override `owo` executable (default: owo on PATH)
  --launchctl-bin <path|none>  Override `launchctl` executable, or `none` to skip launchd probe
  --db-versions <file>         Override canonical db-versions.json path
  -h, --help                   Show this help message
EOF
}

die() {
  printf 'Error: %s\n' "$1" >&2
  [ -n "${2:-}" ] && printf 'Cause: %s\n' "$2" >&2
  [ -n "${3:-}" ] && printf 'Fix: %s\n' "$3" >&2
  exit 1
}

ROOT_DIR=""
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

DRY_RUN=0
OWO_HOME_DIR="${OWO_HOME:-$HOME/.owo}"
LAUNCH_AGENTS_DIR="$HOME/Library/LaunchAgents"
OWO_BIN="owo"
LAUNCHCTL_BIN="launchctl"
DB_VERSIONS_FILE="$ROOT_DIR/db-versions.json"

while [ $# -gt 0 ]; do
  case "$1" in
    --dry-run)
      DRY_RUN=1
      shift
      ;;
    --owo-home)
      [ $# -ge 2 ] || die "--owo-home requires a directory argument" "missing value after --owo-home." "pass --owo-home <dir>."
      OWO_HOME_DIR="$2"
      shift 2
      ;;
    --launch-agents-dir)
      [ $# -ge 2 ] || die "--launch-agents-dir requires a directory argument" "missing value after --launch-agents-dir." "pass --launch-agents-dir <dir>."
      LAUNCH_AGENTS_DIR="$2"
      shift 2
      ;;
    --owo-bin)
      [ $# -ge 2 ] || die "--owo-bin requires a path argument" "missing value after --owo-bin." "pass --owo-bin <path>."
      OWO_BIN="$2"
      shift 2
      ;;
    --launchctl-bin)
      [ $# -ge 2 ] || die "--launchctl-bin requires a path or 'none'" "missing value after --launchctl-bin." "pass --launchctl-bin <path|none>."
      LAUNCHCTL_BIN="$2"
      shift 2
      ;;
    --db-versions)
      [ $# -ge 2 ] || die "--db-versions requires a file argument" "missing value after --db-versions." "pass --db-versions <file>."
      DB_VERSIONS_FILE="$2"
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

command -v python3 >/dev/null 2>&1 || die "python3 not found" "python3 is required for permission and rollback verification." "install python3 and ensure it is on PATH."
command -v "$OWO_BIN" >/dev/null 2>&1 || die "owo binary '$OWO_BIN' not found" "cannot verify daemon, doctor, or rollback without the owo CLI." "install owo-core or pass --owo-bin <path>."

TMP_DIR=""
TMP_DIR="$(mktemp -d)"
chmod 0700 "$TMP_DIR"
cleanup() {
  [ -n "${TMP_DIR:-}" ] && rm -rf "$TMP_DIR" || true
}
trap cleanup EXIT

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

check_json_ok() {
  local payload_file="$1"
  local require_dry_run="${2:-0}"
  local require_would_restore="${3:-0}"

  python3 - "$payload_file" "$require_dry_run" "$require_would_restore" <<'PY'
import json
import sys

path = sys.argv[1]
req_dry = sys.argv[2] == "1"
req_restore = sys.argv[3] == "1"

raw = open(path, "r", encoding="utf-8").read().strip()
if not raw:
    sys.exit(0 if not (req_dry or req_restore) else 1)

try:
    doc = json.loads(raw)
except Exception:
    sys.exit(0 if not (req_dry or req_restore) else 1)

if not isinstance(doc, dict):
    sys.exit(1)
if doc.get("ok") is not True:
    sys.exit(1)
if "failed_count" in doc and doc.get("failed_count") != 0:
    sys.exit(1)
if req_dry and doc.get("dry_run") is not True:
    sys.exit(1)
if req_restore:
    dbs = doc.get("databases")
    if not isinstance(dbs, list) or not dbs:
        sys.exit(1)
    matched = [
        e for e in dbs
        if isinstance(e, dict)
        and e.get("status") == "would_restore"
        and e.get("restored_version") == 1
    ]
    if not matched:
        sys.exit(1)
PY
}

echo "==> Running OwO Line v2 cutover verification (OWO_HOME=$OWO_HOME_DIR, dry_run=$DRY_RUN)"

# 1. Verify `owo daemon install` (or `--dry-run` in non-mutating mode).
install_out="$TMP_DIR/daemon-install.out"
install_err="$TMP_DIR/daemon-install.err"
install_args=("daemon" "install")
if [ "$DRY_RUN" -eq 1 ]; then
  install_args+=("--dry-run")
fi

if OWO_HOME="$OWO_HOME_DIR" "$OWO_BIN" "${install_args[@]}" >"$install_out" 2>"$install_err"; then
  pass "owo ${install_args[*]} succeeded"
else
  fail "owo ${install_args[*]} failed ($(tr '\n' ' ' < "$install_err"))"
fi

# 2. Verify `owo doctor --strict` (falling back to strict read-only `owo doctor` only on v2.0 usage mismatch).
doctor_out="$TMP_DIR/doctor.out"
doctor_err="$TMP_DIR/doctor.err"
set +e
OWO_HOME="$OWO_HOME_DIR" "$OWO_BIN" doctor --strict >"$doctor_out" 2>"$doctor_err"
doctor_rc=$?
set -e

if [ "$doctor_rc" -eq 0 ]; then
  if check_json_ok "$doctor_out" 0 0; then
    pass "owo doctor --strict passed"
  else
    fail "owo doctor --strict exited 0 but reported ok != true"
  fi
elif grep -Fq "usage: owo doctor [--fix]" "$doctor_err" "$doctor_out"; then
  # owo-cli v2.0 read-only `owo doctor` fails closed on any failing check without accepting `--strict`.
  set +e
  OWO_HOME="$OWO_HOME_DIR" "$OWO_BIN" doctor >"$doctor_out" 2>"$doctor_err"
  doctor_rc=$?
  set -e
  if [ "$doctor_rc" -eq 0 ] && check_json_ok "$doctor_out" 0 0; then
    pass "owo doctor (v2.0 strict read-only mode) passed"
  else
    fail "owo doctor failed ($(tr '\n' ' ' < "$doctor_err"))"
  fi
else
  fail "owo doctor --strict failed ($(tr '\n' ' ' < "$doctor_err"))"
fi

# 3. Verify legacy v1 LaunchAgent (`dev.owo.control-ui.plist`) is removed and unloaded.
legacy_plist="$LAUNCH_AGENTS_DIR/dev.owo.control-ui.plist"
if [ ! -e "$legacy_plist" ] && [ ! -L "$legacy_plist" ]; then
  pass "legacy LaunchAgent plist absent: $legacy_plist"
else
  fail "legacy LaunchAgent plist still exists: $legacy_plist (bootout and delete before cutover)"
fi

if [ "$LAUNCHCTL_BIN" != "none" ] && command -v "$LAUNCHCTL_BIN" >/dev/null 2>&1; then
  uid_num=""
  uid_num="$(id -u)"
  if "$LAUNCHCTL_BIN" print "gui/${uid_num}/dev.owo.control-ui" >/dev/null 2>&1; then
    fail "legacy launchd service gui/${uid_num}/dev.owo.control-ui is still loaded"
  else
    pass "legacy launchd service gui/${uid_num}/dev.owo.control-ui is unloaded"
  fi
else
  pass "launchctl probe skipped (--launchctl-bin none or launchctl unavailable)"
fi

# 4. Audit legacy sockets (`ui.sock`, stale v1 sockets) and strict 0700/0600 `$OWO_HOME` permissions.
audit_err="$TMP_DIR/audit.err"
if python3 - "$OWO_HOME_DIR" >"$TMP_DIR/audit.out" 2>"$audit_err" <<'PY'
import os
import stat
import sys

owo_home = sys.argv[1]
errors = []

if not os.path.lexists(owo_home):
    errors.append(f"OWO_HOME does not exist: {owo_home}")
else:
    st = os.lstat(owo_home)
    if stat.S_ISLNK(st.st_mode):
        errors.append(f"OWO_HOME must not be a symlink: {owo_home}")
    elif not stat.S_ISDIR(st.st_mode):
        errors.append(f"OWO_HOME is not a directory: {owo_home}")
    else:
        if st.st_uid != os.geteuid():
            errors.append(f"OWO_HOME owned by uid {st.st_uid}, expected {os.geteuid()}: {owo_home}")
        mode = stat.S_IMODE(st.st_mode)
        if mode != 0o700:
            errors.append(f"OWO_HOME mode is {mode:04o}, expected 0700: {owo_home}")

required_dirs = [
    "global",
    "global/db",
    "global/components",
    "global/captures",
    "global/run",
    "global/releases",
    "products",
]

for rel in required_dirs:
    path = os.path.join(owo_home, rel)
    if not os.path.lexists(path):
        errors.append(f"required v2 directory missing: {path}")
        continue
    st = os.lstat(path)
    if stat.S_ISLNK(st.st_mode):
        errors.append(f"required v2 directory must not be a symlink: {path}")
    elif not stat.S_ISDIR(st.st_mode):
        errors.append(f"expected directory at {path}")
    else:
        mode = stat.S_IMODE(st.st_mode)
        if mode != 0o700:
            errors.append(f"directory mode is {mode:04o}, expected 0700: {path}")

# Optional buddy root must also be 0700 when installed.
buddy_dir = os.path.join(owo_home, "buddy")
if os.path.lexists(buddy_dir):
    st = os.lstat(buddy_dir)
    if stat.S_ISLNK(st.st_mode) or not stat.S_ISDIR(st.st_mode):
        errors.append(f"buddy root must be a non-symlink directory: {buddy_dir}")
    elif stat.S_IMODE(st.st_mode) != 0o700:
        errors.append(f"buddy directory mode is {stat.S_IMODE(st.st_mode):04o}, expected 0700: {buddy_dir}")

allowed_sock = os.path.normpath(os.path.join(owo_home, "global", "run", "owod.sock"))
sensitive_suffixes = (
    ".db",
    ".db-wal",
    ".db-shm",
    ".sock",
    ".key",
    ".pem",
    ".p12",
    ".secret",
    ".token",
    ".owoe",
)

def is_sensitive_file(name):
    if name == "db-versions.json":
        return True
    if ".pre-v" in name and name.endswith(".bak"):
        return True
    return name.endswith(sensitive_suffixes)

# Scan v2 runtime roots plus top-level OWO_HOME for legacy sockets and permission drift.
if os.path.isdir(owo_home) and not os.path.islink(owo_home):
    # Top-level scan catches legacy `$OWO_HOME/ui.sock` or stray sockets without walking non-runtime harness dirs.
    for entry in sorted(os.listdir(owo_home)):
        full = os.path.normpath(os.path.join(owo_home, entry))
        st = os.lstat(full)
        if entry == "ui.sock" or entry.endswith(".sock") or stat.S_ISSOCK(st.st_mode):
            errors.append(f"legacy or stray socket at OWO_HOME root: {full}")

    for root_name in ("global", "products", "buddy"):
        root_path = os.path.join(owo_home, root_name)
        if not os.path.isdir(root_path) or os.path.islink(root_path):
            continue
        for base, dirs, files in os.walk(root_path, followlinks=False):
            rel_base = os.path.relpath(base, owo_home)
            # Check strict 0700 on runtime directories (excluding read-only pack assets under buddy/global|products).
            in_buddy_packs = rel_base.startswith("buddy/global") or rel_base.startswith("buddy/products")
            if not in_buddy_packs:
                bst = os.lstat(base)
                if stat.S_IMODE(bst.st_mode) != 0o700:
                    errors.append(f"runtime directory mode is {stat.S_IMODE(bst.st_mode):04o}, expected 0700: {base}")

            # Reject unexpected symlinks among subdirectories (except global/releases/{current,previous}).
            kept_dirs = []
            for d in sorted(dirs):
                dpath = os.path.join(base, d)
                rel_d = os.path.relpath(dpath, owo_home)
                dst = os.lstat(dpath)
                if stat.S_ISLNK(dst.st_mode):
                    if rel_d not in ("global/releases/current", "global/releases/previous"):
                        errors.append(f"unexpected symlink directory under OWO_HOME: {dpath}")
                    continue
                kept_dirs.append(d)
            dirs[:] = kept_dirs

            for fname in sorted(files):
                fpath = os.path.normpath(os.path.join(base, fname))
                fst = os.lstat(fpath)
                is_sock = stat.S_ISSOCK(fst.st_mode) or fname.endswith(".sock")

                if fname == "ui.sock":
                    errors.append(f"legacy v1 ui.sock still present: {fpath}")
                    continue

                if is_sock and fpath != allowed_sock:
                    errors.append(f"stale or side socket forbidden under CHARTER §10.2: {fpath}")
                    continue

                if is_sock or is_sensitive_file(fname):
                    if stat.S_ISLNK(fst.st_mode):
                        errors.append(f"sensitive runtime file must not be a symlink: {fpath}")
                        continue
                    if fpath == allowed_sock and not stat.S_ISSOCK(fst.st_mode):
                        errors.append(f"owod.sock must be a Unix domain socket: {fpath}")
                        continue
                    mode = stat.S_IMODE(fst.st_mode)
                    if mode != 0o600:
                        errors.append(f"sensitive file mode is {mode:04o}, expected 0600: {fpath}")

if errors:
    for err in errors:
        print(err, file=sys.stderr)
    sys.exit(1)
PY
then
  pass "zero ui.sock / stale v1 sockets and strict 0700/0600 permissions under $OWO_HOME_DIR"
else
  while IFS= read -r line; do
    [ -n "$line" ] && fail "$line"
  done < "$audit_err"
fi

# 5. Validate canonical db-versions.json and exercise `owo rollback --dry-run` against `.pre-v<N>.bak`.
if [ -f "$ROOT_DIR/scripts/lint-entitlements.sh" ]; then
  if bash "$ROOT_DIR/scripts/lint-entitlements.sh" --db-versions "$DB_VERSIONS_FILE" >/dev/null 2>&1; then
    pass "canonical db-versions.json valid: $DB_VERSIONS_FILE"
  else
    fail "canonical db-versions.json failed schema validation: $DB_VERSIONS_FILE"
  fi
fi

if [ -f "$OWO_HOME_DIR/global/db/db-versions.json" ] && [ -f "$ROOT_DIR/scripts/lint-entitlements.sh" ]; then
  if bash "$ROOT_DIR/scripts/lint-entitlements.sh" --db-versions "$OWO_HOME_DIR/global/db/db-versions.json" >/dev/null 2>&1; then
    pass "host global/db/db-versions.json valid"
  else
    fail "host global/db/db-versions.json failed schema validation"
  fi
fi

rb_sandbox="$TMP_DIR/rb-sandbox"
mkdir -p "$rb_sandbox"
chmod 0700 "$rb_sandbox"

python3 - "$rb_sandbox" <<'PY'
import json
import os
import struct
import sys

sb = sys.argv[1]

def write_sqlite_stub(path, user_version):
    hdr = bytearray(100)
    hdr[:16] = b"SQLite format 3\x00"
    struct.pack_into(">I", hdr, 60, user_version)
    with open(path, "wb") as f:
        f.write(hdr)
    os.chmod(path, 0o600)

write_sqlite_stub(os.path.join(sb, "owo.db"), 2)
write_sqlite_stub(os.path.join(sb, "owo.db.pre-v2.bak"), 1)
ledger = {
    "owo.db": {
        "user_version": 1,
        "pre_migration_backup": "owo.db.pre-v2.bak",
        "updated_ts_ms": 0,
    }
}
ver_path = os.path.join(sb, "db-versions.json")
with open(ver_path, "w", encoding="utf-8") as f:
    json.dump(ledger, f)
os.chmod(ver_path, 0o600)
PY

rb_out="$TMP_DIR/rollback-sandbox.out"
rb_err="$TMP_DIR/rollback-sandbox.err"
if OWO_HOME="$OWO_HOME_DIR" "$OWO_BIN" rollback --db-dir "$rb_sandbox" --dry-run >"$rb_out" 2>"$rb_err"; then
  if check_json_ok "$rb_out" 1 1 && python3 - "$rb_sandbox/owo.db" <<'PY'
import struct, sys
with open(sys.argv[1], "rb") as f:
    hdr = f.read(100)
assert struct.unpack(">I", hdr[60:64])[0] == 2
PY
  then
    pass "owo rollback --dry-run validated .pre-v<N>.bak snapshot without mutating DB"
  else
    fail "owo rollback --dry-run output did not confirm non-mutating would_restore plan"
  fi
else
  fail "owo rollback --db-dir <sandbox> --dry-run failed ($(tr '\n' ' ' < "$rb_err"))"
fi

if [ -f "$OWO_HOME_DIR/global/db/db-versions.json" ]; then
  host_rb_out="$TMP_DIR/rollback-host.out"
  host_rb_err="$TMP_DIR/rollback-host.err"
  if OWO_HOME="$OWO_HOME_DIR" "$OWO_BIN" rollback --dry-run >"$host_rb_out" 2>"$host_rb_err"; then
    if check_json_ok "$host_rb_out" 1 0; then
      pass "owo rollback --dry-run succeeded against host OWO_HOME"
    else
      fail "owo rollback --dry-run against host OWO_HOME reported ok != true or dry_run != true"
    fi
  else
    fail "owo rollback --dry-run failed against host OWO_HOME ($(tr '\n' ' ' < "$host_rb_err"))"
  fi
fi

echo "==> Cutover verification results: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
