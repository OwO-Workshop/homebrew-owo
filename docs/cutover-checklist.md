# The OwO Line v2 — Live `mbp` Cutover, v1 Cleanup & Canonical Rename Checklist

Operational runbook for cutting `mbp` over from v1 to The OwO Line v2 (`aarch64-apple-darwin`), validating offline rollback, retiring legacy v1 repositories, and renaming `*-v2` repositories to their canonical names.

> **Safety & Hygiene (`ADR-0002`):** Never commit personal usernames, home directory paths, volume paths, hardcoded package-manager prefixes, Tailscale IPs, or secrets into tracked files. Always use `$OWO_HOME` (`~/.owo/`), `$HOME`, and Homebrew `prefix`/`libexec`/`bin` helpers.

---

## 0. Pre-Flight Gates & Backup (Mandatory Before Any Host Change)

Complete every check before stopping v1 or modifying live LaunchAgents on `mbp`:

1. **Cross-repo readiness:** Confirm all Phase 0–3 and Wave 4–5 CI gates and the 1,000-cycle soak on `mini` are green across:
   - `OwO-Workshop/owo-core`
   - `OwO-Workshop/owo-speak`
   - `OwO-Workshop/owo-macros`
   - `OwO-Workshop/homebrew-owo`
   - Note: `OwO-Workshop/owo-hardware` is paused post-MVP and is excluded from the MVP release/tap cutover.
2. **Release provenance & signing check:** For the target `v2.0.0` release tag, verify `SHA256SUMS.txt`, keyless SLSA `.sigstore.json` bundles (`cosign verify-blob`), notarization/stapling (`codesign --verify --deep --strict -v`, `xcrun stapler validate`), and Zone B1 entitlements (`bash scripts/lint-entitlements.sh`).
3. **Host backup on `mbp`:** Create a private (`0700`) timestamped pre-cutover backup before touching any v1 runtime files:
   ```bash
   BACKUP_DIR="$HOME/owo-v1-backup-$(date +%Y%m%d-%H%M%S)"
   install -d -m 0700 "$BACKUP_DIR"
   [ -d "$HOME/.owo" ] && tar -C "$HOME" -czf "$BACKUP_DIR/owo-home-v1.tar.gz" .owo
   ls "$HOME/Library/LaunchAgents"/dev.owo.*.plist >/dev/null 2>&1 && \
     cp -p "$HOME/Library/LaunchAgents"/dev.owo.*.plist "$BACKUP_DIR/" || true
   chmod 0600 "$BACKUP_DIR"/* 2>/dev/null || true
   ```
4. **Preserve developer harness tooling:** Do **not** delete `$OWO_HOME/harness`, local machine environment files, or local credential directories under `$OWO_HOME` during v1 runtime cleanup. Only remove legacy v1 daemons, sockets, LaunchAgents, and obsolete v1 runtime databases.
5. **Dry-run verifier sanity check:** Confirm the cutover verifier runs cleanly in non-mutating mode before switching live services:
   ```bash
   bash scripts/cutover-verify.sh --dry-run
   ```

---

## 1. Live `mbp` Cutover Procedure

### 1.1 Stop and remove legacy v1 LaunchAgents, packages, and sockets
1. Unload and delete legacy v1 `launchd` agents:
   ```bash
   UID_NUM="$(id -u)"
   launchctl bootout "gui/${UID_NUM}/dev.owo.control-ui" 2>/dev/null || true
   rm -f "$HOME/Library/LaunchAgents/dev.owo.control-ui.plist"
   ```
2. Stop and uninstall legacy v1 Homebrew formulae/casks (adjust list to match `brew list | grep owo`):
   ```bash
   brew services list | grep owo || true
   brew list --formula | grep '^owo' || true
   brew list --cask | grep '^owo' || true
   # Stop and uninstall any v1 formulas/casks before tapping owo-workshop/owo.
   ```
3. Remove legacy v1 sockets (`ui.sock` and any stale side sockets under `$OWO_HOME`):
   ```bash
   find "${OWO_HOME:-$HOME/.owo}" -maxdepth 3 \( -name "ui.sock" -o -name "*.sock" \) -ls
   # Remove stale v1 sockets (never delete active v2 global/run/owod.sock once started).
   ```

### 1.2 Install v2 Option A packages from `homebrew-owo`
1. Tap and install the 100% Boring base (`owo-core`), optional Fun companion (`owo-buddy`), and native Apple Silicon casks:
   ```bash
   brew tap owo-workshop/owo
   brew install owo-workshop/owo/owo-core
   # Optional Option A Fun plugin (skip on 100% Boring hosts):
   # brew install owo-workshop/owo/owo-buddy
   brew install --cask owo-workshop/owo/owo-mux
   brew install --cask owo-workshop/owo/owo-speak
   brew install --cask owo-workshop/owo/owo-macros
   ```
2. Install the canonical `dev.owo.owod` LaunchAgent, migrate/heal `$OWO_HOME` permissions, and start `owod`:
   ```bash
   owo daemon install
   owo doctor --fix
   owo daemon start
   ```

### 1.3 Run automated cutover verification gate
Run the verification script on live `mbp`:
```bash
bash scripts/cutover-verify.sh
```

`scripts/cutover-verify.sh` enforces five fail-closed gates:
1. **`owo daemon install`** completes cleanly (and removes `dev.owo.control-ui.plist` if present).
2. **`owo doctor --strict`** (with automatic fail-closed fallback to strict read-only `owo doctor` on v2.0 `owo-cli`) reports `"ok": true` and `failed_count == 0`.
3. **Legacy v1 artifacts absent:** `~/Library/LaunchAgents/dev.owo.control-ui.plist` is deleted, `gui/<uid>/dev.owo.control-ui` is unloaded in `launchctl`, and zero `ui.sock` or non-`owod.sock` side sockets exist under `$OWO_HOME`.
4. **Strict `$OWO_HOME` permissions:** `$OWO_HOME`, required v2 runtime directories (`global`, `global/db`, `global/components`, `global/captures`, `global/run`, `global/releases`, `products`, and optional `buddy`), and non-asset runtime subdirs are `0700` and non-symlink; SQLite DBs (`*.db`, `*.db-wal`, `*.db-shm`, `*.pre-v<N>.bak`), `owod.sock`, key files (`*.key`, `*.pem`, `*.p12`, `*.secret`, `*.token`, `*.owoe`), and `db-versions.json` are `0600` and non-symlink.
5. **`owo rollback --dry-run`** validates `db-versions.json` and SQLite header bytes `[60..64]` against `.pre-v<N>.bak` snapshots in an isolated sandbox without mutating live DBs, plus runs `owo rollback --dry-run` against host `$OWO_HOME` when `global/db/db-versions.json` is present.

### 1.4 Live smoke checks
```bash
owo daemon status
owo doctor
owo health
# Verify native surfaces launch cleanly over owod.sock:
# open -a "OwO Mux"
# open -a "OwO Speak"
# open -a "OwO Macros"
```

---

## 2. Offline Rollback Drill & Abort Gates

### Abort Triggers (Stop Cutover Immediately)
Abort and roll back if **any** of the following occur:
- `bash scripts/cutover-verify.sh` exits non-zero on any gate.
- `owo doctor` reports ownership/permission tampering, missing required directories, or unhealthy `owod.sock`.
- `dev.owo.control-ui.plist` remains loaded or any side socket (`ui.sock`, etc.) reappears.
- Live smoke checks (`owo health`, `OwO Mux`, `OwO Speak`, `OwO Macros`) fail to connect over `owod.sock`.

### Offline Rollback Verification & Recovery Procedure
`owo rollback` is intentionally **offline** (zero `owod.sock` or `rusqlite` dependency) and refuses to mutate disk while `owod` is listening:

1. **Dry-run plan (safe while `owod` is running):**
   ```bash
   owo rollback --dry-run
   ```
   Confirm `db-versions.json` and any `.pre-v<N>.bak` snapshots report `"ok": true` and `"dry_run": true`.
2. **Execute offline rollback (when rolling back a release or DB migration):**
   ```bash
   owo daemon stop
   owo rollback --dry-run
   owo rollback                 # or: owo rollback --to-release <previous-release-id>
   owo daemon start
   owo doctor
   ```
3. **Full cutover abort back to v1 pre-flight archive (if v2 cannot run on `mbp`):**
   ```bash
   owo daemon stop
   # Restore $BACKUP_DIR/owo-home-v1.tar.gz and legacy LaunchAgent plists only after verifying
   # current dev harness files under $OWO_HOME are preserved.
   ```

---

## 3. v1 Repository Archival & Deletion Checklist (Human-Gated)

> **Hard Gate:** Do **not** archive or delete any v1 repository until Section 1 (`scripts/cutover-verify.sh` + live smoke checks) and Section 2 (rollback drill) have passed on live `mbp` and remained stable through the soak window.

### 3.1 Mirror backup before archival/deletion
Create offline `--mirror` git backups of every repository slated for archival/deletion:
```bash
ARCHIVE_DIR="$HOME/owo-v1-repo-mirrors-$(date +%Y%m%d)"
install -d -m 0700 "$ARCHIVE_DIR"
for repo in owo-spec owo-control owo-mux owo-speak owo-hardware owo-macros homebrew-owo owo-spec-v2 owo-control-v2 owo-mux-v2; do
  git clone --mirror "https://github.com/OwO-Workshop/${repo}.git" "$ARCHIVE_DIR/${repo}.git"
done
```

### 3.2 Repository disposition matrix

| Repository | Disposition | Notes |
| --- | --- | --- |
| `OwO-Workshop/owo-spec` | Archive -> Delete | Replaced by `owo-core` (`crates/owo-ctl`, `spec/`) |
| `OwO-Workshop/owo-control` | Archive -> Delete | Replaced by `owo-core` (`crates/owod`, `crates/owo-cli`, daemons) |
| `OwO-Workshop/owo-mux` | Archive -> Delete | Replaced by `owo-core` (`crates/owo-mux`) |
| `OwO-Workshop/owo-speak` | Archive -> Delete | Frees canonical name for `owo-speak` |
| `OwO-Workshop/owo-hardware` | Archive -> Delete | Frees canonical name (`owo-hardware` is paused post-MVP) |
| `OwO-Workshop/owo-macros` | Archive -> Delete | Frees canonical name for `owo-macros` |
| `OwO-Workshop/homebrew-owo` (v1) | **Rename -> `homebrew-owo-v1` & Archive (Not Deleted)** | Renamed to `OwO-Workshop/homebrew-owo-v1` and archived (not deleted) to preserve v1 release history while freeing `homebrew-owo` |
| `OwO-Workshop/owo-spec-v2` | Delete | Empty placeholder superseded by `owo-core` monorepo |
| `OwO-Workshop/owo-control-v2` | Delete | Empty placeholder superseded by `owo-core` monorepo |
| `OwO-Workshop/owo-mux-v2` | Delete | Empty placeholder superseded by `owo-core` monorepo |
| `OwO-Workshop/owo-harness` | **Keep** | Preserved in-place for rolling harness sync (`owo-harness-v2` reconciled before retiring) |
| `owo-engine`, `owo-maker`, `owo-pixel`, `owo-print`, `owo-room`, `owo-site` | **Keep (Parked)** | Parked for post-v2 re-integration via `owo-component.json` |

### 3.3 Archive, rename v1 tap, then delete remaining v1 repos (requires explicit human approval)
1. **Rename v1 tap and archive (preserved — never deleted):**
   ```bash
   gh repo rename homebrew-owo-v1 -R OwO-Workshop/homebrew-owo --yes
   gh repo archive OwO-Workshop/homebrew-owo-v1 --yes
   ```
2. **Archive remaining v1 repos (reversible):**
   ```bash
   for repo in owo-spec owo-control owo-mux owo-speak owo-hardware owo-macros; do
     gh repo archive "OwO-Workshop/${repo}" --yes
   done
   ```
3. **Delete archived non-tap v1 repos and empty placeholders (irreversible — run only immediately before Section 4 rename to free canonical names):**
   ```bash
   # Requires delete_repo scope (`gh auth refresh -s delete_repo`) and explicit human sign-off.
   # Note: OwO-Workshop/homebrew-owo-v1 is archived and NOT deleted.
   for repo in owo-spec owo-control owo-mux owo-speak owo-hardware owo-macros owo-spec-v2 owo-control-v2 owo-mux-v2; do
     gh repo delete "OwO-Workshop/${repo}" --yes
   done
   ```

---

## 4. Canonical `*-v2` -> `owo-*` Repository Rename Checklist

### 4.1 Pre-rename rollback gate
- Confirm no GitHub Actions release workflows are in flight across any `*-v2` repository.
- Confirm target canonical names (`owo-core`, `owo-speak`, `owo-macros`, `owo-hardware`, `homebrew-owo`) are free in `OwO-Workshop`.
- Note current git SHAs and release tags for every `*-v2` repo so any rename issue can be reversed via `gh repo rename`.

### 4.2 Execute canonical renames
```bash
gh repo rename owo-core     -R OwO-Workshop/owo-core-v2     --yes
gh repo rename owo-speak    -R OwO-Workshop/owo-speak-v2    --yes
gh repo rename owo-macros   -R OwO-Workshop/owo-macros-v2   --yes
gh repo rename owo-hardware -R OwO-Workshop/owo-hardware-v2 --yes
gh repo rename homebrew-owo -R OwO-Workshop/homebrew-owo-v2 --yes
```

| Old `*-v2` Repo | Canonical Repo | Status |
| --- | --- | --- |
| `OwO-Workshop/owo-core-v2` | `OwO-Workshop/owo-core` | Active (MVP) |
| `OwO-Workshop/owo-speak-v2` | `OwO-Workshop/owo-speak` | Active (MVP) |
| `OwO-Workshop/owo-macros-v2` | `OwO-Workshop/owo-macros` | Active (MVP) |
| `OwO-Workshop/owo-hardware-v2` | `OwO-Workshop/owo-hardware` | Paused post-MVP |
| `OwO-Workshop/homebrew-owo-v2` | `OwO-Workshop/homebrew-owo` | Active (MVP; v1 archived as `homebrew-owo-v1`) |

### 4.3 Post-rename URL, tap, workflow & manifest updates
Update every `-v2` reference in a single PR on `OwO-Workshop/homebrew-owo` (and matching cross-repo workflow/doc PRs):

1. **Formulae (`Formula/`):**
   - `Formula/owo-core.rb`: update `homepage` (`owo-core-v2` -> `owo-core`) and `url` (`homebrew-owo-v2` -> `homebrew-owo`).
   - `Formula/owo-buddy.rb`: update `homepage`, `url`, and `depends_on "owo-workshop/owo-v2/owo-core"` -> `depends_on "owo-workshop/owo/owo-core"`.
2. **Casks (`Casks/`):**
   - `Casks/owo-mux.rb`: update `url`, `verified:`, and `homepage` (`owo-core-v2` -> `owo-core`, `homebrew-owo-v2` -> `homebrew-owo`).
   - `Casks/owo-speak.rb`: update `url`, `verified:`, and `homepage` (`owo-speak-v2` -> `owo-speak`, `homebrew-owo-v2` -> `homebrew-owo`).
   - `Casks/owo-macros.rb`: update `url`, `verified:`, and `homepage` (`owo-macros-v2` -> `owo-macros`, `homebrew-owo-v2` -> `homebrew-owo`).
3. **Tap CI, docs & tests:**
   - `.github/workflows/release.yml`: update `TAP_LINK` (`homebrew-owo`), `brew trust owo-workshop/owo`, `brew audit --strict --tap=owo-workshop/owo`, and `clone_repo` slugs/staging directories (`owo-core`, `owo-speak`, `owo-macros`).
   - `AGENTS.md`, `README.md`, `scripts/test-tap.sh`: update tap title/banners from `homebrew-owo-v2` to `homebrew-owo`.
4. **Component manifests & release metadata:**
   - Confirm every `owo-component.json` uses prefix-relative paths (`ADR-0002`) with zero `-v2` repo URLs, and confirm `db-versions.json` remains unchanged and valid.
5. **Local remotes and Homebrew tap on `mbp` and `mini`:**
   ```bash
   # In each renamed checkout:
   git remote set-url origin "https://github.com/OwO-Workshop/<canonical-repo>.git"
   git fetch origin

   # Switch Homebrew tap from owo-v2 to canonical owo:
   brew untap owo-workshop/owo-v2
   brew tap owo-workshop/owo
   ```

### 4.4 Post-rename verification gate
Run all tap and host checks after the rename PR lands:
```bash
bash scripts/lint-entitlements.sh
bash scripts/test-tap.sh
brew style Formula/ Casks/
brew audit --strict --tap=owo-workshop/owo
bash scripts/cutover-verify.sh --dry-run
```
