#!/usr/bin/env bash
# Strict policy, syntax, security, and privacy audit for OwO-Workshop/homebrew-owo.
# Compatible with macOS /bin/bash 3.2; never uses /tmp or /private/tmp.
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
REPO_ROOT="$(cd -- "${SCRIPT_DIR}/.." && pwd -P)"
TAP_DIR="$REPO_ROOT"

while [ "$#" -gt 0 ]; do
  case "$1" in
    --tap-dir)
      if [ "$#" -lt 2 ] || [ -z "$2" ]; then
        printf 'audit-tap.sh: error: --tap-dir requires a directory\n' >&2
        exit 1
      fi
      TAP_DIR="$2"
      shift 2
      ;;
    *)
      printf 'audit-tap.sh: error: unknown argument: %s\n' "$1" >&2
      exit 1
      ;;
  esac
done

if [ -L "$TAP_DIR" ] || [ ! -d "$TAP_DIR" ]; then
  printf 'audit-tap.sh: error: tap directory must be an existing non-symlink directory: %s\n' "$TAP_DIR" >&2
  exit 1
fi
TAP_DIR="$(cd -- "$TAP_DIR" && pwd -P)"

TMP_BASE="${OWO_TAP_AUDIT_TMPDIR:-${RUNNER_TEMP:-${TAP_DIR}/.audit-tmp}}"
mkdir -p -- "$TMP_BASE"
umask 077
AUDIT_WORK="$(mktemp -d "${TMP_BASE%/}/audit-tap.XXXXXX")"
chmod 700 "$AUDIT_WORK"

cleanup() {
  if [ -n "${AUDIT_WORK:-}" ] && [ -e "$AUDIT_WORK" ]; then
    rm -rf -- "$AUDIT_WORK"
  fi
}
trap cleanup EXIT INT TERM

FAILURES=0

fail() {
  FAILURES=$((FAILURES + 1))
  printf 'FAIL: %s\n' "$1" >&2
}

ok() {
  printf 'OK: %s\n' "$1"
}

check_ruby_policy() {
  local file="$1"
  local kind="$2" # formula | formula-template | cask | cask-template
  local token
  token="$(basename -- "$file" .rb)"

  # 1. Must declare Apple Silicon arm64-only requirement
  if ! grep -qE '^[[:space:]]*depends_on[[:space:]]+arch:[[:space:]]*:arm64([[:space:]]|$)' "$file"; then
    fail "${file}: missing required 'depends_on arch: :arm64'"
  fi

  # 2a. Mandatory Shared Runtime Core Rule: product formulae (other than owo)
  #     and casks must declare the lightweight owo runtime core dependency.
  if [ "$kind" = "formula" ] || [ "$kind" = "formula-template" ]; then
    case "$token" in
      owo)
        ;;
      *)
        if ! grep -qE '^[[:space:]]*depends_on[[:space:]]+"(owo-workshop/owo/)?owo"[[:space:]]*$' "$file"; then
          fail "${file}: missing required shared runtime core dependency ('depends_on \"owo\"' or 'depends_on \"owo-workshop/owo/owo\"')"
        fi
        ;;
    esac
  else
    if ! grep -qE '^[[:space:]]*depends_on[[:space:]]+formula:[[:space:]]*"owo-workshop/owo/owo"[[:space:]]*$' "$file"; then
      fail "${file}: missing required shared runtime core dependency ('depends_on formula: \"owo-workshop/owo/owo\"')"
    fi
  fi

  # 2b. Zero forced sibling installs: reject any OwO dependency other than the shared owo core,
  #     except for the 3 explicitly allowlisted Persona Suite meta-formulae.
  local owo_deps=""
  local bad_deps=""
  owo_deps="$(grep -E '^[[:space:]]*depends_on[[:space:]]+.*["'\'']([^"'\'']*/)?(owo(-|["'\''])|control-panel["'\''])' "$file" || true)"
  if [ -n "$owo_deps" ]; then
    if [ "$kind" = "formula" ] || [ "$kind" = "formula-template" ]; then
      case "$token" in
        owo)
          bad_deps="$owo_deps"
          ;;
        owo-suite-dev)
          bad_deps="$(printf '%s\n' "$owo_deps" | grep -vE '^[[:space:]]*depends_on[[:space:]]+"(owo-workshop/owo/)?(owo|owo-harness|owo-monitor)"[[:space:]]*$' || true)"
          ;;
        owo-suite-maker)
          bad_deps="$(printf '%s\n' "$owo_deps" | grep -vE '^[[:space:]]*depends_on[[:space:]]+"(owo-workshop/owo/)?(owo|owo-print|owo-maker)"[[:space:]]*$' || true)"
          ;;
        owo-suite-hardware)
          bad_deps="$(printf '%s\n' "$owo_deps" | grep -vE '^[[:space:]]*depends_on[[:space:]]+"(owo-workshop/owo/)?owo"[[:space:]]*$' || true)"
          ;;
        *)
          bad_deps="$(printf '%s\n' "$owo_deps" | grep -vE '^[[:space:]]*depends_on[[:space:]]+"(owo-workshop/owo/)?owo"[[:space:]]*$' || true)"
          ;;
      esac
    elif [ "$kind" = "cask" ] || [ "$kind" = "cask-template" ]; then
      bad_deps="$(printf '%s\n' "$owo_deps" | grep -vE '^[[:space:]]*depends_on[[:space:]]+formula:[[:space:]]*"owo-workshop/owo/owo"[[:space:]]*$' || true)"
    else
      bad_deps="$owo_deps"
    fi
    if [ -n "$bad_deps" ]; then
      fail "${file}: forbidden forced sibling OwO product dependency"
    fi
  fi

  # 3. Must NOT contain preflight/postflight (or uninstall_pre/postflight) blocks
  if grep -qE '^[[:space:]]*(uninstall_)?(pre|post)flight([[:space:]]+do|[[:space:]]*\{)' "$file"; then
    fail "${file}: forbidden preflight/postflight block"
  fi

  # 3b. Must NOT reference retired identifiers (control-panel, owo-studio, code-buddy)
  if grep -qE '(^|[^A-Za-z0-9_-])(control-panel|owo-studio|code-buddy)([^A-Za-z0-9_-]|$)' < <(grep -vE '^[[:space:]]*#' "$file" || true); then
    fail "${file}: forbidden reference to retired identifier (control-panel, owo-studio, or code-buddy)"
  fi

  # 3c. Fail closed on raw commit-SHA archive URLs in product formulae
  #     (Persona Suite meta-formulae retain the documented pre-v0.1.0 exception)
  if [ "$kind" = "formula" ]; then
    case "$token" in
      owo-suite-dev|owo-suite-maker|owo-suite-hardware)
        ;;
      *)
        if grep -qE '/archive/[0-9a-f]{7,40}\.tar\.gz' < <(grep -vE '^[[:space:]]*#' "$file" || true); then
          fail "${file}: forbidden raw commit-SHA archive URL in product formula"
        fi
        ;;
    esac
  fi

  # 4. Must NOT mutate ~/.claude, ~/.codex, ~/.gemini, or shell rc files
  #    (inspect executable Ruby outside caveats/test/comments)
  if ruby -e '
    path = ARGV[0]
    in_heredoc = nil
    in_caveats = false
    in_test = false
    File.readlines(path).each_with_index do |line, idx|
      if in_heredoc
        in_heredoc = nil if line.strip == in_heredoc
        next
      end
      if line =~ /^\s*def caveats\b/ || line =~ /^\s*caveats\s+<</
        in_caveats = true
      elsif line =~ /^\s*test do\b/
        in_test = true
      end
      if (m = line.match(/<<[-~]?[\x27"]?([A-Z_]+)[\x27"]?/))
        in_heredoc = m[1]
        next
      end
      if (in_caveats || in_test) && line =~ /^  end\s*$/
        in_caveats = false
        in_test = false
        next
      end
      next if in_caveats || in_test || line.lstrip.start_with?("#")
      if line =~ /(\.claude|\.codex|\.gemini|\.zshrc|\.bashrc|\.zprofile|\.bash_profile)/
        warn "#{path}:#{idx + 1}: forbidden reference to user agent/shell config in executable block"
        exit 1
      end
    end
  ' "$file"; then
    :
  else
    fail "${file}: forbidden agent/shell config reference outside caveats/test"
  fi

  # 5. Casks and cask templates must have uninstall, zap trash:, and never :no_check
  if [ "$kind" = "cask" ] || [ "$kind" = "cask-template" ]; then
    if grep -qE '^[[:space:]]*sha256[[:space:]]+:no_check' "$file"; then
      fail "${file}: forbidden 'sha256 :no_check' (real verified SHA-256 required)"
    fi
    if ! grep -qE '^[[:space:]]*uninstall[[:space:]]+' "$file"; then
      fail "${file}: missing required uninstall stanza"
    fi
    if ! grep -qE '^[[:space:]]*zap[[:space:]]+trash:' "$file"; then
      fail "${file}: missing required zap trash: stanza"
    fi
    if ruby -e '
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
        if code =~ %r{Contents/Resources\b|\bowo-component\.json\b}
          warn "#{path}:#{idx + 1}: Cask must not mutate or extract from .app/Contents/Resources/ (preserves code-signed owo-component.json)"
          exit 1
        end
      end
    ' "$file"; then
      :
    else
      fail "${file}: forbidden .app/Contents/Resources/ reference or mutation in Cask"
    fi
  fi

  # 6. One-CLI PATH policy: only Formula/owo.rb may install bin/owo onto PATH;
  #    all other product daemons/helpers live in libexec/, and Casks must not
  #    declare top-level binary stanzas.
  if [ "$kind" = "formula" ] || [ "$kind" = "formula-template" ]; then
    if ruby -e '
      path, token = ARGV[0], ARGV[1]
      in_heredoc = nil
      in_caveats = false
      in_test = false
      File.readlines(path).each_with_index do |line, idx|
        if in_heredoc
          in_heredoc = nil if line.strip == in_heredoc
          next
        end
        if line =~ /^\s*def caveats\b/
          in_caveats = true
        elsif line =~ /^\s*test do\b/
          in_test = true
        end
        if (m = line.match(/<<[-~]?[\x27"]?([A-Z_]+)[\x27"]?/))
          in_heredoc = m[1]
          next
        end
        if (in_caveats || in_test) && line =~ /^  end\s*$/
          in_caveats = false
          in_test = false
          next
        end
        next if in_caveats || in_test || line.lstrip.start_with?("#")
        code = line.sub(/\s+#.*$/, "")
        code_no_strings = code.gsub(/"(?:\\.|[^"\\])*"|\x27(?:\\.|[^\x27\\])*\x27/, "\"\"")

        if code_no_strings =~ /\bstd_cargo_args\b/ && code_no_strings !~ /\broot:\s*libexec\b/
          warn "#{path}:#{idx + 1}: std_cargo_args without root: libexec installs into bin/ (One-CLI PATH policy)"
          exit 1
        end

        if token == "owo"
          if code_no_strings =~ /\bbin\s*(?:\.|\/)/
            unless code =~ /^\s*bin\.install\s+"(?:bin\/)?owo"\s*$/
              warn "#{path}:#{idx + 1}: Formula/owo.rb may only install \"owo\" into bin/ (found: #{code.strip})"
              exit 1
            end
          end
        else
          if code_no_strings =~ /\bbin\s*(?:\.|\/)/
            warn "#{path}:#{idx + 1}: non-owo formula must not install into bin/ (use libexec/ per One-CLI PATH policy)"
            exit 1
          end
        end
      end
    ' "$file" "$token"; then
      :
    else
      fail "${file}: violates One-CLI PATH policy (only Formula/owo.rb may link bin/owo)"
    fi
  elif [ "$kind" = "cask" ] || [ "$kind" = "cask-template" ]; then
    if ruby -e '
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
        if line =~ /^\s*binary\b/
          warn "#{path}:#{idx + 1}: Cask must not declare a top-level binary stanza (One-CLI PATH policy)"
          exit 1
        end
      end
    ' "$file"; then
      :
    else
      fail "${file}: forbidden top-level binary stanza in Cask (One-CLI PATH policy)"
    fi
  fi

  # 7. Socket-activated launchd service block policy (fail closed if any formula
  #    declares a service do block with keep_alive != false, run_at_load != false,
  #    or a bin/ path instead of opt_libexec/).
  if [ "$kind" = "formula" ] || [ "$kind" = "formula-template" ]; then
    if ruby -e '
      path = ARGV[0]
      in_heredoc = nil
      in_caveats = false
      in_test = false
      in_service = false
      has_keep_alive_false = false
      has_run_at_load_false = false
      File.readlines(path).each_with_index do |line, idx|
        if in_heredoc
          in_heredoc = nil if line.strip == in_heredoc
          next
        end
        if line =~ /^\s*def caveats\b/
          in_caveats = true
        elsif line =~ /^\s*test do\b/
          in_test = true
        end
        if (m = line.match(/<<[-~]?[\x27"]?([A-Z_]+)[\x27"]?/))
          in_heredoc = m[1]
          next
        end
        if (in_caveats || in_test) && line =~ /^  end\s*$/
          in_caveats = false
          in_test = false
          next
        end
        next if in_caveats || in_test || line.lstrip.start_with?("#")

        if line =~ /^\s*service\s+do\b/
          in_service = true
          has_keep_alive_false = false
          has_run_at_load_false = false
          next
        end
        if in_service && line =~ /^  end\s*$/
          unless has_keep_alive_false
            warn "#{path}:#{idx + 1}: service do block must explicitly set keep_alive false"
            exit 1
          end
          unless has_run_at_load_false
            warn "#{path}:#{idx + 1}: service do block must explicitly set run_at_load false"
            exit 1
          end
          in_service = false
          next
        end
        next unless in_service
        code = line.sub(/(?:^|\s)#.*$/, "")
        if code =~ /^\s*keep_alive\s+false\s*$/
          has_keep_alive_false = true
        elsif code =~ /\bkeep_alive\b/
          warn "#{path}:#{idx + 1}: socket-activated daemon service must set keep_alive false (found: #{code.strip})"
          exit 1
        end
        if code =~ /^\s*run_at_load\s+false\s*$/
          has_run_at_load_false = true
        elsif code =~ /\brun_at_load\b/
          warn "#{path}:#{idx + 1}: socket-activated daemon service must set run_at_load false (found: #{code.strip})"
          exit 1
        end
        if code =~ /\bopt_bin\b|\bbin\s*(?:\.|\/)/
          warn "#{path}:#{idx + 1}: daemon service must point to opt_libexec, not bin/ (found: #{code.strip})"
          exit 1
        end
      end
    ' "$file"; then
      :
    else
      fail "${file}: violates launchd socket-activated service block policy"
    fi
  fi

  # 8. Drop-in component manifest & schema policy: every active component formula
  #    (excluding allowlisted Persona Suite meta-formulae and standalone non-owod
  #    companions) must declaratively install share/owo/components/<service_id>.json
  #    and share/owo/schemas/<service_id>.schema.json, and any inline JSON manifest
  #    must conform to component-manifest.schema.json.
  if [ "$kind" = "formula" ] || [ "$kind" = "formula-template" ]; then
    case "$token" in
      owo-suite-dev|owo-suite-maker|owo-suite-hardware|owo-monitor|owo-statusline)
        ;;
      *)
        if ruby -rjson -e '
          path = ARGV[0]
          lines = File.readlines(path)
          in_heredoc = nil
          in_caveats = false
          in_test = false
          has_component_manifest = false
          has_component_schema = false
          reserved_ids = %w[
            owo mcp-policy mcp_policy active_profile resolved_mcp_profile
            theme hotkeys agents security updates profiles helper_hotkeys
            helper_actions mcp_policy_valid loaded_files components
          ]
          valid_tiers = %w[off read-only prompt-user allow]
          i = 0
          while i < lines.length
            line = lines[i]
            if in_heredoc
              in_heredoc = nil if line.strip == in_heredoc
              i += 1
              next
            end
            if line =~ /^\s*def caveats\b/
              in_caveats = true
            elsif line =~ /^\s*test do\b/
              in_test = true
            end
            if (in_caveats || in_test) && line =~ /^  end\s*$/
              in_caveats = false
              in_test = false
              i += 1
              next
            end
            if line.lstrip.start_with?("#")
              i += 1
              next
            end
            if in_caveats || in_test
              code_skip = line.sub(/(?:^|\s)#.*$/, "")
              if (m = code_skip.match(/<<[-~]?[\x27"]?([A-Z_]+)[\x27"]?/))
                in_heredoc = m[1]
              end
              i += 1
              next
            end

            code = line.sub(/(?:^|\s)#.*$/, "")
            has_component_manifest = true if code =~ %r{share\s*/\s*["\x27]owo/components(?:/[^"\x27]+)?["\x27]}
            has_component_schema = true if code =~ %r{share\s*/\s*["\x27]owo/schemas(?:/[^"\x27]+)?["\x27]}

            if (mm = code.match(%r{share\s*/\s*["\x27]owo/components/([a-z0-9][a-z0-9_-]*)\.json["\x27]\)\.write\s+<<[-~]?[\x27"]?([A-Z_]+)[\x27"]?}))
              expected_stem = mm[1]
              delim = mm[2]
              start_line = i + 1
              buf = []
              i += 1
              while i < lines.length && lines[i].strip != delim
                buf << lines[i]
                i += 1
              end
              raw = buf.join.gsub(/#\{[^}]+\}/, "/opt/homebrew/opt/owo/placeholder")
              begin
                data = JSON.parse(raw)
              rescue JSON::ParserError => e
                warn "#{path}:#{start_line}: invalid inline component manifest JSON: #{e.message}"
                exit 1
              end
              unless data.is_a?(Hash)
                warn "#{path}:#{start_line}: component manifest must be a JSON object"
                exit 1
              end
              allowed_keys = %w[
                schema_version service_id display_name binary_path direct_socket
                config_file config_schema_path ui_surface default_policy_tier
                purge_metadata cold_start
              ]
              unknown_keys = data.keys - allowed_keys
              unless unknown_keys.empty?
                warn "#{path}:#{start_line}: unknown component manifest key(s): #{unknown_keys.join(", ")}"
                exit 1
              end
              unless data["schema_version"] == 1
                warn "#{path}:#{start_line}: component manifest schema_version must be 1"
                exit 1
              end
              sid = data["service_id"]
              unless sid.is_a?(String) && sid =~ /\A[a-z0-9][a-z0-9_-]{0,31}\z/ && !reserved_ids.include?(sid)
                warn "#{path}:#{start_line}: invalid or reserved service_id #{sid.inspect}"
                exit 1
              end
              if sid != expected_stem
                warn "#{path}:#{start_line}: manifest filename stem #{expected_stem.inspect} does not match service_id #{sid.inspect}"
                exit 1
              end
              dname = data["display_name"]
              unless dname.is_a?(String) && !dname.empty? && dname.length <= 64
                warn "#{path}:#{start_line}: invalid display_name #{dname.inspect}"
                exit 1
              end
              bpath = data["binary_path"]
              unless bpath.is_a?(String) && !bpath.empty? && bpath.length <= 512 && bpath !~ %r{(^|/)\.\.(/|$)}
                warn "#{path}:#{start_line}: invalid binary_path #{bpath.inspect}"
                exit 1
              end
              unless valid_tiers.include?(data["default_policy_tier"])
                warn "#{path}:#{start_line}: invalid default_policy_tier #{data["default_policy_tier"].inspect}"
                exit 1
              end
              pm = data["purge_metadata"]
              unless pm.is_a?(Hash)
                warn "#{path}:#{start_line}: purge_metadata must be an object"
                exit 1
              end
              pm_unknown = pm.keys - %w[runtime_dir bundle_id keychain_service tcc_reset]
              unless pm_unknown.empty?
                warn "#{path}:#{start_line}: unknown purge_metadata key(s): #{pm_unknown.join(", ")}"
                exit 1
              end
              unless pm["runtime_dir"].is_a?(String) && pm["runtime_dir"] =~ /\A[a-z0-9][a-z0-9_-]{0,31}\z/
                warn "#{path}:#{start_line}: invalid purge_metadata.runtime_dir #{pm.inspect}"
                exit 1
              end
              if pm.key?("bundle_id")
                bid = pm["bundle_id"]
                unless bid.is_a?(String) && !bid.empty? && bid.length <= 128 && bid =~ /\A[A-Za-z0-9][A-Za-z0-9._-]{0,127}\z/
                  warn "#{path}:#{start_line}: invalid purge_metadata.bundle_id #{bid.inspect}"
                  exit 1
                end
              end
              if pm.key?("keychain_service")
                ks = pm["keychain_service"]
                unless ks.is_a?(String) && !ks.empty? && ks.length <= 128
                  warn "#{path}:#{start_line}: invalid purge_metadata.keychain_service #{ks.inspect}"
                  exit 1
                end
              end
              if pm.key?("tcc_reset") && !(pm["tcc_reset"] == true || pm["tcc_reset"] == false)
                warn "#{path}:#{start_line}: invalid purge_metadata.tcc_reset #{pm["tcc_reset"].inspect}"
                exit 1
              end
              if data.key?("ui_surface")
                ui = data["ui_surface"]
                unless ui.is_a?(Hash)
                  warn "#{path}:#{start_line}: ui_surface must be an object"
                  exit 1
                end
                ui_unknown = ui.keys - %w[surface title description bundle_dir icon]
                unless ui_unknown.empty?
                  warn "#{path}:#{start_line}: unknown ui_surface key(s): #{ui_unknown.join(", ")}"
                  exit 1
                end
                unless ui["surface"].is_a?(String) && ui["surface"] =~ /\A[a-z0-9][a-z0-9_-]{0,31}\z/
                  warn "#{path}:#{start_line}: invalid ui_surface.surface #{ui["surface"].inspect}"
                  exit 1
                end
                unless ui["title"].is_a?(String) && !ui["title"].empty? && ui["title"].length <= 64
                  warn "#{path}:#{start_line}: invalid ui_surface.title #{ui["title"].inspect}"
                  exit 1
                end
                unless ui["description"].is_a?(String) && !ui["description"].empty? && ui["description"].length <= 256
                  warn "#{path}:#{start_line}: invalid ui_surface.description #{ui["description"].inspect}"
                  exit 1
                end
                bdir = ui["bundle_dir"]
                unless bdir.is_a?(String) && !bdir.empty? && bdir.length <= 512 && bdir !~ %r{(^|/)\.\.(/|$)}
                  warn "#{path}:#{start_line}: invalid ui_surface.bundle_dir #{bdir.inspect}"
                  exit 1
                end
                if ui.key?("icon")
                  icon = ui["icon"]
                  unless icon.is_a?(String) && !icon.empty? && icon.length <= 256 && icon !~ %r{(^|/)\.\.(/|$)}
                    warn "#{path}:#{start_line}: invalid ui_surface.icon #{icon.inspect}"
                    exit 1
                  end
                end
              end
              if data.key?("cold_start")
                cs = data["cold_start"]
                unless cs.is_a?(Hash)
                  warn "#{path}:#{start_line}: cold_start must be an object"
                  exit 1
                end
                cs_unknown = cs.keys - %w[kind label]
                unless cs_unknown.empty?
                  warn "#{path}:#{start_line}: unknown cold_start key(s): #{cs_unknown.join(", ")}"
                  exit 1
                end
                unless %w[launchd app_bundle libexec].include?(cs["kind"])
                  warn "#{path}:#{start_line}: invalid cold_start.kind #{cs["kind"].inspect}"
                  exit 1
                end
                if cs.key?("label")
                  lbl = cs["label"]
                  unless lbl.is_a?(String) && !lbl.empty? && lbl.length <= 128
                    warn "#{path}:#{start_line}: invalid cold_start.label #{lbl.inspect}"
                    exit 1
                  end
                end
              end
              if data.key?("config_file") && data["config_file"] != "#{sid}.toml"
                warn "#{path}:#{start_line}: config_file #{data["config_file"].inspect} must match #{sid}.toml"
                exit 1
              end
              { "direct_socket" => 103, "config_schema_path" => 512 }.each do |opt_path_key, max_len|
                next unless data.key?(opt_path_key)
                v = data[opt_path_key]
                unless v.is_a?(String) && !v.empty? && v.length <= max_len && v !~ %r{(^|/)\.\.(/|$)}
                  warn "#{path}:#{start_line}: invalid #{opt_path_key} #{v.inspect}"
                  exit 1
                end
              end
              i += 1
              next
            end

            if (m = code.match(/<<[-~]?[\x27"]?([A-Z_]+)[\x27"]?/))
              in_heredoc = m[1]
            end
            i += 1
          end

          unless has_component_manifest
            warn "#{path}: missing required drop-in manifest install under share/\"owo/components\""
            exit 1
          end
          unless has_component_schema
            warn "#{path}: missing required drop-in config schema install under share/\"owo/schemas\""
            exit 1
          end
        ' "$file"; then
          :
        else
          fail "${file}: violates drop-in component manifest/schema policy"
        fi
        ;;
    esac
  fi
}

check_launchd_plists() {
  local plist_count=0
  local seen_labels_file="${AUDIT_WORK}/seen-plist-labels.tsv"
  : > "$seen_labels_file"

  # Extract inline plist heredocs from live Formula/*.rb and collect any
  # standalone *.plist / *.plist.tmpl files in the tap.
  local plist_manifest="${AUDIT_WORK}/plist-manifest.tsv"
  : > "$plist_manifest"

  if [ -d "${TAP_DIR}/Formula" ]; then
    ruby -e '
      tap_dir, work_dir, manifest_path = ARGV
      idx = 0
      Dir.glob(File.join(tap_dir, "Formula", "*.rb")).sort.each do |f_path|
        lines = File.readlines(f_path)
        i = 0
        while i < lines.length
          if (m = lines[i].match(/<<[-~]?[\x27"]?([A-Z_]+)[\x27"]?/))
            delim = m[1]
            start_line = i + 1
            buf = []
            i += 1
            while i < lines.length && lines[i].strip != delim
              buf << lines[i]
              i += 1
            end
            content = buf.join
            if content.include?("<plist")
              idx += 1
              out_path = File.join(work_dir, "inline-#{idx}.plist")
              rendered = content
                .gsub(/#\{opt_libexec\}/, "/opt/homebrew/opt/owo/libexec")
                .gsub(/__[A-Z0-9_]+__/, "/opt/homebrew/var/owo/placeholder")
              File.write(out_path, rendered)
              source_token = File.basename(f_path)
              File.open(manifest_path, "a") { |mf| mf.puts("#{source_token}\t#{f_path}:#{start_line}\t#{out_path}") }
            end
          end
          i += 1
        end
      end
    ' "$TAP_DIR" "$AUDIT_WORK" "$plist_manifest"
  fi

  local standalone_idx=0
  while IFS= read -r p_file; do
    [ -z "$p_file" ] && continue
    standalone_idx=$((standalone_idx + 1))
    local rendered_standalone="${AUDIT_WORK}/standalone-${standalone_idx}.plist"
    ruby -e '
      src, dst = ARGV
      content = File.read(src)
      rendered = content
        .gsub(/#\{opt_libexec\}/, "/opt/homebrew/opt/owo/libexec")
        .gsub(/__[A-Z0-9_]+__/, "/opt/homebrew/var/owo/placeholder")
      File.write(dst, rendered)
    ' "$p_file" "$rendered_standalone"
    printf 'standalone\t%s\t%s\n' "$p_file" "$rendered_standalone" >> "$plist_manifest"
  done < <(find "$TAP_DIR" \
    \( -path "${TAP_DIR}/.git" -o -path "${TAP_DIR}/.owo-spec" -o -path "${TAP_DIR}/.audit-tmp" -o -path "${TAP_DIR}/.test-tmp" \) -prune \
    -o -type f \( -name '*.plist' -o -name '*.plist.tmpl' \) -print | LC_ALL=C sort)

  while IFS=$'\t' read -r source_token src_label rendered_path; do
    [ -z "$src_label" ] && continue
    plist_count=$((plist_count + 1))
    if ! plutil -lint "$rendered_path" >/dev/null 2>&1; then
      plutil -lint "$rendered_path" >&2 || true
      fail "${src_label}: rendered launchd plist failed plutil -lint"
      continue
    fi
    if ! ruby -rjson -e '
      source_token, src_label, rendered_path, seen_file = ARGV
      json_str = IO.popen(["plutil", "-convert", "json", "-o", "-", rendered_path], &:read)
      unless $?.success?
        warn "#{src_label}: plutil -convert json failed"
        exit 1
      end
      data = JSON.parse(json_str)
      label = data["Label"].to_s
      File.open(seen_file, "a") { |sf| sf.puts("#{source_token}\t#{label}") } unless label.empty?

      sockets = data["Sockets"]
      if sockets.is_a?(Hash)
        sockets.each do |sock_name, raw_def|
          sock_defs = raw_def.is_a?(Array) ? raw_def : [raw_def]
          sock_defs.each do |sock_def|
            next unless sock_def.is_a?(Hash)
            mode = sock_def["SockPathMode"]
            if mode == 600
              warn "#{src_label} (#{label}/#{sock_name}): forbidden SockPathMode=600 (octal mistake; must be decimal 384 for 0o600)"
              exit 1
            end
            if !mode.nil? && mode != 384
              warn "#{src_label} (#{label}/#{sock_name}): SockPathMode must be decimal 384 (0o600), got #{mode.inspect}"
              exit 1
            end
            is_unix = sock_def["SockFamily"] == "Unix" || !sock_def["SockPathName"].to_s.empty?
            if is_unix
              if mode != 384
                warn "#{src_label} (#{label}/#{sock_name}): Unix socket missing required SockPathMode=384"
                exit 1
              end
              if sock_def["SockPathName"].to_s.empty?
                warn "#{src_label} (#{label}/#{sock_name}): Unix socket missing SockPathName"
                exit 1
              end
            end
          end
        end
      end

      daemon_labels = %w[
        dev.constdecimalserrno.owod
        dev.constdecimalserrno.owo-hw-broker
        dev.constdecimalserrno.owo-printd
        dev.constdecimalserrno.owo-maker
        dev.constdecimalserrno.owo-roomd
      ]
      if daemon_labels.include?(label)
        if data["KeepAlive"] != false
          warn "#{src_label} (#{label}): socket-activated daemon must set KeepAlive=false (got #{data["KeepAlive"].inspect})"
          exit 1
        end
        if data["RunAtLoad"] != false
          warn "#{src_label} (#{label}): socket-activated daemon must set RunAtLoad=false (got #{data["RunAtLoad"].inspect})"
          exit 1
        end
        if !sockets.is_a?(Hash) || sockets.empty?
          warn "#{src_label} (#{label}): socket-activated daemon plist must define Sockets"
          exit 1
        end
        prog_args = data["ProgramArguments"]
        if !prog_args.is_a?(Array) || prog_args.empty? || !prog_args[0].to_s.include?("/libexec/")
          warn "#{src_label} (#{label}): ProgramArguments[0] must point to opt_libexec/<daemon> (got #{prog_args.inspect})"
          exit 1
        end
      end
    ' "$source_token" "$src_label" "$rendered_path" "$seen_labels_file"; then
      fail "${src_label}: launchd plist policy check failed"
    fi
  done < "$plist_manifest"

  # Ensure every present daemon formula stages its required plist template(s)
  # exactly once (owned by that formula).
  if [ -f "${TAP_DIR}/Formula/owo.rb" ]; then
    for req_label in dev.constdecimalserrno.owod dev.constdecimalserrno.owo-hw-broker; do
      local count
      count="$(grep -cxF "$(printf 'owo.rb\t%s' "$req_label")" "$seen_labels_file" || true)"
      if [ "$count" -ne 1 ]; then
        fail "Formula/owo.rb: expected exactly 1 launchd plist template for ${req_label} (found ${count})"
      fi
    done
  fi
  if [ -f "${TAP_DIR}/Formula/owo-print.rb" ]; then
    local print_count
    print_count="$(grep -cxF "$(printf 'owo-print.rb\t%s' "dev.constdecimalserrno.owo-printd")" "$seen_labels_file" || true)"
    if [ "$print_count" -ne 1 ]; then
      fail "Formula/owo-print.rb: expected exactly 1 launchd plist template for dev.constdecimalserrno.owo-printd (found ${print_count})"
    fi
  fi
  if [ -f "${TAP_DIR}/Formula/owo-maker.rb" ]; then
    local maker_count
    maker_count="$(grep -cxF "$(printf 'owo-maker.rb\t%s' "dev.constdecimalserrno.owo-maker")" "$seen_labels_file" || true)"
    if [ "$maker_count" -ne 1 ]; then
      fail "Formula/owo-maker.rb: expected exactly 1 launchd plist template for dev.constdecimalserrno.owo-maker (found ${maker_count})"
    fi
  fi
  if [ -f "${TAP_DIR}/Formula/owo-room.rb" ]; then
    local room_count
    room_count="$(grep -cxF "$(printf 'owo-room.rb\t%s' "dev.constdecimalserrno.owo-roomd")" "$seen_labels_file" || true)"
    if [ "$room_count" -ne 1 ]; then
      fail "Formula/owo-room.rb: expected exactly 1 launchd plist template for dev.constdecimalserrno.owo-roomd (found ${room_count})"
    fi
  fi

  ok "plutil -lint & launchd policy checked ${plist_count} plist template(s)"
}

# 1. Check Bash 3.2 syntax on all scripts
SCRIPT_COUNT=0
if [ -d "${TAP_DIR}/scripts" ]; then
  while IFS= read -r sh_file; do
    [ -z "$sh_file" ] && continue
    SCRIPT_COUNT=$((SCRIPT_COUNT + 1))
    if ! /bin/bash -n "$sh_file"; then
      fail "${sh_file}: bash -n syntax check failed"
    fi
  done < <(find "${TAP_DIR}/scripts" -maxdepth 1 -type f -name '*.sh' | LC_ALL=C sort)
fi
ok "bash -n checked ${SCRIPT_COUNT} script(s)"

# 2. Check live Formula/*.rb (and reject retired formulas/templates/identifiers)
if [ -e "${TAP_DIR}/Formula/templates/owo-mcp.rb.tmpl" ] || [ -e "${TAP_DIR}/Formula/owo-mcp.rb" ]; then
  fail "retired owo-mcp Formula must not exist (now bundled as 'owo mcp' in Formula/owo.rb)"
fi
if [ -e "${TAP_DIR}/Formula/templates/owo-cad-mcp.rb.tmpl" ] || [ -e "${TAP_DIR}/Formula/owo-cad-mcp.rb" ]; then
  fail "retired owo-cad-mcp Formula must not exist (now routed via 'owo mcp --service maker')"
fi
if [ -e "${TAP_DIR}/Formula/owo-macros.rb" ] || [ -e "${TAP_DIR}/Formula/templates/owo-macros.rb.tmpl" ]; then
  fail "retired Formula/owo-macros.rb must not exist (superseded by owo-macros Cask)"
fi
for retired_tok in control-panel owo-studio code-buddy; do
  if [ -e "${TAP_DIR}/Formula/${retired_tok}.rb" ] \
    || [ -e "${TAP_DIR}/Formula/templates/${retired_tok}.rb.tmpl" ] \
    || [ -e "${TAP_DIR}/Casks/${retired_tok}.rb" ] \
    || [ -e "${TAP_DIR}/Casks/templates/${retired_tok}.rb.tmpl" ]; then
    fail "retired ${retired_tok} Formula/Cask must not exist"
  fi
done

FORMULA_COUNT=0
while IFS= read -r f_file; do
  [ -z "$f_file" ] && continue
  FORMULA_COUNT=$((FORMULA_COUNT + 1))
  if ! ruby -c "$f_file" >/dev/null 2>&1; then
    ruby -c "$f_file" >&2 || true
    fail "${f_file}: ruby -c failed"
  fi
  check_ruby_policy "$f_file" "formula"
done < <(find "${TAP_DIR}/Formula" -maxdepth 1 -type f -name '*.rb' | LC_ALL=C sort)
if [ "$FORMULA_COUNT" -eq 0 ]; then
  fail "expected at least one live Formula/*.rb"
else
  ok "ruby -c & policy checked ${FORMULA_COUNT} live Formula(e)"
fi

# 2b. Check launchd plist templates (inline in Formula/*.rb and standalone *.plist / *.plist.tmpl)
check_launchd_plists

# 3. Check live Casks/*.rb (if any are activated)
LIVE_CASK_COUNT=0
while IFS= read -r c_file; do
  [ -z "$c_file" ] && continue
  LIVE_CASK_COUNT=$((LIVE_CASK_COUNT + 1))
  if ! ruby -c "$c_file" >/dev/null 2>&1; then
    ruby -c "$c_file" >&2 || true
    fail "${c_file}: ruby -c failed"
  fi
  if grep -qE '__VERSION__|__SHA256__' "$c_file"; then
    fail "${c_file}: live Cask contains unreplaced template placeholders"
  fi
  check_ruby_policy "$c_file" "cask"
done < <(find "${TAP_DIR}/Casks" -type f -name '*.rb' | LC_ALL=C sort)
ok "ruby -c & policy checked ${LIVE_CASK_COUNT} live Cask(s)"

# 4. Validate all staged Casks/templates/*.rb.tmpl via bump-cask.sh --dry-run
if [ -e "${TAP_DIR}/Casks/templates/owo-control.rb.tmpl" ] || [ -e "${TAP_DIR}/Casks/owo-control.rb" ]; then
  fail "retired owo-control Cask must not exist (now owo ui in Formula/owo.rb)"
fi
if [ -e "${TAP_DIR}/Casks/templates/owo-helper.rb.tmpl" ] || [ -e "${TAP_DIR}/Casks/owo-helper.rb" ]; then
  fail "retired owo-helper Cask must not exist (replaced by owo-macros Cask)"
fi

DUMMY_SHA="0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
TMPL_COUNT=0
TMPL_TOKENS=""
while IFS= read -r t_file; do
  [ -z "$t_file" ] && continue
  TMPL_COUNT=$((TMPL_COUNT + 1))
  base="$(basename -- "$t_file" .rb.tmpl)"
  if [ -z "$TMPL_TOKENS" ]; then
    TMPL_TOKENS="$base"
  else
    TMPL_TOKENS="${TMPL_TOKENS} ${base}"
  fi
  rendered="${AUDIT_WORK}/${base}.rb"
  if ! "${SCRIPT_DIR}/bump-cask.sh" \
    --tap-dir "$TAP_DIR" \
    --cask "$base" \
    --version "0.1.0" \
    --sha256 "$DUMMY_SHA" \
    --dry-run > "$rendered"; then
    fail "${t_file}: failed bump-cask.sh --dry-run validation"
    continue
  fi
  if ! ruby -c "$rendered" >/dev/null 2>&1; then
    ruby -c "$rendered" >&2 || true
    fail "${t_file}: rendered template failed ruby -c"
  fi
  check_ruby_policy "$rendered" "cask-template"
done < <(find "${TAP_DIR}/Casks/templates" -maxdepth 1 -type f -name '*.rb.tmpl' 2>/dev/null | LC_ALL=C sort)
if [ "$TMPL_COUNT" -ne 3 ] || [ "$TMPL_TOKENS" != "owo-macros owo-mux owo-speak" ]; then
  fail "expected 3 Cask templates (owo-macros owo-mux owo-speak), found ${TMPL_COUNT} (${TMPL_TOKENS})"
else
  ok "rendered & policy checked ${TMPL_COUNT} Cask template(s) (${TMPL_TOKENS})"
fi

# 5. Governance verbatim checks against .owo-spec/templates/
if [ -d "${TAP_DIR}/.owo-spec/templates" ]; then
  if ! cmp -s "${TAP_DIR}/LICENSE" "${TAP_DIR}/.owo-spec/templates/LICENSE-MIT"; then
    fail "LICENSE does not match .owo-spec/templates/LICENSE-MIT verbatim"
  fi
  for gov in SECURITY.md CONTRIBUTING.md TRADEMARK.md; do
    if ! cmp -s "${TAP_DIR}/${gov}" "${TAP_DIR}/.owo-spec/templates/${gov}"; then
      fail "${gov} does not match .owo-spec/templates/${gov} verbatim"
    fi
  done
  ok "governance files match .owo-spec/templates/ verbatim"
fi

# 6. ADR-0002 Privacy & secret leak gate (0 matches)
LEAK_PATTERN='/(Users|Volumes)/[a-zA-Z0-9._-]+/|(^|[^0-9])100\.(6[4-9]|[7-9][0-9]|1[01][0-9]|12[0-7])\.[0-9]{1,3}\.[0-9]{1,3}([^0-9]|$)|-----BEGIN [A-Z ]*PRIVATE KEY-----|gh[po]_[A-Za-z0-9]{20,}|sk-(ant|proj)-[A-Za-z0-9_-]{20,}|xox[baprs]-[A-Za-z0-9-]{10,}'
MATCHES="$(git -C "$TAP_DIR" grep -n -I -E "$LEAK_PATTERN" -- . ':!*.lock' | grep -vE '100\.64\.0\.0/10' || true)"
if [ -n "$MATCHES" ]; then
  printf '%s\n' "$MATCHES" >&2
  fail "ADR-0002 privacy or secret leak detected"
else
  ok "ADR-0002 privacy leak gate passed (0 matches)"
fi

if [ "$FAILURES" -ne 0 ]; then
  printf 'audit-tap.sh: %d failure(s)\n' "$FAILURES" >&2
  exit 1
fi

printf 'audit-tap.sh: ALL CHECKS PASSED\n'
