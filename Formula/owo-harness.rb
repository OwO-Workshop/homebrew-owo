class OwoHarness < Formula
  desc "Agent-agnostic rules, skills, and local workflow tools for coding agents"
  homepage "https://github.com/OwO-Workshop/owo-harness"
  url "https://github.com/OwO-Workshop/owo-harness/releases/download/v0.2.3/owo-harness-0.2.3.tar.gz"
  sha256 "0ee93aac49edd63be0437c94df735b696ed95429c2de89fcb853c1d54dde2ca6"
  license "MIT"
  head "https://github.com/OwO-Workshop/owo-harness.git", branch: "main"

  depends_on arch: :arm64
  depends_on :macos
  depends_on "owo-workshop/owo/owo"

  def install
    pkgshare.install "CONTRIBUTING.md",
                     "INSTALL.md",
                     "LICENSE",
                     "README.md",
                     "SECURITY.md",
                     "TRADEMARK.md",
                     "guides",
                     "rules",
                     "skills",
                     "templates",
                     "tools"

    (libexec/"owo-harness-init").write <<~EOS
      #!/usr/bin/env bash
      # Opt-in initializer for $OWO_HOME (mode 0700). Never mutates agent homes or shell rc files.
      set -euo pipefail

      STAGED_HARNESS="#{opt_pkgshare}"
      TARGET_HOME=""
      DRY_RUN="0"

      usage() {
        cat <<'HELP'
      Usage: owo-harness-init [OPTIONS]

      Explicitly initializes an OwO Harness workspace ($OWO_HOME, mode 0700) from the
      read-only Homebrew staged copy. Never modifies ~/.claude, ~/.codex, ~/.gemini,
      or shell rc files.

      Options:
        --target <dir>   Target OWO_HOME directory (default: $OWO_HOME or $HOME/.owo)
        --dry-run        Print planned actions without writing to disk
        --print-path     Print the read-only staged harness path and exit
        -h, --help       Show this help
      HELP
      }

      die() {
        printf 'owo-harness-init: error: %s\\n' "$1" >&2
        exit 1
      }

      while [ "$#" -gt 0 ]; do
        case "$1" in
          --target)
            [ "$#" -ge 2 ] || die "--target requires a directory"
            TARGET_HOME="$2"
            shift 2
            ;;
          --dry-run)
            DRY_RUN="1"
            shift
            ;;
          --print-path)
            printf '%s\\n' "$STAGED_HARNESS"
            exit 0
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

      if [ -z "$TARGET_HOME" ]; then
        TARGET_HOME="${OWO_HOME:-${HOME}/.owo}"
      fi

      if printf '%s\\n' "$TARGET_HOME" | grep -qE '(^|/)\\.\\.(/|$)'; then
        die "refusing path traversal in --target: ${TARGET_HOME}"
      fi
      if [ "$TARGET_HOME" != "/" ]; then
        TARGET_HOME="${TARGET_HOME%/}"
      fi
      if [ -L "$TARGET_HOME" ]; then
        die "refusing symlink target: ${TARGET_HOME}"
      fi

      HARNESS_DEST="${TARGET_HOME}/harness"
      if [ -L "$HARNESS_DEST" ]; then
        die "refusing symlink destination: ${HARNESS_DEST}"
      fi

      if [ "$DRY_RUN" = "1" ]; then
        printf '[dry-run] Would create 0700 workspace at %s\\n' "$TARGET_HOME"
        printf '[dry-run] Would stage harness files from %s -> %s\\n' "$STAGED_HARNESS" "$HARNESS_DEST"
        printf '[dry-run] Would create 0700 subdirs: audits artifacts cache credentials extensions secret-access\\n'
        exit 0
      fi

      if [ -e "$HARNESS_DEST" ] && [ -n "$(ls -A "$HARNESS_DEST" 2>/dev/null || true)" ]; then
        die "destination already exists and is non-empty: ${HARNESS_DEST} (update via git pull or pick a clean --target)"
      fi

      umask 077
      mkdir -p -- "$TARGET_HOME" "$HARNESS_DEST"
      chmod 700 "$TARGET_HOME"

      for subdir in audits artifacts cache credentials extensions secret-access; do
        mkdir -p -- "${TARGET_HOME}/${subdir}"
        chmod 700 "${TARGET_HOME}/${subdir}"
      done

      cp -R -- "${STAGED_HARNESS}/." "${HARNESS_DEST}/"

      printf 'Initialized OwO Harness workspace at %s (mode 0700)\\n' "$TARGET_HOME"
      printf 'Read %s/INSTALL.md to wire optional agent adapters explicitly.\\n' "$HARNESS_DEST"
    EOS
    chmod 0755, libexec/"owo-harness-init"

    if File.exist?("share/owo/components/harness.json")
      (share/"owo/components").install "share/owo/components/harness.json"
    else
      (share/"owo/components/harness.json").write <<~JSON
        {
          "schema_version": 1,
          "service_id": "harness",
          "display_name": "OwO Harness",
          "binary_path": "#{opt_libexec}/owo-harness-init",
          "config_file": "harness.toml",
          "config_schema_path": "#{opt_share}/owo/schemas/harness.schema.json",
          "default_policy_tier": "off",
          "purge_metadata": {
            "runtime_dir": "harness"
          },
          "cold_start": {
            "kind": "libexec"
          }
        }
      JSON
    end

    if File.exist?("share/owo/schemas/harness.schema.json")
      (share/"owo/schemas").install "share/owo/schemas/harness.schema.json"
    else
      (share/"owo/schemas/harness.schema.json").write <<~JSON
        {
          "$schema": "https://json-schema.org/draft/2020-12/schema",
          "$id": "https://owo-workshop.github.io/owo-spec/schemas/v1/harness.schema.json",
          "title": "OwO Harness Configuration (harness.toml)",
          "type": "object"
        }
      JSON
    end
  end

  def caveats
    <<~EOS
      OwO Harness has been staged read-only at:
        #{opt_pkgshare}

      `owo-harness-init` is installed off PATH at:
        #{opt_libexec}/owo-harness-init

      Install does NOT modify $OWO_HOME, ~/.claude, ~/.codex, ~/.gemini, or your
      shell profile automatically.

      To initialize a local workspace explicitly (preview first with --dry-run):
        #{opt_libexec}/owo-harness-init --dry-run
        #{opt_libexec}/owo-harness-init

      Or use the pull-only git clone workflow (RULE-002):
        git clone https://github.com/OwO-Workshop/owo-harness.git "${OWO_HOME:-$HOME/.owo}/harness"
    EOS
  end

  test do
    assert_path_exists pkgshare/"rules/AGENTS.md"
    assert_path_exists pkgshare/"INSTALL.md"
    assert_equal opt_pkgshare.to_s, shell_output("#{libexec}/owo-harness-init --print-path").strip

    system libexec/"owo-harness-init", "--dry-run", "--target", testpath/"dry-run-home"
    refute_path_exists testpath/"dry-run-home"

    target = testpath/"owo-home"
    system libexec/"owo-harness-init", "--target", target
    assert_path_exists target/"harness/rules/AGENTS.md"
    assert_equal 0700, target.stat.mode & 0777
    refute_path_exists testpath/".claude"
    refute_path_exists testpath/".codex"
    refute_path_exists testpath/".gemini"

    assert_path_exists share/"owo/components/harness.json"
    assert_path_exists share/"owo/schemas/harness.schema.json"
    manifest = JSON.parse((share/"owo/components/harness.json").read)
    assert_equal 1, manifest["schema_version"]
    assert_equal "harness", manifest["service_id"]
    schema = JSON.parse((share/"owo/schemas/harness.schema.json").read)
    assert_equal "object", schema["type"]
  end
end
