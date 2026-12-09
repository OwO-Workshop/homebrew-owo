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
  local kind="$2" # formula | cask | cask-template
  local token
  token="$(basename -- "$file" .rb)"

  # 1. Must declare Apple Silicon arm64-only requirement
  if ! grep -qE '^[[:space:]]*depends_on[[:space:]]+arch:[[:space:]]*:arm64([[:space:]]|$)' "$file"; then
    fail "${file}: missing required 'depends_on arch: :arm64'"
  fi

  # 2a. Mandatory Shared Runtime Core Rule: product formulae (other than owo / owo-mcp)
  #     and casks must declare the lightweight owo runtime core dependency.
  if [ "$kind" = "formula" ]; then
    case "$token" in
      owo|owo-mcp)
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
    if [ "$kind" = "formula" ]; then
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

  # 3. Must NOT contain preflight/postflight blocks
  if grep -qE '^[[:space:]]*(pre|post)flight[[:space:]]+do' "$file"; then
    fail "${file}: forbidden preflight/postflight block"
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
  fi

  # 6. One-CLI PATH policy: only Formula/owo.rb may install bin/owo onto PATH;
  #    all other product daemons/helpers live in libexec/, and Casks must not
  #    declare top-level binary stanzas.
  if [ "$kind" = "formula" ]; then
    case "$token" in
      # Temporary legacy allowlist tracked for retirement/audit in #32
      control-panel|owo-harness|owo-macros|owo-statusline)
        ;;
      *)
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
                unless code =~ /^\s*bin\.install\s+"owo"\s*$/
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
        ;;
    esac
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

# 2. Check live Formula/*.rb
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

TMPL_COUNT=0
TMPL_TOKENS=""
DUMMY_SHA="0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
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
