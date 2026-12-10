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
VERIFY_CASK_BUNDLE="0"
VERIFY_FORMULA_ARCHIVE="0"
TEAM_ID=""
MOUNT_DIR=""
EXTRACT_DIR=""

cleanup() {
  if [ -n "${MOUNT_DIR:-}" ] && [ -d "$MOUNT_DIR" ]; then
    hdiutil detach -force "$MOUNT_DIR" >/dev/null 2>&1 || true
  fi
  if [ -n "${EXTRACT_DIR:-}" ] && [ -e "$EXTRACT_DIR" ]; then
    chmod -R u+w -- "$EXTRACT_DIR" 2>/dev/null || true
    rm -rf -- "$EXTRACT_DIR" 2>/dev/null || true
  fi
}
trap cleanup EXIT INT TERM

usage() {
  cat <<'EOF'
Usage: verify-release-artifact.sh --repo <repo> --artifact <file> --sha256 <64-hex> --dir <dir> [--verify-cask-bundle | --verify-formula-archive] [--team-id <TEAM_ID>]

Fails closed unless all of the following hold:
  1. <dir>/<artifact>, <dir>/SHA256SUMS.txt, <dir>/<artifact>.sigstore.json,
     and <dir>/SHA256SUMS.txt.sigstore.json exist as non-empty regular files.
  2. SHA256SUMS.txt contains a unique matching entry for <artifact> equal to --sha256.
  3. shasum -a 256 -c verifies <artifact> against --sha256.
  4. gh attestation verify --repo OwO-Workshop/<repo> passes for both
     <artifact> and SHA256SUMS.txt.
  5. When --verify-cask-bundle is set: <artifact> is a .dmg whose mounted
     *.app bundle contains a valid Contents/Resources/owo-component.json,
     passes Developer ID Application signing + Hardened Runtime + secure
     timestamp (+ --team-id if provided), spctl --assess, dual-stapled
     notarization (xcrun stapler validate on .dmg and .app), and zero-network
     entitlements lint on the .app bundle and nested Mach-O binaries.
  6. When --verify-formula-archive is set: <artifact> is a .tar.gz whose
     extracted Mach-O binaries are arm64, signed with Developer ID Application
     + Hardened Runtime + secure timestamp (+ --team-id if provided), and pass
     zero-network entitlements lint (with explicit policy exceptions only for
     owo-fetch [network.client], owo-printd [LAN peripheral], and
     owo-roomd [scoped-p2p]).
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
    --verify-cask-bundle)
      VERIFY_CASK_BUNDLE="1"
      shift
      ;;
    --verify-formula-archive)
      VERIFY_FORMULA_ARCHIVE="1"
      shift
      ;;
    --team-id)
      [ "$#" -ge 2 ] || die "--team-id requires a value"
      TEAM_ID="$2"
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
reject_multiline "--team-id" "$TEAM_ID"

if [ "$VERIFY_CASK_BUNDLE" = "1" ] && [ "$VERIFY_FORMULA_ARCHIVE" = "1" ]; then
  die "--verify-cask-bundle and --verify-formula-archive are mutually exclusive"
fi
if [ -n "$TEAM_ID" ] && ! grep -qE '^[A-Z0-9]{10}$' <<< "$TEAM_ID"; then
  die "invalid --team-id '${TEAM_ID}' (expected 10 uppercase alphanumeric characters)"
fi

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

# Verify Developer ID Application signature, Hardened Runtime, secure timestamp, and optional TeamIdentifier
verify_developer_id_signature() {
  local target="$1"
  local mode="$2" # bundle | binary
  local label
  label="$(basename -- "$target")"

  if [ "$mode" = "bundle" ]; then
    codesign --verify --deep --strict "$target" >/dev/null 2>&1 \
      || die "codesign --verify --deep --strict failed for ${label}"
  else
    codesign --verify --strict "$target" >/dev/null 2>&1 \
      || die "codesign --verify --strict failed for ${label}"
  fi

  local sign_info
  sign_info="$(codesign -dvv "$target" 2>&1)" \
    || die "codesign -dvv failed for ${label}"

  if grep -qE '^Signature=adhoc$' <<< "$sign_info"; then
    die "ad-hoc signature rejected for ${label}"
  fi
  if ! grep -qE '^Authority=Developer ID Application: ' <<< "$sign_info"; then
    die "missing Developer ID Application authority for ${label}"
  fi
  if ! grep -qE '^Authority=Developer ID Certification Authority$' <<< "$sign_info" \
    || ! grep -qE '^Authority=Apple Root CA$' <<< "$sign_info"; then
    die "missing Apple Developer ID certificate chain for ${label}"
  fi
  if ! grep -qE '^CodeDirectory .*flags=[^[:space:]]*runtime' <<< "$sign_info"; then
    die "missing Hardened Runtime flag for ${label}"
  fi
  if ! grep -qE '^Timestamp=.+' <<< "$sign_info"; then
    die "missing secure Timestamp for ${label}"
  fi
  if [ -n "$TEAM_ID" ]; then
    if ! grep -qE "^TeamIdentifier=${TEAM_ID}$" <<< "$sign_info"; then
      die "TeamIdentifier mismatch for ${label} (expected ${TEAM_ID})"
    fi
  fi
}

# Zero-network entitlements lint (policies/security.md:12-16)
verify_zero_network_entitlements() {
  local target="$1"
  local allow_mode="$2" # none | client-only | lan-peripheral | scoped-p2p
  local label
  label="$(basename -- "$target")"

  local entitlements
  entitlements="$(codesign -d --entitlements - --xml "$target" 2>/dev/null)" \
    || die "failed to inspect entitlements for ${label}"

  case "$allow_mode" in
    lan-peripheral)
      return 0
      ;;
    scoped-p2p)
      if grep -qE 'com\.apple\.security\.(device\.camera|device\.audio-input|personal-information\.|automation\.apple-events|cs\.allow-jit|cs\.allow-unsigned-executable-memory|cs\.disable-library-validation|get-task-allow)' <<< "$entitlements"; then
        die "forbidden TCC or dangerous runtime entitlement in scoped-p2p binary ${label}"
      fi
      ;;
    client-only)
      if grep -q 'com\.apple\.security\.network\.server' <<< "$entitlements"; then
        die "forbidden com.apple.security.network.server entitlement in ${label}"
      fi
      ;;
    none)
      if grep -qE 'com\.apple\.security\.network\.(client|server)' <<< "$entitlements"; then
        die "forbidden network entitlement in Zone B1 binary/bundle ${label}"
      fi
      ;;
    *)
      die "internal error: unknown entitlements allow_mode '${allow_mode}'"
      ;;
  esac
}

is_macho_file() {
  local path="$1"
  [ ! -L "$path" ] && [ -f "$path" ] || return 1
  local desc
  desc="$(file -b -- "$path" 2>/dev/null || true)"
  case "$desc" in
    *Mach-O*) return 0 ;;
    *) return 1 ;;
  esac
}

VERIFIED_CHECKS="SHA256SUMS.txt, shasum -a 256 -c, offline .sigstore.json bundles, gh attestation verify"

if [ "$VERIFY_CASK_BUNDLE" = "1" ]; then
  case "$ARTIFACT" in
    *.dmg) ;;
    *)
      die "--verify-cask-bundle requires a .dmg artifact (got ${ARTIFACT})"
      ;;
  esac

  command -v hdiutil >/dev/null 2>&1 || die "hdiutil is required for --verify-cask-bundle"
  command -v plutil >/dev/null 2>&1 || die "plutil is required for --verify-cask-bundle"
  command -v codesign >/dev/null 2>&1 || die "codesign is required for --verify-cask-bundle"
  command -v spctl >/dev/null 2>&1 || die "spctl is required for --verify-cask-bundle"
  command -v xcrun >/dev/null 2>&1 || die "xcrun is required for --verify-cask-bundle"
  command -v file >/dev/null 2>&1 || die "file is required for --verify-cask-bundle"
  command -v ruby >/dev/null 2>&1 || die "ruby is required for --verify-cask-bundle"

  ATTACH_PLIST="$(hdiutil attach -nobrowse -readonly -plist "$ARTIFACT_PATH")" \
    || die "hdiutil attach failed for ${ARTIFACT}"
  MOUNT_DIR="$(printf '%s\n' "$ATTACH_PLIST" | plutil -convert json -o - - | ruby -rjson -e '
    data = JSON.parse(STDIN.read)
    entities = data["system-entities"]
    abort("missing system-entities") unless entities.is_a?(Array)
    mp = entities.map { |e| e.is_a?(Hash) ? e["mount-point"] : nil }.compact.first
    abort("missing mount-point") if mp.nil? || mp.empty?
    puts mp
  ')" || die "failed to resolve mounted volume path for ${ARTIFACT}"
  [ -d "$MOUNT_DIR" ] || die "mounted volume directory not found: ${MOUNT_DIR}"

  APP_BUNDLE=""
  APP_COUNT=0
  while IFS= read -r app_candidate; do
    [ -z "$app_candidate" ] && continue
    if [ -L "$app_candidate" ] || [ ! -d "$app_candidate" ]; then
      die "mounted .app candidate is not a regular directory: ${app_candidate}"
    fi
    APP_BUNDLE="$app_candidate"
    APP_COUNT=$((APP_COUNT + 1))
  done < <(find "$MOUNT_DIR" -maxdepth 1 -mindepth 1 -name '*.app' | LC_ALL=C sort)

  if [ "$APP_COUNT" -ne 1 ]; then
    die "expected exactly 1 top-level .app bundle in ${ARTIFACT}, found ${APP_COUNT}"
  fi

  MANIFEST_PATH="${APP_BUNDLE}/Contents/Resources/owo-component.json"
  if [ -L "$MANIFEST_PATH" ] || [ ! -f "$MANIFEST_PATH" ] || [ ! -s "$MANIFEST_PATH" ]; then
    die "missing, symlinked, or empty Contents/Resources/owo-component.json in $(basename -- "$APP_BUNDLE")"
  fi

  ruby -rjson -e '
    path = ARGV[0]
    reserved_ids = %w[
      owo mcp-policy mcp_policy active_profile resolved_mcp_profile
      theme hotkeys agents security updates profiles helper_hotkeys
      helper_actions mcp_policy_valid loaded_files components
    ]
    valid_tiers = %w[off read-only prompt-user allow]
    allowed_keys = %w[
      schema_version service_id display_name binary_path direct_socket
      config_file config_schema_path ui_surface default_policy_tier
      purge_metadata cold_start
    ]
    begin
      data = JSON.parse(File.read(path))
    rescue JSON::ParserError => e
      abort("invalid owo-component.json: #{e.message}")
    end
    abort("owo-component.json must be a JSON object") unless data.is_a?(Hash)
    unknown = data.keys - allowed_keys
    abort("unknown owo-component.json key(s): #{unknown.join(", ")}") unless unknown.empty?
    abort("schema_version must be 1") unless data["schema_version"] == 1
    sid = data["service_id"]
    unless sid.is_a?(String) && sid =~ /\A[a-z0-9][a-z0-9_-]{0,31}\z/ && !reserved_ids.include?(sid)
      abort("invalid or reserved service_id #{sid.inspect}")
    end
    dname = data["display_name"]
    unless dname.is_a?(String) && !dname.empty? && dname.length <= 64
      abort("invalid display_name #{dname.inspect}")
    end
    bpath = data["binary_path"]
    unless bpath.is_a?(String) && !bpath.empty? && bpath.length <= 512 && bpath !~ %r{(^|/)\.\.(/|$)}
      abort("invalid binary_path #{bpath.inspect}")
    end
    unless valid_tiers.include?(data["default_policy_tier"])
      abort("invalid default_policy_tier #{data["default_policy_tier"].inspect}")
    end
    pm = data["purge_metadata"]
    abort("purge_metadata must be an object") unless pm.is_a?(Hash)
    pm_unknown = pm.keys - %w[runtime_dir bundle_id keychain_service tcc_reset]
    abort("unknown purge_metadata key(s): #{pm_unknown.join(", ")}") unless pm_unknown.empty?
    unless pm["runtime_dir"].is_a?(String) && pm["runtime_dir"] =~ /\A[a-z0-9][a-z0-9_-]{0,31}\z/
      abort("invalid purge_metadata.runtime_dir #{pm.inspect}")
    end
    if pm.key?("bundle_id")
      bid = pm["bundle_id"]
      unless bid.is_a?(String) && !bid.empty? && bid.length <= 128 && bid =~ /\A[A-Za-z0-9][A-Za-z0-9._-]{0,127}\z/
        abort("invalid purge_metadata.bundle_id #{bid.inspect}")
      end
    end
    if pm.key?("keychain_service")
      ks = pm["keychain_service"]
      unless ks.is_a?(String) && !ks.empty? && ks.length <= 128
        abort("invalid purge_metadata.keychain_service #{ks.inspect}")
      end
    end
    if pm.key?("tcc_reset") && !(pm["tcc_reset"] == true || pm["tcc_reset"] == false)
      abort("invalid purge_metadata.tcc_reset #{pm["tcc_reset"].inspect}")
    end
    if data.key?("ui_surface")
      ui = data["ui_surface"]
      abort("ui_surface must be an object") unless ui.is_a?(Hash)
      ui_unknown = ui.keys - %w[surface title description bundle_dir icon]
      abort("unknown ui_surface key(s): #{ui_unknown.join(", ")}") unless ui_unknown.empty?
      unless ui["surface"].is_a?(String) && ui["surface"] =~ /\A[a-z0-9][a-z0-9_-]{0,31}\z/
        abort("invalid ui_surface.surface #{ui["surface"].inspect}")
      end
      unless ui["title"].is_a?(String) && !ui["title"].empty? && ui["title"].length <= 64
        abort("invalid ui_surface.title #{ui["title"].inspect}")
      end
      unless ui["description"].is_a?(String) && !ui["description"].empty? && ui["description"].length <= 256
        abort("invalid ui_surface.description #{ui["description"].inspect}")
      end
      bdir = ui["bundle_dir"]
      unless bdir.is_a?(String) && !bdir.empty? && bdir.length <= 512 && bdir !~ %r{(^|/)\.\.(/|$)}
        abort("invalid ui_surface.bundle_dir #{bdir.inspect}")
      end
      if ui.key?("icon")
        icon = ui["icon"]
        unless icon.is_a?(String) && !icon.empty? && icon.length <= 256 && icon !~ %r{(^|/)\.\.(/|$)}
          abort("invalid ui_surface.icon #{icon.inspect}")
        end
      end
    end
    if data.key?("cold_start")
      cs = data["cold_start"]
      abort("cold_start must be an object") unless cs.is_a?(Hash)
      cs_unknown = cs.keys - %w[kind label]
      abort("unknown cold_start key(s): #{cs_unknown.join(", ")}") unless cs_unknown.empty?
      unless %w[launchd app_bundle libexec].include?(cs["kind"])
        abort("invalid cold_start.kind #{cs["kind"].inspect}")
      end
      if cs.key?("label")
        lbl = cs["label"]
        unless lbl.is_a?(String) && !lbl.empty? && lbl.length <= 128
          abort("invalid cold_start.label #{lbl.inspect}")
        end
      end
    end
    if data.key?("config_file") && data["config_file"] != "#{sid}.toml"
      abort("config_file #{data["config_file"].inspect} must match #{sid}.toml")
    end
    { "direct_socket" => 103, "config_schema_path" => 512 }.each do |k, max_len|
      next unless data.key?(k)
      v = data[k]
      unless v.is_a?(String) && !v.empty? && v.length <= max_len && v !~ %r{(^|/)\.\.(/|$)}
        abort("invalid #{k} #{v.inspect}")
      end
    end
  ' "$MANIFEST_PATH" || die "owo-component.json schema validation failed in $(basename -- "$APP_BUNDLE")"

  verify_developer_id_signature "$APP_BUNDLE" "bundle"

  spctl --assess --type execute --verbose "$APP_BUNDLE" >/dev/null 2>&1 \
    || die "spctl --assess failed for $(basename -- "$APP_BUNDLE")"

  xcrun stapler validate "$ARTIFACT_PATH" >/dev/null 2>&1 \
    || die "xcrun stapler validate failed for ${ARTIFACT}"
  xcrun stapler validate "$APP_BUNDLE" >/dev/null 2>&1 \
    || die "xcrun stapler validate failed for $(basename -- "$APP_BUNDLE")"

  verify_zero_network_entitlements "$APP_BUNDLE" "none"
  while IFS= read -r -d '' nested_file; do
    if is_macho_file "$nested_file"; then
      verify_zero_network_entitlements "$nested_file" "none"
    fi
  done < <(find "$APP_BUNDLE" -type f -print0 | LC_ALL=C sort -z)

  VERIFIED_CHECKS="${VERIFIED_CHECKS}, cask .dmg/.app Developer ID + Hardened Runtime + Timestamp + spctl + dual-stapled notarization + zero-network entitlements + owo-component.json"
fi

if [ "$VERIFY_FORMULA_ARCHIVE" = "1" ]; then
  case "$ARTIFACT" in
    *.tar.gz) ;;
    *)
      die "--verify-formula-archive requires a .tar.gz artifact (got ${ARTIFACT})"
      ;;
  esac

  command -v tar >/dev/null 2>&1 || die "tar is required for --verify-formula-archive"
  command -v file >/dev/null 2>&1 || die "file is required for --verify-formula-archive"
  command -v lipo >/dev/null 2>&1 || die "lipo is required for --verify-formula-archive"
  command -v codesign >/dev/null 2>&1 || die "codesign is required for --verify-formula-archive"

  TAR_LISTING="$(tar -tzf "$ARTIFACT_PATH")" \
    || die "tar -tzf failed for ${ARTIFACT}"
  while IFS= read -r tar_entry; do
    [ -z "$tar_entry" ] && continue
    case "$tar_entry" in
      /*)
        die "archive contains absolute path entry: ${tar_entry}"
        ;;
    esac
    if grep -qE '(^|/)\.\.(/|$)' <<< "$tar_entry"; then
      die "archive contains path traversal entry: ${tar_entry}"
    fi
  done <<< "$TAR_LISTING"

  TMP_PARENT="${OWO_VERIFY_TMPDIR:-${RUNNER_TEMP:-$WORK_DIR}}"
  mkdir -p -- "$TMP_PARENT"
  umask 077
  EXTRACT_DIR="$(mktemp -d "${TMP_PARENT%/}/.verify-formula.XXXXXX")"
  chmod 700 "$EXTRACT_DIR"

  tar -xzf "$ARTIFACT_PATH" -C "$EXTRACT_DIR" \
    || die "tar -xzf failed for ${ARTIFACT}"

  while IFS= read -r -d '' extracted_link; do
    LINK_TARGET="$(readlink "$extracted_link" || true)"
    case "$LINK_TARGET" in
      /*)
        die "archive contains symlink with absolute target: ${extracted_link} -> ${LINK_TARGET}"
        ;;
    esac
    if grep -qE '(^|/)\.\.(/|$)' <<< "$LINK_TARGET"; then
      die "archive contains symlink with traversal target: ${extracted_link} -> ${LINK_TARGET}"
    fi
  done < <(find "$EXTRACT_DIR" -type l -print0 | LC_ALL=C sort -z)

  MACHO_COUNT=0
  while IFS= read -r -d '' extracted_file; do
    if ! is_macho_file "$extracted_file"; then
      continue
    fi
    MACHO_COUNT=$((MACHO_COUNT + 1))

    BIN_NAME="$(basename -- "$extracted_file")"
    ARCHS="$(lipo -archs "$extracted_file" 2>/dev/null)" \
      || die "lipo -archs failed for ${BIN_NAME}"
    if ! grep -qE '(^|[[:space:]])arm64e?($|[[:space:]])' <<< "$ARCHS"; then
      die "Mach-O binary ${BIN_NAME} is not arm64 (got: ${ARCHS})"
    fi

    verify_developer_id_signature "$extracted_file" "binary"

    # Explicit repo-scoped policy exceptions per policies/security.md:12-16
    case "${REPO}:${BIN_NAME}" in
      owo-control:owo-fetch)
        verify_zero_network_entitlements "$extracted_file" "client-only"
        ;;
      owo-print:owo-printd)
        verify_zero_network_entitlements "$extracted_file" "lan-peripheral"
        ;;
      owo-room:owo-roomd)
        verify_zero_network_entitlements "$extracted_file" "scoped-p2p"
        ;;
      *)
        verify_zero_network_entitlements "$extracted_file" "none"
        ;;
    esac
  done < <(find "$EXTRACT_DIR" -type f -print0 | LC_ALL=C sort -z)

  if [ "$MACHO_COUNT" -eq 0 ]; then
    case "$ARTIFACT" in
      *-aarch64-apple-darwin.tar.gz|*-arm64*.tar.gz)
        die "expected at least 1 arm64 Mach-O binary in ${ARTIFACT}, found 0"
        ;;
    esac
  fi

  VERIFIED_CHECKS="${VERIFIED_CHECKS}, formula .tar.gz (${MACHO_COUNT} Mach-O checked: arm64, Developer ID + Hardened Runtime + Timestamp, zero-network entitlements)"
fi

printf 'OK: verified %s (%s) from OwO-Workshop/%s [%s]\n' "$ARTIFACT" "$SHA256" "$REPO" "$VERIFIED_CHECKS"
